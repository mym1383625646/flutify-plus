import 'dart:async';

import 'package:audio_service/audio_service.dart' hide MediaButton;
import 'package:flutter/foundation.dart';

import 'system_media_controls.dart';

typedef ArtworkFileResolver = Future<String?> Function(String url);

/// Android / iOS: notification, lock screen and Bluetooth headset button
/// controls via audio_service.
///
/// The audio engine does the actual playback; this [AudioHandler] only shows
/// state and forwards button presses.
class AudioServiceMediaControls implements SystemMediaControls {
  final FlutifyAudioHandler _handler;

  final ArtworkFileResolver? _artworkFile;

  int _trackSeq = 0;

  AudioServiceMediaControls._(this._handler, this._artworkFile);

  @visibleForTesting
  AudioServiceMediaControls.withHandler(this._handler, [this._artworkFile]);

  static Future<AudioServiceMediaControls> init({
    ArtworkFileResolver? artworkFile,
    bool Function()? shouldStopOnTaskRemoved,
  }) async {
    final handler = await AudioService.init(
      builder: () => FlutifyAudioHandler(
        shouldStopOnTaskRemoved: shouldStopOnTaskRemoved,
      ),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.flutify.music.flutify_plus.playback',
        androidNotificationChannelName: 'Flutify+ Playback',
        androidNotificationIcon: 'drawable/ic_stat_music',
        // Allow swiping the notification away and leaving the foreground
        // service while paused
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
      ),
    );
    return AudioServiceMediaControls._(handler, artworkFile);
  }

  /// Callback invoked when the user swipes the app away from Android Recents
  /// (and `shouldStopOnTaskRemoved` does not return false).
  set onTaskRemovedAction(Future<void> Function()? handler) =>
      _handler.onTaskRemovedAction = handler;

  @override
  Stream<MediaControlEvent> get events => _handler.events.stream;

  @override
  bool get needsPeriodicTimeline => false; // OS uses updateTime + speed

  @override
  Future<void> setTrack(MediaTrackInfo? track) async {
    final seq = ++_trackSeq;
    if (track == null) {
      _handler.mediaItem.add(null);
      _handler.playbackState.add(
        PlaybackState(processingState: AudioProcessingState.idle),
      );
      return;
    }
    final artUri = _artworkFile == null
        ? _remoteArtUri(track.artUrl)
        : await _resolveArtUri(track.artUrl);
    if (seq != _trackSeq) return;
    _handler.mediaItem.add(_mediaItem(track, artUri));
  }

  static Uri? _remoteArtUri(String url) =>
      url.isEmpty ? null : Uri.tryParse(url);

  Future<Uri?> _resolveArtUri(String url) async {
    if (url.isEmpty) return null;
    String? path;
    try {
      path = await _artworkFile!(url).timeout(const Duration(seconds: 5));
    } catch (_) {
      path = null;
    }
    if (path != null && path.isNotEmpty) return Uri.file(path);
    return _remoteArtUri(url);
  }

  static MediaItem _mediaItem(MediaTrackInfo track, Uri? artUri) => MediaItem(
    id: track.id,
    title: track.title,
    artist: track.artist,
    album: track.album,
    duration: track.duration,
    artUri: artUri,
  );

  @override
  Future<void> setPlayback(MediaPlaybackInfo info) async {
    if (_handler.stoppedByTaskRemoved) {
      if (!info.playing) return;
      _handler.clearStoppedByTaskRemoved();
    }
    _handler.playbackState.add(
      PlaybackState(
        controls: [
          if (info.canPrevious) MediaControl.skipToPrevious,
          info.playing ? MediaControl.pause : MediaControl.play,
          if (info.canNext) MediaControl.skipToNext,
        ],
        // Declare both MediaSession capabilities and notification buttons.
        // Android 13+ and some OEM system cards read PlaybackState actions
        // instead of the compact notification layout.
        systemActions: {
          MediaAction.play,
          MediaAction.pause,
          MediaAction.playPause,
          MediaAction.stop,
          MediaAction.seek,
          if (info.canPrevious) MediaAction.skipToPrevious,
          if (info.canNext) MediaAction.skipToNext,
        },
        androidCompactActionIndices: [
          for (
            var i = 0;
            i < 1 + (info.canPrevious ? 1 : 0) + (info.canNext ? 1 : 0);
            i++
          )
            i,
        ],
        processingState: info.buffering
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready,
        playing: info.playing,
        updatePosition: info.position,
        speed: info.playing && !info.buffering ? 1.0 : 0.0,
      ),
    );
  }

  @override
  void dispose() {
    unawaited(setTrack(null));
  }
}

class FlutifyAudioHandler extends BaseAudioHandler with SeekHandler {
  final StreamController<MediaControlEvent> events =
      StreamController.broadcast();

  /// Returns false to keep background playback alive when swiped away from
  /// Recents. Null defaults to stopping playback.
  bool Function()? shouldStopOnTaskRemoved;

  /// Invoked when stopping due to task removal (e.g. pause local playback and
  /// flush session state to disk).
  Future<void> Function()? onTaskRemovedAction;

  bool _stoppedByTaskRemoved = false;

  FlutifyAudioHandler({
    this.shouldStopOnTaskRemoved,
    this.onTaskRemovedAction,
  });

  bool get stoppedByTaskRemoved => _stoppedByTaskRemoved;

  void clearStoppedByTaskRemoved() => _stoppedByTaskRemoved = false;

  void _button(MediaButton b) => events.add(MediaButtonEvent(b));

  @override
  Future<void> play() async {
    _stoppedByTaskRemoved = false;
    _button(MediaButton.play);
  }

  @override
  Future<void> pause() async => _button(MediaButton.pause);

  @override
  Future<void> stop() async => _button(MediaButton.stop);

  @override
  Future<void> skipToNext() async => _button(MediaButton.next);

  @override
  Future<void> skipToPrevious() async => _button(MediaButton.previous);

  @override
  Future<void> seek(Duration position) async =>
      events.add(MediaSeekEvent(position));

  @override
  Future<void> onTaskRemoved() async {
    if (shouldStopOnTaskRemoved?.call() == false) {
      return super.onTaskRemoved();
    }
    _stoppedByTaskRemoved = true;
    if (onTaskRemovedAction != null) {
      try {
        await onTaskRemovedAction!();
      } catch (_) {}
    } else {
      _button(MediaButton.stop);
      await Future<void>.delayed(Duration.zero);
    }
    playbackState.add(
      PlaybackState(
        processingState: AudioProcessingState.idle,
        playing: false,
      ),
    );
    await super.stop();
    await super.onTaskRemoved();
  }
}
