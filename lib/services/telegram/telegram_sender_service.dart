import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../models/lyrics.dart';
import '../../models/share_target.dart';
import '../../models/track.dart';

/// Joins all non-empty lyric lines into a plain text string separated by `\n`.
String joinLyricLines(List<LyricLine> lines) {
  final buffer = <String>[];
  for (final line in lines) {
    final text = line.words.trim();
    if (text.isNotEmpty) buffer.add(text);
  }
  return buffer.join('\n');
}

/// Formats full track lyrics with title & artist header for clipboard copying.
/// Returns an empty string when [lines] contain no non-empty lyric text.
String formatFullLyricsForCopy(SpotifyTrack track, List<LyricLine> lines) {
  final body = joinLyricLines(lines);
  if (body.isEmpty) return '';
  final artist = track.artistNames.trim();
  final header = artist.isNotEmpty ? '${track.name} — $artist' : track.name;
  return '$header\n\n$body';
}

/// Normalizes a user-entered Telegram username, `t.me/` link, or numeric chat
/// ID into the lowercase form expected by the relay Worker.
String normalizeTelegramTarget(String raw) {
  var s = raw.trim();
  s = s.replaceFirst(RegExp(r'^https?://t\.me/', caseSensitive: false), '');
  s = s.replaceFirst(RegExp(r'^t\.me/', caseSensitive: false), '');
  s = s.replaceFirst(RegExp(r'/+$'), '');
  s = s.replaceFirst(RegExp(r'^@+'), '');
  return s.trim().toLowerCase();
}

final RegExp _telegramTargetPattern = RegExp(r'^[a-z0-9_]{3,64}$');
final RegExp _digitsOnlyPattern = RegExp(r'^\d+$');

/// Whether [raw] normalizes to a valid Telegram username or numeric chat ID.
bool isValidTelegramTarget(String raw) =>
    _telegramTargetPattern.hasMatch(normalizeTelegramTarget(raw));

/// Human-readable representation of a Telegram target (`@username` or numeric
/// chat ID). Returns empty string when [raw] is blank.
String formatTelegramTargetDisplay(String raw) {
  final norm = normalizeTelegramTarget(raw);
  if (norm.isEmpty) return '';
  if (_digitsOnlyPattern.hasMatch(norm)) return norm;
  return '@$norm';
}

enum TelegramSendStatus {
  sent,
  missingTarget,
  invalidTarget,
  notRegistered,
  botBlocked,
  rateLimited,
  networkError,
  serverError,
}

class TelegramSendResult {
  final TelegramSendStatus status;
  final String? deliveredTo;
  final String? detail;

  const TelegramSendResult({
    required this.status,
    this.deliveredTo,
    this.detail,
  });

  bool get ok => status == TelegramSendStatus.sent;
}

class TelegramCheckResult {
  final bool ok;
  final bool registered;
  final String? display;
  final String? error;

  const TelegramCheckResult({
    required this.ok,
    this.registered = false,
    this.display,
    this.error,
  });
}

/// Sends official track metadata (cover URL + Spotify link) or generated lyric
/// card PNGs to the shared Flutify+ Telegram bot relay Worker.
///
/// No Telegram bot token is ever stored in the app. Users link their account by
/// sending `/start` to [botUsername] once and entering their `@username` (or
/// numeric chat ID) in Settings.
class TelegramSenderService {
  static const String defaultRelayBaseUrl =
      'https://flutify-telegram-bot.flutify-plus.workers.dev';
  static const String botUsername = 'LGUGIULWFHWKJFLBOT';

  static Uri get botLaunchUri => Uri.parse('https://t.me/$botUsername');

  final http.Client? _injectedClient;
  final String baseUrl;

  const TelegramSenderService({
    http.Client? client,
    this.baseUrl = defaultRelayBaseUrl,
  }) : _injectedClient = client;

  Future<T> _withClient<T>(Future<T> Function(http.Client client) fn) async {
    final injected = _injectedClient;
    if (injected != null) return fn(injected);
    final client = http.Client();
    try {
      return await fn(client);
    } finally {
      client.close();
    }
  }

  /// Checks whether [rawTarget] has started [botUsername] and is registered on
  /// the relay Worker.
  Future<TelegramCheckResult> checkTarget(String rawTarget) async {
    final norm = normalizeTelegramTarget(rawTarget);
    if (!_telegramTargetPattern.hasMatch(norm)) {
      return const TelegramCheckResult(
        ok: false,
        error: 'invalid_target',
      );
    }
    try {
      return await _withClient((client) async {
        final uri = Uri.parse(
          '$baseUrl/api/check',
        ).replace(queryParameters: {'target': norm});
        final response = await client
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 15));
        final decoded = _tryDecodeJson(response.body);
        if (response.statusCode == 200 && decoded?['ok'] == true) {
          return TelegramCheckResult(
            ok: true,
            registered: decoded?['registered'] == true,
            display: decoded?['display'] as String?,
          );
        }
        return TelegramCheckResult(
          ok: false,
          error: (decoded?['error'] as String?) ?? 'http_${response.statusCode}',
        );
      });
    } catch (_) {
      return const TelegramCheckResult(ok: false, error: 'network_error');
    }
  }

  /// Sends [track] (or [lyricCardPng] / [lyricsText] with the track caption
  /// and Spotify link button) to [rawTarget].
  Future<TelegramSendResult> sendTrack({
    required String rawTarget,
    required SpotifyTrack track,
    Uint8List? lyricCardPng,
    String? lyricsText,
  }) async {
    final trimmed = rawTarget.trim();
    if (trimmed.isEmpty) {
      return const TelegramSendResult(status: TelegramSendStatus.missingTarget);
    }
    final norm = normalizeTelegramTarget(trimmed);
    if (!_telegramTargetPattern.hasMatch(norm)) {
      return const TelegramSendResult(status: TelegramSendStatus.invalidTarget);
    }
    final share = ShareTarget.track(track);
    if (!share.isShareable) {
      return const TelegramSendResult(
        status: TelegramSendStatus.serverError,
        detail: 'not_shareable',
      );
    }

    final payload = <String, Object?>{
      'target': norm,
      'track': {
        'title': track.name,
        'artist': track.artistNames,
        'album': track.album?.name ?? '',
        'coverUrl': track.coverUrl,
        'spotifyUrl': share.webUrl,
      },
      if (lyricCardPng != null && lyricCardPng.isNotEmpty)
        'lyricCardPngBase64': base64Encode(lyricCardPng),
      if (lyricsText != null && lyricsText.trim().isNotEmpty)
        'lyricsText': lyricsText.trim(),
    };

    try {
      return await _withClient((client) async {
        final response = await client
            .post(
              Uri.parse('$baseUrl/api/send'),
              headers: const {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 25));
        final decoded = _tryDecodeJson(response.body);
        if (response.statusCode == 200 && decoded?['ok'] == true) {
          return TelegramSendResult(
            status: TelegramSendStatus.sent,
            deliveredTo: decoded?['deliveredTo'] as String?,
          );
        }
        final error = decoded?['error'] as String?;
        return switch (response.statusCode) {
          404 when error == 'not_registered' => const TelegramSendResult(
            status: TelegramSendStatus.notRegistered,
          ),
          403 when error == 'bot_blocked' => const TelegramSendResult(
            status: TelegramSendStatus.botBlocked,
          ),
          429 => const TelegramSendResult(
            status: TelegramSendStatus.rateLimited,
          ),
          400 when error == 'invalid_target' => const TelegramSendResult(
            status: TelegramSendStatus.invalidTarget,
          ),
          _ => TelegramSendResult(
            status: TelegramSendStatus.serverError,
            detail: error ?? 'http_${response.statusCode}',
          ),
        };
      });
    } catch (_) {
      return const TelegramSendResult(status: TelegramSendStatus.networkError);
    }
  }

  static Map<String, dynamic>? _tryDecodeJson(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}
