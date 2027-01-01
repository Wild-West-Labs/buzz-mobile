import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/theme/buzz_icons.dart';
import '../../shared/theme/grid.dart';
import '../../shared/widgets/app_list.dart';
import '../../shared/widgets/app_list_card.dart';
import '../../shared/widgets/buzz_switch.dart';
import 'companion_workspace_config.dart';
import 'companion_workspace_state.dart';

/// Settings section for an enabled companion workspace, shown in Buzz Settings
/// only when a companion workspace is configured for this build.
class CompanionWorkspaceSettingsSection extends ConsumerWidget {
  const CompanionWorkspaceSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(companionWorkspaceConfigProvider);
    if (!config.isEnabled) return const SizedBox.shrink();
    final shakeEnabled = ref.watch(
      companionWorkspaceControllerProvider.select(
        (state) => state.shakeToSwapEnabled,
      ),
    );
    final controller = ref.read(companionWorkspaceControllerProvider.notifier);

    void setShake(bool value) {
      unawaited(controller.setShakeToSwapEnabled(value));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppListCard(
          label: 'Companion workspace',
          verticalPadding: Grid.twelve,
          children: [
            AppListRow(
              key: const ValueKey('companion-workspace-settings-open'),
              icon: BuzzIcons.workspace,
              title: 'Open ${config.name}',
              subtitle: config.summaryLabel,
              trailing: const Icon(BuzzIcons.chevronRight, size: 18),
              onTap: () {
                Navigator.of(context).popUntil((route) => route.isFirst);
                controller.openCompanion();
              },
            ),
          ],
        ),
        AppListCard(
          label: 'Gestures',
          verticalPadding: Grid.twelve,
          children: [
            MergeSemantics(
              child: Semantics(
                identifier: 'companion-workspace-shake-to-swap',
                child: Stack(
                  alignment: Alignment.centerRight,
                  children: [
                    AppListRow(
                      key: const ValueKey('companion-workspace-shake-row'),
                      icon: BuzzIcons.arrowLeftRight,
                      title: 'Shake to swap workspaces',
                      subtitle:
                          'Paused while typing, using OS undo, recording, or in a call',
                      trailing: const SizedBox(width: 60),
                      onTap: () => setShake(!shakeEnabled),
                    ),
                    Positioned.fill(
                      right: Grid.xs,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: BuzzSwitch(
                          value: shakeEnabled,
                          onChanged: setShake,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
