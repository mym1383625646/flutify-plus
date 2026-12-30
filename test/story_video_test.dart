import 'package:flutify_app/core/utils/artwork_palette.dart';
import 'package:flutify_app/l10n/app_locale.dart';
import 'package:flutify_app/models/lyrics.dart';
import 'package:flutify_app/models/track.dart';
import 'package:flutify_app/services/lyrics/story_render_manager.dart';
import 'package:flutify_app/services/lyrics/story_video_exporter.dart';
import 'package:flutify_app/ui/screens/player/lyrics/lyric_card_sheet.dart';
import 'package:flutify_app/ui/widgets/story_render_progress_overlay.dart';
import 'package:flutify_app/ui/widgets/track_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StoryClipPlan.compute', () {
    test('computes contiguous padded timeline for 4 synced lines', () {
      final lines = [
        const LyricLine(startTimeMs: 5000, words: 'Intro line'),
        const LyricLine(startTimeMs: 10000, words: 'Line one'),
        const LyricLine(startTimeMs: 13500, words: 'Line two'),
        const LyricLine(startTimeMs: 17000, words: 'Line three'),
        const LyricLine(startTimeMs: 21000, words: 'Line four'),
        const LyricLine(startTimeMs: 25500, words: 'Outro line'),
      ];

      final plan = StoryClipPlan.compute(
        allLines: lines,
        selectedIndices: {4, 1, 3, 2},
        trackDurationMs: 180000,
      );

      expect(plan.isSynced, isTrue);
      expect(plan.selectedIndices, [1, 2, 3, 4]);
      expect(plan.clipStartMs, 9800);
      expect(plan.clipEndMs, 25900);
      expect(plan.durationMs, 16100);
      expect(plan.segments.length, 4);
      expect(plan.segments.first.startMs, 0);
      expect(plan.segments.last.endMs, plan.durationMs);
      for (var i = 1; i < plan.segments.length; i++) {
        expect(plan.segments[i].startMs, plan.segments[i - 1].endMs);
      }
    });

    test('clamps short clips to minimum 3s and long clips to maximum 60s', () {
      final shortLines = [
        const LyricLine(startTimeMs: 1000, endTimeMs: 1800, words: 'Short'),
      ];
      final shortPlan = StoryClipPlan.compute(
        allLines: shortLines,
        selectedIndices: {0},
      );
      expect(shortPlan.durationMs, 3000);
      expect(shortPlan.clipEndMs - shortPlan.clipStartMs, 3000);

      final longLines = [
        const LyricLine(startTimeMs: 10000, words: 'Start'),
        const LyricLine(startTimeMs: 90000, endTimeMs: 95000, words: 'Far'),
      ];
      final longPlan = StoryClipPlan.compute(
        allLines: longLines,
        selectedIndices: {0, 1},
      );
      expect(longPlan.durationMs, 60000);
      expect(longPlan.segments.last.endMs, 60000);
    });

    test('handles unsynced lyrics with even segments', () {
      final lines = [
        const LyricLine(startTimeMs: 0, words: 'First'),
        const LyricLine(startTimeMs: 0, words: 'Second'),
        const LyricLine(startTimeMs: 0, words: 'Third'),
      ];
      final plan = StoryClipPlan.compute(
        allLines: lines,
        selectedIndices: {0, 1, 2},
      );
      expect(plan.isSynced, isFalse);
      expect(plan.durationMs, 9000);
      expect(plan.segments.map((s) => s.durationMs).toList(), [3000, 3000, 3000]);
    });

    test('handles empty selection safely', () {
      final plan = StoryClipPlan.compute(
        allLines: const [],
        selectedIndices: const {},
      );
      expect(plan.durationMs, 4000);
      expect(plan.segments.length, 1);
    });
  });

  test('storyVideoFileName sanitizes illegal characters', () {
    expect(storyVideoFileName('  My: Song / Test?  '), 'flutify_story_My_Song_Test_.mp4');
    expect(storyVideoFileName(''), 'flutify_story_flutify_story.mp4');
  });

  testWidgets('LyricCardSheet switches to Story 9:16 across all 6 styles without overflow', (
    tester,
  ) async {
    ArtworkPalette.enabled = false;
    addTearDown(() => ArtworkPalette.enabled = true);

    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const track = SpotifyTrack(
      id: 'trk_story_1',
      name: 'Kashti',
      uri: 'spotify:track:trk_story_1',
      durationMs: 180000,
    );
    final lines = [
      const LyricLine(startTimeMs: 10000, words: 'گفتی دوستم داری'),
      const LyricLine(startTimeMs: 14000, words: 'حق با تو بود آره'),
      const LyricLine(startTimeMs: 18000, words: 'اما تو تعریفت از عاشقی'),
      const LyricLine(startTimeMs: 22000, words: 'با من زیادی فرق داره'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocale.supportedLocales,
        localizationsDelegates: AppLocale.delegates,
        home: Scaffold(
          body: LyricCardSheet(track: track, initialLines: lines),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Story 9:16'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Save Story PNG'), findsOneWidget);

    for (final label in ['Dynamic', 'Poster', 'Vinyl', 'Minimal', 'Dark']) {
      final pill = find.text(label);
      await tester.ensureVisible(pill);
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.text('Card'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('LyricCardSheet supports up to 20 lines in Card and Story without overflow', (
    tester,
  ) async {
    ArtworkPalette.enabled = false;
    addTearDown(() => ArtworkPalette.enabled = true);

    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const track = SpotifyTrack(
      id: 'trk_story_20',
      name: 'Long Verse',
      uri: 'spotify:track:trk_story_20',
      durationMs: 240000,
    );
    final lines = [
      for (var i = 0; i < 20; i++)
        LyricLine(
          startTimeMs: 10000 + i * 2500,
          words: 'Line ${i + 1} lyric text for extended story',
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocale.supportedLocales,
        localizationsDelegates: AppLocale.delegates,
        home: Scaffold(
          body: LyricCardSheet(track: track, initialLines: lines),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // First 3 lines are auto-selected; select lines 4..20.
    final listFinder = find.byType(ListView).last;
    final scrollable = find.descendant(
      of: listFinder,
      matching: find.byType(Scrollable),
    );
    for (var i = 3; i < 20; i++) {
      final row = find.descendant(
        of: listFinder,
        matching: find.text('Line ${i + 1} lyric text for extended story'),
      );
      await tester.scrollUntilVisible(row, 48, scrollable: scrollable);
      await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.copy_all_rounded), findsNothing);
    expect(find.byIcon(Icons.send_rounded), findsNothing);
    await tester.tap(find.text('Story 9:16'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('20 lines'), findsOneWidget);
    expect(find.text('• • •'), findsOneWidget);
  });

  testWidgets('TrackMenu exposes copyLyrics and sendLyricsToTelegram for shareable track', (
    tester,
  ) async {
    const track = SpotifyTrack(
      id: '4cOdK2wGLETKBW3PvgPWqT',
      name: 'Sample',
      uri: 'spotify:track:4cOdK2wGLETKBW3PvgPWqT',
      durationMs: 180000,
    );
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(TrackMenu.isAvailable(captured, track, TrackAction.copyLyrics), isTrue);
    expect(
      TrackMenu.isAvailable(captured, track, TrackAction.sendLyricsToTelegram),
      isTrue,
    );
  });

  group('toggleContiguousLyricSelection', () {
    test('keeps selection strictly contiguous when extending or shrinking', () {
      // Extend adjacent down
      var res = toggleContiguousLyricSelection({2, 3}, 4);
      expect(res.hitMaxLimit, isFalse);
      expect(res.next, {2, 3, 4});

      // Extend across gap fills the range
      res = toggleContiguousLyricSelection({2, 3}, 6);
      expect(res.hitMaxLimit, isFalse);
      expect(res.next, {2, 3, 4, 5, 6});

      // Shrink from top
      res = toggleContiguousLyricSelection({2, 3, 4, 5}, 2);
      expect(res.next, {3, 4, 5});

      // Shrink from bottom
      res = toggleContiguousLyricSelection({3, 4, 5}, 5);
      expect(res.next, {3, 4});

      // Middle tap trims tail to stay contiguous
      res = toggleContiguousLyricSelection({3, 4, 5, 6}, 4);
      expect(res.next, {3, 4});

      // Single item cannot be deselected
      res = toggleContiguousLyricSelection({4}, 4);
      expect(res.next, {4});
    });

    test('enforces maxLines on adjacent extend and resets on far jump', () {
      final full = {for (var i = 0; i < 20; i++) i};
      final adj = toggleContiguousLyricSelection(full, 20, maxLines: 20);
      expect(adj.hitMaxLimit, isTrue);
      expect(adj.next.length, 20);

      final jump = toggleContiguousLyricSelection(full, 25, maxLines: 20);
      expect(jump.hitMaxLimit, isFalse);
      expect(jump.next, {25});
    });
  });

  testWidgets('StoryRenderProgressOverlay displays progress, ETA, saved state, and dismisses', (
    tester,
  ) async {
    final manager = StoryRenderManager.forTest();
    addTearDown(manager.dispose);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocale.supportedLocales,
        localizationsDelegates: AppLocale.delegates,
        home: StoryRenderProgressOverlay(
          manager: manager,
          child: const Scaffold(body: Center(child: Text('Home'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Rendering Story'), findsNothing);

    manager.beginJob(
      trackName: 'Kashti',
      shareText: 'Kashti',
      coverUrl: '',
      destination: StoryExportDestination.saveToGallery,
    );
    manager.setStage(
      StoryRenderStage.rendering,
      progress: 0.65,
      remainingSeconds: 4,
    );
    await tester.pump();
    expect(find.text('Rendering Story · 65%'), findsOneWidget);
    expect(find.text('~4s left'), findsOneWidget);
    expect(find.text('Kashti'), findsOneWidget);

    manager.setCompletedForTest(
      trackName: 'Kashti',
      destination: StoryExportDestination.saveToGallery,
      outputPath: '/cache/flutify-shares/story.mp4',
    );
    await tester.pump();
    expect(find.text('Story video saved to Gallery'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);

    manager.dismiss();
    await tester.pump();
    expect(find.text('Story video saved to Gallery'), findsNothing);
  });
}
