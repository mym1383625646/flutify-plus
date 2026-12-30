import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../l10n/l10n.dart';
import '../../../../models/lyrics.dart';
import '../../../../models/lyrics_query.dart';
import '../../../../models/track.dart';
import '../../../../providers/spotify_provider.dart';
import '../../../../services/telegram/telegram_sender_service.dart';
import '../../../widgets/toast/app_toast.dart';
import '../../../widgets/track_actions/telegram_send_action.dart';

Future<List<LyricLine>> _resolveLyricsLines(
  BuildContext context,
  SpotifyTrack track,
  List<LyricLine>? existing,
) async {
  if (existing != null && existing.isNotEmpty) return existing;
  SpotifyProvider? spotify;
  try {
    spotify = context.read<SpotifyProvider?>();
  } on ProviderNotFoundException {
    spotify = null;
  }
  if (spotify == null) return const [];
  try {
    final result = await spotify.fetchLyrics(LyricsQuery.fromTrack(track));
    return result?.lines ?? const [];
  } catch (_) {
    return const [];
  }
}

/// Copies the full lyrics of [track] to the clipboard and shows toast feedback.
Future<bool> copyFullLyricsWithFeedback(
  BuildContext context,
  SpotifyTrack track, {
  List<LyricLine>? lines,
}) async {
  final l10n = context.l10n;
  final resolved = await _resolveLyricsLines(context, track, lines);
  if (!context.mounted) return false;
  final formatted = formatFullLyricsForCopy(track, resolved);
  if (formatted.isEmpty) {
    AppToast.show(
      context,
      l10n.lyricCardNoLyrics,
      icon: Icons.lyrics_outlined,
      tone: ToastTone.warning,
    );
    return false;
  }
  await Clipboard.setData(ClipboardData(text: formatted));
  if (!context.mounted) return true;
  AppToast.show(
    context,
    l10n.lyricsCopied,
    icon: Icons.check_circle_outline_rounded,
    tone: ToastTone.success,
  );
  return true;
}

/// Sends the full lyrics text of [track] to the user's configured Telegram bot.
Future<bool> sendFullLyricsToTelegramWithFeedback(
  BuildContext context,
  SpotifyTrack track, {
  List<LyricLine>? lines,
}) async {
  final l10n = context.l10n;
  final resolved = await _resolveLyricsLines(context, track, lines);
  if (!context.mounted) return false;
  final body = joinLyricLines(resolved);
  if (body.isEmpty) {
    AppToast.show(
      context,
      l10n.lyricCardNoLyrics,
      icon: Icons.lyrics_outlined,
      tone: ToastTone.warning,
    );
    return false;
  }
  return sendTrackToTelegramWithFeedback(context, track, lyricsText: body);
}
