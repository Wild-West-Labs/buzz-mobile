import 'dart:async';

import 'package:buzz/features/companion_workspace/companion_workspace_config.dart';
import 'package:buzz/features/companion_workspace/companion_workspace_native_view.dart';
import 'package:buzz/features/companion_workspace/companion_workspace_shake.dart';
import 'package:buzz/features/companion_workspace/companion_workspace_shell.dart';
import 'package:buzz/features/companion_workspace/companion_workspace_state.dart';
import 'package:buzz/features/companion_workspace/companion_workspace_web_view.dart';
import 'package:buzz/shared/community/community_provider.dart';
import 'package:buzz/shared/deeplink/deep_link.dart';
import 'package:buzz/shared/push/push_bridge.dart';
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_journey.dart';

class _FakeShakeSource implements WorkspaceShakeSource {
  final _controller = StreamController<void>.broadcast();
  final enabledCalls = <bool>[];

  void emitShake() => _controller.add(null);

  @override
  Stream<void> get shakes => _controller.stream;

  @override
  Future<void> setEnabled(bool enabled) async {
    enabledCalls.add(enabled);
  }

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}

class _FakeCallFlag {
  bool active = false;
}

class _FakeNativeBridge implements CompanionWorkspaceNativeBridge {
  final _returnController = StreamController<void>.broadcast();
  final visibilityCalls = <bool>[];
  int resetCalls = 0;

  void requestReturnToBuzz() => _returnController.add(null);

  @override
  Stream<void> get returnToBuzzRequests => _returnController.stream;

  @override
  Future<void> setVisible(bool visible) async {
    visibilityCalls.add(visible);
  }

  @override
  Future<void> resetSession() async {
    resetCalls += 1;
  }

  @override
  void dispose() {
    unawaited(_returnController.close());
  }
}

const _generalId = '11111111-1111-4111-8111-111111111111';
const _alertsId = '22222222-2222-4222-8222-222222222222';

void main() {
  testWidgets(
    'unconfigured build keeps Buzz menu and Settings free of workspace UI',
    (tester) async {
      final app = await AppJourney.start(
        tester,
        channels: {_generalId: 'general'},
      );

      await app.openTab('Messages');
      await tester.tap(find.byTooltip('Community menu').hitTestable());
      await app.settle(const Duration(seconds: 1));
      expect(app.sees('Ops Workspace'), isFalse);
      // Dismiss popup menu.
      await tester.tapAt(const Offset(350, 400));
      await app.settle(const Duration(seconds: 1));

      await tester.tap(find.byTooltip('Your profile').hitTestable());
      await app.settle(const Duration(seconds: 1));
      await app.tapText('Settings');
      expect(app.sees('Workspace'), isFalse);
      await app.quit();
    },
  );

  testWidgets(
    'companion workspace opens from community menu, preserves state across swaps, guards editing and calls, handles Buzz notifications, and toggles shake in Settings',
    (tester) async {
      final fakeShake = _FakeShakeSource();
      addTearDown(fakeShake.dispose);
      final callFlag = _FakeCallFlag();
      final fixtureConfig = CompanionWorkspaceConfig.fromValues(
        mode: 'fixture',
        name: 'Ops Workspace',
      );
      var currentTime = DateTime.utc(2026, 1, 1, 12, 0, 0);

      await withClock(Clock(() => currentTime), () async {
        final app = await AppJourney.start(
          tester,
          channels: {_generalId: 'general', _alertsId: 'alerts'},
          overrides: [
            activeCommunityProvider.overrideWith((_) async => null),
            companionWorkspaceConfigProvider.overrideWithValue(fixtureConfig),
            companionWorkspaceShakeSourceProvider.overrideWithValue(fakeShake),
            companionWorkspaceCallActiveProvider.overrideWithValue(
              () => callFlag.active,
            ),
          ],
        );

        // Shake-to-swap defaults on and activates native shake listener.
        expect(fakeShake.enabledCalls, isNotEmpty);
        expect(fakeShake.enabledCalls.last, isTrue);

        // Seed a message in #general so it is active in Messages.
        app.teammatePosts(_generalId, 'Morning updates in general');
        await app.settle(const Duration(milliseconds: 500));

        // Existing Buzz navigation remains intact with no permanent workspace tab.
        await app.openTab('Messages');
        app.expectSees(['general']);
        expect(find.bySemanticsLabel('Ops Workspace'), findsNothing);

        // Open companion workspace from the existing top-level Community menu.
        await tester.tap(find.byTooltip('Community menu').hitTestable());
        await app.settle(const Duration(seconds: 1));
        await app.tapText('Ops Workspace');

        app.expectSees(['Ops Workspace', 'Back to Buzz', 'Offline fixture']);
        // Buzz behind the companion workspace is hidden from semantics.
        expect(app.sees('Messages'), isFalse);

        // Navigate deeper inside the fixture workspace and stage a draft note.
        await app.tapText('Onboarding checklist review');
        app.expectSees(['Onboarding checklist review', 'Checklist']);
        await app.tapText('Confirm account verification status');

        final noteField = find.byKey(
          const ValueKey('companion-fixture-note-field'),
        );
        await tester.tap(noteField);
        await tester.enterText(noteField, 'Follow up after morning standup');
        await app.settle(const Duration(milliseconds: 300));

        // Shake while editing text MUST NOT swap workspaces (preserves editing / OS undo).
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 400));
        app.expectSees(['Onboarding checklist review']);

        // Unfocus the text field and tap the accessible Back to Buzz action.
        FocusManager.instance.primaryFocus?.unfocus();
        await app.settle(const Duration(milliseconds: 300));
        await tester.tap(
          find.byKey(const ValueKey('companion-fixture-back-to-buzz')),
        );
        await app.settle(const Duration(milliseconds: 500));

        // Back in Buzz: open #general so Buzz has an active conversation route.
        app.expectSees(['Messages', 'general']);
        await app.tapText('general');
        app.expectSees(['Morning updates in general']);

        // Active call/huddle suppresses shake-to-swap.
        callFlag.active = true;
        currentTime = currentTime.add(const Duration(seconds: 2));
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 400));
        expect(app.sees('Ops Workspace'), isFalse);
        callFlag.active = false;

        // Shake-to-swap from Buzz returns to Ops Workspace right where we left off.
        currentTime = currentTime.add(const Duration(seconds: 2));
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 500));
        app.expectSees([
          'Onboarding checklist review',
          'Follow up after morning standup',
          'Back to Buzz',
        ]);

        // Shake-to-swap again returns to Buzz right inside #general.
        currentTime = currentTime.add(const Duration(seconds: 2));
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 500));
        app.expectSees(['Morning updates in general']);
        expect(app.sees('Ops Workspace'), isFalse);

        // Swap back into Ops Workspace, then deliver a Buzz notification for a
        // thread reply in #alerts.
        currentTime = currentTime.add(const Duration(seconds: 2));
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 500));
        app.expectSees(['Onboarding checklist review', 'Back to Buzz']);

        final root = app.teammatePosts(_alertsId, 'Incident thread root');
        final reply = app.teammatePosts(
          _alertsId,
          'Escalation reply for mobile',
          replyTo: root,
          mentionsMe: true,
        );
        await app.settle(const Duration(milliseconds: 300));

        pendingPushNotificationLink.value = MessageDeepLink(
          channelId: _alertsId,
          messageId: reply.id,
          threadRootId: root.id,
        );
        await app.settle(const Duration(seconds: 2));

        // App leaves the companion workspace and opens the exact Buzz thread.
        expect(app.sees('Ops Workspace'), isFalse);
        app.expectSees(['Escalation reply for mobile']);

        // Swapping back to Ops Workspace still preserves where we left off,
        // even at 200% accessibility text scale with zero layout overflow.
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        currentTime = currentTime.add(const Duration(seconds: 2));
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 500));
        app.expectSees(['Onboarding checklist review', 'Back to Buzz']);
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('companion-fixture-note-field')),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await app.settle(const Duration(milliseconds: 200));
        app.expectSees(['Follow up after morning standup']);

        // System Back pops the companion detail screen first, then returns to
        // Buzz on a second Back press without disturbing Buzz's open thread.
        await tester.binding.handlePopRoute();
        await app.settle(const Duration(seconds: 1));
        app.expectSees(['Ops Workspace', 'Offline fixture', 'Back to Buzz']);
        await tester.binding.handlePopRoute();
        await app.settle(const Duration(seconds: 1));
        expect(app.sees('Ops Workspace'), isFalse);
        app.expectSees(['Escalation reply for mobile']);
        tester.platformDispatcher.clearTextScaleFactorTestValue();

        // Disable shake-to-swap via Buzz Settings -> Workspace and verify
        // persistence and native sensor disablement.
        await app.back();
        await app.openTab('Messages');
        await tester.tap(find.byTooltip('Your profile').hitTestable());
        await app.settle(const Duration(seconds: 1));
        await app.tapText('Settings');
        await app.tapText('Workspace');
        app.expectSees(['Shake to swap workspaces', 'Open Ops Workspace']);
        await tester.tap(
          find.byKey(const ValueKey('companion-workspace-shake-row')),
        );
        await app.settle(const Duration(milliseconds: 300));
        expect(app.prefs.getBool(companionWorkspaceShakePrefKey), isFalse);
        expect(fakeShake.enabledCalls.last, isFalse);

        // Close Settings and verify shakes no longer swap.
        await app.back();
        await tester.tap(find.byTooltip('Close settings').hitTestable());
        await app.settle(const Duration(milliseconds: 500));
        currentTime = currentTime.add(const Duration(seconds: 2));
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 400));
        expect(app.sees('Ops Workspace'), isFalse);

        pendingPushNotificationLink.value = null;
        await app.quit();
      });
    },
  );

  testWidgets(
    'live web workspace mode renders configured web view and back action',
    (tester) async {
      final liveConfig = CompanionWorkspaceConfig.fromValues(
        mode: 'live',
        name: 'Portal',
        url: 'https://workspace.example.org/queue',
        allowedHosts: 'auth.example.org',
      );
      Uri? loadedUri;

      final app = await AppJourney.start(
        tester,
        channels: {_generalId: 'general'},
        overrides: [
          companionWorkspaceConfigProvider.overrideWithValue(liveConfig),
          companionWorkspaceWebViewBuilderProvider.overrideWithValue((
            context,
            config,
            controls,
          ) {
            loadedUri = config.initialUri;
            return Center(
              child: Text('Stub web workspace: ${config.initialUri}'),
            );
          }),
        ],
      );

      await app.openTab('Messages');
      await tester.tap(find.byTooltip('Community menu').hitTestable());
      await app.settle(const Duration(seconds: 1));
      await app.tapText('Portal');

      expect(loadedUri, Uri.parse('https://workspace.example.org/queue'));
      app.expectSees([
        'Portal',
        'workspace.example.org',
        'Stub web workspace: https://workspace.example.org/queue',
        'Back to Buzz',
      ]);

      await tester.tap(
        find.byKey(const ValueKey('companion-workspace-back-to-buzz')),
      );
      await app.settle(const Duration(seconds: 1));
      expect(app.sees('Stub web workspace:'), isFalse);
      await app.quit();
    },
  );

  testWidgets(
    'native workspace mode hosts platform view, syncs visibility, preserves state across swaps, and responds to Buzz notifications',
    (tester) async {
      final nativeBridge = _FakeNativeBridge();
      addTearDown(nativeBridge.dispose);
      final fakeShake = _FakeShakeSource();
      addTearDown(fakeShake.dispose);
      final nativeConfig = CompanionWorkspaceConfig.fromValues(
        mode: 'native',
        name: 'Native Ops',
      );
      var mountedBuilds = 0;
      var currentTime = DateTime.utc(2026, 1, 1, 14, 0, 0);

      await withClock(Clock(() => currentTime), () async {
        final app = await AppJourney.start(
          tester,
          channels: {_generalId: 'general', _alertsId: 'alerts'},
          overrides: [
            activeCommunityProvider.overrideWith((_) async => null),
            companionWorkspaceConfigProvider.overrideWithValue(nativeConfig),
            companionWorkspaceNativeBridgeProvider.overrideWithValue(
              nativeBridge,
            ),
            companionWorkspaceShakeSourceProvider.overrideWithValue(fakeShake),
            companionWorkspaceNativeViewBuilderProvider.overrideWithValue((
              context,
              config,
              onReturnToBuzz,
            ) {
              mountedBuilds += 1;
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Native host surface: ${config.nativeViewType}'),
                    TextButton(
                      onPressed: onReturnToBuzz,
                      child: const Text('Native close'),
                    ),
                  ],
                ),
              );
            }),
          ],
        );

        app.teammatePosts(_generalId, 'Native companion check-in');
        await app.settle(const Duration(milliseconds: 500));

        await app.openTab('Messages');
        await app.tapText('general');
        app.expectSees(['Native companion check-in']);
        await app.back();

        // Open native companion workspace from Buzz's existing Community menu.
        await tester.tap(find.byTooltip('Community menu').hitTestable());
        await app.settle(const Duration(seconds: 1));
        await app.tapText('Native Ops');

        // Native mode omits the redundant Flutter wrapper header so the hosted
        // native surface owns its safe areas and native return control.
        app.expectSees([
          'Native host surface: $defaultNativeCompanionWorkspaceViewType',
          'Native close',
        ]);
        expect(app.sees('Native workspace'), isFalse);
        expect(
          find.byKey(const ValueKey('companion-workspace-back-to-buzz')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('companion-workspace-options')),
          findsNothing,
        );
        expect(nativeBridge.visibilityCalls, contains(true));
        expect(mountedBuilds, greaterThan(0));

        // Return to Buzz via the native surface's own accessible return action.
        await app.tapText('Native close');
        expect(app.sees('Native host surface:'), isFalse);
        expect(nativeBridge.visibilityCalls.last, isFalse);

        // Open #general in Buzz, then swap back to Native Ops via shake.
        await app.tapText('general');
        app.expectSees(['Native companion check-in']);
        currentTime = currentTime.add(const Duration(seconds: 2));
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 500));
        app.expectSees([
          'Native host surface: $defaultNativeCompanionWorkspaceViewType',
        ]);
        expect(nativeBridge.visibilityCalls.last, isTrue);

        // Also verify returning to Buzz via the native MethodChannel bridge.
        nativeBridge.requestReturnToBuzz();
        await app.settle(const Duration(milliseconds: 500));
        expect(app.sees('Native host surface:'), isFalse);
        expect(nativeBridge.visibilityCalls.last, isFalse);
        app.expectSees(['Native companion check-in']);

        // Swap back into Native Ops via shake, then deliver a Buzz push
        // notification while Native Ops is active.
        currentTime = currentTime.add(const Duration(seconds: 2));
        fakeShake.emitShake();
        await app.settle(const Duration(milliseconds: 500));
        app.expectSees([
          'Native host surface: $defaultNativeCompanionWorkspaceViewType',
        ]);
        expect(nativeBridge.visibilityCalls.last, isTrue);
        final root = app.teammatePosts(_alertsId, 'Native swap alert root');
        final reply = app.teammatePosts(
          _alertsId,
          'Native swap alert reply',
          replyTo: root,
          mentionsMe: true,
        );
        await app.settle(const Duration(milliseconds: 300));
        pendingPushNotificationLink.value = MessageDeepLink(
          channelId: _alertsId,
          messageId: reply.id,
          threadRootId: root.id,
        );
        await app.settle(const Duration(seconds: 2));

        expect(app.sees('Native host surface:'), isFalse);
        expect(nativeBridge.visibilityCalls.last, isFalse);
        app.expectSees(['Native swap alert reply']);

        pendingPushNotificationLink.value = null;
        await app.quit();
      });
    },
  );
}
