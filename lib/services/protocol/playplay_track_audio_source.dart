import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/utils/spotify_id.dart';
import '../../models/app_preferences.dart' show AudioQuality;
import '../../models/audio_playback_info.dart';
import '../auth/playplay_desktop_auth_service.dart';
import '../cache/cache_location.dart';
import '../offline/offline_audio_store.dart';
import '../playplay/playplay_native_ffi.dart';
import 'audio_cache_store.dart';
import 'eme_track_audio_source.dart';
import 'track_audio_loader.dart';
import 'track_metadata.dart';

class _PlayPlayHttpError implements Exception {
  final int statusCode;
  final String message;

  const _PlayPlayHttpError(this.statusCode, this.message);

  @override
  String toString() => message;
}

/// Pure-Rust PlayPlay v5 + hardware AES-128-CTR track audio source.
///
/// Replaces WebView2 / Widevine EME for music tracks:
/// 1. Resolves track Ogg Vorbis `file_id` via `extended-metadata/v0/extended-metadata`
/// 2. Requests PlayPlay v5 `obfuscated_key` via `POST /playplay/v1/key/{file_id}`
/// 3. Extracts 16B plaintext AES-128 key `K0` in pure Rust (`PlayPlayNativeFfi`)
/// 4. Downloads encrypted Ogg from `storage-resolve/v2` CDN & decrypts in ~4 ms
///    via pure-Rust `AES-128-CTR`, stripping the 0xA7 Spotify Ogg header
/// 5. Hands standard `.ogg` [File] (`emeContent: null`) directly to Flutify's
///    native `just_audio` / `media_kit` (libmpv) engine.
///
/// Automatically falls back to [fallback] ([EmeTrackAudioSource]) for podcasts
/// or if Desktop PlayPlay credentials are not yet authorized.
class PlayPlayTrackAudioSource implements TrackAudioSource, AudioCacheStore {
  static const String _spclientHost = 'https://spclient.wg.spotify.com';
  static const int _spotifyOggHeaderSize = 0xA7;
  static const Duration _apiTimeout = Duration(seconds: 12);
  static const Duration _cdnTimeout = Duration(seconds: 30);
  static final Uint8List _playPlayToken = Uint8List.fromList([
    0x02,
    0x5E,
    0xE5,
    0x0F,
    0x4D,
    0x14,
    0x89,
    0xD0,
    0x24,
    0x01,
    0x28,
    0x6D,
    0xF8,
    0x3F,
    0x03,
    0x32,
  ]);

  final PlayPlayDesktopAuthService desktopAuth;
  final EmeTrackAudioSource fallback;
  final bool Function()? useDesktopApi;
  final AudioQuality Function()? audioQuality;
  final OfflineAudioStore? offlineStore;
  final http.Client _client;
  final Duration _cdnRetryDelay;
  final String cacheDirectory;
  final String Function()? cacheDirectoryProvider;
  final CacheLock _cacheLock;

  final Map<String, Future<LoadedAudio>> _inFlight = {};
  final Set<String> _loadingPaths = {};
  int _maxCacheBytes = 512 * 1024 * 1024;
  bool _highBitrateDenied = false;
  int _highBitrateDeniedCredVersion = -1;

  /// Returns OGG Vorbis wire format codes ordered according to [quality]:
  /// `2` = 320 kbps, `1` = 160 kbps, `0` = 96 kbps.
  static List<int> formatOrderFor(AudioQuality quality) => switch (quality) {
    AudioQuality.veryHigh => const [2, 1, 0],
    AudioQuality.high => const [1, 0, 2],
    AudioQuality.normal => const [0, 1, 2],
  };

  /// Maps an OGG Vorbis wire format code to [AudioFileFormat] and bitrate bps.
  static ({AudioFileFormat format, int bitrate}) metadataForWire(int fmt) =>
      switch (fmt) {
        2 => (format: AudioFileFormat.oggVorbis320, bitrate: 320000),
        1 => (format: AudioFileFormat.oggVorbis160, bitrate: 160000),
        _ => (format: AudioFileFormat.oggVorbis96, bitrate: 96000),
      };

  /// Diagnostic state for the most recent playback attempt.
  bool lastUsedPlayPlay = false;
  String? lastFailure;
  final ValueNotifier<String?> lastFailureNotifier = ValueNotifier<String?>(
    null,
  );

  void _setFailure(String? value) {
    lastFailure = value;
    if (lastFailureNotifier.value != value) {
      lastFailureNotifier.value = value;
    }
  }

  PlayPlayTrackAudioSource({
    required this.desktopAuth,
    required this.fallback,
    required this.cacheDirectory,
    this.useDesktopApi,
    this.audioQuality,
    this.offlineStore,
    this.cacheDirectoryProvider,
    CacheLock? cacheLock,
    http.Client? client,
    @visibleForTesting Duration cdnRetryDelay = const Duration(milliseconds: 500),
  }) : _cacheLock = cacheLock ?? CacheLock(),
       _client = client ?? http.Client(),
       _cdnRetryDelay = cdnRetryDelay;

  String get _rootDir => cacheDirectoryProvider?.call() ?? cacheDirectory;
  Directory get _dir =>
      Directory('$_rootDir${Platform.pathSeparator}playplay_audio');

  File _cacheFile(String fileIdHex) =>
      File('${_dir.path}${Platform.pathSeparator}$fileIdHex.ogg');

  bool isCacheFileInUse(String path) =>
      _loadingPaths.contains(path) || fallback.isCacheFileInUse(path);

  @override
  int get maxCacheBytes => _maxCacheBytes;

  @override
  set maxCacheBytes(int bytes) {
    _maxCacheBytes = bytes;
    fallback.maxCacheBytes = bytes;
  }

  @override
  Future<int> sizeBytes() async {
    var total = await fallback.sizeBytes();
    if (_dir.existsSync()) {
      await for (final e in _dir.list(followLinks: false)) {
        if (e is File) total += await e.length();
      }
    }
    return total;
  }

  @override
  Future<int> clear() async {
    var freed = await fallback.clear();
    if (_dir.existsSync()) {
      await for (final e in _dir.list(followLinks: false)) {
        if (e is File && !_loadingPaths.contains(e.path)) {
          try {
            final len = await e.length();
            await e.delete();
            freed += len;
          } catch (_) {}
        }
      }
    }
    unawaited(offlineStore?.pruneMissingCacheEntries());
    return freed;
  }

  Future<void> trimCache() async {
    await fallback.trimCache();
    if (!_dir.existsSync()) return;
    final files = <File>[];
    var total = 0;
    await for (final e in _dir.list(followLinks: false)) {
      if (e is File && !_loadingPaths.contains(e.path)) {
        files.add(e);
        total += await e.length();
      }
    }
    if (total <= _maxCacheBytes) return;
    files.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
    for (final f in files) {
      if (total <= _maxCacheBytes) break;
      final len = await f.length();
      try {
        await f.delete();
        total -= len;
      } catch (_) {}
    }
    unawaited(offlineStore?.pruneMissingCacheEntries());
  }

  @override
  bool hasOfflineAudio(String trackIdOrUri) {
    final store = offlineStore;
    if (store == null) return false;
    try {
      final trackId = SpotifyId.fromUri(trackIdOrUri).toBase62();
      return store.hasOfflineAudio(trackId);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<LoadedAudio> open(
    String trackIdOrUri, {
    void Function(double progress)? progress,
  }) => _loadInternal(
    trackIdOrUri,
    progress: progress,
    streamingFallback: true,
  );

  @override
  Future<LoadedAudio> load(
    String trackIdOrUri, {
    void Function(double progress)? progress,
  }) => _loadInternal(
    trackIdOrUri,
    progress: progress,
    streamingFallback: false,
  );

  Future<LoadedAudio> _loadInternal(
    String trackIdOrUri, {
    void Function(double progress)? progress,
    required bool streamingFallback,
  }) async {
    Future<LoadedAudio> runFallback() => streamingFallback
        ? fallback.open(trackIdOrUri, progress: progress)
        : fallback.load(trackIdOrUri, progress: progress);

    final isEpisode =
        trackIdOrUri.startsWith('spotify:episode:') ||
        trackIdOrUri.contains('/episode/');

    // True offline cache/download play: resolve locally BEFORE checking
    // PlayPlay toggle, credentials, or making any network call.
    if (!isEpisode && !kIsWeb) {
      final store = offlineStore;
      if (store != null) {
        try {
          final trackId = SpotifyId.fromUri(trackIdOrUri).toBase62();
          final hit = store.resolveOfflineAudio(trackId);
          if (hit != null) {
            lastUsedPlayPlay = true;
            _setFailure(null);
            progress?.call(1.0);
            return _buildLoadedAudio(trackId, hit.fileIdHex, hit.file);
          }
        } catch (_) {}
      }
    }

    final desktopApiEnabled = useDesktopApi?.call() ?? false;
    if (!desktopApiEnabled) {
      lastUsedPlayPlay = false;
      return runFallback();
    }
    if (isEpisode || kIsWeb) {
      lastUsedPlayPlay = false;
      return runFallback();
    }
    if (!desktopAuth.hasDesktopCredentials) {
      final imported = await desktopAuth.tryImportLocalDbrts();
      if (!imported) {
        lastUsedPlayPlay = false;
        _setFailure('Desktop PlayPlay credentials not authorized');
        return runFallback();
      }
    }

    final id = SpotifyId.fromUri(trackIdOrUri);
    final trackId = id.toBase62();
    return _inFlight.putIfAbsent(trackId, () async {
      try {
        final loaded = await _loadPlayPlayTrack(trackId, progress);
        lastUsedPlayPlay = true;
        _setFailure(null);
        return loaded;
      } catch (e) {
        lastUsedPlayPlay = false;
        _setFailure(e.toString());
        debugPrint(
          '[playplay-src] PlayPlay v5 failed for $trackId ($e), falling back to EME',
        );
        return await runFallback();
      } finally {
        unawaited(_inFlight.remove(trackId));
      }
    });
  }

  /// Ensures a decrypted PlayPlay `.ogg` file exists locally for permanent
  /// offline download. Reuses existing offline/cached audio without network.
  Future<({File file, String fileIdHex})> ensurePlayPlayFileForDownload(
    String trackId, {
    void Function(double progress)? progress,
  }) async {
    final existing = offlineStore?.resolveOfflineAudio(trackId);
    if (existing != null) {
      progress?.call(1.0);
      return existing;
    }
    if (!desktopAuth.hasDesktopCredentials) {
      final imported = await desktopAuth.tryImportLocalDbrts();
      if (!imported) {
        _setFailure('Desktop PlayPlay auth required for downloads');
        throw const TrackPlaybackException(
          TrackPlaybackFailure.webSignInRequired,
          'Desktop PlayPlay auth required for downloads',
        );
      }
    }
    try {
      final result = await _downloadAndDecryptPlayPlay(trackId, progress);
      _setFailure(null);
      return (file: result.file, fileIdHex: result.fileIdHex);
    } catch (e) {
      _setFailure(e.toString());
      rethrow;
    }
  }

  @override
  Future<void> prefetch(String trackIdOrUri) async {
    try {
      await load(trackIdOrUri);
    } catch (_) {}
  }

  Future<LoadedAudio> _loadPlayPlayTrack(
    String trackId,
    void Function(double progress)? progress,
  ) async {
    final result = await _downloadAndDecryptPlayPlay(trackId, progress);
    return _buildLoadedAudio(
      trackId,
      result.fileIdHex,
      result.file,
      fmt: result.fmt,
    );
  }

  Future<({File file, String fileIdHex, int fmt})> _downloadAndDecryptPlayPlay(
    String trackId,
    void Function(double progress)? progress,
  ) async {
    try {
      return await _downloadAndDecryptPlayPlayOnce(trackId, progress);
    } on _PlayPlayHttpError catch (e) {
      if (e.statusCode != 401) rethrow;
      await desktopAuth.expireCachedTokens();
      return _downloadAndDecryptPlayPlayOnce(trackId, progress);
    }
  }

  Future<({File file, String fileIdHex, int fmt})>
  _downloadAndDecryptPlayPlayOnce(
    String trackId,
    void Function(double progress)? progress,
  ) async {
    progress?.call(0.05);
    final accessToken = await desktopAuth.ensureDesktopAccessToken();
    final clientToken = await desktopAuth.ensureDesktopClientToken();
    final quality = audioQuality?.call() ?? AudioQuality.veryHigh;

    if (_highBitrateDenied &&
        _highBitrateDeniedCredVersion != desktopAuth.credentialsVersion.value) {
      _highBitrateDenied = false;
    }

    // 1. Resolve Ogg Vorbis 20B file_id candidates ordered by AudioQuality
    final allCandidates = await _resolveOggCandidates(
      trackId,
      quality: quality,
      accessToken: accessToken,
      clientToken: clientToken,
    );
    final candidates =
        (_highBitrateDenied && allCandidates.any((c) => c.fmt != 2))
        ? allCandidates.where((c) => c.fmt != 2).toList()
        : allCandidates;
    progress?.call(0.15);

    Object? lastErr;
    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      final fileIdHex = candidate.fileIdHex;
      final fmt = candidate.fmt;
      final targetFile = _cacheFile(fileIdHex);
      if (targetFile.existsSync() && targetFile.lengthSync() > 1024) {
        unawaited(
          offlineStore?.recordCacheHit(trackId: trackId, fileIdHex: fileIdHex),
        );
        progress?.call(1.0);
        return (file: targetFile, fileIdHex: fileIdHex, fmt: fmt);
      }

      // 2. PlayPlay v5 key exchange + 3. Resolve CDN URLs (fall back on 403/404)
      final Uint8List obfKey;
      final List<String> cdnUrls;
      try {
        obfKey = await _exchangePlayPlayKey(
          fileIdHex,
          accessToken: accessToken,
          clientToken: clientToken,
        );
        progress?.call(0.25);
        cdnUrls = await _resolveCdnUrls(
          fileIdHex,
          accessToken: accessToken,
          clientToken: clientToken,
        );
      } on _PlayPlayHttpError catch (e) {
        lastErr = e;
        if ((e.statusCode == 403 || e.statusCode == 404) &&
            i + 1 < candidates.length) {
          if (fmt == 2) {
            _highBitrateDenied = true;
            _highBitrateDeniedCredVersion =
                desktopAuth.credentialsVersion.value;
          }
          debugPrint(
            '[playplay-src] fmt=$fmt denied (HTTP ${e.statusCode}) for $trackId, trying lower quality',
          );
          continue;
        }
        rethrow;
      }

      final audioKey = await PlayPlayNativeFfi.extractAudioKey(obfKey);
      progress?.call(0.35);

      final encryptedBytes = await _downloadEncryptedOgg(cdnUrls);
      progress?.call(0.85);

      // 4. Pure-Rust hardware AES-128-CTR decrypt (~4 ms) + strip 0xA7 Spotify Ogg header
      final dec = await PlayPlayNativeFfi.decryptRange(
        audioKey,
        0,
        encryptedBytes,
      );
      final oggBytes =
          (dec.length > _spotifyOggHeaderSize &&
              dec[_spotifyOggHeaderSize] == 0x4F &&
              dec[_spotifyOggHeaderSize + 1] == 0x67 &&
              dec[_spotifyOggHeaderSize + 2] == 0x67 &&
              dec[_spotifyOggHeaderSize + 3] == 0x53)
          ? Uint8List.sublistView(dec, _spotifyOggHeaderSize)
          : dec;

      _loadingPaths.add(targetFile.path);
      try {
        await _cacheLock.run(() async {
          await _dir.create(recursive: true);
          final tmp = File('${targetFile.path}.part');
          await tmp.writeAsBytes(oggBytes, flush: true);
          if (targetFile.existsSync()) await targetFile.delete();
          await tmp.rename(targetFile.path);
        });
      } finally {
        _loadingPaths.remove(targetFile.path);
      }

      unawaited(
        offlineStore?.recordCacheHit(trackId: trackId, fileIdHex: fileIdHex),
      );
      progress?.call(1.0);
      unawaited(trimCache());
      debugPrint(
        '[playplay-src] Ready $trackId (fmt=$fmt) -> ${p.basename(targetFile.path)} (${oggBytes.length} bytes)',
      );
      return (file: targetFile, fileIdHex: fileIdHex, fmt: fmt);
    }
    throw lastErr ?? StateError('No playable OGG Vorbis file for $trackId');
  }

  LoadedAudio _buildLoadedAudio(
    String trackId,
    String fileIdHex,
    File file, {
    int fmt = 1,
  }) {
    final fileIdBytes = Uint8List.fromList([
      for (var i = 0; i < fileIdHex.length; i += 2)
        int.parse(fileIdHex.substring(i, i + 2), radix: 16),
    ]);
    final meta = metadataForWire(fmt);
    return LoadedAudio(
      playbackInfo: AudioPlaybackInfo(
        bitrate: meta.bitrate,
        format: meta.format,
      ),
      file: file,
      source: TrackAudioFile(
        fileId: fileIdBytes,
        format: meta.format,
      ),
      durationMs: null,
      trackId: trackId,
      emeContent: null,
    );
  }

  Future<List<({int fmt, String fileIdHex})>> _resolveOggCandidates(
    String trackId, {
    required AudioQuality quality,
    required String accessToken,
    required String clientToken,
  }) async {
    final uri = utf8.encode('spotify:track:$trackId');
    final ent = _concat([
      _pbBytes(1, uri),
      _pbBytes(2, _pbVarint(1, 10)), // TRACK_V4
      _pbBytes(2, _pbVarint(1, 52)), // AUDIO_FILES
    ]);
    final body = _pbBytes(2, ent);
    final resp = await _client
        .post(
          Uri.parse('$_spclientHost/extended-metadata/v0/extended-metadata'),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'client-token': clientToken,
            'Content-Type': 'application/x-protobuf',
            'Accept': 'application/x-protobuf',
            'User-Agent': PlayPlayDesktopAuthService.desktopUserAgent,
          },
          body: body,
        )
        .timeout(_apiTimeout);
    if (resp.statusCode != 200) {
      throw _PlayPlayHttpError(
        resp.statusCode,
        'extended-metadata HTTP ${resp.statusCode}',
      );
    }
    final files = <int, String>{};
    void scan(Uint8List buf, int depth) {
      if (depth > 6) return;
      final flds = _parseFields(buf);
      Uint8List? f1;
      int? f2;
      for (final (fn, wt, numVal, bytesVal) in flds) {
        if (fn == 1 && wt == 2 && bytesVal != null && bytesVal.length == 20) {
          f1 = bytesVal;
        } else if (fn == 2 && wt == 0 && numVal != null) {
          f2 = numVal;
        }
      }
      if (f1 != null && f2 != null && flds.length <= 3) {
        final hex = _toHex(f1);
        if (!hex.startsWith('ab67616d')) {
          files[f2] = hex;
          return;
        }
      }
      for (final (_, wt, _, bytesVal) in flds) {
        if (wt == 2 && bytesVal != null && bytesVal.length >= 22) {
          try {
            scan(bytesVal, depth + 1);
          } catch (_) {}
        }
      }
    }

    scan(resp.bodyBytes, 0);
    final ordered = <({int fmt, String fileIdHex})>[];
    for (final fmt in formatOrderFor(quality)) {
      final hex = files[fmt];
      if (hex != null) ordered.add((fmt: fmt, fileIdHex: hex));
    }
    if (ordered.isNotEmpty) return ordered;
    throw StateError('No OGG Vorbis AudioFile found for $trackId');
  }

  Future<Uint8List> _exchangePlayPlayKey(
    String fileIdHex, {
    required String accessToken,
    required String clientToken,
  }) async {
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final reqPb = _concat([
      _pbVarint(1, 5), // PLAYPLAY_VERSION = 5
      _pbBytes(2, _playPlayToken),
      _pbVarint(4, 1), // INTERACTIVE
      _pbVarint(5, 1), // AUDIO_TRACK
      _pbVarint(6, ts),
    ]);
    final resp = await _client
        .post(
          Uri.parse('$_spclientHost/playplay/v1/key/$fileIdHex'),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'client-token': clientToken,
            'Content-Type': 'application/x-protobuf',
            'Accept': 'application/x-protobuf',
            'User-Agent': 'Spotify/1.3.1.234 Win32_x86_64/0',
          },
          body: reqPb,
        )
        .timeout(_apiTimeout);
    if (resp.statusCode != 200) {
      throw _PlayPlayHttpError(
        resp.statusCode,
        'PlayPlay HTTP ${resp.statusCode}',
      );
    }
    for (final (fn, wt, _, bytesVal) in _parseFields(resp.bodyBytes)) {
      if (fn == 1 && wt == 2 && bytesVal != null && bytesVal.length == 16) {
        return bytesVal;
      }
    }
    throw StateError('playplay-invalid-key');
  }

  Future<List<String>> _resolveCdnUrls(
    String fileIdHex, {
    required String accessToken,
    required String clientToken,
  }) async {
    final url =
        '$_spclientHost/storage-resolve/v2/files/audio/interactive/11/$fileIdHex'
        '?version=10000000&product=9&platform=39&alt=json';
    final resp = await _client
        .get(
          Uri.parse(url),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'client-token': clientToken,
            'Accept': 'application/json',
            'User-Agent': PlayPlayDesktopAuthService.desktopUserAgent,
          },
        )
        .timeout(_apiTimeout);
    if (resp.statusCode != 200) {
      throw _PlayPlayHttpError(
        resp.statusCode,
        'storage-resolve HTTP ${resp.statusCode}',
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final rawUrls = data['cdnurl'] as List<dynamic>?;
    final urls = [
      if (rawUrls != null)
        for (final entry in rawUrls)
          if (entry is String && entry.isNotEmpty) entry,
    ];
    if (urls.isEmpty) {
      throw StateError('storage-resolve returned no cdnurl');
    }
    return urls;
  }

  Future<Uint8List> _downloadEncryptedOgg(List<String> cdnUrls) async {
    Object? lastErr;
    for (var attempt = 0; attempt < 3; attempt++) {
      final url = cdnUrls[attempt % cdnUrls.length];
      try {
        final resp = await _client
            .get(
              Uri.parse(url),
              headers: {
                'User-Agent': PlayPlayDesktopAuthService.desktopUserAgent,
              },
            )
            .timeout(_cdnTimeout);
        if (resp.statusCode == 200) {
          return resp.bodyBytes;
        }
        final retryable = resp.statusCode == 429 || resp.statusCode >= 500;
        final err = TrackPlaybackException(
          TrackPlaybackFailure.network,
          'CDN 下载失败: HTTP ${resp.statusCode}',
        );
        lastErr = err;
        if (!retryable || attempt >= 2) {
          throw err;
        }
      } on TrackPlaybackException {
        rethrow;
      } on SocketException catch (e) {
        lastErr = e;
        if (attempt >= 2) rethrow;
      } on TimeoutException catch (e) {
        lastErr = e;
        if (attempt >= 2) rethrow;
      } on http.ClientException catch (e) {
        lastErr = e;
        if (attempt >= 2) rethrow;
      } on HttpException catch (e) {
        lastErr = e;
        if (attempt >= 2) rethrow;
      }
      if (_cdnRetryDelay > Duration.zero) {
        await Future<void>.delayed(_cdnRetryDelay * (attempt + 1));
      }
    }
    throw lastErr ??
        const TrackPlaybackException(
          TrackPlaybackFailure.network,
          'CDN 下载失败',
        );
  }

  // Minimal Protobuf helpers
  static String _toHex(Uint8List b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _encodeVarint(int value) {
    final out = <int>[];
    var v = value;
    while (true) {
      final b = v & 0x7F;
      v >>>= 7;
      if (v != 0) {
        out.add(b | 0x80);
      } else {
        out.add(b);
        break;
      }
    }
    return Uint8List.fromList(out);
  }

  static Uint8List _pbVarint(int fn, int v) => v == 0
      ? Uint8List(0)
      : _concat([_encodeVarint((fn << 3) | 0), _encodeVarint(v)]);

  static Uint8List _pbBytes(int fn, List<int> b) => b.isEmpty
      ? Uint8List(0)
      : _concat([
          _encodeVarint((fn << 3) | 2),
          _encodeVarint(b.length),
          Uint8List.fromList(b),
        ]);

  static Uint8List _concat(List<Uint8List> parts) {
    final total = parts.fold<int>(0, (s, p) => s + p.length);
    final out = Uint8List(total);
    var off = 0;
    for (final p in parts) {
      out.setAll(off, p);
      off += p.length;
    }
    return out;
  }

  static List<(int, int, int?, Uint8List?)> _parseFields(Uint8List buf) {
    final out = <(int, int, int?, Uint8List?)>[];
    var pos = 0;
    int readVarint() {
      var res = 0;
      var shift = 0;
      while (pos < buf.length) {
        final b = buf[pos++];
        res |= (b & 0x7F) << shift;
        if ((b & 0x80) == 0) return res;
        shift += 7;
      }
      throw const FormatException('Truncated varint');
    }

    while (pos < buf.length) {
      final tag = readVarint();
      final fn = tag >> 3;
      final wt = tag & 7;
      if (wt == 0) {
        out.add((fn, wt, readVarint(), null));
      } else if (wt == 2) {
        final len = readVarint();
        out.add((fn, wt, null, Uint8List.sublistView(buf, pos, pos + len)));
        pos += len;
      } else if (wt == 1) {
        pos += 8;
      } else if (wt == 5) {
        pos += 4;
      } else {
        break;
      }
    }
    return out;
  }
}
