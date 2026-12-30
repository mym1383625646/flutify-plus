import 'package:flutify_app/core/utils/artwork_palette.dart';
import 'package:flutify_app/l10n/app_locale.dart';
import 'package:flutify_app/models/appearance.dart';
import 'package:flutify_app/models/lyrics.dart';
import 'package:flutify_app/models/super_screen_settings.dart';
import 'package:flutify_app/models/track.dart';
import 'package:flutify_app/providers/playback_provider.dart';
import 'package:flutify_app/services/storage_service.dart';
import 'package:flutify_app/theme/flutify_tokens.dart';
import 'package:flutify_app/ui/screens/player/lyrics/lyric_card_sheet.dart';
import 'package:flutify_app/ui/widgets/app_button.dart';
import 'package:flutify_app/ui/widgets/flutify_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_3_expressive/material_3_expressive.dart'
    show M3EButtonStyle;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_audio_player_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SuperScreenSettings defaults to Vazirmatn and round-trips all fonts', () {
    expect(SuperScreenSettings.defaults.font, SuperScreenFont.vazirmatn);
    for (final font in SuperScreenFont.values) {
      final settings = SuperScreenSettings.defaults.copyWith(font: font);
      final decoded = SuperScreenSettings.fromJson(settings.toJson());
      expect(decoded.font, font);
      expect(font.fontFamily, isNotEmpty);
      expect(font.fallbackFamilies, isNotEmpty);
    }
    expect(
      SuperScreenSettings.fromJson({'font': 'unknown'}).font,
      SuperScreenFont.vazirmatn,
    );
  });

  testWidgets('FlutifyDialog wraps 3 actions cleanly on narrow phone (MD3E & Hyper)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (final material in [GlassMaterial.liquid, GlassMaterial.hyper]) {
      final tokens = FlutifyTokens.from(
        AppearanceSettings.defaults.copyWith(glassMaterial: material),
        AccentPreset.spotify.color,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [tokens]),
          home: Scaffold(
            body: FlutifyDialog(
              icon: const Icon(Icons.system_update_rounded),
              title: 'New version available v1.0.26-plus-pre',
              content: const Text('Release notes preview.'),
              actions: [
                AppButton.text(
                  onPressed: () {},
                  child: const Text('Later'),
                ),
                AppButton.text(
                  onPressed: () {},
                  child: const Text('Skip this version'),
                ),
                AppButton.icon(
                  style: M3EButtonStyle.filled,
                  onPressed: () {},
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Download update'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Later'), findsOneWidget);
      expect(find.text('Skip this version'), findsOneWidget);
      expect(find.text('Download update'), findsOneWidget);
    }
  });

  testWidgets('LyricCardSheet syncs selection to playing line and switches all 6 models', (
    tester,
  ) async {
    ArtworkPalette.enabled = false;
    addTearDown(() => ArtworkPalette.enabled = true);
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.init();
    final audio = FakeAudioPlayerService();
    final playback = PlaybackProvider(audio, storage.playback);
    addTearDown(() {
      playback.dispose();
      audio.dispose();
    });

    const track = SpotifyTrack(
      id: 'trk_sync_1',
      name: 'Kashti',
      uri: 'spotify:track:trk_sync_1',
      durationMs: 180000,
    );
    await playback.playTrack(track, deferLoad: true);
    playback.positionNotifier.value = const Duration(milliseconds: 32000);

    final lines = [
      const LyricLine(startTimeMs: 1000, words: 'First line intro'),
      const LyricLine(startTimeMs: 15000, words: 'Second line verse'),
      const LyricLine(startTimeMs: 30000, words: 'Active playing line'),
      const LyricLine(startTimeMs: 45000, words: 'Next lyric line'),
      const LyricLine(startTimeMs: 60000, words: 'Final chorus line'),
    ];

    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ChangeNotifierProvider<PlaybackProvider>.value(
        value: playback,
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocale.supportedLocales,
          localizationsDelegates: AppLocale.delegates,
          home: Scaffold(
            body: LyricCardSheet(
              track: track,
              initialLines: lines,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Active line indicator icon appears on the playing line
    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    // The preview renders 'Active playing line' (not only line 0)
    expect(find.text('Active playing line'), findsNWidgets(2));

    for (final label in ['Dynamic', 'Poster', 'Vinyl', 'Minimal', 'Dark']) {
      final pill = find.text(label);
      await tester.ensureVisible(pill);
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
