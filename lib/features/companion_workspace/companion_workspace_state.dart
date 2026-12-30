import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/theme/theme_provider.dart';
import 'companion_workspace_config.dart';
import 'companion_workspace_shake.dart';

/// Which workspace is currently in front of the user.
enum AppWorkspace { buzz, companion }

const companionWorkspaceShakePrefKey = 'companionWorkspace.shakeToSwap.v1';

/// Minimum delay between two shake-triggered workspace swaps.
const companionWorkspaceShakeCooldown = Duration(milliseconds: 1200);

@immutable
class CompanionWorkspaceState {
  const CompanionWorkspaceState({
    required this.activeWorkspace,
    required this.hasMountedCompanion,
    required this.shakeToSwapEnabled,
  });

  final AppWorkspace activeWorkspace;

  /// Lazily mounts the companion workspace on first visit and keeps it mounted
  /// across swaps so scroll position, navigation stack, and session state stay
  /// where the user left off.
  final bool hasMountedCompanion;

  /// Whether shaking the device swaps between Buzz and the companion workspace.
  /// Defaults to `true` when the feature is configured.
  final bool shakeToSwapEnabled;

  bool get isCompanionActive => activeWorkspace == AppWorkspace.companion;

  CompanionWorkspaceState copyWith({
    AppWorkspace? activeWorkspace,
    bool? hasMountedCompanion,
    bool? shakeToSwapEnabled,
  }) => CompanionWorkspaceState(
    activeWorkspace: activeWorkspace ?? this.activeWorkspace,
    hasMountedCompanion: hasMountedCompanion ?? this.hasMountedCompanion,
    shakeToSwapEnabled: shakeToSwapEnabled ?? this.shakeToSwapEnabled,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CompanionWorkspaceState &&
          other.activeWorkspace == activeWorkspace &&
          other.hasMountedCompanion == hasMountedCompanion &&
          other.shakeToSwapEnabled == shakeToSwapEnabled;

  @override
  int get hashCode =>
      Object.hash(activeWorkspace, hasMountedCompanion, shakeToSwapEnabled);
}

class CompanionWorkspaceController extends Notifier<CompanionWorkspaceState> {
  DateTime? _lastShakeSwapAt;

  @override
  CompanionWorkspaceState build() {
    _lastShakeSwapAt = null;
    final prefs = ref.watch(savedPrefsProvider);
    final savedShake = prefs.getBool(companionWorkspaceShakePrefKey);
    return CompanionWorkspaceState(
      activeWorkspace: AppWorkspace.buzz,
      hasMountedCompanion: false,
      shakeToSwapEnabled: savedShake ?? true,
    );
  }

  /// Opens the companion workspace, mounting it lazily on first visit.
  void openCompanion() {
    if (!ref.read(companionWorkspaceConfigProvider).isEnabled) return;
    final next = state.copyWith(
      activeWorkspace: AppWorkspace.companion,
      hasMountedCompanion: true,
    );
    if (next != state) state = next;
  }

  /// Returns to Buzz while keeping the companion workspace mounted in place.
  void returnToBuzz() {
    if (state.activeWorkspace == AppWorkspace.buzz) return;
    state = state.copyWith(activeWorkspace: AppWorkspace.buzz);
  }

  /// Swaps between Buzz and the companion workspace.
  void toggleWorkspace() {
    if (state.isCompanionActive) {
      returnToBuzz();
    } else {
      openCompanion();
    }
  }

  /// Persists the shake-to-swap preference on this device.
  Future<void> setShakeToSwapEnabled(bool enabled) async {
    if (state.shakeToSwapEnabled == enabled) return;
    state = state.copyWith(shakeToSwapEnabled: enabled);
    await ref
        .read(savedPrefsProvider)
        .setBool(companionWorkspaceShakePrefKey, enabled);
  }

  /// Clears active/mounted companion state on sign-out or restriction so the
  /// next session starts fresh in Buzz.
  void resetForSessionChange() {
    _lastShakeSwapAt = null;
    if (state.activeWorkspace == AppWorkspace.buzz &&
        !state.hasMountedCompanion) {
      return;
    }
    state = state.copyWith(
      activeWorkspace: AppWorkspace.buzz,
      hasMountedCompanion: false,
    );
  }

  /// Handles an incoming shake event after verifying all safety guards and
  /// cooldown. Returns `true` when the workspace swapped.
  bool handleShake(WorkspaceShakeContext context) {
    if (!canTriggerWorkspaceShake(context)) return false;
    final now = clock.now();
    final last = _lastShakeSwapAt;
    if (last != null &&
        now.difference(last) < companionWorkspaceShakeCooldown) {
      return false;
    }
    _lastShakeSwapAt = now;
    toggleWorkspace();
    return true;
  }
}

final companionWorkspaceControllerProvider =
    NotifierProvider<CompanionWorkspaceController, CompanionWorkspaceState>(
      CompanionWorkspaceController.new,
    );
