import 'dart:io';
import 'dart:typed_data';

import 'package:flutify_app/l10n/app_locale.dart';
import 'package:flutify_app/models/app_preferences.dart';
import 'package:flutify_app/providers/preferences_provider.dart';
import 'package:flutify_app/services/auth/playplay_desktop_auth_service.dart';
import 'package:flutify_app/services/offline/offline_audio_store.dart';
import 'package:flutify_app/services/protocol/eme_track_audio_source.dart';
import 'package:flutify_app/services/protocol/playplay_track_audio_source.dart';
import 'package:flutify_app/services/protocol/track_metadata.dart';
import 'package:flutify_app/services/protocol/track_playback_media.dart';
import 'package:flutify_app/services/storage/auth_session_store.dart';
import 'package:flutify_app/services/storage/key_value_store.dart';
import 'package:flutify_app/services/storage_service.dart';
import 'package:flutify_app/ui/screens/settings/sections/playback_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _pbFieldBytes(int fieldNumber, List<int> data) => Uint8List.fromList([
  (fieldNumber << 3) | 2,
  data.length,
  ...data,
]);

Uint8List _pbAudioFile(int fillByte, int fmt) {
  final fileId = List<int>.filled(20, fillByte);
  final entry = <int>[
    ..._pbFieldBytes(1, fileId),
    (2 << 3) | 0,
    fmt,
  ];
  return _pbFieldBytes(2, entry);
}

Uint8List _buildExtendedMetadataResponse() => Uint8List.fromList([
  ..._pbAudioFile(0x22, 2), // OGG Vorbis 320 kbps
  ..._pbAudioFile(0x11, 1), // OGG Vorbis 160 kbps
  ..._pbAudioFile(0x00, 0), // OGG Vorbis 96 kbps
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppPreferences defaults to AudioQuality.veryHigh and round-trips JSON', () {
    expect(AppPreferences.defaults.audioQuality, AudioQuality.veryHigh);
    for (final quality in AudioQuality.values) {
      final prefs = AppPreferences.defaults.copyWith(audioQuality: quality);
      final decoded = AppPreferences.decode(prefs.encode());
      expect(decoded.audioQuality, quality);
    }
    expect(AppPreferences.decode('{}').audioQuality, AudioQuality.veryHigh);
  });

  test('TrackPlaybackMedia.selectCandidates orders bitrates per AudioQuality', () {
    const media = TrackPlaybackMedia(
      name: 'Track',
      durationMs: 180000,
      mp4Files: [
        PlaybackFile(
          fileIdHex: 'a',
          format: 10,
          bitrate: 96000,
          formatKey: 'file_ids_mp4',
        ),
        PlaybackFile(
          fileIdHex: 'b',
          format: 11,
          bitrate: 128000,
          formatKey: 'file_ids_mp4',
        ),
        PlaybackFile(
          fileIdHex: 'c',
          format: 12,
          bitrate: 256000,
          formatKey: 'file_ids_mp4',
        ),
        PlaybackFile(
          fileIdHex: 'd',
          format: 13,
          bitrate: 128000,
          formatKey: 'file_ids_mp4_cbcs',
        ),
        PlaybackFile(
          fileIdHex: 'e',
          format: 14,
          bitrate: 256000,
          formatKey: 'file_ids_mp4_cbcs',
        ),
      ],
    );

    expect(
      media
          .selectCandidates(fairPlay: false, quality: AudioQuality.veryHigh)
          .map((f) => f.bitrate),
      [256000, 128000, 96000],
    );
    expect(
      media
          .selectCandidates(fairPlay: false, quality: AudioQuality.high)
          .map((f) => f.bitrate),
      [128000, 96000, 256000],
    );
    expect(
      media
          .selectCandidates(fairPlay: false, quality: AudioQuality.normal)
          .map((f) => f.bitrate),
      [96000, 128000, 256000],
    );
    expect(
      media
          .selectCandidates(fairPlay: true, quality: AudioQuality.veryHigh)
          .map((f) => f.bitrate),
      [256000, 128000],
    );
  });

  test('PlayPlayTrackAudioSource formatOrderFor and metadataForWire map accurately', () {
    expect(PlayPlayTrackAudioSource.formatOrderFor(AudioQuality.veryHigh), [
      2,
      1,
      0,
    ]);
    expect(PlayPlayTrackAudioSource.formatOrderFor(AudioQuality.high), [
      1,
      0,
      2,
    ]);
    expect(PlayPlayTrackAudioSource.formatOrderFor(AudioQuality.normal), [
      0,
      1,
      2,
    ]);
    expect(
      PlayPlayTrackAudioSource.metadataForWire(2),
      (format: AudioFileFormat.oggVorbis320, bitrate: 320000),
    );
    expect(
      PlayPlayTrackAudioSource.metadataForWire(1),
      (format: AudioFileFormat.oggVorbis160, bitrate: 160000),
    );
    expect(
      PlayPlayTrackAudioSource.metadataForWire(0),
      (format: AudioFileFormat.oggVorbis96, bitrate: 96000),
    );
  });

  test('PlayPlayTrackAudioSource falls back from 320 to 160 on 403 and remembers cap until re-auth', () async {
    final tempDir = await Directory.systemTemp.createTemp('flutify_quality_');
    addTearDown(() async {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    final hex320 = List.filled(20, '22').join();
    final hex160 = List.filled(20, '11').join();
    final keyRequests = <String>[];

    final store = AuthSessionStore(MemoryKeyValueStore());
    final futureMs = DateTime.now()
        .add(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    await store.setPlayPlayCredentials(
      refreshToken: 'rt_test',
      dpopPem: 'fake-pem',
      accessToken: 'tok_test',
      accessExpiryMs: futureMs,
    );
    await store.setPlayPlayClientToken('ct_test', futureMs);

    final mockClient = MockClient((req) async {
      if (req.url.path == '/extended-metadata/v0/extended-metadata') {
        return http.Response.bytes(_buildExtendedMetadataResponse(), 200);
      }
      if (req.url.path.startsWith('/playplay/v1/key/')) {
        final fileId = req.url.pathSegments.last;
        keyRequests.add(fileId);
        if (fileId == hex320) return http.Response('forbidden', 403);
        return http.Response('server error', 500);
      }
      return http.Response('unexpected', 404);
    });

    final auth = PlayPlayDesktopAuthService(
      store,
      mockClient,
      (pem, htm, htu, {nonce}) => 'fake.dpop.jwt',
    );
    final offlineStore = OfflineAudioStore(
      cacheRootProvider: () => tempDir.path,
    );
    await offlineStore.init();
    final fallback = EmeTrackAudioSource(
      accessToken: () async => 'unused',
      cacheDirectory: tempDir.path,
      client: mockClient,
    );
    final source = PlayPlayTrackAudioSource(
      desktopAuth: auth,
      fallback: fallback,
      cacheDirectory: tempDir.path,
      offlineStore: offlineStore,
      audioQuality: () => AudioQuality.veryHigh,
      client: mockClient,
    );

    // Track 1: tries 320 (403) -> falls back to 160 (500)
    await expectLater(
      source.ensurePlayPlayFileForDownload('4uLU6hMCjMI75M1A2tKUQC'),
      throwsA(predicate((e) => e.toString().contains('PlayPlay HTTP 500'))),
    );
    expect(keyRequests, [hex320, hex160]);

    // Track 2: remembers 320 denial, jumps straight to 160
    keyRequests.clear();
    await expectLater(
      source.ensurePlayPlayFileForDownload('4uLU6hMCjMI75M1A2tKUQC'),
      throwsA(predicate((e) => e.toString().contains('PlayPlay HTTP 500'))),
    );
    expect(keyRequests, [hex160]);

    // Re-auth increments credentialsVersion -> re-probes 320
    auth.credentialsVersion.value++;
    keyRequests.clear();
    await expectLater(
      source.ensurePlayPlayFileForDownload('4uLU6hMCjMI75M1A2tKUQC'),
      throwsA(predicate((e) => e.toString().contains('PlayPlay HTTP 500'))),
    );
    expect(keyRequests, [hex320, hex160]);
  });

  testWidgets('AudioQualityTile renders default Very High quality label', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.init();
    final prefs = PreferencesProvider(storage.preferences);
    addTearDown(prefs.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<PreferencesProvider>.value(
        value: prefs,
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocale.supportedLocales,
          localizationsDelegates: AppLocale.delegates,
          home: const Scaffold(body: AudioQualityTile()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Audio quality'), findsOneWidget);
    expect(find.text('Very High (up to 320 kbps)'), findsOneWidget);
  });
}
