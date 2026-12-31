import 'package:buzz/features/companion_workspace/companion_workspace_config.dart';
import 'package:buzz/features/companion_workspace/companion_workspace_shake.dart';
import 'package:buzz/features/companion_workspace/companion_workspace_state.dart';
import 'package:buzz/shared/theme/theme_provider.dart';
import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('CompanionWorkspaceConfig', () {
    test('defaults to disabled when no mode or URL is configured', () {
      final config = CompanionWorkspaceConfig.fromValues();
      expect(config.mode, CompanionWorkspaceMode.disabled);
      expect(config.isEnabled, isFalse);
    });

    test('parses fixture mode with default and custom names', () {
      final defaultName = CompanionWorkspaceConfig.fromValues(mode: 'fixture');
      expect(defaultName.mode, CompanionWorkspaceMode.fixture);
      expect(defaultName.isFixture, isTrue);
      expect(defaultName.name, 'Workspace');

      final customName = CompanionWorkspaceConfig.fromValues(
        mode: 'fixture',
        name: 'Ops Console',
      );
      expect(customName.isFixture, isTrue);
      expect(customName.name, 'Ops Console');
    });

    test('parses native mode and validates platform view identifiers', () {
      final defaultNative = CompanionWorkspaceConfig.fromValues(
        mode: 'native',
        name: 'Field App',
      );
      expect(defaultNative.mode, CompanionWorkspaceMode.native);
      expect(defaultNative.isNative, isTrue);
      expect(defaultNative.isEnabled, isTrue);
      expect(defaultNative.name, 'Field App');
      expect(
        defaultNative.nativeViewType,
        defaultNativeCompanionWorkspaceViewType,
      );
      expect(defaultNative.summaryLabel, 'Native workspace');

      final customViewType = CompanionWorkspaceConfig.fromValues(
        mode: 'native',
        name: 'Field App',
        nativeViewType: 'example.org/custom_workspace-v1',
      );
      expect(customViewType.nativeViewType, 'example.org/custom_workspace-v1');

      final invalidViewType = CompanionWorkspaceConfig.fromValues(
        mode: 'native',
        nativeViewType: 'invalid view type!!',
      );
      expect(
        invalidViewType.nativeViewType,
        defaultNativeCompanionWorkspaceViewType,
      );
    });

    test(
      'enforces HTTPS in release and allows localhost HTTP only in debug',
      () {
        final prodValid = CompanionWorkspaceConfig.fromValues(
          url: 'https://workspace.example.org/home',
          name: 'Ops Workspace',
          allowedHosts: 'auth.example.org, accounts.example.org',
          allowInsecureLocalhost: false,
        );
        expect(prodValid.isLive, isTrue);
        expect(prodValid.name, 'Ops Workspace');
        expect(
          prodValid.allowedHosts,
          equals(['auth.example.org', 'accounts.example.org']),
        );

        final prodHttp = CompanionWorkspaceConfig.fromValues(
          url: 'http://workspace.example.org',
          allowInsecureLocalhost: false,
        );
        expect(prodHttp.isEnabled, isFalse);

        final prodLocalhost = CompanionWorkspaceConfig.fromValues(
          url: 'http://localhost:3000',
          allowInsecureLocalhost: false,
        );
        expect(prodLocalhost.isEnabled, isFalse);

        final debugLocalhost = CompanionWorkspaceConfig.fromValues(
          url: 'http://localhost:3000',
          allowInsecureLocalhost: true,
        );
        expect(debugLocalhost.isLive, isTrue);

        final withUserInfo = CompanionWorkspaceConfig.fromValues(
          url: 'https://user:secret@workspace.example.org',
          allowInsecureLocalhost: true,
        );
        expect(withUserInfo.isEnabled, isFalse);
      },
    );

    test(
      'isAllowedInAppUri enforces scheme and exact/subdomain host rules',
      () {
        final config = CompanionWorkspaceConfig.fromValues(
          url: 'https://workspace.example.org',
          allowedHosts: 'auth.example.org, invalid://host, *.wildcard.org',
        );
        expect(config.allowedHosts, equals(['auth.example.org']));

        final cases = <(String, bool, bool)>[
          ('https://workspace.example.org/tasks', false, true),
          ('https://auth.example.org/login', false, true),
          ('https://sso.auth.example.org/callback', false, true),
          ('https://evil-auth.example.org/login', false, false),
          ('https://other.example.net/', false, false),
          ('http://workspace.example.org/tasks', false, false),
          ('javascript:alert(1)', false, false),
          ('file:///etc/passwd', false, false),
          ('data:text/html,hi', false, false),
        ];

        for (final (rawUrl, allowLocalhost, expected) in cases) {
          expect(
            config.isAllowedInAppUri(
              Uri.parse(rawUrl),
              allowInsecureLocalhost: allowLocalhost,
            ),
            expected,
            reason: 'URL $rawUrl',
          );
        }
      },
    );
  });

  group('canTriggerWorkspaceShake', () {
    WorkspaceShakeContext base({
      bool workspaceConfigured = true,
      bool shakeToSwapEnabled = true,
      bool authenticated = true,
      bool ageRestricted = false,
      AppLifecycleState? lifecycleState = AppLifecycleState.resumed,
      bool isInCall = false,
      bool isEditingText = false,
      bool keyboardVisible = false,
      bool holdsVoiceRecording = false,
      bool hasBlockingPopup = false,
    }) => WorkspaceShakeContext(
      workspaceConfigured: workspaceConfigured,
      shakeToSwapEnabled: shakeToSwapEnabled,
      authenticated: authenticated,
      ageRestricted: ageRestricted,
      lifecycleState: lifecycleState,
      isInCall: isInCall,
      isEditingText: isEditingText,
      keyboardVisible: keyboardVisible,
      holdsVoiceRecording: holdsVoiceRecording,
      hasBlockingPopup: hasBlockingPopup,
    );

    test('evaluates every editing, call, lifecycle, and modal guard', () {
      final cases = <(String, WorkspaceShakeContext, bool)>[
        ('ready', base(), true),
        ('null lifecycle (tests)', base(lifecycleState: null), true),
        ('unconfigured', base(workspaceConfigured: false), false),
        ('user disabled shake', base(shakeToSwapEnabled: false), false),
        ('signed out', base(authenticated: false), false),
        ('age restricted', base(ageRestricted: true), false),
        ('paused', base(lifecycleState: AppLifecycleState.paused), false),
        ('inactive', base(lifecycleState: AppLifecycleState.inactive), false),
        ('active huddle/call', base(isInCall: true), false),
        ('editing text', base(isEditingText: true), false),
        ('keyboard visible', base(keyboardVisible: true), false),
        ('voice recording active', base(holdsVoiceRecording: true), false),
        ('popup/dialog open', base(hasBlockingPopup: true), false),
      ];

      for (final (label, ctx, expected) in cases) {
        expect(canTriggerWorkspaceShake(ctx), expected, reason: label);
      }
    });
  });

  group('CompanionWorkspaceController', () {
    test(
      'defaults shake-to-swap on, persists changes, and enforces cooldown',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final config = CompanionWorkspaceConfig.fromValues(
          mode: 'fixture',
          name: 'Ops Workspace',
        );
        final container = ProviderContainer(
          overrides: [
            savedPrefsProvider.overrideWithValue(prefs),
            companionWorkspaceConfigProvider.overrideWithValue(config),
          ],
        );
        addTearDown(container.dispose);

        final initial = container.read(companionWorkspaceControllerProvider);
        expect(initial.activeWorkspace, AppWorkspace.buzz);
        expect(initial.hasMountedCompanion, isFalse);
        expect(initial.shakeToSwapEnabled, isTrue);

        const ready = WorkspaceShakeContext(
          workspaceConfigured: true,
          shakeToSwapEnabled: true,
          authenticated: true,
          ageRestricted: false,
          lifecycleState: AppLifecycleState.resumed,
          isInCall: false,
          isEditingText: false,
          keyboardVisible: false,
          holdsVoiceRecording: false,
          hasBlockingPopup: false,
        );

        final t0 = DateTime.utc(2026, 1, 1, 12, 0, 0);
        final controller = container.read(
          companionWorkspaceControllerProvider.notifier,
        );

        withClock(Clock.fixed(t0), () {
          expect(controller.handleShake(ready), isTrue);
        });
        expect(
          container
              .read(companionWorkspaceControllerProvider)
              .isCompanionActive,
          isTrue,
        );
        expect(
          container
              .read(companionWorkspaceControllerProvider)
              .hasMountedCompanion,
          isTrue,
        );

        // Inside 1200ms cooldown: ignored.
        withClock(Clock.fixed(t0.add(const Duration(milliseconds: 500))), () {
          expect(controller.handleShake(ready), isFalse);
        });
        expect(
          container
              .read(companionWorkspaceControllerProvider)
              .isCompanionActive,
          isTrue,
        );

        // Past cooldown: swaps back to Buzz while keeping companion mounted.
        withClock(Clock.fixed(t0.add(const Duration(milliseconds: 1300))), () {
          expect(controller.handleShake(ready), isTrue);
        });
        final afterBack = container.read(companionWorkspaceControllerProvider);
        expect(afterBack.activeWorkspace, AppWorkspace.buzz);
        expect(afterBack.hasMountedCompanion, isTrue);

        // Persists shake-to-swap preference across fresh container instances.
        await controller.setShakeToSwapEnabled(false);
        expect(prefs.getBool(companionWorkspaceShakePrefKey), isFalse);

        final reloaded = ProviderContainer(
          overrides: [
            savedPrefsProvider.overrideWithValue(prefs),
            companionWorkspaceConfigProvider.overrideWithValue(config),
          ],
        );
        addTearDown(reloaded.dispose);
        expect(
          reloaded
              .read(companionWorkspaceControllerProvider)
              .shakeToSwapEnabled,
          isFalse,
        );
      },
    );
  });
}
