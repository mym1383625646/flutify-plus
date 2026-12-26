import 'dart:io';

import 'package:flutify_app/models/track.dart';
import 'package:flutify_app/services/offline/offline_audio_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late OfflineAudioStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('flutify_offline_test_');
    store = OfflineAudioStore(cacheRootProvider: () => tempDir.path);
    await store.init();
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<File> writeDummyOgg(File file, {int bytes = 2048}) async {
    await file.parent.create(recursive: true);
    await file.writeAsBytes(List<int>.filled(bytes, 7), flush: true);
    return file;
  }

  test('records, memoizes, and resolves cached tracks', () async {
    const track = SpotifyTrack(
      id: 'trk_1',
      name: 'First Track',
      coverUrl: 'https://example.test/cover1.jpg',
    );
    final file = await writeDummyOgg(store.cacheFileFor('file_aaa'), bytes: 2048);

    await store.recordCacheHit(
      trackId: track.id,
      fileIdHex: 'file_aaa',
      track: track,
    );

    expect(store.isCached(track.id), isTrue);
    expect(store.isDownloaded(track.id), isFalse);
    expect(store.hasOfflineAudio(track.id), isTrue);
    expect(store.cachedCount, 1);
    expect(store.totalCacheBytes, 2048);
    expect(store.cachedTracks.map((t) => t.id), [track.id]);
    expect(store.resolveOfflineAudio(track.id)?.file.path, file.path);
  });

  test('removeCacheEntry deletes single file and keeps others and downloads', () async {
    const cached1 = SpotifyTrack(id: 'c1', name: 'Cache 1');
    const cached2 = SpotifyTrack(id: 'c2', name: 'Cache 2');
    const dlTrack = SpotifyTrack(id: 'd1', name: 'Download 1');

    final f1 = await writeDummyOgg(store.cacheFileFor('hex_1'), bytes: 2048);
    final f2 = await writeDummyOgg(store.cacheFileFor('hex_2'), bytes: 4096);
    final dlSrc = await writeDummyOgg(
      File('${tempDir.path}${Platform.pathSeparator}dl_src.ogg'),
      bytes: 3072,
    );

    await store.recordCacheHit(trackId: cached1.id, fileIdHex: 'hex_1', track: cached1);
    await store.recordCacheHit(trackId: cached2.id, fileIdHex: 'hex_2', track: cached2);
    await store.saveDownload(track: dlTrack, fileIdHex: 'hex_dl', sourceFile: dlSrc);

    final freed = await store.removeCacheEntry(cached1.id);
    expect(freed, 2048);
    expect(f1.existsSync(), isFalse);
    expect(f2.existsSync(), isTrue);
    expect(store.isCached(cached1.id), isFalse);
    expect(store.isCached(cached2.id), isTrue);
    expect(store.cachedTracks.map((t) => t.id), [cached2.id]);
    expect(store.totalCacheBytes, 4096);
    expect(store.isDownloaded(dlTrack.id), isTrue);
    expect(store.totalDownloadBytes, 3072);
  });

  test('clearPlayCache removes all cached audio while keeping permanent downloads', () async {
    const cached1 = SpotifyTrack(id: 'c1', name: 'Cache 1');
    const dlTrack = SpotifyTrack(id: 'd1', name: 'Download 1');

    final f1 = await writeDummyOgg(store.cacheFileFor('hex_1'), bytes: 2500);
    final dlSrc = await writeDummyOgg(
      File('${tempDir.path}${Platform.pathSeparator}dl_src.ogg'),
      bytes: 3500,
    );

    await store.recordCacheHit(trackId: cached1.id, fileIdHex: 'hex_1', track: cached1);
    await store.saveDownload(track: dlTrack, fileIdHex: 'hex_dl', sourceFile: dlSrc);

    final freed = await store.clearPlayCache();
    expect(freed, 2500);
    expect(f1.existsSync(), isFalse);
    expect(store.cachedCount, 0);
    expect(store.totalCacheBytes, 0);
    expect(store.isDownloaded(dlTrack.id), isTrue);
    expect(store.downloadFileFor(dlTrack.id).existsSync(), isTrue);
  });

  test('attachTrackMetadata skips redundant updates when unchanged', () async {
    const track = SpotifyTrack(
      id: 'm1',
      name: 'Meta Track',
      coverUrl: 'https://example.test/meta.jpg',
    );
    await writeDummyOgg(store.cacheFileFor('hex_m1'), bytes: 2048);
    await store.recordCacheHit(trackId: track.id, fileIdHex: 'hex_m1');

    final first = await store.attachTrackMetadata(track);
    final second = await store.attachTrackMetadata(track);

    expect(first, isTrue);
    expect(second, isFalse);
    expect(store.cachedTracks.single.name, 'Meta Track');
  });

  test('removeCacheEntry keeps shared file when another entry references it', () async {
    const t1 = SpotifyTrack(id: 's1', name: 'Shared 1');
    const t2 = SpotifyTrack(id: 's2', name: 'Shared 2');
    final shared = await writeDummyOgg(store.cacheFileFor('hex_shared'), bytes: 2048);

    await store.recordCacheHit(trackId: t1.id, fileIdHex: 'hex_shared', track: t1);
    await store.recordCacheHit(trackId: t2.id, fileIdHex: 'hex_shared', track: t2);

    final freed = await store.removeCacheEntry(t1.id);
    expect(freed, 0);
    expect(shared.existsSync(), isTrue);
    expect(store.isCached(t1.id), isFalse);
    expect(store.isCached(t2.id), isTrue);
  });
}
