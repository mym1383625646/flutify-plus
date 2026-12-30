import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/lyrics.dart';
import '../../models/track.dart';
import '../../providers/downloads_provider.dart';
import '../playlist/track_preview_resolver.dart';

/// Toggles [tappedIndex] while keeping the selected lyric lines strictly
/// **contiguous** (one uninterrupted block `[a..b]` of `1..maxLines` lines).
({Set<int> next, bool hitMaxLimit}) toggleContiguousLyricSelection(
  Set<int> current,
  int tappedIndex, {
  int maxLines = 20,
}) {
  if (current.isEmpty) {
    return (next: {tappedIndex}, hitMaxLimit: false);
  }
  final sorted = current.toList()..sort();
  final minIdx = sorted.first;
  final maxIdx = sorted.last;

  if (current.contains(tappedIndex)) {
    if (sorted.length <= 1) {
      return (next: Set<int>.from(current), hitMaxLimit: false);
    }
    if (tappedIndex == minIdx) {
      return (
        next: {for (var i = minIdx + 1; i <= maxIdx; i++) i},
        hitMaxLimit: false,
      );
    }
    if (tappedIndex == maxIdx) {
      return (
        next: {for (var i = minIdx; i < maxIdx; i++) i},
        hitMaxLimit: false,
      );
    }
    // Tapping a middle line trims the tail so the range stays contiguous.
    return (
      next: {for (var i = minIdx; i <= tappedIndex; i++) i},
      hitMaxLimit: false,
    );
  }

  final newMin = math.min(minIdx, tappedIndex);
  final newMax = math.max(maxIdx, tappedIndex);
  final span = newMax - newMin + 1;
  if (span <= maxLines) {
    return (
      next: {for (var i = newMin; i <= newMax; i++) i},
      hitMaxLimit: false,
    );
  }
  if (tappedIndex == minIdx - 1 || tappedIndex == maxIdx + 1) {
    return (next: Set<int>.from(current), hitMaxLimit: true);
  }
  // Jumping farther than maxLines starts a fresh contiguous block at tappedIndex.
  return (next: {tappedIndex}, hitMaxLimit: false);
}

/// Describes which audio source was selected for a rendered Story video.
enum StoryAudioSourceKind {
  syncedOffline,
  syncedPlayPlay,
  preview,
  silent,
}

/// One highlighted lyric frame span inside a rendered Story video.
@immutable
class StoryFrameSegment {
  final int lineIndex;
  final int startMs;
  final int endMs;

  const StoryFrameSegment({
    required this.lineIndex,
    required this.startMs,
    required this.endMs,
  });

  int get durationMs => math.max(0, endMs - startMs);
}

/// Computed trim window and per-line frame timeline for a 9:16 Story video.
@immutable
class StoryClipPlan {
  static const int minDurationMs = 3000;
  static const int maxDurationMs = 60000;

  final List<int> selectedIndices;
  final int clipStartMs;
  final int clipEndMs;
  final int durationMs;
  final bool isSynced;
  final List<StoryFrameSegment> segments;

  const StoryClipPlan({
    required this.selectedIndices,
    required this.clipStartMs,
    required this.clipEndMs,
    required this.durationMs,
    required this.isSynced,
    required this.segments,
  });

  /// Builds a contiguous Story timeline covering `[0, durationMs]` from the
  /// selected lyric line indices.
  static StoryClipPlan compute({
    required List<LyricLine> allLines,
    required Set<int> selectedIndices,
    int trackDurationMs = 0,
  }) {
    final sorted = selectedIndices
        .where((i) => i >= 0 && i < allLines.length)
        .toSet()
        .toList()
      ..sort();

    if (sorted.isEmpty) {
      return const StoryClipPlan(
        selectedIndices: [],
        clipStartMs: 0,
        clipEndMs: 4000,
        durationMs: 4000,
        isSynced: false,
        segments: [StoryFrameSegment(lineIndex: 0, startMs: 0, endMs: 4000)],
      );
    }

    final isSynced = sorted.any(
      (i) => allLines[i].startTimeMs > 0 || (allLines[i].endTimeMs ?? 0) > 0,
    );

    if (!isSynced) {
      final durationMs = (sorted.length * 3000).clamp(4000, 40000);
      final segments = <StoryFrameSegment>[];
      for (var k = 0; k < sorted.length; k++) {
        final start = (k * durationMs) ~/ sorted.length;
        final end = k == sorted.length - 1
            ? durationMs
            : ((k + 1) * durationMs) ~/ sorted.length;
        segments.add(
          StoryFrameSegment(lineIndex: sorted[k], startMs: start, endMs: end),
        );
      }
      return StoryClipPlan(
        selectedIndices: List.unmodifiable(sorted),
        clipStartMs: 0,
        clipEndMs: durationMs,
        durationMs: durationMs,
        isSynced: false,
        segments: List.unmodifiable(segments),
      );
    }

    final firstLine = allLines[sorted.first];
    final lastIdx = sorted.last;
    final lastLine = allLines[lastIdx];

    final rawStart = math.max(0, firstLine.startTimeMs);
    final int rawEnd;
    if (lastIdx + 1 < allLines.length &&
        allLines[lastIdx + 1].startTimeMs > lastLine.startTimeMs) {
      rawEnd = allLines[lastIdx + 1].startTimeMs;
    } else if (lastLine.endTimeMs != null &&
        lastLine.endTimeMs! > lastLine.startTimeMs) {
      rawEnd = lastLine.endTimeMs!;
    } else {
      rawEnd = lastLine.startTimeMs + 4200;
    }

    final clipStartMs = math.max(0, rawStart - 200);
    var clipEndMs = rawEnd + 400;
    if (trackDurationMs > 0 && clipEndMs > trackDurationMs) {
      clipEndMs = math.max(clipStartMs + minDurationMs, trackDurationMs);
    }
    final durationMs = (clipEndMs - clipStartMs).clamp(
      minDurationMs,
      maxDurationMs,
    );
    clipEndMs = clipStartMs + durationMs;

    final starts = <int>[0];
    final minSegmentMs = math.min(250, durationMs ~/ sorted.length);
    for (var k = 1; k < sorted.length; k++) {
      final lineStart = allLines[sorted[k]].startTimeMs - clipStartMs;
      final lowerBound = starts.last + minSegmentMs;
      final upperBound = math.max(
        lowerBound,
        durationMs - (sorted.length - k) * minSegmentMs,
      );
      starts.add(lineStart.clamp(lowerBound, upperBound));
    }

    final segments = <StoryFrameSegment>[];
    for (var k = 0; k < sorted.length; k++) {
      final start = starts[k];
      final end = k == sorted.length - 1 ? durationMs : starts[k + 1];
      segments.add(
        StoryFrameSegment(
          lineIndex: sorted[k],
          startMs: start,
          endMs: math.max(start + 1, end),
        ),
      );
    }

    return StoryClipPlan(
      selectedIndices: List.unmodifiable(sorted),
      clipStartMs: clipStartMs,
      clipEndMs: clipEndMs,
      durationMs: durationMs,
      isSynced: true,
      segments: List.unmodifiable(segments),
    );
  }
}

/// Resolved local audio file ready to be trimmed and muxed into a Story MP4.
@immutable
class ResolvedStoryAudio {
  final File? file;
  final int audioStartMs;
  final int audioEndMs;
  final StoryAudioSourceKind kind;

  const ResolvedStoryAudio({
    required this.file,
    required this.audioStartMs,
    required this.audioEndMs,
    required this.kind,
  });

  static const silent = ResolvedStoryAudio(
    file: null,
    audioStartMs: 0,
    audioEndMs: 0,
    kind: StoryAudioSourceKind.silent,
  );
}

/// Resolves the best available local audio clip for a Story video:
/// 1. Cached or downloaded PlayPlay `.ogg` (exact lyric sync)
/// 2. On-demand PlayPlay `.ogg` when desktop credentials exist (exact sync)
/// 3. Official 30-second public preview MP3 fallback
/// 4. Silent video fallback
Future<ResolvedStoryAudio> resolveStoryAudio({
  required SpotifyTrack track,
  required StoryClipPlan plan,
  DownloadsProvider? downloads,
  bool includeAudio = true,
  TrackPreviewResolver? previewResolver,
}) async {
  if (!includeAudio || kIsWeb) return ResolvedStoryAudio.silent;

  if (downloads != null) {
    final offlineHit = downloads.store.resolveOfflineAudio(track.id);
    if (offlineHit != null && offlineHit.file.existsSync()) {
      return ResolvedStoryAudio(
        file: offlineHit.file,
        audioStartMs: plan.clipStartMs,
        audioEndMs: plan.clipEndMs,
        kind: StoryAudioSourceKind.syncedOffline,
      );
    }

    final src = downloads.playPlaySource;
    if (src != null && src.desktopAuth.hasDesktopCredentials) {
      try {
        final resolved = await src.ensurePlayPlayFileForDownload(track.id);
        if (resolved.file.existsSync()) {
          return ResolvedStoryAudio(
            file: resolved.file,
            audioStartMs: plan.clipStartMs,
            audioEndMs: plan.clipEndMs,
            kind: StoryAudioSourceKind.syncedPlayPlay,
          );
        }
      } catch (e) {
        debugPrint('[story_video] PlayPlay audio fetch failed: $e');
      }
    }
  }

  final resolver = previewResolver ?? TrackPreviewResolver();
  final ownsResolver = previewResolver == null;
  try {
    final previewUrl = await resolver.resolve(track);
    if (previewUrl != null && previewUrl.isNotEmpty) {
      final dir = await ensureShareCacheDir();
      final safeId = track.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final previewFile = File(p.join(dir.path, 'preview_$safeId.mp3'));
      if (await previewFile.exists() && await previewFile.length() > 1024) {
        return ResolvedStoryAudio(
          file: previewFile,
          audioStartMs: 0,
          audioEndMs: plan.durationMs,
          kind: StoryAudioSourceKind.preview,
        );
      }
      final resp = await http
          .get(Uri.parse(previewUrl))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200 && resp.bodyBytes.length > 1024) {
        await previewFile.writeAsBytes(resp.bodyBytes, flush: true);
        return ResolvedStoryAudio(
          file: previewFile,
          audioStartMs: 0,
          audioEndMs: plan.durationMs,
          kind: StoryAudioSourceKind.preview,
        );
      }
    }
  } catch (e) {
    debugPrint('[story_video] Preview audio fallback failed: $e');
  } finally {
    if (ownsResolver) resolver.dispose();
  }

  return ResolvedStoryAudio.silent;
}

/// Ensures `<temp>/flutify-shares/` exists for `FileProvider` sharing.
Future<Directory> ensureShareCacheDir() async {
  final temp = await getTemporaryDirectory();
  final dir = Directory(p.join(temp.path, 'flutify-shares'));
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  return dir;
}

/// Sanitizes a filename stem for Story MP4 exports.
String storyVideoFileName(String trackName) {
  final cleaned = trackName
      .trim()
      .replaceAll(RegExp(r'[\s\\/:*?"<>|]+'), '_');
  final stem = cleaned.isEmpty ? 'flutify_story' : cleaned;
  return 'flutify_story_${stem.length > 40 ? stem.substring(0, 40) : stem}.mp4';
}

/// Renders a 9:16 H.264/AAC Story MP4 on Android via native `MediaCodec`.
/// Cleans up temporary keyframe PNG files in `finally`.
Future<({String path, bool hasAudio})> renderStoryVideoNative({
  required List<({File file, int startMs, int endMs})> frames,
  required int durationMs,
  required int accentColor,
  required String outputFileName,
  File? audioFile,
  int audioStartMs = 0,
  int audioEndMs = 0,
  int width = 720,
  int height = 1280,
  int fps = 30,
}) async {
  final dir = await ensureShareCacheDir();
  final safeName = outputFileName.endsWith('.mp4')
      ? outputFileName
      : '$outputFileName.mp4';
  final outputFile = File(p.join(dir.path, safeName));
  const channel = MethodChannel('flutify/story_video');

  try {
    final result = await channel.invokeMapMethod<String, dynamic>(
      'renderStoryVideo',
      {
        'frames': [
          for (final f in frames)
            {'path': f.file.path, 'startMs': f.startMs, 'endMs': f.endMs},
        ],
        'durationMs': durationMs,
        'width': width,
        'height': height,
        'fps': fps,
        'accentColor': accentColor,
        if (audioFile != null) 'audioPath': audioFile.path,
        'audioStartMs': audioStartMs,
        'audioEndMs': audioEndMs,
        'outputPath': outputFile.path,
      },
    );
    final path = result?['path'] as String?;
    if (path == null || path.isEmpty) {
      throw StateError('Story video renderer returned empty path');
    }
    return (path: path, hasAudio: result?['hasAudio'] == true);
  } finally {
    for (final f in frames) {
      try {
        if (await f.file.exists()) {
          await f.file.delete();
        }
      } catch (_) {}
    }
  }
}

/// Renders a 9:16 H.264/AAC Story MP4 with Apple-Music-style smooth 30fps
/// gliding lyric transitions using a static base frame and per-line PNG strips.
/// Cleans up temporary base and line PNG files in `finally`.
Future<({String path, bool hasAudio})> renderLayeredStoryVideoNative({
  required File baseFrameFile,
  required List<({File file, int startMs, int endMs})> lineFrames,
  required int durationMs,
  required int accentColor,
  required String outputFileName,
  required bool rtl,
  int lyricsTop = 295,
  int lyricsBottom = 1085,
  File? audioFile,
  int audioStartMs = 0,
  int audioEndMs = 0,
  int width = 720,
  int height = 1280,
  int fps = 30,
}) async {
  final dir = await ensureShareCacheDir();
  final safeName = outputFileName.endsWith('.mp4')
      ? outputFileName
      : '$outputFileName.mp4';
  final outputFile = File(p.join(dir.path, safeName));
  const channel = MethodChannel('flutify/story_video');

  try {
    final result = await channel.invokeMapMethod<String, dynamic>(
      'renderStoryVideo',
      {
        'baseFramePath': baseFrameFile.path,
        'lineFrames': [
          for (final f in lineFrames)
            {'path': f.file.path, 'startMs': f.startMs, 'endMs': f.endMs},
        ],
        'durationMs': durationMs,
        'width': width,
        'height': height,
        'fps': fps,
        'accentColor': accentColor,
        'rtl': rtl,
        'lyricsTop': lyricsTop,
        'lyricsBottom': lyricsBottom,
        if (audioFile != null) 'audioPath': audioFile.path,
        'audioStartMs': audioStartMs,
        'audioEndMs': audioEndMs,
        'outputPath': outputFile.path,
      },
    );
    final path = result?['path'] as String?;
    if (path == null || path.isEmpty) {
      throw StateError('Story video renderer returned empty path');
    }
    return (path: path, hasAudio: result?['hasAudio'] == true);
  } finally {
    try {
      if (await baseFrameFile.exists()) {
        await baseFrameFile.delete();
      }
    } catch (_) {}
    for (final f in lineFrames) {
      try {
        if (await f.file.exists()) {
          await f.file.delete();
        }
      } catch (_) {}
    }
  }
}

/// Shares a rendered MP4 Story video via Android's standard share sheet.
Future<void> shareStoryVideoAndroid(String mp4Path, {String? text}) async {
  const channel = MethodChannel('flutify/share');
  await channel.invokeMethod<bool>('shareVideo', {
    'path': mp4Path,
    'text': text,
  });
}

/// Saves a rendered MP4 Story video directly into the device Gallery
/// (`Movies/Flutify+/` on Android 10+ via MediaStore).
Future<void> saveStoryVideoToGalleryAndroid(
  String mp4Path, {
  required String displayName,
}) async {
  const channel = MethodChannel('flutify/share');
  await channel.invokeMethod<bool>('saveVideoToGallery', {
    'path': mp4Path,
    'displayName': displayName,
  });
}

/// Opens Instagram Story composer with the rendered MP4 (or PNG).
/// Returns `'instagram'` when launched directly into Instagram, or `'chooser'`
/// when falling back to the system share sheet.
Future<String> shareToInstagramStoryAndroid(String filePath) async {
  const channel = MethodChannel('flutify/share');
  final result = await channel.invokeMethod<String>('shareInstagramStory', {
    'path': filePath,
  });
  return result ?? 'chooser';
}
