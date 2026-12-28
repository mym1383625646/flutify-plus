import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../models/track.dart';
import '../../../providers/listening_stats_provider.dart';
import '../../../providers/playback_provider.dart';
import '../../../services/stats/listening_stats_store.dart';
import '../../../theme/flutify_tokens.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_modal.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/flutify_dialog.dart';
import '../../widgets/toast/app_toast.dart';

/// On-device private listening statistics (Mini Wrapped).
class ListeningStatsScreen extends StatefulWidget {
  const ListeningStatsScreen({super.key});

  @override
  State<ListeningStatsScreen> createState() => _ListeningStatsScreenState();
}

class _ListeningStatsScreenState extends State<ListeningStatsScreen> {
  StatsPeriod _period = StatsPeriod.month;

  String _formatDuration(BuildContext context, int totalMs) {
    final l10n = context.l10n;
    final totalMinutes = totalMs ~/ 60000;
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours > 0) return l10n.statsHoursMinutes(hours, minutes);
    return l10n.statsMinutesShort(totalMinutes);
  }

  Future<void> _confirmClear() async {
    final l10n = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => FlutifyDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: l10n.statsClear,
        content: Text(l10n.statsClearConfirm),
        actions: [
          AppButton.text(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.commonCancel),
          ),
          AppButton.filled(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.commonClear),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await context.read<ListeningStatsProvider>().clear();
    if (!mounted) return;
    AppToast.show(
      context,
      l10n.statsCleared,
      icon: Icons.check_circle_outline_rounded,
      tone: ToastTone.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final stats = context.watch<ListeningStatsProvider>();
    final summary = stats.summaryFor(_period);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.statsTitle),
        actions: [
          if (stats.totalPlays > 0)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: l10n.statsClear,
              onPressed: () => unawaited(_confirmClear()),
            ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          MediaQuery.paddingOf(context).bottom + 36,
        ),
        children: [
          SegmentedButton<StatsPeriod>(
            segments: [
              ButtonSegment(
                value: StatsPeriod.week,
                label: Text(l10n.statsPeriodWeek),
              ),
              ButtonSegment(
                value: StatsPeriod.month,
                label: Text(l10n.statsPeriodMonth),
              ),
              ButtonSegment(
                value: StatsPeriod.allTime,
                label: Text(l10n.statsPeriodAll),
              ),
            ],
            selected: {_period},
            onSelectionChanged: (sel) => setState(() => _period = sel.first),
          ),
          const SizedBox(height: 16),
          if (summary.totalPlays == 0)
            Padding(
              padding: const EdgeInsets.only(top: 56),
              child: EmptyState(
                icon: Icons.insights_rounded,
                title: l10n.statsEmptyTitle,
                message: l10n.statsEmptySubtitle,
              ),
            )
          else ...[
            _MetricGrid(
              cards: [
                _MetricCardData(
                  icon: Icons.schedule_rounded,
                  label: l10n.statsTotalTime,
                  value: _formatDuration(context, summary.totalPlayedMs),
                ),
                _MetricCardData(
                  icon: Icons.play_circle_outline_rounded,
                  label: l10n.statsTracksPlayed,
                  value: '${summary.totalPlays}',
                ),
                _MetricCardData(
                  icon: Icons.person_outline_rounded,
                  label: l10n.statsUniqueArtists,
                  value: '${summary.uniqueArtistCount}',
                ),
                _MetricCardData(
                  icon: Icons.calendar_today_rounded,
                  label: l10n.statsActiveDays,
                  value: '${summary.activeDays}',
                ),
              ],
            ),
            const SizedBox(height: 16),
            _ActivityCard(
              title: l10n.statsDailyActivity,
              activity: summary.dailyActivity,
            ),
            if (summary.topTracks.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                l10n.statsTopTracks,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Material(
                color: colorScheme.surfaceContainerLow,
                borderRadius: context.tokens.radius(20),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < summary.topTracks.length; i++)
                      _TopTrackRow(
                        rank: i + 1,
                        stat: summary.topTracks[i],
                        trailingText:
                            '${l10n.statsPlaysCount(summary.topTracks[i].playCount)} · ${_formatDuration(context, summary.topTracks[i].totalMs)}',
                        onTap: () {
                          final item = summary.topTracks[i];
                          if (item.trackId.isEmpty) return;
                          final playback = context.read<PlaybackProvider?>();
                          if (playback == null) return;
                          unawaited(
                            playback.playTrack(
                              SpotifyTrack(
                                id: item.trackId,
                                name: item.title,
                                uri: 'spotify:track:${item.trackId}',
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
            if (summary.topArtists.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                l10n.statsTopArtists,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Material(
                color: colorScheme.surfaceContainerLow,
                borderRadius: context.tokens.radius(20),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < summary.topArtists.length; i++)
                      ListTile(
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundColor: colorScheme.primaryContainer,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                        title: Text(
                          summary.topArtists[i].artistName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${l10n.statsPlaysCount(summary.topArtists[i].playCount)} · ${_formatDuration(context, summary.topArtists[i].totalMs)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _MetricCardData {
  final IconData icon;
  final String label;
  final String value;

  const _MetricCardData({
    required this.icon,
    required this.label,
    required this.value,
  });
}

class _MetricGrid extends StatelessWidget {
  final List<_MetricCardData> cards;

  const _MetricGrid({required this.cards});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final radius = context.tokens.radius(20);

    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 1.55,
      children: [
        for (final card in cards)
          Material(
            color: colorScheme.surfaceContainerLow,
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(card.icon, size: 20, color: colorScheme.primary),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        card.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        card.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ActivityCard extends StatelessWidget {
  final String title;
  final List<DailyListeningStat> activity;

  const _ActivityCard({required this.title, required this.activity});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final maxMs = activity.fold<int>(
      1,
      (best, item) => math.max(best, item.totalMs),
    );

    return Material(
      color: colorScheme.surfaceContainerLow,
      borderRadius: context.tokens.radius(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 112,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final item in activity)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: FractionallySizedBox(
                                  heightFactor: item.totalMs <= 0
                                      ? 0.06
                                      : (item.totalMs / maxMs).clamp(0.10, 1.0),
                                  child: Container(
                                    width: double.infinity,
                                    constraints: const BoxConstraints(
                                      maxWidth: 18,
                                    ),
                                    decoration: BoxDecoration(
                                      color: item.totalMs <= 0
                                          ? colorScheme.outlineVariant
                                                .withValues(alpha: 0.45)
                                          : colorScheme.primary,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${item.day.day}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopTrackRow extends StatelessWidget {
  final int rank;
  final RankedTrackStat stat;
  final String trailingText;
  final VoidCallback onTap;

  const _TopTrackRow({
    required this.rank,
    required this.stat,
    required this.trailingText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      onTap: onTap,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 22,
            child: Text(
              '$rank',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: rank <= 3
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          CoverImage(
            url: stat.coverUrl,
            size: 42,
            borderRadius: BorderRadius.circular(8),
          ),
        ],
      ),
      title: Text(
        stat.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${stat.artistNames} · $trailingText',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
