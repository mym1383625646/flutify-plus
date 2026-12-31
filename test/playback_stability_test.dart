import 'dart:io';
import 'dart:typed_data';

import 'package:flutify_app/l10n/app_locale.dart';
import 'package:flutify_app/models/playback_retry.dart';
import 'package:flutify_app/models/track.dart';
import 'package:flutify_app/providers/playback_provider.dart';
import 'package:flutify_app/services/audio/audio_engine.dart';
import 'package:flutify_app/services/eme/segmented_download.dart';
import 'package:flutify_app/services/network/network_failure.dart';
import 'package:flutify_app/services/protocol/track_audio_loader.dart';
import 'package:flutify_app/services/protocol/track_metadata.dart';
import 'package:flutify_app/services/storage_service.dart';
import 'package:flutify_app/ui/widgets/playback_recovery_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_audio_player_service.dart';

SpotifyTrack _track(String id) => SpotifyTrack(
  id: id,
  name: 'Track $id',
  uri: 'spotify:track:$id',
  durationMs: 180000,
);

class _FakeTrackAudioSource implements TrackAudioSource {
  int openCalls = 0;
  Object? nextError;
  final String filePath;

  _FakeTrackAudioSource(this.filePath);

  @override
  Future<LoadedAudio> open(
    String trackIdOrUri, {
    void Function(double progress)? progress,
  }) async {
    openCalls++;
    final err = nextError;
    if (err != null) {
      nextError = null;
      throw err;
    }
    return LoadedAudio(
      file: File(filePath),
      source: TrackAudioFile(
        fileId: Uint8List(20),
        format: AudioFileFormat.oggVorbis320,
      ),
      durationMs: 180000,
      trackId: trackIdOrUri,
    );
  }

  @override
  Future<LoadedAudio> load(
    String trackIdOrUri, {
    void Function(double progress)? progress,
  }) => open(trackIdOrUri, progress: progress);

  @override
  Future<void> prefetch(String trackIdOrUri) async {}

  @override
  bool hasOfflineAudio(String trackIdOrUri) => false;
}

class _FlakyRangeClient extends http.BaseClient {
  final Uint8List payload;
  final Set<String> seenHosts = {};
  bool _failedInitial = false;
  bool _failedMiddle = false;

  _FlakyRangeClient(this.payload);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    seenHosts.add(request.url.host);
    final range = request.headers['Range'] ?? '';
    final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
    if (match == null) {
      return http.StreamedResponse(Stream.value(const []), 400);
    }
    final start = int.parse(match.group(1)!);
    final end = int.parse(match.group(2)!).clamp(0, payload.length - 1);

    if (start == 0 && !_failedInitial) {
      _failedInitial = true;
      throw const SocketException('transient drop on initial range');
    }
    if (start == 8192 && !_failedMiddle) {
      _failedMiddle = true;
      return http.StreamedResponse(
        Stream.value(payload.sublist(start, start + 1024)),
        206,
        headers: {
          'content-range': 'bytes $start-$end/${payload.length}',
          'content-length': '${end - start + 1}',
        },
      );
    }

    final slice = payload.sublist(start, end + 1);
    return http.StreamedResponse(
      Stream.value(slice),
      206,
      headers: {
        'content-range': 'bytes $start-$end/${payload.length}',
        'content-length': '${slice.length}',
      },
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('isConnectionFailure', () {
    test('matches Android ExoPlayer and mid-stream transient errors', () {
      const cases = [
        EmePlaybackException('ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT: timeout'),
        EmePlaybackException('ERROR_CODE_IO_NETWORK_CONNECTION_FAILED: reset'),
        EmePlaybackException('HttpDataSourceException: Read timed out'),
        EmePlaybackException('DRM 反代 HTTP 503 unavailable'),
        EmePlaybackException('流式下载等待超时'),
        HttpException('分段响应提前结束'),
      ];
      for (final err in cases) {
        expect(isConnectionFailure(err), isTrue, reason: 'Expected match: $err');
      }
    });

    test('does not classify missing Widevine or web sign-in as retryable', () {
      expect(
        isConnectionFailure(
          const EmePlaybackException(
            'ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT',
            isWidevineMissing: true,
          ),
        ),
        isFalse,
      );
      expect(
        isConnectionFailure(
          const EmePlaybackException(
            'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED',
            webSignInSuggested: true,
          ),
        ),
        isFalse,
      );
    });
  });

  group('SegmentedDownload resilience', () {
    test('retries initial drop and truncated segment across rotating CDNs', () async {
      final dir = await Directory.systemTemp.createTemp('flutify_seg_test_');
      try {
        final payload = Uint8List.fromList(
          List<int>.generate(16384, (i) => i & 0xFF),
        );
        final client = _FlakyRangeClient(payload);
        final dest = File('${dir.path}${Platform.pathSeparator}track.m4a');
        var lastContiguous = 0;

        final total = await SegmentedDownload(
          client: client,
          urls: const [
            'https://cdn1.example/audio.m4a',
            'https://cdn2.example/audio.m4a',
          ],
          dest: dest,
          segmentBytes: 4096,
          connections: 2,
          maxAttemptsPerSegment: 5,
          retryBaseDelay: const Duration(milliseconds: 5),
          onContiguous: (got, _) => lastContiguous = got,
        ).run();

        expect(total, payload.length);
        expect(lastContiguous, payload.length);
        expect(await dest.readAsBytes(), payload);
        expect(client.seenHosts, containsAll(['cdn1.example', 'cdn2.example']));
      } finally {
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
    });
  });

  group('PlaybackProvider stall watchdog and resumeOrReconnect', () {
    late Directory tempDir;
    late FakeAudioPlayerService audio;
    late _FakeTrackAudioSource loader;
    late PlaybackProvider playback;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();
      tempDir = await Directory.systemTemp.createTemp('flutify_stall_test_');
      final file = File('${tempDir.path}${Platform.pathSeparator}a.ogg');
      await file.writeAsBytes([1, 2, 3, 4]);
      audio = FakeAudioPlayerService();
      loader = _FakeTrackAudioSource(file.path);
      playback = PlaybackProvider(
        audio,
        storage.playback,
        audioLoader: loader,
        stallTimeout: const Duration(milliseconds: 60),
      );
    });

    tearDown(() async {
      playback.dispose();
      audio.dispose();
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('triggers auto-recovery on buffering stall and resumes at saved position', () async {
      await playback.playTrack(_track('a'));
      expect(loader.openCalls, 1);

      audio.positionController.add(const Duration(seconds: 42));
      audio.stateController.add(PlayerState(true, ProcessingState.buffering));

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(playback.retryNotifier.value, isNotNull);

      await playback.resumeOrReconnect();
      expect(loader.openCalls, 2);
      expect(audio.initialPositions.last, const Duration(seconds: 42));
      expect(playback.retryNotifier.value, isNull);
    });

    testWidgets('PlaybackRecoveryOverlay renders Resume button and Retry now', (
      tester,
    ) async {
      loader.nextError = const TrackPlaybackException(
        TrackPlaybackFailure.network,
        'offline',
      );
      await playback.playTrack(_track('a'));
      expect(playback.playbackError, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocale.delegates,
          supportedLocales: AppLocale.supportedLocales,
          home: Scaffold(
            body: PlaybackRecoveryOverlay(
              playback: playback,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.text('Playback paused — connection interrupted'),
        findsOneWidget,
      );
      expect(find.text('Resume'), findsOneWidget);

      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();

      expect(loader.openCalls, 2);
      expect(playback.playbackError, isNull);
      expect(find.text('Resume'), findsNothing);

      playback.retryNotifier.value = const PlaybackRetry(
        1,
        Duration(seconds: 2),
      );
      await tester.pump();
      expect(find.text('Retry now'), findsOneWidget);

      await tester.tap(find.text('Retry now'));
      await tester.pumpAndSettle();
      expect(loader.openCalls, 3);
      expect(playback.retryNotifier.value, isNull);
    });
  });
}
