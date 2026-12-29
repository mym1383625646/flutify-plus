import 'dart:async';
import 'dart:collection';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../models/track.dart';
import '../services/offline/offline_audio_store.dart';
import '../services/protocol/playplay_track_audio_source.dart';
import '../services/protocol/track_audio_loader.dart';

enum DownloadActionStatus {
  started,
  alreadyDownloaded,
  needsAuth,
  unavailable,
}

/// Manages permanent offline downloads and exposes play-cache state for the UI.
///
/// Permanent downloads live in `<cacheRoot>/offline_downloads/` and are never
/// evicted by [AudioCacheStore.trimCache] or clearing the audio cache.
class DownloadsProvider extends ChangeNotifier {
  static const int _maxConcurrent = 2;

  final OfflineAudioStore store;
  final PlayPlayTrackAudioSource? playPlaySource;
  final Future<void> Function(String url)? prefetchArtwork;

  final Queue<SpotifyTrack> _queue = Queue<SpotifyTrack>();
  final Map<String, double> _progress = {};
  final Map<String, String> _errors = {};
  String? _lastError;
  String? _lastFailedTrackName;
  int _activeCount = 0;
  bool _disposed = false;
  bool _offlineMode = false;
  bool _wifiOnly = false;
  bool _onWifi = true;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  DownloadsProvider({
    required this.store,
    this.playPlaySource,
    this.prefetchArtwork,
  }) {
    store.onChanged = refresh;
    _initConnectivity();
  }

  void _initConnectivity() {
    try {
      final connectivity = Connectivity();
      unawaited(
        connectivity
            .checkConnectivity()
            .then(_applyConnectivity)
            .catchError((Object _) {}),
      );
      _connectivitySub = connectivity.onConnectivityChanged.listen(
        _applyConnectivity,
        onError: (Object _) {},
      );
    } catch (_) {
      // Tests without platform channel plugins default to Wi-Fi allowed.
    }
  }

  void _applyConnectivity(List<ConnectivityResult> results) {
    final onWifi =
        results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet);
    if (onWifi == _onWifi || _disposed) return;
    _onWifi = onWifi;
    notifyListeners();
    if (!_networkDownloadBlocked) _pumpQueue();
  }

  bool get offlineMode => _offlineMode;
  bool get downloadOnWifiOnly => _wifiOnly;
  bool get onWifi => _onWifi;
  bool get _networkDownloadBlocked => _offlineMode || (_wifiOnly && !_onWifi);
  bool get waitingForWifi => _queue.isNotEmpty && _networkDownloadBlocked;

  void setOfflineMode(bool value) {
    if (_offlineMode == value) return;
    _offlineMode = value;
    notifyListeners();
    if (!_networkDownloadBlocked) _pumpQueue();
  }

  void setDownloadOnWifiOnly(bool value) {
    if (_wifiOnly == value) return;
    _wifiOnly = value;
    notifyListeners();
    if (!_networkDownloadBlocked) _pumpQueue();
  }

  bool isDownloaded(String trackId) => store.isDownloaded(trackId);
  bool isCached(String trackId) => store.isCached(trackId);
  bool isDownloading(String trackId) => _progress.containsKey(trackId);
  double? progressOf(String trackId) => _progress[trackId];
  String? errorOf(String trackId) => _errors[trackId];
  String? get lastError => _lastError;
  String? get lastFailedTrackName => _lastFailedTrackName;

  void clearLastError() {
    if (_lastError == null && _lastFailedTrackName == null) return;
    _lastError = null;
    _lastFailedTrackName = null;
    notifyListeners();
  }

  List<SpotifyTrack> get downloadedTracks => store.downloadedTracks;
  List<SpotifyTrack> get cachedTracks => store.cachedTracks;
  int get downloadedCount => store.downloadedCount;
  int get cachedCount => store.cachedCount;
  int get totalDownloadBytes => store.totalDownloadBytes;
  int get totalCacheBytes => store.totalCacheBytes;
  int get activeDownloadCount => _progress.length;

  /// Enqueues [track] for permanent offline download via PlayPlay v5.
  /// If the track is already cached locally, it is copied into permanent
  /// downloads immediately without needing network or desktop credentials.
  DownloadActionStatus enqueueDownload(SpotifyTrack track) {
    if (track.id.isEmpty) return DownloadActionStatus.unavailable;
    if (store.isDownloaded(track.id)) {
      return DownloadActionStatus.alreadyDownloaded;
    }
    if (_progress.containsKey(track.id)) {
      return DownloadActionStatus.started;
    }
    final offlineHit = store.resolveOfflineAudio(track.id);
    if (offlineHit == null) {
      final src = playPlaySource;
      if (src == null) return DownloadActionStatus.unavailable;
      if (!src.desktopAuth.hasDesktopCredentials) {
        return DownloadActionStatus.needsAuth;
      }
    }
    _errors.remove(track.id);
    _progress[track.id] = 0.0;
    _queue.add(track);
    notifyListeners();
    _pumpQueue();
    return DownloadActionStatus.started;
  }

  /// Enqueues all tracks in a playlist/album that are not already downloaded.
  ({int queued, int alreadyDownloaded, bool needsAuth}) enqueuePlaylist(
    List<SpotifyTrack> tracks,
  ) {
    var queued = 0;
    var already = 0;
    var needsAuth = false;
    final seen = <String>{};

    for (final track in tracks) {
      if (track.id.isEmpty || !seen.add(track.id)) continue;
      final status = enqueueDownload(track);
      switch (status) {
        case DownloadActionStatus.started:
          queued++;
        case DownloadActionStatus.alreadyDownloaded:
          already++;
        case DownloadActionStatus.needsAuth:
          needsAuth = true;
        case DownloadActionStatus.unavailable:
          break;
      }
    }
    return (queued: queued, alreadyDownloaded: already, needsAuth: needsAuth);
  }

  void _pumpQueue() {
    if (_disposed || _activeCount >= _maxConcurrent || _queue.isEmpty) return;
    final deferred = <SpotifyTrack>[];
    while (!_disposed && _activeCount < _maxConcurrent && _queue.isNotEmpty) {
      final track = _queue.removeFirst();
      final isLocalCopy = store.resolveOfflineAudio(track.id) != null;
      if (!isLocalCopy && _networkDownloadBlocked) {
        deferred.add(track);
        continue;
      }
      _activeCount++;
      unawaited(_downloadOne(track));
    }
    if (deferred.isNotEmpty) {
      for (final t in deferred.reversed) {
        _queue.addFirst(t);
      }
    }
  }

  Future<void> _downloadOne(SpotifyTrack track) async {
    try {
      final offlineHit = store.resolveOfflineAudio(track.id);
      if (offlineHit != null) {
        _progress[track.id] = 0.8;
        if (!_disposed) notifyListeners();
        await store.saveDownload(
          track: track,
          fileIdHex: offlineHit.fileIdHex,
          sourceFile: offlineHit.file,
        );
      } else {
        final src = playPlaySource;
        if (src == null) {
          throw const TrackPlaybackException(
            TrackPlaybackFailure.unavailable,
            'PlayPlay download source unavailable',
          );
        }
        final resolved = await src.ensurePlayPlayFileForDownload(
          track.id,
          progress: (p) {
            if (_disposed) return;
            final clamped = p.clamp(0.0, 0.95);
            final prev = _progress[track.id] ?? 0.0;
            if ((clamped - prev).abs() >= 0.05 || clamped == 0.95) {
              _progress[track.id] = clamped;
              notifyListeners();
            }
          },
        );
        await store.saveDownload(
          track: track,
          fileIdHex: resolved.fileIdHex,
          sourceFile: resolved.file,
        );
      }

      if (track.coverUrl.isNotEmpty && prefetchArtwork != null) {
        unawaited(prefetchArtwork!(track.coverUrl).catchError((Object _) {}));
      }
      _errors.remove(track.id);
      _lastError = null;
      _lastFailedTrackName = null;
    } catch (e) {
      debugPrint('[downloads] Failed ${track.id}: $e');
      _errors[track.id] = e.toString();
      _lastError = e.toString();
      _lastFailedTrackName = track.name;
    } finally {
      _progress.remove(track.id);
      _activeCount--;
      if (!_disposed) notifyListeners();
      _pumpQueue();
    }
  }

  Future<void> removeDownload(String trackId) async {
    await store.removeDownload(trackId);
    _errors.remove(trackId);
    if (!_disposed) notifyListeners();
  }

  Future<int> clearDownloads() async {
    final freed = await store.clearDownloads();
    _errors.clear();
    _lastError = null;
    _lastFailedTrackName = null;
    if (!_disposed) notifyListeners();
    return freed;
  }

  Future<int> removeCachedTrack(String trackId) async {
    final freed = await store.removeCacheEntry(trackId);
    if (!_disposed) notifyListeners();
    return freed;
  }

  Future<int> clearPlayCache() async {
    final freed = await store.clearPlayCache();
    if (!_disposed) notifyListeners();
    return freed;
  }

  /// Called when playback starts a track so its metadata is attached to any
  /// existing PlayPlay cache or download index record. Prefetches album art
  /// once when the track's cache entry is first indexed online so offline
  /// playback does not stall fetching covers.
  void onTrackPlayed(SpotifyTrack track) {
    unawaited(
      store.attachTrackMetadata(track).then((changed) {
        if (changed) {
          if (track.coverUrl.isNotEmpty &&
              prefetchArtwork != null &&
              store.isCached(track.id)) {
            unawaited(
              prefetchArtwork!(track.coverUrl).catchError((Object _) {}),
            );
          }
          if (!_disposed) notifyListeners();
        }
      }),
    );
  }

  /// Refreshes listeners after external cache trim/clear events.
  void refresh() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_connectivitySub?.cancel());
    if (identical(store.onChanged, refresh)) {
      store.onChanged = null;
    }
    _queue.clear();
    super.dispose();
  }
}
