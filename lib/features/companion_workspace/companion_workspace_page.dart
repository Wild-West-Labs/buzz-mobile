import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/theme/buzz_icons.dart';
import '../../shared/theme/grid.dart';
import '../../shared/theme/radii.dart';
import '../../shared/theme/theme_extensions.dart';
import '../../shared/widgets/buzz_switch.dart';
import 'companion_workspace_config.dart';
import 'companion_workspace_fixture_view.dart';
import 'companion_workspace_native_view.dart';
import 'companion_workspace_state.dart';
import 'companion_workspace_web_view.dart';

/// Full-screen companion workspace hosted alongside Buzz.
///
/// Owns its own nested [Navigator] so sub-pages stay mounted across swaps.
/// Web and fixture modes render a top-bar return action; native mode renders
/// edge-to-edge without a wrapper header so the linked native host owns its
/// safe areas, native navigation, and accessible return control.
class CompanionWorkspacePage extends HookConsumerWidget {
  const CompanionWorkspacePage({
    required this.navigatorKey,
    required this.popupObserver,
    required this.webControls,
    required this.onReturnToBuzz,
    super.key,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final NavigatorObserver popupObserver;
  final CompanionWorkspaceWebControls webControls;
  final VoidCallback onReturnToBuzz;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(companionWorkspaceConfigProvider);
    final webBuilder = ref.watch(companionWorkspaceWebViewBuilderProvider);
    final nativeBuilder = ref.watch(
      companionWorkspaceNativeViewBuilderProvider,
    );
    useListenable(webControls);

    void returnToBuzzWithHaptic() {
      unawaited(HapticFeedback.selectionClick());
      onReturnToBuzz();
    }

    void openWorkspaceOptions(BuildContext navContext) {
      unawaited(
        showModalBottomSheet<void>(
          context: navContext,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => _WorkspaceOptionsSheet(
            config: config,
            webControls: webControls,
            onReturnToBuzz: onReturnToBuzz,
          ),
        ),
      );
    }

    return HeroControllerScope.none(
      child: Navigator(
        key: navigatorKey,
        observers: [popupObserver],
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (routeContext) => PopScope(
            canPop: false,
            child: Scaffold(
              backgroundColor: routeContext.colors.surface,
              resizeToAvoidBottomInset: !config.isNative,
              body: config.isNative
                  ? nativeBuilder(routeContext, config, returnToBuzzWithHaptic)
                  : Column(
                      children: [
                        _WorkspaceTopBar(
                          config: config,
                          webControls: webControls,
                          onReturnToBuzz: returnToBuzzWithHaptic,
                          onOpenOptions: () =>
                              openWorkspaceOptions(routeContext),
                        ),
                        if (config.isLive && webControls.loading)
                          LinearProgressIndicator(
                            value:
                                webControls.progress > 0 &&
                                    webControls.progress < 1
                                ? webControls.progress
                                : null,
                            minHeight: 2,
                          ),
                        Expanded(
                          child: switch (config.mode) {
                            CompanionWorkspaceMode.fixture =>
                              CompanionWorkspaceFixtureView(
                                workspaceName: config.name,
                                onReturnToBuzz: returnToBuzzWithHaptic,
                              ),
                            CompanionWorkspaceMode.native => nativeBuilder(
                              routeContext,
                              config,
                              returnToBuzzWithHaptic,
                            ),
                            CompanionWorkspaceMode.live ||
                            CompanionWorkspaceMode.disabled => webBuilder(
                              routeContext,
                              config,
                              webControls,
                            ),
                          },
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceTopBar extends StatelessWidget {
  const _WorkspaceTopBar({
    required this.config,
    required this.webControls,
    required this.onReturnToBuzz,
    required this.onOpenOptions,
  });

  final CompanionWorkspaceConfig config;
  final CompanionWorkspaceWebControls webControls;
  final VoidCallback onReturnToBuzz;
  final VoidCallback onOpenOptions;

  @override
  Widget build(BuildContext context) {
    final safeTop = MediaQuery.paddingOf(context).top;
    return Material(
      color: context.colors.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: context.colors.outlineVariant.withValues(alpha: 0.7),
              width: 0.5,
            ),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            Grid.xs,
            safeTop + Grid.xxs,
            Grid.xs,
            Grid.xxs,
          ),
          child: Row(
            children: [
              Semantics(
                button: true,
                label: 'Back to Buzz',
                identifier: 'companion-workspace-back-to-buzz',
                child: Tooltip(
                  message: 'Back to Buzz',
                  child: InkWell(
                    key: const ValueKey('companion-workspace-back-to-buzz'),
                    borderRadius: BorderRadius.circular(Radii.full),
                    onTap: onReturnToBuzz,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: kMinInteractiveDimension,
                        minWidth: kMinInteractiveDimension,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Grid.xs,
                          vertical: Grid.xxs,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              BuzzIcons.chevronLeft,
                              size: 20,
                              color: context.colors.primary,
                            ),
                            const SizedBox(width: Grid.half),
                            Text(
                              'Buzz',
                              style: context.textTheme.labelLarge?.copyWith(
                                color: context.colors.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Grid.xxs),
              Expanded(
                child: Semantics(
                  headingLevel: 1,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        config.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.titleMedium,
                      ),
                      Text(
                        webControls.currentUri?.host ?? config.summaryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (config.isLive) ...[
                IconButton(
                  tooltip: 'Web back',
                  onPressed: webControls.canGoBack
                      ? () => unawaited(webControls.goBack())
                      : null,
                  icon: const Icon(BuzzIcons.arrowLeft, size: 20),
                ),
                IconButton(
                  tooltip: 'Reload',
                  onPressed: () => unawaited(webControls.reload()),
                  icon: const Icon(BuzzIcons.refreshCw, size: 20),
                ),
              ],
              IconButton(
                key: const ValueKey('companion-workspace-options'),
                tooltip: '${config.name} options',
                onPressed: onOpenOptions,
                icon: const Icon(BuzzIcons.ellipsis, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceOptionsSheet extends ConsumerWidget {
  const _WorkspaceOptionsSheet({
    required this.config,
    required this.webControls,
    required this.onReturnToBuzz,
  });

  final CompanionWorkspaceConfig config;
  final CompanionWorkspaceWebControls webControls;
  final VoidCallback onReturnToBuzz;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shakeEnabled = ref.watch(
      companionWorkspaceControllerProvider.select(
        (state) => state.shakeToSwapEnabled,
      ),
    );
    final controller = ref.read(companionWorkspaceControllerProvider.notifier);
    final externalUri = webControls.currentUri ?? config.initialUri;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        Grid.gutter,
        0,
        Grid.gutter,
        MediaQuery.paddingOf(context).bottom + Grid.md,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            headingLevel: 2,
            child: Text(
              '${config.name} options',
              style: context.textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: Grid.xs),
          MergeSemantics(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(BuzzIcons.arrowLeftRight),
              title: const Text('Shake to swap workspaces'),
              subtitle: const Text(
                'Paused while typing, using OS undo, recording, or in a call',
              ),
              trailing: BuzzSwitch(
                value: shakeEnabled,
                onChanged: (value) =>
                    unawaited(controller.setShakeToSwapEnabled(value)),
              ),
              onTap: () =>
                  unawaited(controller.setShakeToSwapEnabled(!shakeEnabled)),
            ),
          ),
          if (config.isLive && externalUri != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(BuzzIcons.externalLink),
              title: const Text('Open in browser'),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(
                  launchUrl(externalUri, mode: LaunchMode.externalApplication),
                );
              },
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(BuzzIcons.chevronLeft),
            title: const Text('Back to Buzz'),
            onTap: () {
              Navigator.of(context).pop();
              onReturnToBuzz();
            },
          ),
        ],
      ),
    );
  }
}
