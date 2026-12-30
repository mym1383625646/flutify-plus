import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'story_video_exporter.dart';

enum StoryRenderStage {
  idle,
  preparingAudio,
  capturingFrames,
  rendering,
  saving,
  completed,
  failed,
}

enum StoryExportDestination {
  saveToGallery,
  shareVideo,
}

/// App-wide background state for Story 9:16 video rendering so users can
/// leave `LyricCardSheet` while rendering continues with live progress & ETA.
class StoryRenderManager extends ChangeNotifier {
  StoryRenderManager._();

  static final StoryRenderManager instance = StoryRenderManager._();

  @visibleForTesting
  StoryRenderManager.forTest();

  static const EventChannel _progressChannel = EventChannel(
    'flutify/story_video/progress',
  );

  StoryRenderStage _stage = StoryRenderStage.idle;
  StoryExportDestination _destination = StoryExportDestination.saveToGallery;
  String _trackName = '';
  String _shareText = '';
  String _coverUrl = '';
  double _progress = 0.0;
  int? _remainingSeconds;
  String? _outputPath;
  Timer? _dismissTimer;
  StreamSubscription<dynamic>? _progressSub;

  StoryRenderStage get stage => _stage;
  StoryExportDestination get destination => _destination;
  String get trackName => _trackName;
  String get shareText => _shareText;
  String get coverUrl => _coverUrl;
  double get progress => _progress;
  int? get remainingSeconds => _remainingSeconds;
  String? get outputPath => _outputPath;

  bool get isRunning =>
      _stage == StoryRenderStage.preparingAudio ||
      _stage == StoryRenderStage.capturingFrames ||
      _stage == StoryRenderStage.rendering ||
      _stage == StoryRenderStage.saving;

  void beginJob({
    required String trackName,
    required String shareText,
    required String coverUrl,
    required StoryExportDestination destination,
  }) {
    _cancelTimers();
    _trackName = trackName;
    _shareText = shareText;
    _coverUrl = coverUrl;
    _destination = destination;
    _stage = StoryRenderStage.preparingAudio;
    _progress = 0.04;
    _remainingSeconds = null;
    _outputPath = null;
    notifyListeners();
  }

  void setStage(
    StoryRenderStage stage, {
    double? progress,
    int? remainingSeconds,
  }) {
    _stage = stage;
    if (progress != null) {
      _progress = progress.clamp(0.0, 1.0);
    }
    _remainingSeconds = remainingSeconds;
    notifyListeners();
  }

  @visibleForTesting
  void setCompletedForTest({
    required String trackName,
    required StoryExportDestination destination,
    String? outputPath,
  }) {
    _cancelTimers();
    _trackName = trackName;
    _destination = destination;
    _stage = StoryRenderStage.completed;
    _progress = 1.0;
    _remainingSeconds = null;
    _outputPath = outputPath;
    notifyListeners();
  }

  void failJob() {
    _cancelTimers();
    _stage = StoryRenderStage.failed;
    _remainingSeconds = null;
    notifyListeners();
    _scheduleDismiss(const Duration(seconds: 5));
  }

  /// Runs the native H.264/AAC Story render outside any route/sheet context so
  /// closing `LyricCardSheet` never cancels or hides progress.
  Future<void> runNativeRender({
    required File baseFrameFile,
    required List<({File file, int startMs, int endMs})> lineFrames,
    required int durationMs,
    required int accentColor,
    required String outputFileName,
    required bool rtl,
    required int lyricsTop,
    required int lyricsBottom,
    File? audioFile,
    int audioStartMs = 0,
    int audioEndMs = 0,
  }) async {
    _stage = StoryRenderStage.rendering;
    _progress = _progress < 0.15 ? 0.15 : _progress;
    _remainingSeconds = null;
    notifyListeners();

    unawaited(_progressSub?.cancel());
    try {
      _progressSub = _progressChannel.receiveBroadcastStream().listen(
        (event) {
          if (event is! Map || _stage != StoryRenderStage.rendering) return;
          final rawProgress = (event['progress'] as num?)?.toDouble();
          final rawRem = (event['remainingMs'] as num?)?.toInt();
          if (rawProgress != null) {
            _progress = (0.15 + rawProgress.clamp(0.0, 1.0) * 0.80).clamp(
              0.15,
              0.95,
            );
          }
          if (rawRem != null && rawRem > 0) {
            _remainingSeconds = (rawRem / 1000).ceil().clamp(1, 300);
          }
          notifyListeners();
        },
        onError: (Object _) {},
      );
    } catch (_) {
      // EventChannel may be absent in non-Android unit tests.
    }

    try {
      final rendered = await renderLayeredStoryVideoNative(
        baseFrameFile: baseFrameFile,
        lineFrames: lineFrames,
        durationMs: durationMs,
        accentColor: accentColor,
        outputFileName: outputFileName,
        rtl: rtl,
        lyricsTop: lyricsTop,
        lyricsBottom: lyricsBottom,
        audioFile: audioFile,
        audioStartMs: audioStartMs,
        audioEndMs: audioEndMs,
      );

      _outputPath = rendered.path;
      if (_destination == StoryExportDestination.saveToGallery) {
        _stage = StoryRenderStage.saving;
        _progress = 0.97;
        _remainingSeconds = null;
        notifyListeners();
        await saveStoryVideoToGalleryAndroid(
          rendered.path,
          displayName: outputFileName,
        );
        _stage = StoryRenderStage.completed;
        _progress = 1.0;
        _remainingSeconds = null;
        notifyListeners();
        _scheduleDismiss(const Duration(seconds: 7));
      } else {
        _stage = StoryRenderStage.completed;
        _progress = 1.0;
        _remainingSeconds = null;
        notifyListeners();
        await shareStoryVideoAndroid(rendered.path, text: _shareText);
        _scheduleDismiss(const Duration(seconds: 5));
      }
    } catch (e) {
      debugPrint('[story_render] Failed: $e');
      failJob();
    } finally {
      final sub = _progressSub;
      _progressSub = null;
      await sub?.cancel();
    }
  }

  Future<void> shareCompleted() async {
    final path = _outputPath;
    if (path == null || path.isEmpty) return;
    try {
      await shareStoryVideoAndroid(path, text: _shareText);
    } catch (_) {}
  }

  void dismiss() {
    _cancelTimers();
    _stage = StoryRenderStage.idle;
    _progress = 0.0;
    _remainingSeconds = null;
    notifyListeners();
  }

  void _scheduleDismiss(Duration delay) {
    _dismissTimer?.cancel();
    _dismissTimer = Timer(delay, () {
      if (!isRunning) dismiss();
    });
  }

  void _cancelTimers() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
  }

  @override
  void dispose() {
    _cancelTimers();
    unawaited(_progressSub?.cancel());
    super.dispose();
  }
}
