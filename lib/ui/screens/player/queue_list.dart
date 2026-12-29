import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_3_expressive/material_3_expressive.dart'
    show M3EButtonStyle;
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../providers/library_provider.dart';
import '../../../providers/playback_provider.dart';
import '../../../services/playlist/playlist_tools.dart';
import '../../widgets/app_button.dart';
import '../../widgets/content_bottom_spacer.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/create_playlist_dialog.dart';
import '../../widgets/toast/app_toast.dart';

/// Queue list: now playing / next in queue / up next (from the context).
///
/// Both upcoming lists support drag to reorder, swipe left to remove and tap to
/// jump. Shared by the mobile QueueSheet and the "Queue" tab in the desktop
/// right pane.
class QueueList extends StatelessWidget {
  /// Horizontal padding of the rows (20 in the bottom sheet, tighter in the
  /// desktop right pane).
  final double horizontalPadding;

  const QueueList({super.key, this.horizontalPadding = 20});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // Progress no longer triggers PlaybackProvider notifications, so watching
    // it directly here only rebuilds on queue / track changes
    final playback = context.watch<PlaybackProvider>();
    final current = playback.currentTrack;
    final userQueue = playback.userQueue;
    final upNext = playback.upNext;
    final ctx = playback.playbackContext;
    final l10n = context.l10n;
    final queueTracks = buildQueueSnapshotTracks(
      current: current,
      userQueue: [for (final e in userQueue) e.track],
      upNext: [for (final e in upNext) e.track],
    );

    Future<void> saveQueueAsPlaylist() async {
      if (queueTracks.isEmpty) return;
      final defaultName = ctx.name.isNotEmpty
          ? l10n.queuePlaylistDefaultName(ctx.name)
          : l10n.createPlaylistDefaultName;
      final name = await CreatePlaylistDialog.show(
        context,
        initialName: defaultName,
      );
      if (name == null || !context.mounted) return;
      final library = context.read<LibraryProvider?>();
      if (library == null) return;
      final created = await library.createPlaylistWithTracks(name, queueTracks);
      if (!context.mounted) return;
      if (created != null) {
        AppToast.show(
          context,
          l10n.toastQueueSavedAsPlaylist(created.name, queueTracks.length),
          icon: Icons.playlist_add_check_rounded,
          tone: ToastTone.success,
        );
      } else {
        AppToast.show(
          context,
          l10n.toastPlaylistActionFailed,
          icon: Icons.error_outline_rounded,
          tone: ToastTone.error,
        );
      }
    }

    final saveAction = queueTracks.isNotEmpty
        ? AppButton.icon(
            style: M3EButtonStyle.text,
            onPressed: () => unawaited(saveQueueAsPlaylist()),
            icon: const Icon(Icons.playlist_add_rounded, size: 18),
            label: Text(l10n.queueSaveAsPlaylist),
          )
        : null;

    return CustomScrollView(
      slivers: [
        if (current != null) ...[
          _SectionHeader(
            title: l10n.nowPlaying,
            padding: horizontalPadding,
            action: saveAction,
          ),
          SliverToBoxAdapter(
            child: _QueueRow(
              coverUrl: current.coverUrl,
              title: current.name,
              subtitle: current.artistNames,
              highlighted: true,
              padding: horizontalPadding,
            ),
          ),
        ],

        if (userQueue.isNotEmpty) ...[
          _SectionHeader(
            title: l10n.queueNextInQueue,
            padding: horizontalPadding,
            action: AppButton.text(
              onPressed: playback.clearUserQueue,
              child: Text(l10n.queueClear),
            ),
          ),
          SliverReorderableList(
            itemCount: userQueue.length,
            onReorderItem: playback.reorderUserQueue,
            proxyDecorator: _dragProxyDecorator,
            itemBuilder: (context, i) {
              final entry = userQueue[i];
              return _DismissibleRow(
                key: ValueKey('uq_${entry.uid}'),
                index: i,
                padding: horizontalPadding,
                onDismissed: () => playback.removeFromUserQueue(i),
                onTap: () => playback.playFromUserQueue(i),
                coverUrl: entry.track.coverUrl,
                title: entry.track.name,
                subtitle: entry.track.artistNames,
              );
            },
          ),
        ],

        if (upNext.isNotEmpty) ...[
          _SectionHeader(
            title: ctx.name.isEmpty
                ? l10n.queueNextUp
                : l10n.queueNextFrom(ctx.name),
            padding: horizontalPadding,
            action: playback.isSmartShuffle
                ? _SmartShuffleBadge(loading: playback.isLoadingSmartShuffle)
                : null,
          ),
          SliverReorderableList(
            itemCount: upNext.length,
            onReorderItem: playback.reorderUpNext,
            proxyDecorator: _dragProxyDecorator,
            itemBuilder: (context, i) {
              final entry = upNext[i];
              final isSmart = playback.isSmartRecommended(entry.track.id);
              return _DismissibleRow(
                key: ValueKey('ctx_${entry.uid}'),
                index: i,
                padding: horizontalPadding,
                onDismissed: () => isSmart
                    ? playback.dismissSmartTrack(entry.track.id)
                    : playback.removeFromUpNext(i),
                onTap: () => playback.playFromUpNext(i),
                coverUrl: entry.track.coverUrl,
                title: entry.track.name,
                subtitle: isSmart
                    ? '${l10n.queueSmartRecommended} · ${entry.track.artistNames}'
                    : entry.track.artistNames,
                smartBadge: isSmart,
              );
            },
          ),
        ],

        if (userQueue.isEmpty && upNext.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                l10n.queueEmpty,
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
            ),
          ),

        // The trailing space follows the bottom playback bar's footprint
        // (ContentBottomSpacer: MediaQuery bottom padding + base spacing)
        const ContentBottomSpacer(),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final Widget? action;
  final double padding;

  const _SectionHeader({
    required this.title,
    required this.padding,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(padding, 16, 8, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

class _SmartShuffleBadge extends StatelessWidget {
  final bool loading;

  const _SmartShuffleBadge({required this.loading});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: scheme.onPrimaryContainer,
              ),
            )
          else
            Icon(
              Icons.auto_awesome,
              size: 13,
              color: scheme.onPrimaryContainer,
            ),
          const SizedBox(width: 5),
          Text(
            loading
                ? l10n.queueSmartShuffleLoading
                : l10n.queueSmartShuffleActive,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

Widget _dragProxyDecorator(
  Widget child,
  int index,
  Animation<double> animation,
) => AnimatedBuilder(
  animation: animation,
  builder: (context, _) {
    final scheme = Theme.of(context).colorScheme;
    final t = Curves.easeInOut.transform(animation.value);
    return Material(
      elevation: 2 + 6 * t,
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.96),
      shadowColor: Colors.black54,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: scheme.primary.withValues(alpha: 0.35 * t),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  },
);

/// A queue row that can be swiped left to delete and dragged to reorder.
class _DismissibleRow extends StatelessWidget {
  final int index;
  final double padding;
  final VoidCallback onDismissed;
  final VoidCallback onTap;
  final String coverUrl;
  final String title;
  final String subtitle;
  final bool smartBadge;

  const _DismissibleRow({
    super.key,
    required this.index,
    required this.padding,
    required this.onDismissed,
    required this.onTap,
    required this.coverUrl,
    required this.title,
    required this.subtitle,
    this.smartBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: key!,
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDismissed(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: Theme.of(context).colorScheme.errorContainer,
        child: Icon(
          Icons.delete_rounded,
          color: Theme.of(context).colorScheme.onErrorContainer,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: _QueueRow(
          coverUrl: coverUrl,
          title: title,
          subtitle: subtitle,
          smartBadge: smartBadge,
          padding: padding,
          onTap: onTap,
          trailing: ReorderableDragStartListener(
            index: index,
            child: const MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: SizedBox(
                width: 44,
                height: 44,
                child: ColoredBox(
                  color: Colors.transparent,
                  child: Center(
                    child: Icon(Icons.drag_handle_rounded, color: Colors.grey),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  final String coverUrl;
  final String title;
  final String subtitle;
  final double padding;
  final bool highlighted;
  final bool smartBadge;
  final VoidCallback? onTap;
  final Widget? trailing;

  const _QueueRow({
    required this.coverUrl,
    required this.title,
    required this.subtitle,
    required this.padding,
    this.highlighted = false,
    this.smartBadge = false,
    this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.only(left: padding, right: 8),
      onTap: onTap,
      leading: CoverImage(
        url: coverUrl,
        size: 44,
        borderRadius: BorderRadius.circular(6),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: highlighted ? colorScheme.primary : colorScheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: smartBadge
          ? Row(
              children: [
                Icon(
                  Icons.auto_awesome,
                  size: 13,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            )
          : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: trailing,
    );
  }
}
