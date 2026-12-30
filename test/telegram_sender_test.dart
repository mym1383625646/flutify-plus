import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutify_app/models/album.dart';
import 'package:flutify_app/models/app_preferences.dart';
import 'package:flutify_app/models/artist.dart';
import 'package:flutify_app/models/image.dart';
import 'package:flutify_app/models/lyrics.dart';
import 'package:flutify_app/models/track.dart';
import 'package:flutify_app/services/telegram/telegram_sender_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

SpotifyTrack _sampleTrack({String id = '4cOdK2wGLETKBW3PvgPWqT'}) => SpotifyTrack(
  id: id,
  name: 'Never Gonna Give You Up',
  artists: const [SpotifyArtist(id: '0gxyHStUsqpMadRV0Di1Qt', name: 'Rick Astley')],
  album: const SpotifyAlbum(
    id: '5Z9iiGl2FcIfa3BMiv6OIw',
    name: 'Whenever You Need Somebody',
    images: [
      SpotifyImage(url: 'https://i.scdn.co/image/ab67616d0000b273sample'),
    ],
  ),
  durationMs: 213000,
);

void main() {
  group('Telegram target helpers', () {
    test('normalizes @username, t.me links, whitespace, and case', () {
      expect(normalizeTelegramTarget('  @My_User  '), 'my_user');
      expect(normalizeTelegramTarget('https://t.me/FlutifyUser/'), 'flutifyuser');
      expect(normalizeTelegramTarget('t.me/test_123'), 'test_123');
      expect(normalizeTelegramTarget('123456789'), '123456789');
    });

    test('validates usernames and numeric IDs', () {
      expect(isValidTelegramTarget('@alice_99'), isTrue);
      expect(isValidTelegramTarget('123456789'), isTrue);
      expect(isValidTelegramTarget('ab'), isFalse);
      expect(isValidTelegramTarget('bad user!'), isFalse);
      expect(isValidTelegramTarget(''), isFalse);
    });

    test('formats display strings', () {
      expect(formatTelegramTargetDisplay(''), '');
      expect(formatTelegramTargetDisplay('alice'), '@alice');
      expect(formatTelegramTargetDisplay('@Alice'), '@alice');
      expect(formatTelegramTargetDisplay('987654321'), '987654321');
      expect(TelegramSenderService.botUsername, 'Flutify_bot');
      expect(
        TelegramSenderService.botLaunchUri.toString(),
        'https://t.me/Flutify_bot',
      );
    });
  });

  group('AppPreferences.telegramTarget', () {
    test('round-trips through JSON and participates in equality', () {
      final prefs = AppPreferences.defaults.copyWith(telegramTarget: '  @yasin_dev  ');
      expect(prefs.telegramTarget, '@yasin_dev');
      expect(prefs == AppPreferences.defaults, isFalse);

      final decoded = AppPreferences.decode(prefs.encode());
      expect(decoded.telegramTarget, '@yasin_dev');
      expect(decoded, prefs);
    });
  });

  group('TelegramSenderService', () {
    test('checkTarget reports registered true/false', () async {
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        expect(req.url.path, '/api/check');
        final target = req.url.queryParameters['target'];
        if (target == 'linked_user') {
          return http.Response(
            jsonEncode({'ok': true, 'registered': true, 'display': '@linked_user'}),
            200,
          );
        }
        return http.Response(
          jsonEncode({'ok': true, 'registered': false, 'display': null}),
          200,
        );
      });
      final service = TelegramSenderService(
        client: client,
        baseUrl: 'https://relay.example',
      );

      final linked = await service.checkTarget('@Linked_User');
      expect(linked.ok, isTrue);
      expect(linked.registered, isTrue);
      expect(linked.display, '@linked_user');

      final missing = await service.checkTarget('other_user');
      expect(missing.ok, isTrue);
      expect(missing.registered, isFalse);
    });

    test('sendTrack validates target before making network request', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      });
      final service = TelegramSenderService(
        client: client,
        baseUrl: 'https://relay.example',
      );

      final emptyRes = await service.sendTrack(rawTarget: '   ', track: _sampleTrack());
      expect(emptyRes.status, TelegramSendStatus.missingTarget);

      final badRes = await service.sendTrack(rawTarget: '!', track: _sampleTrack());
      expect(badRes.status, TelegramSendStatus.invalidTarget);
      expect(calls, 0);
    });

    test('sendTrack sends track metadata and optional lyric card PNG', () async {
      Map<String, dynamic>? sentBody;
      final client = MockClient((req) async {
        expect(req.method, 'POST');
        expect(req.url.path, '/api/send');
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({'ok': true, 'deliveredTo': '@music_fan'}),
          200,
        );
      });
      final service = TelegramSenderService(
        client: client,
        baseUrl: 'https://relay.example',
      );

      final png = Uint8List.fromList([137, 80, 78, 71]);
      final res = await service.sendTrack(
        rawTarget: '@Music_Fan',
        track: _sampleTrack(),
        lyricCardPng: png,
      );
      expect(res.ok, isTrue);
      expect(res.deliveredTo, '@music_fan');
      expect(sentBody?['target'], 'music_fan');
      expect(
        (sentBody?['track'] as Map<String, dynamic>)['spotifyUrl'],
        'https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT',
      );
      expect(sentBody?['lyricCardPngBase64'], base64Encode(png));
    });

    test('sendTrack maps error HTTP codes cleanly', () async {
      Future<TelegramSendResult> sendWith(int code, String error) {
        final client = MockClient(
          (_) async => http.Response(jsonEncode({'ok': false, 'error': error}), code),
        );
        return TelegramSenderService(
          client: client,
          baseUrl: 'https://relay.example',
        ).sendTrack(rawTarget: 'someone', track: _sampleTrack());
      }

      expect((await sendWith(404, 'not_registered')).status, TelegramSendStatus.notRegistered);
      expect((await sendWith(403, 'bot_blocked')).status, TelegramSendStatus.botBlocked);
      expect((await sendWith(429, 'rate_limited')).status, TelegramSendStatus.rateLimited);
      expect((await sendWith(502, 'telegram_error')).status, TelegramSendStatus.serverError);
    });

    test('joinLyricLines and formatFullLyricsForCopy format lyrics cleanly', () {
      const lines = [
        LyricLine(startTimeMs: 0, words: '  Line 1  '),
        LyricLine(startTimeMs: 1000, words: '   '),
        LyricLine(startTimeMs: 2000, words: 'Line 2'),
      ];
      expect(joinLyricLines(lines), 'Line 1\nLine 2');
      expect(
        formatFullLyricsForCopy(_sampleTrack(), lines),
        'Never Gonna Give You Up — Rick Astley\n\nLine 1\nLine 2',
      );
      expect(
        formatFullLyricsForCopy(_sampleTrack(), const [
          LyricLine(startTimeMs: 0, words: '   '),
        ]),
        '',
      );
    });

    test('sendTrack includes lyricsText when sending full lyrics', () async {
      Map<String, dynamic>? sentBody;
      final client = MockClient((req) async {
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({'ok': true, 'deliveredTo': '@music_fan', 'mode': 'lyrics_text'}),
          200,
        );
      });
      final service = TelegramSenderService(
        client: client,
        baseUrl: 'https://relay.example',
      );

      final res = await service.sendTrack(
        rawTarget: '@music_fan',
        track: _sampleTrack(),
        lyricsText: '  First line\nSecond line  ',
      );
      expect(res.ok, isTrue);
      expect(sentBody?['lyricsText'], 'First line\nSecond line');
      expect(sentBody?.containsKey('lyricCardPngBase64'), isFalse);
    });
  });
}
