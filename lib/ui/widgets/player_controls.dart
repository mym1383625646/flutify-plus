import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hyper_glass/hyper_ui.dart' show Pressable;
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/playback_state.dart';
import '../../models/track.dart';
import '../../providers/library_provider.dart';
import '../../providers/playback_provider.dart';
import '../../theme/flutify_tokens.dart';
import 'app_modal.dart';
import 'flutify_progress.dart';
import 'toast/app_toast.dart';

// Shared player controls. Each control selects only the state it cares
// about, so e.g. toggling shuffle does not rebuild the play button, cover,
// title and so on.

/// Round play / pause button; shows a spinner while buffering.
class PlayPauseButton extends StatelessWidget {
  final double size;
  final double iconSize;
  final Color background;
  final Color foreground;
  final Duration backgroundAnimationDuration;

  const PlayPauseButton({
    super.key,
    this.size = 60,
    this.iconSize = 34,
    this.background = Colors.white,
    this.foreground = Colors.black,
    this.backgroundAnimationDuration = kThemeChangeDuration,
  });

  @override
  Widget build(BuildContext context) {
    final (isPlaying, isBuffering) = context
        .select<PlaybackProvider, (bool, bool)>(
          (p) => (p.isPlaying, p.isBuffering),
        );
    final tokens = context.tokens;

    final inner = Stack(
      alignment: Alignment.center,
      children: [
        if (isBuffering)
          SizedBox(
            width: size - 8,
            height: size - 8,
            child: FlutifySpinner(
              size: size - 8,
              color: foreground.withAlpha(90),
            ),
          ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (child, anim) =>
              ScaleTransition(scale: anim, child: child),
          child: Icon(
            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            key: ValueKey(isPlaying),
            color: foreground,
            size: iconSize,
          ),
        ),
      ],
    );

    if (tokens.hyperMaterial) {
      return SizedBox(
        width: size,
        height: size,
        child: Pressable(
          onTap: () => context.read<PlaybackProvider>().togglePlayPause(),
          child: AnimatedContainer(
            duration: backgroundAnimationDuration,
            decoration: BoxDecoration(
              color: background,
              shape: BoxShape.circle,
            ),
            child: inner,
          ),
        ),
      );
    }

    return SizedBox(
      width: size,
      height: size,
      child: Material(
        color: background,
        animationDuration: backgroundAnimationDuration,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          mouseCursor: SystemMouseCursors.click,
          onTap: () => context.read<PlaybackProvider>().togglePlayPause(),
          child: inner,
        ),
      ),
    );
  }
}

class ShuffleButton extends StatelessWidget {
  final double size;
  final Color inactiveColor;
  final BoxConstraints? constraints;

  const ShuffleButton({
    super.key,
    this.size = 24,
    this.inactiveColor = Colors.white60,
    this.constraints,
  });

  void _toastMode(BuildContext context, ShuffleMode mode) {
    final l10n = context.l10n;
    final (msg, icon) = switch (mode) {
      ShuffleMode.off => (l10n.toastShuffleOff, Icons.shuffle_rounded),
      ShuffleMode.normal => (l10n.toastShuffleOn, Icons.shuffle_rounded),
      ShuffleMode.smart => (l10n.toastSmartShuffleOn, Icons.auto_awesome),
    };
    AppToast.show(context, msg, icon: icon);
  }

  Future<void> _showModePicker(BuildContext context) async {
    final playback = context.read<PlaybackProvider>();
    final l10n = context.l10n;
    final current = playback.shuffleMode;
    final canSmart = playback.smartShuffleSource != null;
    final picked = await showAppBottomSheet<ShuffleMode>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) {
        final primary = Theme.of(ctx).colorScheme.primary;
        Widget option(ShuffleMode mode, IconData icon, String title) =>
            ListTile(
              leading: Icon(icon, color: current == mode ? primary : null),
              title: Text(
                title,
                style: TextStyle(
                  fontWeight: current == mode
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: current == mode ? primary : null,
                ),
              ),
              trailing: current == mode
                  ? Icon(Icons.check_rounded, color: primary)
                  : null,
              onTap: () => Navigator.pop(ctx, mode),
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    l10n.shuffleModeTitle,
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              option(ShuffleMode.off, Icons.east_rounded, l10n.shuffleModeOff),
              option(
                ShuffleMode.normal,
                Icons.shuffle_rounded,
                l10n.shuffleModeNormal,
              ),
              if (canSmart)
                option(
                  ShuffleMode.smart,
                  Icons.auto_awesome,
                  l10n.shuffleModeSmart,
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (picked == null || !context.mounted || picked == current) return;
    await playback.setShuffleMode(picked);
    if (context.mounted) _toastMode(context, playback.shuffleMode);
  }

  @override
  Widget build(BuildContext context) {
    final (mode, loadingSmart) = context
        .select<PlaybackProvider, (ShuffleMode, bool)>(
          (p) => (p.shuffleMode, p.isLoadingSmartShuffle),
        );
    final primary = Theme.of(context).colorScheme.primary;
    final active = mode != ShuffleMode.off;
    final smart = mode == ShuffleMode.smart;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: () => unawaited(_showModePicker(context)),
      child: IconButton(
        tooltip: switch (mode) {
          ShuffleMode.off => context.l10n.playerShuffleOn,
          ShuffleMode.normal => context.l10n.playerSmartShuffleOn,
          ShuffleMode.smart => context.l10n.playerSmartShuffleActive,
        },
        constraints: constraints,
        padding: constraints != null ? EdgeInsets.zero : null,
        icon: _ActiveDot(
          active: active,
          color: primary,
          child: smart
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.shuffle_rounded,
                        size: size * 0.88,
                        color: primary,
                      ),
                      const SizedBox(width: 2),
                      if (loadingSmart)
                        SizedBox(
                          width: size * 0.45,
                          height: size * 0.45,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.6,
                            color: primary,
                          ),
                        )
                      else
                        Icon(
                          Icons.auto_awesome,
                          size: size * 0.5,
                          color: primary,
                        ),
                    ],
                  ),
                )
              : Icon(
                  Icons.shuffle_rounded,
                  size: size,
                  color: active ? primary : inactiveColor,
                ),
        ),
        onPressed: () async {
          final playback = context.read<PlaybackProvider>();
          final prev = playback.shuffleMode;
          await playback.toggleShuffle();
          if (context.mounted && playback.shuffleMode != prev) {
            _toastMode(context, playback.shuffleMode);
          }
        },
      ),
    );
  }
}

class RepeatButton extends StatelessWidget {
  final double size;
  final Color inactiveColor;
  final BoxConstraints? constraints;

  const RepeatButton({
    super.key,
    this.size = 24,
    this.inactiveColor = Colors.white60,
    this.constraints,
  });

  @override
  Widget build(BuildContext context) {
    final mode = context.select<PlaybackProvider, SpotifyRepeatMode>(
      (p) => p.repeatMode,
    );
    final primary = Theme.of(context).colorScheme.primary;
    final active = mode != SpotifyRepeatMode.off;
    return IconButton(
      tooltip: switch (mode) {
        SpotifyRepeatMode.off => context.l10n.playerRepeatOn,
        SpotifyRepeatMode.context => context.l10n.playerRepeatOneOn,
        SpotifyRepeatMode.track => context.l10n.playerRepeatOff,
      },
      constraints: constraints,
      padding: constraints != null ? EdgeInsets.zero : null,
      icon: _ActiveDot(
        active: active,
        color: primary,
        child: Icon(
          mode == SpotifyRepeatMode.track
              ? Icons.repeat_one_rounded
              : Icons.repeat_rounded,
          size: size,
          color: active ? primary : inactiveColor,
        ),
      ),
      onPressed: () => context.read<PlaybackProvider>().cycleRepeatMode(),
    );
  }
}

/// Previous / next track.
class SkipButton extends StatelessWidget {
  final bool next;
  final double size;
  final Color color;
  final BoxConstraints? constraints;

  const SkipButton({
    super.key,
    required this.next,
    this.size = 34,
    this.color = Colors.white,
    this.constraints,
  });

  @override
  Widget build(BuildContext context) {
    final playback = context.read<PlaybackProvider>();
    return IconButton(
      tooltip: next ? context.l10n.playerNext : context.l10n.playerPrevious,
      constraints: constraints,
      padding: constraints != null ? EdgeInsets.zero : null,
      icon: Icon(
        next ? Icons.skip_next_rounded : Icons.skip_previous_rounded,
        size: size,
        color: color,
      ),
      onPressed: next ? playback.nextTrack : playback.previousTrack,
    );
  }
}

/// Like button (subscribes to a single track's state in LibraryProvider).
class LikeButton extends StatelessWidget {
  final SpotifyTrack track;
  final double size;
  final Color? inactiveColor;

  const LikeButton({
    super.key,
    required this.track,
    this.size = 24,
    this.inactiveColor,
  });

  @override
  Widget build(BuildContext context) {
    final liked = context.select<LibraryProvider, bool>(
      (l) => l.isLiked(track.id),
    );
    final colorScheme = Theme.of(context).colorScheme;
    final primary = colorScheme.primary;
    final inactive = inactiveColor ?? colorScheme.onSurfaceVariant;
    return IconButton(
      tooltip: liked ? context.l10n.likeRemove : context.l10n.likeAdd,
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        transitionBuilder: (child, anim) =>
            ScaleTransition(scale: anim, child: child),
        child: Icon(
          liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          key: ValueKey(liked),
          size: size,
          color: liked ? primary : inactive,
        ),
      ),
      onPressed: () => context.read<LibraryProvider>().toggleLike(track),
    );
  }
}

/// Spotify style: an active button has a small dot below it.
class _ActiveDot extends StatelessWidget {
  final bool active;
  final Color color;
  final Widget child;

  const _ActiveDot({
    required this.active,
    required this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        child,
        if (active)
          Positioned(
            bottom: -6,
            child: Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
      ],
    );
  }
}
