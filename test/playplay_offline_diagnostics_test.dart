import 'dart:convert';
import 'dart:io';

import 'package:flutify_app/core/constants/app_info.dart';
import 'package:flutify_app/models/track.dart';
import 'package:flutify_app/providers/downloads_provider.dart';
import 'package:flutify_app/services/auth/playplay_desktop_auth_service.dart';
import 'package:flutify_app/services/offline/offline_audio_store.dart';
import 'package:flutify_app/services/protocol/eme_track_audio_source.dart';
import 'package:flutify_app/services/protocol/playplay_track_audio_source.dart';
import 'package:flutify_app/services/storage/auth_session_store.dart';
import 'package:flutify_app/services/storage/key_value_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('flutify_playplay_diag_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<AuthSessionStore> seededAuthStore({
    String accessToken = 'stale_access',
    int? accessExpiryMs,
    String clientToken = 'stale_client',
    int? clientExpiryMs,
  }) async {
    final store = AuthSessionStore(MemoryKeyValueStore());
    await store.markDesktopSession();
    await store.setSpDc('test_sp_dc_cookie');
    final futureMs = DateTime.now()
        .add(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    await store.setPlayPlayCredentials(
      refreshToken: 'rt_test',
      dpopPem: '-----BEGIN PRIVATE KEY-----\ntest\n-----END PRIVATE KEY-----\n',
      accessToken: accessToken,
      accessExpiryMs: accessExpiryMs ?? futureMs,
    );
    await store.setPlayPlayClientToken(clientToken, clientExpiryMs ?? futureMs);
    return store;
  }

  test('clearPlayPlayCredentials removes only PlayPlay keys and preserves Spotify login', () async {
    final store = await seededAuthStore();
    expect(store.isLoggedIn, isTrue);
    expect(store.playPlayRefreshToken, 'rt_test');
    expect(store.playPlayDpopPem, isNotEmpty);
    expect(store.playPlayAccessToken, 'stale_access');
    expect(store.playPlayClientToken, 'stale_client');

    await store.clearPlayPlayCredentials();

    expect(store.playPlayRefreshToken, isEmpty);
    expect(store.playPlayDpopPem, isEmpty);
    expect(store.playPlayAccessToken, isEmpty);
    expect(store.playPlayAccessExpiry, 0);
    expect(store.playPlayClientToken, isEmpty);
    expect(store.playPlayClientTokenExpiry, 0);
    expect(store.spDc, 'test_sp_dc_cookie');
    expect(store.isLoggedIn, isTrue);
  });

  test('expirePlayPlayTokens resets expiries while keeping refresh credentials', () async {
    final store = await seededAuthStore();
    expect(store.playPlayAccessExpiry, greaterThan(0));
    expect(store.playPlayClientTokenExpiry, greaterThan(0));

    await store.expirePlayPlayTokens();

    expect(store.playPlayAccessExpiry, 0);
    expect(store.playPlayClientTokenExpiry, 0);
    expect(store.playPlayRefreshToken, 'rt_test');
    expect(store.playPlayDpopPem, isNotEmpty);
  });

  test('PlayPlayDesktopAuthService clears credentials on invalid_grant and notifies listeners', () async {
    final store = await seededAuthStore(accessExpiryMs: 0);
    final mockClient = MockClient((req) async {
      expect(req.url.host, 'accounts.spotify.com');
      expect(req.url.path, '/api/token');
      return http.Response('{"error":"invalid_grant"}', 400);
    });
    final auth = PlayPlayDesktopAuthService(
      store,
      mockClient,
      (pem, htm, htu, {nonce}) => 'fake.dpop.jwt',
    );
    var notifications = 0;
    auth.credentialsVersion.addListener(() => notifications++);

    expect(auth.hasDesktopCredentials, isTrue);
    await expectLater(
      auth.ensureDesktopAccessToken(),
      throwsA(isA<StateError>()),
    );
    expect(auth.hasDesktopCredentials, isFalse);
    expect(notifications, 1);
  });

  test('PlayPlayDesktopAuthService clearCredentials increments credentialsVersion and clears error', () async {
    final store = await seededAuthStore();
    final auth = PlayPlayDesktopAuthService(
      store,
      MockClient((_) async => http.Response('', 500)),
      (pem, htm, htu, {nonce}) => 'fake.dpop.jwt',
    );
    auth.lastAuthError = 'boom';
    var notifications = 0;
    auth.credentialsVersion.addListener(() => notifications++);

    await auth.clearCredentials();

    expect(auth.hasDesktopCredentials, isFalse);
    expect(auth.lastAuthError, isNull);
    expect(notifications, 1);
  });

  test('PlayPlayTrackAudioSource expires tokens and retries once on HTTP 401', () async {
    final store = await seededAuthStore();
    final authHeaders = <String>[];
    final mockClient = MockClient((req) async {
      if (req.url.path == '/extended-metadata/v0/extended-metadata') {
        authHeaders.add(req.headers['Authorization'] ?? '');
        if (authHeaders.length == 1) {
          return http.Response('unauthorized', 401);
        }
        return http.Response('server error', 500);
      }
      if (req.url.host == 'accounts.spotify.com' && req.url.path == '/api/token') {
        return http.Response(
          jsonEncode({
            'access_token': 'fresh_access',
            'refresh_token': 'rt_new',
            'expires_in': 3600,
          }),
          200,
        );
      }
      if (req.url.host == 'clienttoken.spotify.com') {
        return http.Response(
          jsonEncode({
            'granted_token': {
              'token': 'fresh_client',
              'expires_after_seconds': 3600,
            },
          }),
          200,
        );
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
      client: mockClient,
    );

    await expectLater(
      source.ensurePlayPlayFileForDownload('4uLU6hMCjMI75M1A2tKUQC'),
      throwsA(
        predicate((e) => e.toString().contains('extended-metadata HTTP 500')),
      ),
    );
    expect(authHeaders, ['Bearer stale_access', 'Bearer fresh_access']);
    expect(source.lastFailure, contains('extended-metadata HTTP 500'));
    expect(source.lastFailureNotifier.value, source.lastFailure);
  });

  test('DownloadsProvider records and clears lastError diagnostics', () async {
    final store = await seededAuthStore();
    final mockClient = MockClient((_) async => http.Response('boom', 500));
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
      client: mockClient,
    );
    final downloads = DownloadsProvider(
      store: offlineStore,
      playPlaySource: source,
    );
    addTearDown(downloads.dispose);

    const track = SpotifyTrack(id: '4uLU6hMCjMI75M1A2tKUQC', name: 'Test Song');
    expect(downloads.enqueueDownload(track), DownloadActionStatus.started);

    for (var i = 0; i < 40 && downloads.lastError == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    expect(downloads.lastError, contains('extended-metadata HTTP 500'));
    expect(downloads.lastFailedTrackName, 'Test Song');
    expect(downloads.errorOf(track.id), downloads.lastError);

    downloads.clearLastError();
    expect(downloads.lastError, isNull);
    expect(downloads.lastFailedTrackName, isNull);
  });

  test('AppInfo releaseTag is non-empty', () {
    expect(AppInfo.releaseTag, isNotEmpty);
  });

  test('AuthSessionStore base64-encodes PEM without newlines and reads legacy raw PEM', () async {
    final kv = MemoryKeyValueStore();
    final store = AuthSessionStore(kv);
    const pem = '-----BEGIN PRIVATE KEY-----\nABC123\n-----END PRIVATE KEY-----\n';

    await store.setPlayPlayCredentials(
      refreshToken: 'rt_b64',
      dpopPem: pem,
      accessToken: 'at_b64',
      accessExpiryMs: 123456,
    );

    final rawStored = kv.getString('sp_playplay_dpop_pem')!;
    expect(rawStored.startsWith('b64:'), isTrue);
    expect(rawStored.contains('\n'), isFalse);
    expect(store.playPlayDpopPem, pem);

    // Backward compatibility with legacy unencoded PEM strings.
    await kv.setString('sp_playplay_dpop_pem', pem);
    expect(store.playPlayDpopPem, pem);
  });

  test('PlayPlayDesktopAuthService clears credentials when DPoP signing fails', () async {
    final store = await seededAuthStore(accessExpiryMs: 0);
    final auth = PlayPlayDesktopAuthService(
      store,
      MockClient((_) async => http.Response('{}', 200)),
      (pem, htm, htu, {nonce}) =>
          throw StateError('playplay_make_dpop_jwt failed (rc=-3)'),
    );
    var notifications = 0;
    auth.credentialsVersion.addListener(() => notifications++);

    expect(auth.hasDesktopCredentials, isTrue);
    await expectLater(
      auth.ensureDesktopAccessToken(),
      throwsA(
        predicate((e) => e.toString().contains('playplay_make_dpop_jwt failed')),
      ),
    );
    expect(auth.hasDesktopCredentials, isFalse);
    expect(auth.lastAuthError, contains('rc=-3'));
    expect(notifications, 1);
  });
}
