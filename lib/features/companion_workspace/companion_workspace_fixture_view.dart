import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../shared/theme/buzz_icons.dart';
import '../../shared/theme/grid.dart';
import '../../shared/theme/radii.dart';
import '../../shared/theme/theme_extensions.dart';

/// Fictional sample item for the built-in offline companion workspace fixture.
@immutable
class CompanionFixtureItem {
  const CompanionFixtureItem({
    required this.id,
    required this.title,
    required this.queue,
    required this.status,
    required this.summary,
    required this.owner,
    required this.checklist,
  });

  final String id;
  final String title;
  final String queue;
  final String status;
  final String summary;
  final String owner;
  final List<String> checklist;
}

const _sampleItems = <CompanionFixtureItem>[
  CompanionFixtureItem(
    id: 'ws-101',
    title: 'Onboarding checklist review',
    queue: 'Intake',
    status: 'Needs review',
    summary:
        'Verify welcome packet details and confirm orientation schedule for a new example.org workspace member.',
    owner: 'Alex Rivera',
    checklist: [
      'Confirm account verification status',
      'Check starter documentation links',
      'Post follow-up summary in team channel',
    ],
  ),
  CompanionFixtureItem(
    id: 'ws-102',
    title: 'Billing contact update',
    queue: 'Operations',
    status: 'In progress',
    summary:
        'Update invoice recipient address to billing@example.org and re-send the quarterly receipt.',
    owner: 'Jordan Patel',
    checklist: [
      'Validate updated billing email format',
      'Archive superseded contact entry',
      'Confirm delivery of test receipt',
    ],
  ),
  CompanionFixtureItem(
    id: 'ws-103',
    title: 'Renewal reminder follow-up',
    queue: 'Operations',
    status: 'Scheduled',
    summary:
        'Prepare 30-day renewal summary and review open questions ahead of next week’s check-in.',
    owner: 'Samira Chen',
    checklist: [
      'Review current plan dates',
      'Verify open action items are assigned',
      'Share timeline notes with account lead',
    ],
  ),
  CompanionFixtureItem(
    id: 'ws-104',
    title: 'Document template refresh',
    queue: 'Intake',
    status: 'Ready',
    summary:
        'Refresh example intake checklist wording and confirm accessibility contrast at large text sizes.',
    owner: 'Morgan Ellis',
    checklist: [
      'Review updated template copy',
      'Test layout at 200% text scale',
      'Publish updated revision',
    ],
  ),
];

/// Interactive offline workspace fixture used when
/// `BUZZ_COMPANION_WORKSPACE_MODE=fixture` is enabled.
///
/// Requires no network or external credentials and exercises multi-level
/// navigation, filtering, scroll persistence, and text-editing state across
/// workspace swaps.
class CompanionWorkspaceFixtureView extends HookWidget {
  const CompanionWorkspaceFixtureView({
    required this.workspaceName,
    this.onReturnToBuzz,
    super.key,
  });

  final String workspaceName;
  final VoidCallback? onReturnToBuzz;

  @override
  Widget build(BuildContext context) {
    final selectedQueue = useState('All');
    final searchController = useTextEditingController();
    final searchQuery = useValueListenable(searchController).text.trim();
    final completedSteps = useState<Map<String, Set<int>>>(const {});
    final draftNotes = useState<Map<String, String>>(const {});

    final queues = const ['All', 'Intake', 'Operations'];
    final visibleItems = _sampleItems.where((item) {
      if (selectedQueue.value != 'All' && item.queue != selectedQueue.value) {
        return false;
      }
      if (searchQuery.isEmpty) return true;
      final q = searchQuery.toLowerCase();
      return item.title.toLowerCase().contains(q) ||
          item.summary.toLowerCase().contains(q) ||
          item.owner.toLowerCase().contains(q) ||
          item.id.toLowerCase().contains(q);
    }).toList();

    return ListView(
      key: const PageStorageKey<String>('companion-fixture-list'),
      padding: EdgeInsets.fromLTRB(
        Grid.gutter,
        Grid.sm,
        Grid.gutter,
        MediaQuery.paddingOf(context).bottom + Grid.lg,
      ),
      children: [
        _FixtureBanner(workspaceName: workspaceName),
        const SizedBox(height: Grid.sm),
        TextField(
          key: const ValueKey('companion-fixture-search'),
          controller: searchController,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Filter sample items',
            prefixIcon: const Icon(BuzzIcons.search, size: 18),
            suffixIcon: searchQuery.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear filter',
                    onPressed: searchController.clear,
                    icon: const Icon(BuzzIcons.x, size: 18),
                  ),
            filled: true,
            fillColor: context.colors.surfaceContainerHighest.withValues(
              alpha: 0.45,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(Radii.md),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: Grid.sm,
              vertical: Grid.xs,
            ),
          ),
        ),
        const SizedBox(height: Grid.xs),
        Wrap(
          spacing: Grid.xxs,
          runSpacing: Grid.xxs,
          children: [
            for (final queue in queues)
              ChoiceChip(
                label: Text(queue),
                selected: selectedQueue.value == queue,
                onSelected: (_) => selectedQueue.value = queue,
              ),
          ],
        ),
        const SizedBox(height: Grid.sm),
        if (visibleItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Grid.lg),
            child: Center(
              child: Text(
                'No fixture items match "$searchQuery".',
                style: context.textTheme.bodyMedium?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            ),
          )
        else
          for (final item in visibleItems)
            Padding(
              padding: const EdgeInsets.only(bottom: Grid.xs),
              child: _FixtureItemCard(
                item: item,
                doneCount: completedSteps.value[item.id]?.length ?? 0,
                hasDraftNote: (draftNotes.value[item.id] ?? '')
                    .trim()
                    .isNotEmpty,
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _FixtureItemDetailPage(
                        workspaceName: workspaceName,
                        item: item,
                        initialCompleted:
                            completedSteps.value[item.id] ?? const <int>{},
                        initialNote: draftNotes.value[item.id] ?? '',
                        onReturnToBuzz: onReturnToBuzz,
                        onToggleStep: (index) {
                          final current = Set<int>.of(
                            completedSteps.value[item.id] ?? const <int>{},
                          );
                          if (!current.add(index)) current.remove(index);
                          completedSteps.value = {
                            ...completedSteps.value,
                            item.id: current,
                          };
                        },
                        onNoteChanged: (note) {
                          draftNotes.value = {
                            ...draftNotes.value,
                            item.id: note,
                          };
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
      ],
    );
  }
}

class _FixtureBanner extends StatelessWidget {
  const _FixtureBanner({required this.workspaceName});

  final String workspaceName;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Grid.sm),
      decoration: BoxDecoration(
        color: context.colors.secondaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(
          color: context.colors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(BuzzIcons.workspace, size: 20, color: context.colors.primary),
          const SizedBox(width: Grid.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$workspaceName offline fixture',
                  style: context.textTheme.titleSmall,
                ),
                const SizedBox(height: Grid.half),
                Text(
                  'Sample local data for verifying workspace switching, state retention, and notification return without a live server. Set BUZZ_COMPANION_WORKSPACE_URL for a live web workspace.',
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FixtureItemCard extends StatelessWidget {
  const _FixtureItemCard({
    required this.item,
    required this.doneCount,
    required this.hasDraftNote,
    required this.onTap,
  });

  final CompanionFixtureItem item;
  final int doneCount;
  final bool hasDraftNote;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(Radii.md),
      child: InkWell(
        key: ValueKey('companion-fixture-item-${item.id}'),
        borderRadius: BorderRadius.circular(Radii.md),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Grid.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      item.title,
                      style: context.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(width: Grid.xs),
                  Icon(
                    BuzzIcons.chevronRight,
                    size: 18,
                    color: context.colors.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: Grid.half),
              Wrap(
                spacing: Grid.xs,
                runSpacing: Grid.half,
                children: [
                  _MetaPill(label: item.queue),
                  _MetaPill(label: item.status),
                  _MetaPill(label: '$doneCount/${item.checklist.length} steps'),
                  if (hasDraftNote) const _MetaPill(label: 'Draft note'),
                ],
              ),
              const SizedBox(height: Grid.xs),
              Text(
                item.summary,
                style: context.textTheme.bodyMedium?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Grid.xs,
        vertical: Grid.half,
      ),
      decoration: BoxDecoration(
        color: context.colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Radii.full),
      ),
      child: Text(
        label,
        style: context.textTheme.labelSmall?.copyWith(
          color: context.colors.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _FixtureItemDetailPage extends HookWidget {
  const _FixtureItemDetailPage({
    required this.workspaceName,
    required this.item,
    required this.initialCompleted,
    required this.initialNote,
    required this.onToggleStep,
    required this.onNoteChanged,
    this.onReturnToBuzz,
  });

  final String workspaceName;
  final CompanionFixtureItem item;
  final Set<int> initialCompleted;
  final String initialNote;
  final ValueChanged<int> onToggleStep;
  final ValueChanged<String> onNoteChanged;
  final VoidCallback? onReturnToBuzz;

  @override
  Widget build(BuildContext context) {
    final completed = useState<Set<int>>(Set<int>.of(initialCompleted));
    final noteController = useTextEditingController(text: initialNote);

    return Scaffold(
      appBar: AppBar(
        title: Semantics(
          headingLevel: 1,
          child: Text(item.title, overflow: TextOverflow.ellipsis),
        ),
        actions: [
          if (onReturnToBuzz case final returnToBuzz?)
            Semantics(
              button: true,
              label: 'Back to Buzz',
              identifier: 'companion-workspace-back-to-buzz',
              child: TextButton.icon(
                key: const ValueKey('companion-fixture-back-to-buzz'),
                onPressed: returnToBuzz,
                icon: const Icon(BuzzIcons.chevronLeft, size: 18),
                label: const Text('Buzz'),
              ),
            ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          Grid.gutter,
          Grid.sm,
          Grid.gutter,
          MediaQuery.paddingOf(context).bottom + Grid.lg,
        ),
        children: [
          Wrap(
            spacing: Grid.xs,
            runSpacing: Grid.half,
            children: [
              _MetaPill(label: item.id.toUpperCase()),
              _MetaPill(label: item.queue),
              _MetaPill(label: item.status),
              _MetaPill(label: 'Owner: ${item.owner}'),
            ],
          ),
          const SizedBox(height: Grid.sm),
          Text(item.summary, style: context.textTheme.bodyLarge),
          const SizedBox(height: Grid.md),
          Semantics(
            headingLevel: 3,
            child: Text('Checklist', style: context.textTheme.titleSmall),
          ),
          const SizedBox(height: Grid.xxs),
          for (var i = 0; i < item.checklist.length; i++)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: completed.value.contains(i),
              title: Text(item.checklist[i]),
              onChanged: (_) {
                final next = Set<int>.of(completed.value);
                if (!next.add(i)) next.remove(i);
                completed.value = next;
                onToggleStep(i);
              },
            ),
          const SizedBox(height: Grid.md),
          Semantics(
            headingLevel: 3,
            child: Text('Working notes', style: context.textTheme.titleSmall),
          ),
          const SizedBox(height: Grid.xxs),
          TextField(
            key: const ValueKey('companion-fixture-note-field'),
            controller: noteController,
            minLines: 3,
            maxLines: 6,
            onChanged: onNoteChanged,
            decoration: InputDecoration(
              labelText: 'Working notes',
              hintText: 'Add a local working note (kept across swaps)',
              filled: true,
              fillColor: context.colors.surfaceContainerHighest.withValues(
                alpha: 0.45,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.md),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
