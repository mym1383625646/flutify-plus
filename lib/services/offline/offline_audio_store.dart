import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../models/track.dart';
import '../cache/cache_location.dart';

/// Metadata entry for a cached or permanently downloaded PlayPlay `.ogg` track.
class OfflineTrackRecord {
  final String trackId;
  final String fileIdHex;
  final SpotifyTrack? track;
  final int sizeBytes;
  final DateTime savedAt;
  final bool isDownload;

  const OfflineTrackRecord({
    required this.trackId,
    required this.fileIdHex,
    required this.savedAt,
    required this.isDownload,
    this.track,
    this.sizeBytes = 0,
  });

  OfflineTrackRecord copyWith({
    String? fileIdHex,
    SpotifyTrack? track,
    int? sizeBytes,
    DateTime? savedAt,
    bool? isDownload,
  }) => OfflineTrackRecord(
    trackId: trackId,
    fileIdHex: fileIdHex ?? this.fileIdHex,
    track: track ?? this.track,
    sizeBytes: sizeBytes ?? this.sizeBytes,
    savedAt: savedAt ?? this.savedAt,
    isDownload: isDownload ?? this.isDownload,
  );

  Map<String, dynamic> toJson() => {
    'trackId': trackId,
    'fileIdHex': fileIdHex,
    'sizeBytes': sizeBytes,
    'savedAt': savedAt.toUtc().toIso8601String(),
    'isDownload': isDownload,
    if (track != null) 'track': track!.toJson(),
  };

  static OfflineTrackRecord? fromJson(Object? raw, {required bool isDownload}) {
    if (raw is! Map) return null;
    final trackId = raw['trackId'];
    final fileIdHex = raw['fileIdHex'];
    if (trackId is! String ||
        trackId.isEmpty ||
        fileIdHex is! String ||
        fileIdHex.isEmpty) {
      return null;
    }
    SpotifyTrack? track;
    final rawTrack = raw['track'];
    if (rawTrack is Map<String, dynamic>) {
      try {
        track = SpotifyTrack.fromJson(rawTrack);
      } catch (_) {
        track = null;
      }
    } else if (rawTrack is Map) {
      try {
        track = SpotifyTrack.fromJson(Map<String, dynamic>.from(rawTrack));
      } catch (_) {
        track = null;
      }
    }
    final rawSaved = raw['savedAt'];
    final savedAt = rawSaved is String
        ? (DateTime.tryParse(rawSaved)?.toLocal() ?? DateTime.now())
        : DateTime.now();
    final sizeBytes = raw['sizeBytes'] is int ? raw['sizeBytes'] as int : 0;
    return OfflineTrackRecord(
      trackId: trackId,
      fileIdHex: fileIdHex,
      track: track,
      sizeBytes: sizeBytes,
      savedAt: savedAt,
      isDownload: isDownload,
    );
  }
}

/// Manages two separate local audio indices under the audio cache root:
///
/// 1. **Permanent downloads** (`<root>/offline_downloads/<trackId>.ogg` +
///    `<root>/offline_downloads/index.json`) — isolated from LRU eviction and
///    cache clears.
/// 2. **Play cache index** (`<root>/playplay_cache_index.json`) — maps
///    `trackId -> fileIdHex` + optional [SpotifyTrack] metadata for files in
///    `<root>/playplay_audio/<fileIdHex>.ogg`, enabling true offline playback
///    before any network or region-gate calls.
class OfflineAudioStore {
  static const int _minValidAudioBytes = 1024;
  static const String downloadsFolderName = 'offline_downloads';
  static const String playCacheFolderName = 'playplay_audio';
  static const String downloadsIndexFileName = 'index.json';
  static const String playCacheIndexFileName = 'playplay_cache_index.json';

  final String Function() _cacheRootProvider;
  final CacheLock _lock;

  final Map<String, OfflineTrackRecord> _downloads = {};
  final Map<String, OfflineTrackRecord> _cacheIndex = {};
  final Map<String, SpotifyTrack> _pendingMetadata = {};

  List<SpotifyTrack>? _downloadedTracksCache;
  List<SpotifyTrack>? _cachedTracksCache;
  int? _totalDownloadBytesCache;
  int? _totalCacheBytesCache;

  void _invalidateSnapshots() {
    _downloadedTracksCache = null;
    _cachedTracksCache = null;
    _totalDownloadBytesCache = null;
    _totalCacheBytesCache = null;
  }

  /// Optional callback fired whenever either index changes so UI providers
  /// refresh immediately.
  VoidCallback? onChanged;

  OfflineAudioStore({
    required String Function() cacheRootProvider,
    CacheLock? cacheLock,
  }) : _cacheRootProvider = cacheRootProvider,
       _lock = cacheLock ?? CacheLock();

  String get _root => _cacheRootProvider();

  Directory get downloadsDir => Directory(p.join(_root, downloadsFolderName));
  Directory get playCacheDir => Directory(p.join(_root, playCacheFolderName));
  File get _downloadsIndexFile =>
      File(p.join(downloadsDir.path, downloadsIndexFileName));
  File get _playCacheIndexFile =>
      File(p.join(_root, playCacheIndexFileName));

  File downloadFileFor(String trackId) =>
      File(p.join(downloadsDir.path, '${_safeFileStem(trackId)}.ogg'));

  File cacheFileFor(String fileIdHex) =>
      File(p.join(playCacheDir.path, '${_safeFileStem(fileIdHex)}.ogg'));

  static String _safeFileStem(String raw) =>
      raw.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  static bool _isValidAudioFile(File file) {
    try {
      return file.existsSync() && file.lengthSync() > _minValidAudioBytes;
    } catch (_) {
      return false;
    }
  }

  /// Loads both JSON indices and prunes records whose audio files vanished.
  /// Never throws.
  Future<void> init() async {
    await _lock.run(() async {
      _downloads.clear();
      _cacheIndex.clear();

      var downloadsDirty = false;
      final dlMap = await _readIndexMap(_downloadsIndexFile);
      for (final entry in dlMap.entries) {
        final rec = OfflineTrackRecord.fromJson(entry.value, isDownload: true);
        if (rec == null) {
          downloadsDirty = true;
          continue;
        }
        final file = downloadFileFor(rec.trackId);
        if (!_isValidAudioFile(file)) {
          downloadsDirty = true;
          continue;
        }
        final actualSize = _safeLength(file);
        _downloads[rec.trackId] = rec.sizeBytes == actualSize
            ? rec
            : rec.copyWith(sizeBytes: actualSize);
      }
      if (downloadsDirty) {
        await _writeIndexMap(
          _downloadsIndexFile,
          _downloads.map((k, v) => MapEntry(k, v.toJson())),
        );
      }

      var cacheDirty = false;
      final cacheMap = await _readIndexMap(_playCacheIndexFile);
      for (final entry in cacheMap.entries) {
        final rec = OfflineTrackRecord.fromJson(entry.value, isDownload: false);
        if (rec == null) {
          cacheDirty = true;
          continue;
        }
        final file = cacheFileFor(rec.fileIdHex);
        if (!_isValidAudioFile(file)) {
          cacheDirty = true;
          continue;
        }
        final actualSize = _safeLength(file);
        _cacheIndex[rec.trackId] = rec.sizeBytes == actualSize
            ? rec
            : rec.copyWith(sizeBytes: actualSize);
      }
      if (cacheDirty) {
        await _writeIndexMap(
          _playCacheIndexFile,
          _cacheIndex.map((k, v) => MapEntry(k, v.toJson())),
        );
      }
      _invalidateSnapshots();
    });
  }

  /// Resolves a playable local `.ogg` file for [trackId] without touching the
  /// network. Permanent downloads take priority over play-cache entries.
  ({File file, String fileIdHex})? resolveOfflineAudio(String trackId) {
    if (trackId.isEmpty) return null;

    final dl = _downloads[trackId];
    if (dl != null) {
      final file = downloadFileFor(dl.trackId);
      if (_isValidAudioFile(file)) {
        return (file: file, fileIdHex: dl.fileIdHex);
      }
      _downloads.remove(trackId);
      _invalidateSnapshots();
    }

    final cached = _cacheIndex[trackId];
    if (cached != null) {
      final file = cacheFileFor(cached.fileIdHex);
      if (_isValidAudioFile(file)) {
        return (file: file, fileIdHex: cached.fileIdHex);
      }
      _cacheIndex.remove(trackId);
      _invalidateSnapshots();
    }

    return null;
  }

  bool hasOfflineAudio(String trackId) =>
      _downloads.containsKey(trackId) || _cacheIndex.containsKey(trackId);

  bool isDownloaded(String trackId) => _downloads.containsKey(trackId);

  bool isCached(String trackId) => _cacheIndex.containsKey(trackId);

  /// Permanently downloaded tracks with metadata, newest first (memoized, no
  /// disk I/O during UI builds).
  List<SpotifyTrack> get downloadedTracks {
    final cached = _downloadedTracksCache;
    if (cached != null) return cached;
    final items = _downloads.values.where((r) => r.track != null).toList()
      ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return _downloadedTracksCache = List.unmodifiable([
      for (final r in items) r.track!,
    ]);
  }

  /// Cached (non-permanently-downloaded) tracks with metadata, newest first
  /// (memoized, no disk I/O during UI builds).
  List<SpotifyTrack> get cachedTracks {
    final cached = _cachedTracksCache;
    if (cached != null) return cached;
    final items = _cacheIndex.values
        .where((r) => r.track != null && !_downloads.containsKey(r.trackId))
        .toList()
      ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return _cachedTracksCache = List.unmodifiable([
      for (final r in items) r.track!,
    ]);
  }

  int get downloadedCount => _downloads.length;

  int get cachedCount =>
      _cacheIndex.keys.where((id) => !_downloads.containsKey(id)).length;

  int get totalDownloadBytes {
    final cached = _totalDownloadBytesCache;
    if (cached != null) return cached;
    var total = 0;
    for (final rec in _downloads.values) {
      total += rec.sizeBytes;
    }
    return _totalDownloadBytesCache = total;
  }

  int get totalCacheBytes {
    final cached = _totalCacheBytesCache;
    if (cached != null) return cached;
    var total = 0;
    for (final rec in _cacheIndex.values) {
      if (!_downloads.containsKey(rec.trackId)) {
        total += rec.sizeBytes;
      }
    }
    return _totalCacheBytesCache = total;
  }

  /// Records a PlayPlay cache hit for [trackId] -> [fileIdHex] and persists
  /// the index atomically.
  Future<void> recordCacheHit({
    required String trackId,
    required String fileIdHex,
    SpotifyTrack? track,
  }) async {
    if (trackId.isEmpty || fileIdHex.isEmpty) return;
    await _lock.run(() async {
      final file = cacheFileFor(fileIdHex);
      final size = _safeLength(file);
      final existing = _cacheIndex[trackId];
      final resolvedTrack =
          track ?? existing?.track ?? _pendingMetadata[trackId];
      _cacheIndex[trackId] = OfflineTrackRecord(
        trackId: trackId,
        fileIdHex: fileIdHex,
        track: resolvedTrack,
        sizeBytes: size,
        savedAt: DateTime.now(),
        isDownload: false,
      );
      _invalidateSnapshots();
      await _writeIndexMap(
        _playCacheIndexFile,
        _cacheIndex.map((k, v) => MapEntry(k, v.toJson())),
      );
    });
    onChanged?.call();
  }

  /// Attaches or refreshes [SpotifyTrack] metadata on an existing play-cache
  /// or download index entry, and buffers it in memory so a subsequent
  /// [recordCacheHit] immediately captures the track details.
  Future<bool> attachTrackMetadata(SpotifyTrack track) async {
    if (track.id.isEmpty) return false;
    _pendingMetadata[track.id] = track;
    final cachedBefore = _cacheIndex[track.id];
    final dlBefore = _downloads[track.id];
    final needsCacheUpdate =
        cachedBefore != null &&
        (cachedBefore.track == null ||
            cachedBefore.track!.name != track.name ||
            cachedBefore.track!.coverUrl != track.coverUrl);
    final needsDlUpdate =
        dlBefore != null &&
        (dlBefore.track == null ||
            dlBefore.track!.name != track.name ||
            dlBefore.track!.coverUrl != track.coverUrl);
    if (!needsCacheUpdate && !needsDlUpdate) return false;

    final changed = await _lock.run(() async {
      var updated = false;
      final cached = _cacheIndex[track.id];
      if (cached != null &&
          (cached.track == null ||
              cached.track!.name != track.name ||
              cached.track!.coverUrl != track.coverUrl)) {
        _cacheIndex[track.id] = cached.copyWith(track: track);
        await _writeIndexMap(
          _playCacheIndexFile,
          _cacheIndex.map((k, v) => MapEntry(k, v.toJson())),
        );
        updated = true;
      }
      final dl = _downloads[track.id];
      if (dl != null &&
          (dl.track == null ||
              dl.track!.name != track.name ||
              dl.track!.coverUrl != track.coverUrl)) {
        _downloads[track.id] = dl.copyWith(track: track);
        await _writeIndexMap(
          _downloadsIndexFile,
          _downloads.map((k, v) => MapEntry(k, v.toJson())),
        );
        updated = true;
      }
      if (updated) _invalidateSnapshots();
      return updated;
    });
    if (changed) onChanged?.call();
    return changed;
  }

  /// Copies [sourceFile] atomically into `<root>/offline_downloads/<trackId>.ogg`
  /// and records it in the permanent downloads index.
  Future<void> saveDownload({
    required SpotifyTrack track,
    required String fileIdHex,
    required File sourceFile,
  }) async {
    if (track.id.isEmpty) return;
    await _lock.run(() async {
      await downloadsDir.create(recursive: true);
      final target = downloadFileFor(track.id);
      if (!p.equals(p.normalize(sourceFile.path), p.normalize(target.path))) {
        final part = File('${target.path}.part');
        if (await part.exists()) {
          try {
            await part.delete();
          } catch (_) {}
        }
        await sourceFile.copy(part.path);
        if (await target.exists()) {
          await target.delete();
        }
        await part.rename(target.path);
      }
      final size = _safeLength(target);
      _downloads[track.id] = OfflineTrackRecord(
        trackId: track.id,
        fileIdHex: fileIdHex,
        track: track,
        sizeBytes: size,
        savedAt: DateTime.now(),
        isDownload: true,
      );
      _invalidateSnapshots();
      await _writeIndexMap(
        _downloadsIndexFile,
        _downloads.map((k, v) => MapEntry(k, v.toJson())),
      );
    });
    onChanged?.call();
  }

  /// Removes a single permanently downloaded track and its audio file.
  Future<void> removeDownload(String trackId) async {
    await _lock.run(() async {
      _downloads.remove(trackId);
      final file = downloadFileFor(trackId);
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      _invalidateSnapshots();
      await _writeIndexMap(
        _downloadsIndexFile,
        _downloads.map((k, v) => MapEntry(k, v.toJson())),
      );
    });
    onChanged?.call();
  }

  /// Removes a single play-cache entry and deletes its `.ogg` file if no other
  /// cache entry references the same `fileIdHex`. Permanent downloads are not
  /// affected. Returns bytes freed.
  Future<int> removeCacheEntry(String trackId) async {
    final result = await _lock.run(() async {
      final removed = _cacheIndex.remove(trackId);
      if (removed == null) return (changed: false, freed: 0);
      var freed = 0;
      final stillReferenced = _cacheIndex.values.any(
        (rec) => rec.fileIdHex == removed.fileIdHex,
      );
      if (!stillReferenced) {
        final file = cacheFileFor(removed.fileIdHex);
        if (await file.exists()) {
          try {
            freed = await file.length();
          } catch (_) {
            freed = removed.sizeBytes;
          }
          try {
            await file.delete();
          } catch (_) {}
        }
      }
      _invalidateSnapshots();
      await _writeIndexMap(
        _playCacheIndexFile,
        _cacheIndex.map((k, v) => MapEntry(k, v.toJson())),
      );
      return (changed: true, freed: freed);
    });
    if (result.changed) onChanged?.call();
    return result.freed;
  }

  /// Removes all permanently downloaded tracks and returns bytes freed.
  Future<int> clearDownloads() async {
    final freed = await _lock.run(() async {
      var freed = 0;
      if (downloadsDir.existsSync()) {
        await for (final entry in downloadsDir.list(followLinks: false)) {
          if (entry is File && entry.path.endsWith('.ogg')) {
            try {
              freed += await entry.length();
              await entry.delete();
            } catch (_) {}
          } else if (entry is File && entry.path.endsWith('.part')) {
            try {
              await entry.delete();
            } catch (_) {}
          }
        }
      }
      _downloads.clear();
      _invalidateSnapshots();
      await _writeIndexMap(_downloadsIndexFile, const {});
      return freed;
    });
    onChanged?.call();
    return freed;
  }

  /// Removes all play-cache entries and `.ogg` files while leaving permanent
  /// downloads untouched. Returns bytes freed.
  Future<int> clearPlayCache() async {
    final freed = await _lock.run(() async {
      var freed = 0;
      if (playCacheDir.existsSync()) {
        await for (final entry in playCacheDir.list(followLinks: false)) {
          if (entry is File && entry.path.endsWith('.ogg')) {
            try {
              freed += await entry.length();
              await entry.delete();
            } catch (_) {}
          } else if (entry is File && entry.path.endsWith('.part')) {
            try {
              await entry.delete();
            } catch (_) {}
          }
        }
      }
      _cacheIndex.clear();
      _invalidateSnapshots();
      await _writeIndexMap(_playCacheIndexFile, const {});
      return freed;
    });
    onChanged?.call();
    return freed;
  }

  /// Drops cache index entries whose files were removed by LRU trim/clear.
  Future<void> pruneMissingCacheEntries() async {
    final pruned = await _lock.run(() async {
      final before = _cacheIndex.length;
      _cacheIndex.removeWhere((_, rec) => !_isValidAudioFile(cacheFileFor(rec.fileIdHex)));
      if (_cacheIndex.length != before) {
        _invalidateSnapshots();
        await _writeIndexMap(
          _playCacheIndexFile,
          _cacheIndex.map((k, v) => MapEntry(k, v.toJson())),
        );
        return true;
      }
      return false;
    });
    if (pruned) onChanged?.call();
  }

  static int _safeLength(File file) {
    try {
      return file.existsSync() ? file.lengthSync() : 0;
    } catch (_) {
      return 0;
    }
  }

  Future<Map<String, dynamic>> _readIndexMap(File file) async {
    try {
      if (!await file.exists()) return {};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {};
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeIndexMap(File file, Map<String, dynamic> data) async {
    try {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      await tmp.rename(file.path);
    } catch (_) {}
  }
}
