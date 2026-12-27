import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:material_3_expressive/material_3_expressive.dart'
    show M3EButtonStyle;
import 'package:provider/provider.dart';

import '../../../../l10n/l10n.dart';
import '../../../../models/playlist.dart';
import '../../../../models/track.dart';
import '../../../../models/watch_feed.dart';
import '../../../../providers/playback_provider.dart';
import '../../../../services/playlist/playlist_tools.dart';
import '../../../../services/playlist/track_preview_resolver.dart';
import '../../../../services/spotify_api_service.dart';
import '../../../../services/watchfeed/preview_player.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/cover_image.dart';
import '../../../widgets/toast/app_toast.dart';

/// Bottom-of-playlist recommendation section with independent 30-second audio
/// preview and 1-tap add (`+`) button.
class PlaylistRecommendationsSection extends StatefulWidget {
  final SpotifyPlaylist playlist;
  final List<SpotifyTrack> playlistTracks;
  final bool canAddDirectly;
  final Future<bool> Function(SpotifyTrack track) onAddTrack;

  const PlaylistRecommendationsSection({
    super.key,
    required this.playlist,
    required this.playlistTracks,
    required this.canAddDirectly,
    required this.onAddTrack,
  });

  @override
  State<PlaylistRecommendationsSection> createState() =>
      _PlaylistRecommendationsSectionState();
}

class _PlaylistRecommendationsSectionState
    extends State<PlaylistRecommendationsSection> {
  static const int _visibleLimit = 6;
  static const int _maxSeeds = 3;

  final WatchFeedPreviewPlayer _previewPlayer = WatchFeedPreviewPlayer();
  final TrackPreviewResolver _previewResolver = TrackPreviewResolver();

  List<SpotifyTrack> _pool = [];
  List<SpotifyTrack> _visible = [];
  final Set<String> _excludedIds = {};
  final Set<String> _addingIds = {};

  String? _previewTrackId;
  String? _loadingPreviewTrackId;
  bool _loading = false;
  bool _loadedOnce = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _previewPlayer.addListener(_onPreviewStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.playlistTracks.isNotEmpty) {
        unawaited(_loadRecommendations());
      }
    });
  }

  @override
  void didUpdateWidget(covariant PlaylistRecommendationsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playlist.id != widget.playlist.id) {
      unawaited(_stopPreview());
      _pool = [];
      _visible = [];
      _excludedIds.clear();
      _loadedOnce = false;
      if (widget.playlistTracks.isNotEmpty) {
        unawaited(_loadRecommendations(forceFetch: true));
      }
      return;
    }
    if (!_loadedOnce && !_loading && widget.playlistTracks.isNotEmpty) {
      unawaited(_loadRecommendations());
    }
  }

  void _onPreviewStateChanged() {
    if (!mounted) return;
    final dur = _previewPlayer.duration;
    final pos = _previewPlayer.position.value;
    if (_previewTrackId != null &&
        !_previewPlayer.isPlaying &&
        !_previewPlayer.isLoading &&
        dur > Duration.zero &&
        pos >= dur - const Duration(milliseconds: 250)) {
      _previewTrackId = null;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _previewPlayer.removeListener(_onPreviewStateChanged);
    _previewPlayer.dispose();
    _previewResolver.dispose();
    super.dispose();
  }

  Set<String> _allExcludedKeys() => {
    ..._excludedIds,
    for (final t in widget.playlistTracks)
      if (playlistTrackDedupKey(t) case final k when k.isNotEmpty) k,
  };

  void _refillVisibleFromPool() {
    final excluded = _allExcludedKeys();
    _pool.removeWhere((t) {
      final k = playlistTrackDedupKey(t);
      return k.isEmpty || excluded.contains(k);
    });
    _visible.removeWhere((t) {
      final k = playlistTrackDedupKey(t);
      return k.isEmpty || excluded.contains(k);
    });
    while (_visible.length < _visibleLimit && _pool.isNotEmpty) {
      final next = _pool.removeAt(0);
      final k = playlistTrackDedupKey(next);
      if (k.isNotEmpty && !_visible.any((v) => playlistTrackDedupKey(v) == k)) {
        _visible.add(next);
      }
    }
  }

  Future<void> _loadRecommendations({bool forceFetch = false}) async {
    if (!mounted || widget.playlistTracks.isEmpty) return;
    if (!forceFetch && _pool.length >= _visibleLimit) {
      setState(() {
        _visible = [];
        _refillVisibleFromPool();
        _loadedOnce = true;
      });
      return;
    }

    final gen = ++_generation;
    setState(() => _loading = true);
    final spotifyApi = context.read<SpotifyApiService?>();
    if (spotifyApi == null || !spotifyApi.isConfigured) {
      if (mounted && gen == _generation) {
        setState(() {
          _loading = false;
          _loadedOnce = true;
        });
      }
      return;
    }

    final seeds = List<SpotifyTrack>.of(
      widget.playlistTracks.where((t) => t.id.trim().isNotEmpty),
    )..shuffle(Random());
    final selectedSeeds = seeds.take(_maxSeeds).toList();
    final excluded = _allExcludedKeys();
    final fetched = <SpotifyTrack>[];
    final seen = Set<String>.of(excluded);

    for (final seed in selectedSeeds) {
      if (!mounted || gen != _generation) return;
      try {
        final radio = await spotifyApi.getSongRadio(seed);
        if (!mounted || gen != _generation) return;
        final full = await spotifyApi.getPlaylist(radio.id);
        for (final track in full.tracks) {
          final key = playlistTrackDedupKey(track);
          if (key.isEmpty || !seen.add(key)) continue;
          fetched.add(track);
          if (fetched.length >= 24) break;
        }
      } catch (_) {
        // Ignore individual seed radio failures; other seeds may succeed.
      }
      if (fetched.length >= 24) break;
    }

    if (!mounted || gen != _generation) return;
    fetched.shuffle(Random());
    setState(() {
      _pool = fetched;
      _visible = [];
      _refillVisibleFromPool();
      _loading = false;
      _loadedOnce = true;
    });
  }

  Future<void> _stopPreview() async {
    _previewTrackId = null;
    _loadingPreviewTrackId = null;
    await _previewPlayer.stop();
    if (mounted) setState(() {});
  }

  Future<void> _togglePreview(SpotifyTrack track) async {
    final trackId = track.id;
    if (trackId.isEmpty) return;

    if (_previewTrackId == trackId &&
        (_previewPlayer.isPlaying || _previewPlayer.isLoading)) {
      await _stopPreview();
      return;
    }

    setState(() => _loadingPreviewTrackId = trackId);
    final url = await _previewResolver.resolve(track);
    if (!mounted || _loadingPreviewTrackId != trackId) return;

    if (url == null || url.isEmpty) {
      setState(() => _loadingPreviewTrackId = null);
      AppToast.show(
        context,
        context.l10n.playlistPreviewUnavailable,
        icon: Icons.music_off_rounded,
      );
      return;
    }

    final playback = context.read<PlaybackProvider?>();
    if (playback != null) {
      _previewPlayer.setBaseVolume(playback.volume);
      if (playback.isPlaying) {
        unawaited(playback.pause());
      }
    }
    setState(() {
      _loadingPreviewTrackId = null;
      _previewTrackId = trackId;
    });
    await _previewPlayer.play(
      WatchFeedAudio(url: url, shouldLoop: false, fadeIn: false),
    );
  }

  Future<void> _addTrack(SpotifyTrack track) async {
    if (_addingIds.contains(track.id)) return;
    setState(() => _addingIds.add(track.id));
    final ok = await widget.onAddTrack(track);
    if (!mounted) return;
    setState(() {
      _addingIds.remove(track.id);
      if (ok) {
        final key = playlistTrackDedupKey(track);
        if (key.isNotEmpty) _excludedIds.add(key);
        if (_previewTrackId == track.id) {
          unawaited(_stopPreview());
        }
        _visible.removeWhere((t) => t.id == track.id);
        _refillVisibleFromPool();
      }
    });
    if (ok) {
      AppToast.show(
        context,
        context.l10n.playlistRecommendedAdded(track.name),
        icon: Icons.check_rounded,
        tone: ToastTone.success,
      );
    } else {
      AppToast.show(
        context,
        context.l10n.toastPlaylistActionFailed,
        icon: Icons.error_outline_rounded,
        tone: ToastTone.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (_loadedOnce && !_loading && _visible.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.playlistRecommendedTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.playlistRecommendedSubtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              AppButton.icon(
                style: M3EButtonStyle.text,
                onPressed: _loading
                    ? null
                    : () => unawaited(_loadRecommendations(forceFetch: true)),
                icon: _loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
                label: Text(l10n.playlistRecommendedRefresh),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_loading && _visible.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ),
            )
          else
            for (final track in _visible) _buildRow(context, track),
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, SpotifyTrack track) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isPreviewLoading = _loadingPreviewTrackId == track.id;
    final isCurrentPreview = _previewTrackId == track.id;
    final isPreviewPlaying = isCurrentPreview && _previewPlayer.isPlaying;
    final isAdding = _addingIds.contains(track.id);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          unawaited(_stopPreview());
          final playback = context.read<PlaybackProvider?>();
          if (playback != null) {
            unawaited(playback.playTrack(track));
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            children: [
              GestureDetector(
                onTap: () => unawaited(_togglePreview(track)),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CoverImage(
                      url: track.coverUrl,
                      size: 48,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(
                          alpha: isCurrentPreview || isPreviewLoading
                              ? 0.52
                              : 0.32,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    if (isCurrentPreview && _previewPlayer.duration > Duration.zero)
                      ValueListenableBuilder<Duration>(
                        valueListenable: _previewPlayer.position,
                        builder: (context, pos, _) {
                          final totalMs =
                              _previewPlayer.duration.inMilliseconds;
                          final value = totalMs > 0
                              ? (pos.inMilliseconds / totalMs).clamp(0.0, 1.0)
                              : 0.0;
                          return SizedBox(
                            width: 30,
                            height: 30,
                            child: CircularProgressIndicator(
                              value: value,
                              strokeWidth: 2.2,
                              color: Colors.white,
                              backgroundColor: Colors.white24,
                            ),
                          );
                        },
                      ),
                    if (isPreviewLoading)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    else
                      Icon(
                        isPreviewPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: isPreviewPlaying
                            ? colorScheme.primary
                            : colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.artistNames,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.canAddDirectly) ...[
                const SizedBox(width: 8),
                IconButton.outlined(
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: isAdding ? null : () => unawaited(_addTrack(track)),
                  icon: isAdding
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_rounded),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
