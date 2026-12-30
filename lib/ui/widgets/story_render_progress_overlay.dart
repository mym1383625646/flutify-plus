import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/lyrics/story_render_manager.dart';
import 'cover_image.dart';

/// Floating top progress pill shown across the whole app whenever a Story 9:16
/// video is rendering in the background, even after closing `LyricCardSheet`.
class StoryRenderProgressOverlay extends StatelessWidget {
  final Widget child;
  final StoryRenderManager? manager;

  const StoryRenderProgressOverlay({
    super.key,
    required this.child,
    this.manager,
  });

  @override
  Widget build(BuildContext context) {
    final activeManager = manager ?? StoryRenderManager.instance;
    return Stack(
      children: [
        child,
        ListenableBuilder(
          listenable: activeManager,
          builder: (context, _) {
            final stage = activeManager.stage;
            if (stage == StoryRenderStage.idle) {
              return const SizedBox.shrink();
            }
            return Positioned(
              top: MediaQuery.paddingOf(context).top + 10,
              left: 14,
              right: 14,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: _ProgressPillCard(manager: activeManager),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _ProgressPillCard extends StatelessWidget {
  final StoryRenderManager manager;

  const _ProgressPillCard({required this.manager});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final stage = manager.stage;
    final pct = (manager.progress * 100).round().clamp(0, 100);
    final eta = manager.remainingSeconds;

    final title = switch (stage) {
      StoryRenderStage.preparingAudio => l10n.lyricCardStoryPreparingAudio,
      StoryRenderStage.capturingFrames => l10n.lyricCardStoryRendering,
      StoryRenderStage.rendering => l10n.lyricCardStoryProgress(pct),
      StoryRenderStage.saving => l10n.lyricCardStoryProgress(pct),
      StoryRenderStage.completed =>
        manager.destination == StoryExportDestination.saveToGallery
            ? l10n.lyricCardStorySavedGallery
            : l10n.lyricCardStoryReady,
      StoryRenderStage.failed => l10n.lyricCardStoryFailed,
      StoryRenderStage.idle => '',
    };

    final statusIcon = switch (stage) {
      StoryRenderStage.completed => Icons.check_circle_rounded,
      StoryRenderStage.failed => Icons.error_outline_rounded,
      _ => Icons.movie_creation_outlined,
    };

    final iconColor = switch (stage) {
      StoryRenderStage.completed => const Color(0xFF1DB954),
      StoryRenderStage.failed => cs.error,
      _ => cs.primary,
    };

    final canShare =
        stage == StoryRenderStage.completed &&
        manager.destination == StoryExportDestination.saveToGallery &&
        (manager.outputPath?.isNotEmpty ?? false);

    return Material(
      elevation: 8,
      shadowColor: Colors.black38,
      color: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (manager.coverUrl.isNotEmpty)
                  CoverImage(
                    url: manager.coverUrl,
                    size: 36,
                    borderRadius: BorderRadius.circular(8),
                  )
                else
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: iconColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(statusIcon, size: 20, color: iconColor),
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (manager.isRunning && eta != null && eta > 0) ...[
                            const SizedBox(width: 6),
                            Text(
                              l10n.lyricCardStoryEtaSeconds(eta),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: cs.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (manager.trackName.isNotEmpty)
                        Text(
                          manager.trackName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (canShare)
                  TextButton(
                    onPressed: () => unawaited(manager.shareCompleted()),
                    child: Text(l10n.commonShare),
                  ),
                if (!manager.isRunning)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: manager.dismiss,
                  ),
              ],
            ),
            if (manager.isRunning) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: manager.progress > 0 ? manager.progress : null,
                    minHeight: 4,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
