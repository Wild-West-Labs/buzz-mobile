import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/deeplink/deep_link.dart';
import '../../shared/deeplink/pending_deep_link_provider.dart';
import '../../shared/huddle/huddle_session.dart';
import '../../shared/push/push_bridge.dart';
import '../../shared/relay/relay.dart';
import '../../shared/widgets/adaptive_conversation_pane.dart';
import '../../shared/widgets/covered_route_keyboard_insets.dart';
import '../../shared/widgets/reduce_motion.dart';
import 'companion_workspace_config.dart';
import 'companion_workspace_native_view.dart';
import 'companion_workspace_page.dart';
import 'companion_workspace_shake.dart';
import 'companion_workspace_state.dart';
import 'companion_workspace_web_view.dart';

/// Reports whether a call (huddle) is currently active when a shake arrives.
/// Overridable in tests.
final companionWorkspaceCallActiveProvider = Provider<bool Function()>(
  (ref) =>
      () => ref.read(huddleSessionProvider).isInSession,
);

/// Mutable callback registered by [CompanionWorkspaceShell] while the
/// companion workspace is active, invoked by [useCompanionWorkspaceBackHandler]
/// before [MaterialApp]'s own [WidgetsBindingObserver] can pop Buzz routes.
final _companionBackHandlerProvider = Provider<_CompanionBackHandlerSlot>(
  (ref) => _CompanionBackHandlerSlot(),
);

class _CompanionBackHandlerSlot {
  Future<bool> Function()? handler;
}

/// Registers a [WidgetsBindingObserver] above [MaterialApp] so Android system
/// Back routes to the companion workspace while it is active instead of popping
/// Buzz's hidden navigator stack underneath.
void useCompanionWorkspaceBackHandler(WidgetRef ref) {
  final enabled = ref.watch(
    companionWorkspaceConfigProvider.select((config) => config.isEnabled),
  );
  final slot = ref.read(_companionBackHandlerProvider);
  useEffect(() {
    if (!enabled) return null;
    final observer = _CompanionBackObserver(
      onBack: () async {
        final handler = slot.handler;
        if (handler == null) return false;
        return handler();
      },
    );
    WidgetsBinding.instance.addObserver(observer);
    return () => WidgetsBinding.instance.removeObserver(observer);
  }, [enabled, slot]);
}

/// Hosts Buzz and the optional companion workspace side-by-side in one app
/// while preserving each workspace's exact UI state across swaps.
///
/// When no companion workspace is configured, returns [child] directly with no
/// extra widget tree or sensor overhead.
class CompanionWorkspaceShell extends HookConsumerWidget {
  const CompanionWorkspaceShell({
    required this.authenticated,
    required this.ageRestricted,
    required this.buzzNavigatorKey,
    required this.buzzPopupObserver,
    required this.child,
    super.key,
  });

  final bool authenticated;
  final bool ageRestricted;
  final GlobalKey<NavigatorState> buzzNavigatorKey;
  final PopupRouteCountObserver buzzPopupObserver;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(companionWorkspaceConfigProvider);
    if (!config.isEnabled) return child;

    final isCompanionActive = ref.watch(
      companionWorkspaceControllerProvider.select(
        (state) => state.isCompanionActive,
      ),
    );
    final hasMountedCompanion = ref.watch(
      companionWorkspaceControllerProvider.select(
        (state) => state.hasMountedCompanion,
      ),
    );
    final shakeToSwapEnabled = ref.watch(
      companionWorkspaceControllerProvider.select(
        (state) => state.shakeToSwapEnabled,
      ),
    );
    final shakeSource = ref.watch(companionWorkspaceShakeSourceProvider);
    final nativeBridge = config.isNative
        ? ref.watch(companionWorkspaceNativeBridgeProvider)
        : null;
    final companionNavigatorKey = useMemoized(GlobalKey<NavigatorState>.new);
    final companionPopupObserver = useMemoized(PopupRouteCountObserver.new);
    final webControls = useMemoized(CompanionWorkspaceWebControls.new);
    useEffect(() => webControls.dispose, [webControls]);

    // Reset companion state on sign-out or age restriction so a new session
    // never inherits another user's mounted companion workspace.
    useEffect(() {
      if (!authenticated || ageRestricted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          ref
              .read(companionWorkspaceControllerProvider.notifier)
              .resetForSessionChange();
          if (nativeBridge != null) {
            unawaited(nativeBridge.resetSession());
          }
        });
      }
      return null;
    }, [authenticated, ageRestricted, nativeBridge]);

    // Allow a linked native companion workspace to trigger a return to Buzz.
    useEffect(() {
      if (nativeBridge == null) return null;
      final sub = nativeBridge.returnToBuzzRequests.listen((_) {
        if (!context.mounted) return;
        ref.read(companionWorkspaceControllerProvider.notifier).returnToBuzz();
      });
      return sub.cancel;
    }, [nativeBridge]);

    // Sync native shake sensor registration with the effective enabled state.
    final shouldListenForShakes =
        config.isEnabled &&
        shakeToSwapEnabled &&
        authenticated &&
        !ageRestricted;
    useEffect(() {
      unawaited(shakeSource.setEnabled(shouldListenForShakes));
      return null;
    }, [shakeSource, shouldListenForShakes]);

    // Any Buzz notification or deep link returns to Buzz so Buzz's
    // DeepLinkDispatcher opens the target thread or channel immediately.
    ref.listen<BuzzDeepLink?>(pendingDeepLinkProvider, (_, link) {
      if (link == null) return;
      if (ref.read(companionWorkspaceControllerProvider).isCompanionActive) {
        ref.read(companionWorkspaceControllerProvider.notifier).returnToBuzz();
      }
    });

    // Also catch a buffered notification response that arrived before this
    // shell subscribed or while returning to foreground.
    useEffect(() {
      void onPushLink() {
        if (pendingPushNotificationLink.value != null &&
            ref.read(companionWorkspaceControllerProvider).isCompanionActive) {
          ref
              .read(companionWorkspaceControllerProvider.notifier)
              .returnToBuzz();
        }
      }

      onPushLink();
      pendingPushNotificationLink.addListener(onPushLink);
      return () => pendingPushNotificationLink.removeListener(onPushLink);
    }, const []);

    // Handle incoming device shakes with editing, call, recording, popup, and
    // lifecycle guards.
    useEffect(() {
      final sub = shakeSource.shakes.listen((_) {
        if (!context.mounted) return;
        final controller = ref.read(
          companionWorkspaceControllerProvider.notifier,
        );
        final wsState = ref.read(companionWorkspaceControllerProvider);
        final view = View.of(context);
        final keyboardVisible = view.viewInsets.bottom > 0;
        final isInCall = ref.read(companionWorkspaceCallActiveProvider)();
        final lifecycle = ref.read(appLifecycleProvider);
        final buzzNav = buzzNavigatorKey.currentState;
        final holdsVoiceRecording =
            !wsState.isCompanionActive &&
            buzzNav != null &&
            !mayCoverConversation(context, navigator: buzzNav, notify: false);
        final hasBlockingPopup = wsState.isCompanionActive
            ? companionPopupObserver.hasOpenPopup
            : buzzPopupObserver.hasOpenPopup;

        final swapped = controller.handleShake(
          WorkspaceShakeContext(
            workspaceConfigured: config.isEnabled,
            shakeToSwapEnabled: wsState.shakeToSwapEnabled,
            authenticated: authenticated,
            ageRestricted: ageRestricted,
            lifecycleState: lifecycle,
            isInCall: isInCall,
            isEditingText: isEditableTextFocused(),
            keyboardVisible: keyboardVisible,
            holdsVoiceRecording: holdsVoiceRecording,
            hasBlockingPopup: hasBlockingPopup,
          ),
        );
        if (swapped) {
          unawaited(HapticFeedback.mediumImpact());
        }
      });
      return sub.cancel;
    }, [shakeSource, config.isEnabled, authenticated, ageRestricted]);

    // Handle Android system Back while the companion workspace is active:
    // pop the companion workspace's own stack or web history first, otherwise
    // return to Buzz instead of popping Buzz's underlying route.
    final backSlot = ref.read(_companionBackHandlerProvider);
    useEffect(
      () {
        if (!isCompanionActive) {
          backSlot.handler = null;
          return null;
        }
        backSlot.handler = () async {
          final nested = companionNavigatorKey.currentState;
          if (nested != null && nested.canPop()) {
            await nested.maybePop();
            return true;
          }
          if (config.isLive && await webControls.goBack()) {
            return true;
          }
          if (context.mounted) {
            ref
                .read(companionWorkspaceControllerProvider.notifier)
                .returnToBuzz();
          }
          return true;
        };
        return () => backSlot.handler = null;
      },
      [
        isCompanionActive,
        config.isLive,
        companionNavigatorKey,
        webControls,
        backSlot,
      ],
    );

    final reducedMotion = reduceMotionOf(context);
    final showCompanion = isCompanionActive && authenticated && !ageRestricted;

    // Inform the linked native companion workspace host when it enters or
    // leaves the foreground so it can preserve state across offstage swaps.
    useEffect(() {
      if (nativeBridge == null || !hasMountedCompanion) return null;
      unawaited(nativeBridge.setVisible(showCompanion));
      return null;
    }, [nativeBridge, hasMountedCompanion, showCompanion]);

    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: showCompanion,
          child: ExcludeSemantics(
            excluding: showCompanion,
            child: TickerMode(
              enabled: !showCompanion,
              child: CoveredRouteKeyboardInsets(
                isCovered: showCompanion,
                child: Offstage(offstage: showCompanion, child: child),
              ),
            ),
          ),
        ),
        if (hasMountedCompanion && authenticated && !ageRestricted)
          ExcludeFocus(
            excluding: !showCompanion,
            child: ExcludeSemantics(
              excluding: !showCompanion,
              child: TickerMode(
                enabled: showCompanion,
                child: CoveredRouteKeyboardInsets(
                  isCovered: !showCompanion,
                  child: Offstage(
                    offstage: !showCompanion,
                    child: AnimatedOpacity(
                      opacity: showCompanion ? 1 : 0,
                      duration: reducedMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 140),
                      child: CompanionWorkspacePage(
                        navigatorKey: companionNavigatorKey,
                        popupObserver: companionPopupObserver,
                        webControls: webControls,
                        onReturnToBuzz: () => ref
                            .read(companionWorkspaceControllerProvider.notifier)
                            .returnToBuzz(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _CompanionBackObserver with WidgetsBindingObserver {
  _CompanionBackObserver({required this.onBack});

  final Future<bool> Function() onBack;

  @override
  Future<bool> didPopRoute() => onBack();
}
