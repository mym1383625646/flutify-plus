import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/track.dart';
import '../services/stats/listening_stats_store.dart';
import 'playback_provider.dart';

/// Tracks private, on-device listening statistics (Mini Wrapped) from real
/// elapsed playback time without inflating totals on seeks or skips.
class ListeningStatsProvider extends ChangeNotifier {
  static const int _minRecordMs = 25000;
  static const int _minShortTrackMs = 10000;
  static const int _maxTickDeltaMs = 2500;

  final ListeningStatsStore store;
  final PlaybackProvider? _playback;

  SpotifyTrack? _activeTrack;
  Duration? _lastPosition;
  int _accumulatedMs = 0;
  bool _committedCurrent = false;
  bool _disposed = false;

  ListeningStatsProvider({
    required this.store,
    PlaybackProvider? playback,
  }) : _playback = playback {
    unawaited(_init());
    _playback?.addListener(_onPlaybackChanged);
    _playback?.positionNotifier.addListener(_onPositionTick);
  }

  Future<void> _init() async {
    await store.load();
    if (!_disposed) notifyListeners();
  }

  int get totalPlays => store.events.length;
  int get totalPlayedMs =>
      store.events.fold<int>(0, (sum, e) => sum + e.playedMs);

  ListeningStatsSummary summaryFor(StatsPeriod period, {DateTime? now}) =>
      computeListeningStats(store.events, period: period, now: now);

  void _onPlaybackChanged() {
    final playback = _playback;
    if (playback == null || _disposed) return;

    final track = playback.currentTrack;
    if (track?.id != _activeTrack?.id) {
      unawaited(_flushIfQualified());
      _activeTrack = track;
      _lastPosition = playback.position;
      _accumulatedMs = 0;
      _committedCurrent = false;
      return;
    }

    if (!playback.isPlaying) {
      unawaited(_flushIfQualified());
      _lastPosition = playback.position;
    }
  }

  void _onPositionTick() {
    final playback = _playback;
    if (playback == null || _disposed) return;
    final track = playback.currentTrack;
    if (track == null || track.id.isEmpty) return;

    if (_activeTrack?.id != track.id) {
      unawaited(_flushIfQualified());
      _activeTrack = track;
      _lastPosition = playback.position;
      _accumulatedMs = 0;
      _committedCurrent = false;
      return;
    }

    final pos = playback.position;
    final prev = _lastPosition;
    _lastPosition = pos;
    if (!playback.isPlaying || prev == null) return;

    final delta = pos.inMilliseconds - prev.inMilliseconds;
    if (delta > 0 && delta <= _maxTickDeltaMs) {
      _accumulatedMs += delta;
    } else if (delta < -2000 && _committedCurrent) {
      // Track looped back to start: allow recording a new play session.
      _accumulatedMs = 0;
      _committedCurrent = false;
    }
  }

  int _thresholdFor(SpotifyTrack track) {
    if (track.durationMs > 0 && track.durationMs < 50000) {
      final half = track.durationMs ~/ 2;
      return half < _minShortTrackMs ? _minShortTrackMs : half;
    }
    return _minRecordMs;
  }

  Future<void> _flushIfQualified() async {
    final track = _activeTrack;
    if (track == null || _committedCurrent) return;
    if (_accumulatedMs < _thresholdFor(track)) return;

    final playedMs = _accumulatedMs;
    _committedCurrent = true;
    await store.record(
      ListeningEvent(
        trackId: track.id,
        title: track.name,
        artistNames: track.artistNames,
        albumName: track.album?.name ?? '',
        coverUrl: track.coverUrl,
        playedMs: playedMs,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (!_disposed) notifyListeners();
  }

  /// Directly records a listening event (useful for tests or manual hooks).
  Future<void> recordPlay({
    required SpotifyTrack track,
    required int playedMs,
    DateTime? at,
  }) async {
    if (track.id.isEmpty || playedMs <= 0) return;
    await store.record(
      ListeningEvent(
        trackId: track.id,
        title: track.name,
        artistNames: track.artistNames,
        albumName: track.album?.name ?? '',
        coverUrl: track.coverUrl,
        playedMs: playedMs,
        timestampMs: (at ?? DateTime.now()).millisecondsSinceEpoch,
      ),
    );
    if (!_disposed) notifyListeners();
  }

  Future<void> clear() async {
    _accumulatedMs = 0;
    _committedCurrent = false;
    await store.clear();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _playback?.removeListener(_onPlaybackChanged);
    _playback?.positionNotifier.removeListener(_onPositionTick);
    unawaited(_flushIfQualified());
    super.dispose();
  }
}
