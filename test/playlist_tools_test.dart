import 'package:flutify_app/models/track.dart';
import 'package:flutify_app/providers/library_provider.dart';
import 'package:flutify_app/services/playlist/playlist_tools.dart';
import 'package:flutify_app/services/playlist/track_preview_resolver.dart';
import 'package:flutify_app/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_library_source.dart';

SpotifyTrack _track(String id, {String? uri}) => SpotifyTrack(
  id: id,
  name: 'Track $id',
  uri: uri ?? 'spotify:track:$id',
  durationMs: 180000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('playlist_tools', () {
    test('findPlaylistDuplicates keeps first occurrence and indexes rest', () {
      final t1 = _track('a');
      final t2 = _track('b');
      final t3 = _track('a');
      final t4 = _track('c');
      final t5 = _track('b');
      final empty1 = _track('', uri: '');
      final empty2 = _track('', uri: '');

      final result = findPlaylistDuplicates([
        t1,
        t2,
        t3,
        empty1,
        t4,
        t5,
        empty2,
      ]);

      expect(result.uniqueTracks.map((t) => t.id), ['a', 'b', '', 'c', '']);
      expect(result.duplicateIndices, [2, 5]);
      expect(result.duplicateCount, 2);
    });

    test('mergePlaylistTracks preserves order and deduplicates across both', () {
      final merged = mergePlaylistTracks(
        [_track('a'), _track('b'), _track('a')],
        [_track('b'), _track('c'), _track('d'), _track('c')],
      );
      expect(merged.map((t) => t.id), ['a', 'b', 'c', 'd']);
    });

    test('uniqueTracksOnlyInSecondary returns only new unique tracks', () {
      final additions = uniqueTracksOnlyInSecondary(
        [_track('a'), _track('b')],
        [_track('b'), _track('c'), _track('c'), _track('d')],
      );
      expect(additions.map((t) => t.id), ['c', 'd']);
    });

    test('buildQueueSnapshotTracks combines sections without duplicates', () {
      final snapshot = buildQueueSnapshotTracks(
        current: _track('a'),
        userQueue: [_track('b'), _track('a')],
        upNext: [_track('b'), _track('c')],
      );
      expect(snapshot.map((t) => t.id), ['a', 'b', 'c']);
    });
  });

  group('extractPreviewUrlFromEmbedHtml', () {
    test('extracts raw and JSON-escaped Spotify preview URLs', () {
      const rawHtml =
          '<script>{"audioPreview":{"url":"https://p.scdn.co/mp3-preview/abc123_XYZ-9"}}</script>';
      expect(
        extractPreviewUrlFromEmbedHtml(rawHtml),
        'https://p.scdn.co/mp3-preview/abc123_XYZ-9',
      );

      const escapedHtml =
          r'<script>{"audioPreview":{"url":"https:\/\/p.scdn.co\/mp3-preview\/escaped456"}}</script>';
      expect(
        extractPreviewUrlFromEmbedHtml(escapedHtml),
        'https://p.scdn.co/mp3-preview/escaped456',
      );
    });

    test('returns null when no preview URL is present', () {
      expect(extractPreviewUrlFromEmbedHtml('<html></html>'), isNull);
      expect(extractPreviewUrlFromEmbedHtml(''), isNull);
    });
  });

  group('LibraryProvider playlist actions', () {
    test('creates playlist with tracks locally and removes duplicates', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();
      final library = LibraryProvider(storage.library);

      final created = await library.createPlaylistWithTracks('Queue Mix', [
        _track('a'),
        _track('b'),
        _track('a'),
      ]);
      expect(created, isNotNull);
      expect(created!.tracks.length, 3);

      final removed = await library.removeDuplicatesFromPlaylist(
        created,
        created.tracks,
      );
      expect(removed, 1);
      expect(library.findPlaylist(created.id)!.tracks.map((t) => t.id), [
        'a',
        'b',
      ]);
    });

    test('delegates create/add/removeDuplicates to LibrarySource when signed in', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();
      final source = FakeLibrarySource();
      final library = LibraryProvider(storage.library, source: source);

      final created = await library.createPlaylistWithTracks('Merged', [
        _track('1'),
        _track('2'),
        _track('1'),
      ]);
      expect(created, isNotNull);
      expect(source.writes, contains('create:Merged:1,2,1'));

      final added = await library.addTracksToAccountOrLocalPlaylist(created!, [
        _track('3'),
        _track('4'),
      ]);
      expect(added, 2);
      expect(source.writes, contains('addBatch:${created.uri}:3,4'));

      final removed = await library.removeDuplicatesFromPlaylist(
        created,
        created.tracks,
      );
      expect(removed, 1);
      expect(source.writes, contains('removePos:${created.uri}:2'));
    });
  });
}
