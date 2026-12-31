import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/playback_retry.dart';
import '../../models/track_playback_exception.dart';
import '../../providers/playback_provider.dart';
import '../../services/audio/audio_engine.dart';
import '../../services/lyrics/story_render_manager.dart';
import '../../services/network/network_failure.dart';

/// Floating top recovery pill shown across every route (including Full-Screen
/// Player, Lyrics, and Super Screen) whenever playback is auto-reconnecting
/// or paused due to a recoverable connection/stall error.
class PlaybackRecoveryOverlay extends StatelessWidget {
  final Widget child;
  final PlaybackProvider? playback;

  const PlaybackRecoveryOverlay({
    super.key,
    required this.child,
    this.playback,
  });

  static PlaybackProvider? _maybePlayback(BuildContext context) {
    try {
      return context.read<PlaybackProvider>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  static bool _isDrmMissing(PlaybackError error) {
    final cause = error.exception.cause;
    return cause is EmePlaybackException && cause.isWidevineMissing;
  }

  @override
  Widget build(BuildContext context) {
    final active = playback ?? _maybePlayback(context);
    if (active == null) return child;
    final renderManager = StoryRenderManager.instance;

    return Stack(
      children: [
        child,
        ListenableBuilder(
          listenable: Listenable.merge([
            active,
            active.retryNotifier,
            renderManager,
          ]),
          builder: (context, _) {
            final retry = active.retryNotifier.value;
            final error = active.playbackError;
            final showPausedError =
                retry == null &&
                error != null &&
                !error.skipped &&
                !error.retryable &&
                error.kind == TrackPlaybackFailure.network &&
                !_isDrmMissing(error);

            if (retry == null && !showPausedError) {
              return const SizedBox.shrink();
            }

            final storyOffset =
                renderManager.stage == StoryRenderStage.idle ? 0.0 : 78.0;

            return Positioned(
              top: MediaQuery.paddingOf(context).top + 10 + storyOffset,
              left: 14,
              right: 14,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: retry != null
                      ? _RetryingPill(playback: active, retry: retry)
                      : _InterruptedPill(playback: active, error: error!),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _RetryingPill extends StatelessWidget {
  final PlaybackProvider playback;
  final PlaybackRetry retry;

  const _RetryingPill({required this.playback, required this.retry});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final total = retry.throttled
        ? PlaybackRetry.throttleLimit
        : PlaybackRetry.limit;
    final seconds = retry.delay.inSeconds;
    final String message;
    if (!retry.waiting) {
      message = l10n.playbackRetryRunning(retry.attempt, total);
    } else if (retry.throttled) {
      message = l10n.playbackRetryThrottled(retry.attempt, total, seconds);
    } else {
      message = l10n.playbackRetryWaiting(retry.attempt, total, seconds);
    }

    return Material(
      elevation: 8,
      shadowColor: Colors.black38,
      color: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: cs.primary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: () => unawaited(playback.resumeOrReconnect()),
              child: Text(l10n.playbackResumeNow),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: l10n.commonCancel,
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: () => unawaited(playback.pause()),
            ),
          ],
        ),
      ),
    );
  }
}

class _InterruptedPill extends StatelessWidget {
  final PlaybackProvider playback;
  final PlaybackError error;

  const _InterruptedPill({required this.playback, required this.error});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final throttled = isLicenseThrottled(error.exception);
    final accent = throttled ? cs.tertiary : cs.error;

    return Material(
      elevation: 8,
      shadowColor: Colors.black38,
      color: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: accent.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Row(
          children: [
            SizedBox(
              width: 34,
              height: 34,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  throttled ? Icons.schedule_rounded : Icons.wifi_off_rounded,
                  size: 18,
                  color: accent,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.playbackPausedInterrupted,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (error.track.name.isNotEmpty)
                    Text(
                      error.track.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF1DB954),
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => unawaited(playback.resumeOrReconnect()),
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(l10n.playbackResumeAction),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: l10n.commonCancel,
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: playback.clearPlaybackError,
            ),
          ],
        ),
      ),
    );
  }
}
