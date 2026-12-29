import 'package:flutify_app/l10n/app_locale.dart';
import 'package:flutify_app/models/appearance.dart';
import 'package:flutify_app/providers/appearance_provider.dart';
import 'package:flutify_app/providers/playback_provider.dart';
import 'package:flutify_app/providers/preferences_provider.dart';
import 'package:flutify_app/services/storage_service.dart';
import 'package:flutify_app/ui/screens/onboarding/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_audio_player_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => OnboardingScreen.debugPlatform = null);

  Future<void> settle(WidgetTester tester, [int frames = 6]) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<({PreferencesProvider prefs, AppearanceProvider appearance})>
  pumpOnboarding(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.android,
    GlassMaterial material = GlassMaterial.liquid,
  }) async {
    OnboardingScreen.debugPlatform = platform;
    tester.view.physicalSize = const Size(500, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.init();
    final prefs = PreferencesProvider(storage.preferences);
    final appearance = AppearanceProvider(storage.preferences);
    if (material != GlassMaterial.liquid) {
      appearance.update(appearance.settings.copyWith(glassMaterial: material));
    }
    final audio = FakeAudioPlayerService();
    final playback = PlaybackProvider(audio, storage.playback);
    addTearDown(() {
      playback.dispose();
      audio.dispose();
      prefs.dispose();
      appearance.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferencesProvider>.value(value: prefs),
          ChangeNotifierProvider<AppearanceProvider>.value(value: appearance),
          ChangeNotifierProvider<PlaybackProvider>.value(value: playback),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: appearance.theme(Brightness.dark),
          supportedLocales: AppLocale.supportedLocales,
          localizationsDelegates: AppLocale.delegates,
          home: const OnboardingScreen(),
        ),
      ),
    );
    await settle(tester);
    return (prefs: prefs, appearance: appearance);
  }

  Future<void> tapNext(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('onboarding-next')));
    await settle(tester);
  }

  testWidgets('PlayPlay v5 step explains caching, downloads, and Wi-Fi toggle', (
    tester,
  ) async {
    final state = await pumpOnboarding(tester);

    await tapNext(tester);
    expect(find.text('Offline Play & PlayPlay v5'), findsOneWidget);
    expect(find.text('Automatic Play Cache'), findsOneWidget);
    expect(find.text('Permanent Offline Downloads'), findsOneWidget);
    expect(find.text('Safe Fallback & Risk Note'), findsOneWidget);
    expect(find.text('Use Desktop API (PlayPlay v5)'), findsOneWidget);

    await tester.ensureVisible(find.text('Download on Wi-Fi only'));
    await settle(tester, 2);
    await tester.tap(find.text('Download on Wi-Fi only'));
    await settle(tester, 4);
    expect(state.prefs.prefs.downloadOnWifiOnly, isTrue);
  });

  testWidgets('Playback step exposes Equalizer, Visualizer, and Android stop-on-close', (
    tester,
  ) async {
    final state = await pumpOnboarding(tester);

    await tapNext(tester); // PlayPlay
    await tapNext(tester); // Connect
    await tapNext(tester); // Playback

    expect(find.text('Equalizer & Bass Boost'), findsOneWidget);
    expect(find.text('Live Audio Visualizer'), findsOneWidget);
    expect(find.text('Stop playback when app is closed'), findsOneWidget);

    await tester.tap(find.text('Live Audio Visualizer'));
    await settle(tester, 4);
    expect(state.prefs.prefs.visualizerEnabled, isFalse);

    await tester.tap(find.text('Stop playback when app is closed'));
    await settle(tester, 4);
    expect(state.prefs.prefs.stopPlaybackOnAppClose, isFalse);
  });

  testWidgets('Done step shows Flutify+ quick tips and marks onboarding complete', (
    tester,
  ) async {
    final state = await pumpOnboarding(tester, material: GlassMaterial.hyper);

    for (var i = 0; i < 5; i++) {
      await tapNext(tester);
      expect(tester.takeException(), isNull);
    }

    expect(find.text('Also included in Flutify+'), findsOneWidget);
    expect(find.text('Smart Shuffle & Playlist Tools'), findsOneWidget);
    expect(find.text('Downloads & Listening Stats'), findsOneWidget);
    expect(find.text('Lyric Cards & Send to Telegram'), findsOneWidget);

    await tapNext(tester);
    expect(state.prefs.onboardingDone, isTrue);
  });
}
