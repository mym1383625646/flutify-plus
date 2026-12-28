import 'dart:io';

import 'package:flutify_app/models/app_preferences.dart';
import 'package:flutify_app/services/lyrics/lyric_card_exporter.dart';
import 'package:flutify_app/services/stats/listening_stats_store.dart';
import 'package:flutify_app/theme/md3e_theme.dart';
import 'package:flutify_app/theme/md3e_typography.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Persian font fallback (Vazirmatn)', () {
    test('registers Vazirmatn in typography fallback and theme', () {
      expect(MD3ETypography.fontFamilyFallback, contains('Vazirmatn'));
      expect(
        MD3ETheme.dark.textTheme.bodyMedium?.fontFamilyFallback,
        contains('Vazirmatn'),
      );
      expect(
        MD3ETheme.dark.textTheme.titleLarge?.fontFamilyFallback,
        contains('Vazirmatn'),
      );
    });
  });

  group('Offline mode & Wi-Fi auto-download preferences', () {
    test('round-trips JSON and toggles auto-download playlist IDs', () {
      final prefs = AppPreferences.defaults
          .copyWith(offlineMode: true, downloadOnWifiOnly: true)
          .withAutoDownloadPlaylist('pl_1', true)
          .withAutoDownloadPlaylist('pl_2', true)
          .withAutoDownloadPlaylist('pl_1', true);

      final decoded = AppPreferences.decode(prefs.encode());
      expect(decoded.offlineMode, isTrue);
      expect(decoded.downloadOnWifiOnly, isTrue);
      expect(decoded.autoDownloadPlaylistIds, ['pl_1', 'pl_2']);

      final removed = decoded.withAutoDownloadPlaylist('pl_1', false);
      expect(removed.autoDownloadPlaylistIds, ['pl_2']);
      expect(removed == decoded, isFalse);
    });
  });

  group('Listening stats (Mini Wrapped)', () {
    test('computes period filtering, ranking, artists, and daily buckets', () {
      final now = DateTime(2026, 12, 28, 15, 0);
      final events = [
        ListeningEvent(
          trackId: 't1',
          title: 'Song One',
          artistNames: 'Artist A, Artist B',
          playedMs: 180000,
          timestampMs: now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
        ),
        ListeningEvent(
          trackId: 't1',
          title: 'Song One',
          artistNames: 'Artist A, Artist B',
          playedMs: 180000,
          timestampMs: now.millisecondsSinceEpoch,
        ),
        ListeningEvent(
          trackId: 't2',
          title: 'Song Two',
          artistNames: 'Artist B',
          playedMs: 240000,
          timestampMs: now.subtract(const Duration(days: 10)).millisecondsSinceEpoch,
        ),
        ListeningEvent(
          trackId: 't3',
          title: 'Old Song',
          artistNames: 'Artist C',
          playedMs: 300000,
          timestampMs: now.subtract(const Duration(days: 60)).millisecondsSinceEpoch,
        ),
      ];

      final week = computeListeningStats(events, period: StatsPeriod.week, now: now);
      expect(week.totalPlays, 2);
      expect(week.totalPlayedMs, 360000);
      expect(week.uniqueTrackCount, 1);
      expect(week.uniqueArtistCount, 2);
      expect(week.activeDays, 2);
      expect(week.dailyActivity.length, 7);

      final month = computeListeningStats(events, period: StatsPeriod.month, now: now);
      expect(month.totalPlays, 3);
      expect(month.topTracks.first.trackId, 't1');
      expect(month.topArtists.first.artistName, 'Artist B');
      expect(month.topArtists.first.playCount, 3);
      expect(month.dailyActivity.length, 14);

      final all = computeListeningStats(events, period: StatsPeriod.allTime, now: now);
      expect(all.totalPlays, 4);
      expect(all.totalPlayedMs, 900000);
    });

    test('persists and clears events on disk', () async {
      final dir = await Directory.systemTemp.createTemp('flutify-stats-test-');
      try {
        final store = ListeningStatsStore(directory: dir);
        await store.load();
        expect(store.events, isEmpty);

        await store.record(
          ListeningEvent(
            trackId: 't1',
            title: 'Persian Track',
            artistNames: 'Homayoun',
            playedMs: 120000,
            timestampMs: DateTime(2026, 12, 28).millisecondsSinceEpoch,
          ),
        );

        final reloaded = ListeningStatsStore(directory: dir);
        await reloaded.load();
        expect(reloaded.events.length, 1);
        expect(reloaded.events.first.title, 'Persian Track');

        await reloaded.clear();
        expect(reloaded.events, isEmpty);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('Lyric card helpers', () {
    test('detects Persian/Arabic RTL text accurately', () {
      expect(containsRtlCharacters('سلام دنیا'), isTrue);
      expect(containsRtlCharacters('Hello world'), isFalse);
      expect(containsRtlCharacters('Flutify+ موزیک'), isTrue);
    });

    test('sanitizes lyric card filenames', () {
      expect(
        lyricCardFileName('Song: A/B? *Test*'),
        'flutify_lyrics_Song_A_B_Test_.png',
      );
    });
  });
}
