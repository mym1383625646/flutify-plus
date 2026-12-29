import 'package:flutter/material.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:provider/provider.dart';

import '../../../core/utils/byte_size.dart';
import '../../../l10n/l10n.dart';
import '../../../models/playback_context.dart';
import '../../../models/track.dart';
import '../../../providers/downloads_provider.dart';
import '../../../providers/playback_provider.dart';
import '../../../providers/preferences_provider.dart';
import '../../../services/auth/playplay_desktop_auth_service.dart';
import '../../../services/protocol/playplay_track_audio_source.dart';
import '../../../theme/flutify_tokens.dart';
import '../../../theme/md3e_shapes.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_modal.dart';
import '../../widgets/content_bottom_spacer.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/filter_pill.dart';
import '../../widgets/flutify_dialog.dart';
import '../../widgets/toast/app_toast.dart';
import '../../widgets/track_tile.dart';
import '../auth/playplay_auth_screen.dart';
import '../settings/sections/playback_section.dart' show DesktopApiRiskDialog;

enum _DownloadsTab { downloaded, cached }

/// Offline library screen matching Flutify's MD3E / Hyper Glass styling.
///
/// Switches between permanently downloaded tracks (immune to LRU cache
/// eviction) and automatically indexed play-cache tracks.
class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  _DownloadsTab _tab = _DownloadsTab.downloaded;

  void _playList(
    BuildContext context,
    List<SpotifyTrack> tracks, {
    required bool shuffle,
  }) {
    if (tracks.isEmpty) return;
    final playback = context.read<PlaybackProvider>();
    final l10n = context.l10n;
    final ctx = PlaybackContext.collection(
      _tab == _DownloadsTab.downloaded
          ? l10n.downloadsTabDownloaded
          : l10n.downloadsTabCached,
      uri: 'flutify:offline:${_tab.name}',
    );
    if (shuffle) {
      playback.setShuffle(true);
    }
    playback.playLocal(
      tracks.first,
      contextQueue: tracks,
      context: ctx,
    );
  }

  Future<void> _removeCachedTrack(
    BuildContext context,
    SpotifyTrack track,
  ) async {
    final downloads = context.read<DownloadsProvider?>();
    if (downloads == null) return;
    final l10n = context.l10n;
    await downloads.removeCachedTrack(track.id);
    if (!context.mounted) return;
    AppToast.show(
      context,
      l10n.toastCacheRemoved,
      icon: Icons.delete_outline_rounded,
      tone: ToastTone.success,
    );
  }

  Future<void> _confirmClearPlayCache(BuildContext context) async {
    final downloads = context.read<DownloadsProvider?>();
    if (downloads == null) return;
    final l10n = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => FlutifyDialog(
        title: l10n.settingsClearPlayCache,
        content: Material(
          type: MaterialType.transparency,
          child: Text(l10n.settingsClearPlayCacheConfirm),
        ),
        actions: [
          AppButton.text(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.commonCancel),
          ),
          AppButton.filled(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.commonClear),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final freed = await downloads.clearPlayCache();
    if (!context.mounted) return;
    AppToast.show(
      context,
      l10n.settingsPlayCacheCleared(ByteSize.format(freed)),
      icon: Icons.cleaning_services_rounded,
      tone: ToastTone.success,
    );
  }

  Future<void> _confirmClearDownloads(BuildContext context) async {
    final downloads = context.read<DownloadsProvider?>();
    if (downloads == null) return;
    final l10n = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => FlutifyDialog(
        title: l10n.settingsClearDownloads,
        content: Material(
          type: MaterialType.transparency,
          child: Text(l10n.settingsClearDownloadsConfirm),
        ),
        actions: [
          AppButton.text(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.commonCancel),
          ),
          AppButton.filled(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.commonClear),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final freed = await downloads.clearDownloads();
    if (!context.mounted) return;
    AppToast.show(
      context,
      l10n.settingsDownloadsCleared(ByteSize.format(freed)),
      icon: Icons.cleaning_services_rounded,
      tone: ToastTone.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = context.l10n;
    final downloads = context.watch<DownloadsProvider?>();
    final preferences = context.read<PreferencesProvider?>();
    final useDesktopPlayPlayApi =
        context.select<PreferencesProvider?, bool>(
          (p) => p?.prefs.useDesktopPlayPlayApi ?? false,
        );
    final playPlayAuth = context.read<PlayPlayDesktopAuthService?>();
    final audioLoader = context.read<PlaybackProvider?>()?.audioLoader;
    final playPlaySource = audioLoader is PlayPlayTrackAudioSource
        ? audioLoader
        : null;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    final downloadedTracks = downloads?.downloadedTracks ?? const [];
    final cachedTracks = downloads?.cachedTracks ?? const [];
    final activeCount = downloads?.activeDownloadCount ?? 0;
    final totalBytes = _tab == _DownloadsTab.downloaded
        ? (downloads?.totalDownloadBytes ?? 0)
        : (downloads?.totalCacheBytes ?? 0);

    final visibleTracks = _tab == _DownloadsTab.downloaded
        ? downloadedTracks
        : cachedTracks;
    final playbackCtx = PlaybackContext.collection(
      _tab == _DownloadsTab.downloaded
          ? l10n.downloadsTabDownloaded
          : l10n.downloadsTabCached,
      uri: 'flutify:offline:${_tab.name}',
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          l10n.downloadsTitle,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        actions: [
          if (_tab == _DownloadsTab.downloaded && downloadedTracks.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded),
              tooltip: l10n.settingsClearDownloads,
              onPressed: () => _confirmClearDownloads(context),
            )
          else if (_tab == _DownloadsTab.cached && cachedTracks.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded),
              tooltip: l10n.settingsClearPlayCache,
              onPressed: () => _confirmClearPlayCache(context),
            ),
        ],
      ),
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHigh,
                  borderRadius: context.tokens.radius(MD3EShapes.radiusLarge),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                colorScheme.primary,
                                colorScheme.primaryContainer,
                              ],
                            ),
                            borderRadius: context.tokens.radius(
                              MD3EShapes.radiusSmall,
                            ),
                          ),
                          child: Icon(
                            Icons.offline_pin_rounded,
                            color: colorScheme.onPrimary,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.downloadsSubtitleCount(
                                  downloadedTracks.length,
                                  cachedTracks.length,
                                ),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                ByteSize.format(totalBytes),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (activeCount > 0)
                          SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: colorScheme.primary,
                            ),
                          ),
                      ],
                    ),
                    if (downloads?.waitingForWifi == true) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Icon(
                            Icons.wifi_off_rounded,
                            size: 16,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.downloadsWaitingForWifi,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.primary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (visibleTracks.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          AppButton.icon(
                            onPressed: () =>
                                _playList(context, visibleTracks, shuffle: false),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(l10n.downloadsPlayAll),
                          ),
                          const SizedBox(width: 10),
                          AppButton.icon(
                            style: M3EButtonStyle.tonal,
                            onPressed: () =>
                                _playList(context, visibleTracks, shuffle: true),
                            icon: const Icon(Icons.shuffle_rounded),
                            label: Text(l10n.downloadsShuffle),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),

          SliverToBoxAdapter(
            child: ListenableBuilder(
              listenable: Listenable.merge([
                if (playPlayAuth != null) playPlayAuth.credentialsVersion,
                if (playPlaySource != null) playPlaySource.lastFailureNotifier,
              ]),
              builder: (context, _) {
                final errorMessage =
                    downloads?.lastError ??
                    playPlaySource?.lastFailure ??
                    playPlayAuth?.lastAuthError;
                final hasError =
                    errorMessage != null && errorMessage.isNotEmpty;
                if (playPlayAuth != null && !useDesktopPlayPlayApi) {
                  return _StatusBannerCard(
                    icon: Icons.bolt_rounded,
                    title: l10n.downloadsPlayPlayDisabledTitle,
                    message: l10n.downloadsPlayPlayDisabledBody,
                    actionLabel: l10n.downloadsEnablePlayPlay,
                    isError: false,
                    onAction: () async {
                      final confirmed = await DesktopApiRiskDialog.show(
                        context,
                        isZh: isZh,
                      );
                      if (confirmed != true || !context.mounted) return;
                      if (preferences != null) {
                        preferences.update(
                          preferences.prefs.copyWith(
                            useDesktopPlayPlayApi: true,
                          ),
                        );
                      }
                      if (!playPlayAuth.hasDesktopCredentials) {
                        final ok = await PlayPlayAuthScreen.open(context);
                        if (!context.mounted) return;
                        AppToast.show(
                          context,
                          ok
                              ? l10n.downloadsPlayPlayAuthorizedToast
                              : (playPlayAuth.lastAuthError ??
                                    l10n.downloadsPlayPlayNeedsAuthTitle),
                          icon: ok
                              ? Icons.verified_rounded
                              : Icons.warning_amber_rounded,
                          tone: ok ? ToastTone.success : ToastTone.warning,
                        );
                      }
                    },
                  );
                }
                if (playPlayAuth != null &&
                    useDesktopPlayPlayApi &&
                    !playPlayAuth.hasDesktopCredentials) {
                  return _StatusBannerCard(
                    icon: Icons.login_rounded,
                    title: l10n.downloadsPlayPlayNeedsAuthTitle,
                    message: hasError
                        ? '$errorMessage\n${l10n.downloadsPlayPlayNeedsAuthBody}'
                        : l10n.downloadsPlayPlayNeedsAuthBody,
                    actionLabel: l10n.downloadsAuthorizePlayPlay,
                    isError: true,
                    onAction: () async {
                      final ok = await PlayPlayAuthScreen.open(context);
                      if (!context.mounted) return;
                      AppToast.show(
                        context,
                        ok
                            ? l10n.downloadsPlayPlayAuthorizedToast
                            : (playPlayAuth.lastAuthError ??
                                  l10n.downloadsPlayPlayNeedsAuthTitle),
                        icon: ok
                            ? Icons.verified_rounded
                            : Icons.warning_amber_rounded,
                        tone: ok ? ToastTone.success : ToastTone.warning,
                      );
                    },
                  );
                }
                if (hasError) {
                  final failedTrack = downloads?.lastFailedTrackName;
                  final displayError =
                      failedTrack != null && failedTrack.isNotEmpty
                      ? '$failedTrack: $errorMessage'
                      : errorMessage;
                  return _StatusBannerCard(
                    icon: Icons.error_outline_rounded,
                    title: l10n.downloadsPlayPlayErrorTitle,
                    message: displayError,
                    actionLabel: playPlayAuth != null
                        ? l10n.downloadsReauthorizePlayPlay
                        : null,
                    isError: true,
                    onDismiss: downloads?.clearLastError,
                    onAction: playPlayAuth != null
                        ? () async {
                            final ok = await PlayPlayAuthScreen.open(
                              context,
                              force: true,
                            );
                            if (!context.mounted) return;
                            if (ok) downloads?.clearLastError();
                            AppToast.show(
                              context,
                              ok
                                  ? l10n.downloadsPlayPlayAuthorizedToast
                                  : (playPlayAuth.lastAuthError ??
                                        l10n.downloadsPlayPlayErrorTitle),
                              icon: ok
                                  ? Icons.verified_rounded
                                  : Icons.warning_amber_rounded,
                              tone: ok ? ToastTone.success : ToastTone.warning,
                            );
                          }
                        : null,
                  );
                }
                return const SizedBox.shrink();
              },
            ),
          ),

          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  FilterPill(
                    label:
                        '${l10n.downloadsTabDownloaded} (${downloadedTracks.length})',
                    isSelected: _tab == _DownloadsTab.downloaded,
                    onTap: () =>
                        setState(() => _tab = _DownloadsTab.downloaded),
                  ),
                  const SizedBox(width: 8),
                  FilterPill(
                    label: '${l10n.downloadsTabCached} (${cachedTracks.length})',
                    isSelected: _tab == _DownloadsTab.cached,
                    onTap: () => setState(() => _tab = _DownloadsTab.cached),
                  ),
                ],
              ),
            ),
          ),

          if (visibleTracks.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: _tab == _DownloadsTab.downloaded
                    ? Icons.download_for_offline_outlined
                    : Icons.cached_rounded,
                title: _tab == _DownloadsTab.downloaded
                    ? l10n.downloadsEmptyTitle
                    : l10n.downloadsCacheEmptyTitle,
                message: _tab == _DownloadsTab.downloaded
                    ? l10n.downloadsEmptySubtitle
                    : l10n.downloadsCacheEmptySubtitle,
              ),
            )
          else
            SliverList.builder(
              itemCount: visibleTracks.length,
              itemBuilder: (context, i) {
                final track = visibleTracks[i];
                final isCachedTab = _tab == _DownloadsTab.cached;
                final tile = TrackTile(
                  track: track,
                  contextQueue: visibleTracks,
                  playbackContext: playbackCtx,
                  onTap: () => context.read<PlaybackProvider>().playLocal(
                    track,
                    contextQueue: visibleTracks,
                    context: playbackCtx,
                  ),
                  trailingAction: isCachedTab
                      ? IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          tooltip: l10n.trackCacheRemove,
                          onPressed: () => _removeCachedTrack(context, track),
                        )
                      : null,
                );
                if (!isCachedTab) return tile;
                return Dismissible(
                  key: ValueKey('cache:${track.id}'),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 24),
                    color: colorScheme.errorContainer,
                    child: Icon(
                      Icons.delete_outline_rounded,
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                  onDismissed: (_) => _removeCachedTrack(context, track),
                  child: tile,
                );
              },
            ),

          const ContentBottomSpacer(),
        ],
      ),
    );
  }
}

class _StatusBannerCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final bool isError;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;

  const _StatusBannerCard({
    required this.icon,
    required this.title,
    required this.message,
    required this.isError,
    this.actionLabel,
    this.onAction,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bg = isError
        ? colorScheme.errorContainer.withValues(alpha: 0.45)
        : colorScheme.primaryContainer.withValues(alpha: 0.45);
    final fg = isError ? colorScheme.error : colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: context.tokens.radius(MD3EShapes.radiusLarge),
          border: Border.all(color: fg.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 20, color: fg),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        message,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onDismiss != null)
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: onDismiss,
                  ),
              ],
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 10),
              AppButton.filled(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
