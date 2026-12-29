import 'package:flutify_app/l10n/app_locale.dart';
import 'package:flutify_app/models/app_preferences.dart';
import 'package:flutify_app/models/connect_cluster.dart';
import 'package:flutify_app/models/equalizer_settings.dart';
import 'package:flutify_app/models/playback_context.dart';
import 'package:flutify_app/models/playback_state.dart';
import 'package:flutify_app/models/track.dart';
import 'package:flutify_app/providers/playback_provider.dart';
import 'package:flutify_app/providers/preferences_provider.dart';
import 'package:flutify_app/services/connect/receiver/receiver_queue_sync.dart';
import 'package:flutify_app/services/storage_service.dart';
import 'package:flutify_app/ui/screens/player/equalizer_sheet.dart';
import 'package:flutify_app/ui/widgets/app_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_audio_player_service.dart';

SpotifyTrack _track(String id) => SpotifyTrack(
  id: id,
  name: 'Track $id',
  uri: 'spotify:track:$id',
  durationMs: 180000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Queue reorder & Smart Shuffle protection', () {
    late FakeAudioPlayerService audio;
    late PlaybackProvider playback;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();
      audio = FakeAudioPlayerService();
      playback = PlaybackProvider(audio, storage.playback);
    });

    tearDown(() {
      playback.dispose();
      audio.dispose();
    });

    test('reorderUpNext sets hasLocalQueueOverride and resists ReceiverQueueSync', () async {
      final a = _track('a');
      final b = _track('b');
      final c = _track('c');
      final d = _track('d');
      const ctx = PlaybackContext.playlist('Mix', uri: 'spotify:playlist:1');

      await playback.playTrack(a, contextQueue: [a, b, c, d], context: ctx);
      expect(playback.hasLocalQueueOverride, isFalse);

      playback.reorderUpNext(2, 0);
      expect(playback.hasLocalQueueOverride, isTrue);
      expect(playback.upNext.map((e) => e.track.id), ['d', 'b', 'c']);

      playback.receiverWindow = () => [a, b, c, d];
      final sync = ReceiverQueueSync(
        playback: playback,
        isActive: () => true,
        refreshState: () {},
        resolveTracks: (_) async => const [],
      );
      sync.onCluster(
        ConnectCluster(
          activeDeviceId: 'local-dev',
          player: ConnectPlayerState(
            trackUri: a.uri,
            nextTrackUris: [b.uri, c.uri, d.uri],
          ),
        ),
        'local-dev',
      );
      expect(playback.upNext.map((e) => e.track.id), ['d', 'b', 'c']);
      sync.dispose();
    });

    test('toggleShuffle cycles off -> normal -> smart -> off even with empty queue', () async {
      playback.smartShuffleSource = (_, _) async => const [];
      expect(playback.shuffleMode, ShuffleMode.off);

      await playback.toggleShuffle();
      expect(playback.shuffleMode, ShuffleMode.normal);

      await playback.toggleShuffle();
      expect(playback.shuffleMode, ShuffleMode.smart);
      expect(playback.hasLocalQueueOverride, isTrue);

      await playback.toggleShuffle();
      expect(playback.shuffleMode, ShuffleMode.off);
    });

    test('setShuffleMode switches directly to requested mode', () async {
      playback.smartShuffleSource = (_, _) async => const [];
      await playback.setShuffleMode(ShuffleMode.smart);
      expect(playback.shuffleMode, ShuffleMode.smart);

      await playback.setShuffleMode(ShuffleMode.normal);
      expect(playback.shuffleMode, ShuffleMode.normal);

      await playback.setShuffleMode(ShuffleMode.off);
      expect(playback.shuffleMode, ShuffleMode.off);
    });
  });

  group('EqualizerSettings & buildMpvAudioFilter', () {
    test('round-trips JSON and clamps out-of-range values', () {
      const custom = EqualizerSettings(
        enabled: true,
        preset: EqualizerPreset.custom,
        bands: [-20, 4, 0, 8, 99],
        bassBoost: 1.5,
      );
      final encoded = custom.copyWith(bands: [-20, 4, 0, 8, 99], bassBoost: 1.5);
      expect(encoded.bands, [-12.0, 4.0, 0.0, 8.0, 12.0]);
      expect(encoded.bassBoost, 1.0);

      final decoded = EqualizerSettings.fromJson(encoded.toJson());
      expect(decoded, encoded);
    });

    test('builds valid libmpv lavfi filter chain only when enabled and non-flat', () {
      expect(buildMpvAudioFilter(EqualizerSettings.defaults), '');
      expect(
        buildMpvAudioFilter(EqualizerSettings.defaults.withPreset(EqualizerPreset.rock)),
        '',
      );
      final active = EqualizerSettings.defaults
          .withPreset(EqualizerPreset.bassBoost)
          .copyWith(enabled: true);
      final filter = buildMpvAudioFilter(active);
      expect(filter, startsWith('lavfi=['));
      expect(filter, contains('equalizer=f=60:t=q:w=1.2:g=6.0'));
      expect(filter, contains('bass=g=7.0:f=100'));
    });

    test('AppPreferences round-trips equalizer and visualizerEnabled', () {
      final prefs = AppPreferences.defaults.copyWith(
        equalizer: EqualizerSettings.defaults
            .withPreset(EqualizerPreset.electronic)
            .copyWith(enabled: true),
        visualizerEnabled: false,
      );
      final decoded = AppPreferences.decode(prefs.encode());
      expect(decoded.equalizer, prefs.equalizer);
      expect(decoded.visualizerEnabled, isFalse);
    });
  });

  group('EqualizerSheet widget', () {
    testWidgets('renders presets, toggles enabled, selects preset, and resets', (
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
            home: const Scaffold(body: EqualizerSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Equalizer & Bass Boost'), findsOneWidget);
      expect(find.text('Rock'), findsOneWidget);
      expect(find.text('60'), findsOneWidget);
      expect(find.text('14k'), findsOneWidget);

      await tester.tap(find.text('Rock'));
      await tester.pumpAndSettle();
      expect(prefs.prefs.equalizer.enabled, isTrue);
      expect(prefs.prefs.equalizer.preset, EqualizerPreset.rock);

      await tester.tap(find.byType(AppSwitch).first);
      await tester.pumpAndSettle();
      expect(prefs.prefs.equalizer.enabled, isFalse);

      await tester.tap(find.byIcon(Icons.restart_alt_rounded));
      await tester.pumpAndSettle();
      expect(prefs.prefs.equalizer.preset, EqualizerPreset.flat);
      expect(prefs.prefs.equalizer.isAllZero, isTrue);
    });
  });
}
