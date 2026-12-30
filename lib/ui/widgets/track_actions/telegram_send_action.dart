import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../models/track.dart';
import '../../../providers/preferences_provider.dart';
import '../../../services/telegram/telegram_sender_service.dart';
import '../toast/app_toast.dart';

/// Sends [track] (and optional [lyricCardPng] or full [lyricsText]) to the
/// user's configured Telegram username/ID via the shared Flutify+ bot and
/// shows toast feedback.
Future<bool> sendTrackToTelegramWithFeedback(
  BuildContext context,
  SpotifyTrack track, {
  Uint8List? lyricCardPng,
  String? lyricsText,
}) async {
  final l10n = context.l10n;
  final target = context.read<PreferencesProvider?>()?.prefs.telegramTarget ?? '';
  if (target.trim().isEmpty) {
    AppToast.show(
      context,
      l10n.telegramNotConfigured,
      icon: Icons.send_rounded,
      tone: ToastTone.warning,
    );
    return false;
  }

  AppToast.show(
    context,
    l10n.telegramSending,
    icon: Icons.send_rounded,
  );

  final result = await const TelegramSenderService().sendTrack(
    rawTarget: target,
    track: track,
    lyricCardPng: lyricCardPng,
    lyricsText: lyricsText,
  );
  if (!context.mounted) return result.ok;

  switch (result.status) {
    case TelegramSendStatus.sent:
      final display =
          result.deliveredTo ?? formatTelegramTargetDisplay(target);
      AppToast.show(
        context,
        l10n.telegramSent(display),
        icon: Icons.check_circle_rounded,
        tone: ToastTone.success,
      );
    case TelegramSendStatus.missingTarget:
      AppToast.show(
        context,
        l10n.telegramNotConfigured,
        icon: Icons.send_rounded,
        tone: ToastTone.warning,
      );
    case TelegramSendStatus.invalidTarget:
      AppToast.show(
        context,
        l10n.settingsTelegramInvalid,
        icon: Icons.warning_amber_rounded,
        tone: ToastTone.warning,
      );
    case TelegramSendStatus.notRegistered:
      AppToast.show(
        context,
        l10n.settingsTelegramNotStarted(TelegramSenderService.botUsername),
        icon: Icons.warning_amber_rounded,
        tone: ToastTone.warning,
      );
    case TelegramSendStatus.botBlocked:
      AppToast.show(
        context,
        l10n.telegramBotBlocked(TelegramSenderService.botUsername),
        icon: Icons.block_rounded,
        tone: ToastTone.warning,
      );
    case TelegramSendStatus.rateLimited:
      AppToast.show(
        context,
        l10n.telegramRateLimited,
        icon: Icons.hourglass_top_rounded,
        tone: ToastTone.warning,
      );
    case TelegramSendStatus.networkError:
    case TelegramSendStatus.serverError:
      AppToast.show(
        context,
        l10n.telegramSendFailed,
        icon: Icons.error_outline_rounded,
        tone: ToastTone.error,
      );
  }
  return result.ok;
}
