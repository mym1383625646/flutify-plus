import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../l10n/l10n.dart';
import '../../../../providers/preferences_provider.dart';
import '../../../../services/telegram/telegram_sender_service.dart';
import '../../../widgets/app_button.dart';
import '../widgets/settings_section.dart';

enum _TelegramCheckState { idle, checking, connected, notStarted, invalid, error }

/// Settings section for linking a Telegram `@username` (or numeric chat ID) to
/// the shared Flutify+ Telegram bot without storing any bot token on device.
class TelegramSection extends StatefulWidget {
  const TelegramSection({super.key});

  @override
  State<TelegramSection> createState() => _TelegramSectionState();
}

class _TelegramSectionState extends State<TelegramSection> {
  late final TextEditingController _controller;
  final FocusNode _focus = FocusNode();
  _TelegramCheckState _checkState = _TelegramCheckState.idle;
  String _verifiedDisplay = '';

  @override
  void initState() {
    super.initState();
    final initial = context.read<PreferencesProvider>().prefs.telegramTarget;
    _controller = TextEditingController(text: initial);
    _focus.addListener(() {
      if (!_focus.hasFocus) _saveCurrent();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _saveCurrent() {
    final provider = context.read<PreferencesProvider>();
    final trimmed = _controller.text.trim();
    if (trimmed != provider.prefs.telegramTarget) {
      provider.update(provider.prefs.copyWith(telegramTarget: trimmed));
    }
  }

  Future<void> _openBot() async {
    await launchUrl(
      TelegramSenderService.botLaunchUri,
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _verify() async {
    _saveCurrent();
    final raw = _controller.text.trim();
    if (!isValidTelegramTarget(raw)) {
      setState(() {
        _checkState = _TelegramCheckState.invalid;
        _verifiedDisplay = '';
      });
      return;
    }
    setState(() {
      _checkState = _TelegramCheckState.checking;
      _verifiedDisplay = '';
    });
    final res = await const TelegramSenderService().checkTarget(raw);
    if (!mounted) return;
    setState(() {
      if (!res.ok) {
        _checkState = res.error == 'invalid_target'
            ? _TelegramCheckState.invalid
            : _TelegramCheckState.error;
      } else if (res.registered) {
        _checkState = _TelegramCheckState.connected;
        _verifiedDisplay =
            res.display ?? formatTelegramTargetDisplay(raw);
      } else {
        _checkState = _TelegramCheckState.notStarted;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    const botUsername = TelegramSenderService.botUsername;

    final statusWidget = switch (_checkState) {
      _TelegramCheckState.idle => null,
      _TelegramCheckState.checking => null,
      _TelegramCheckState.connected => _StatusLine(
        icon: Icons.check_circle_rounded,
        color: Colors.green,
        text: l10n.settingsTelegramConnected(_verifiedDisplay),
      ),
      _TelegramCheckState.notStarted => _StatusLine(
        icon: Icons.warning_amber_rounded,
        color: colorScheme.tertiary,
        text: l10n.settingsTelegramNotStarted(botUsername),
      ),
      _TelegramCheckState.invalid => _StatusLine(
        icon: Icons.error_outline_rounded,
        color: colorScheme.error,
        text: l10n.settingsTelegramInvalid,
      ),
      _TelegramCheckState.error => _StatusLine(
        icon: Icons.error_outline_rounded,
        color: colorScheme.error,
        text: l10n.telegramSendFailed,
      ),
    };

    return SettingsSection(
      title: l10n.settingsTelegramSection,
      footer: l10n.settingsTelegramFooter(botUsername),
      children: [
        SettingsTile(
          title: l10n.settingsTelegramTarget,
          subtitle: l10n.settingsTelegramTargetSubtitle(botUsername),
          below: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _controller,
                focusNode: _focus,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: l10n.settingsTelegramTargetHint,
                  isDense: true,
                  filled: true,
                  fillColor: colorScheme.surfaceContainerHighest,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                  prefixIcon: const Icon(Icons.alternate_email_rounded, size: 18),
                  suffixIcon: _controller.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _controller.clear();
                            _saveCurrent();
                            setState(() {
                              _checkState = _TelegramCheckState.idle;
                              _verifiedDisplay = '';
                            });
                          },
                        ),
                ),
                inputFormatters: [LengthLimitingTextInputFormatter(80)],
                onChanged: (_) {
                  if (_checkState != _TelegramCheckState.idle) {
                    setState(() => _checkState = _TelegramCheckState.idle);
                  } else {
                    setState(() {});
                  }
                },
                onSubmitted: (_) {
                  _saveCurrent();
                  unawaited(_verify());
                },
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppButton.outlined(
                    onPressed: () => unawaited(_openBot()),
                    child: Text(l10n.settingsTelegramOpenBot),
                  ),
                  AppButton.filled(
                    onPressed: _checkState == _TelegramCheckState.checking
                        ? null
                        : () => unawaited(_verify()),
                    child: _checkState == _TelegramCheckState.checking
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(l10n.settingsTelegramVerify),
                  ),
                ],
              ),
              if (statusWidget != null) ...[
                const SizedBox(height: 10),
                statusWidget,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;

  const _StatusLine({
    required this.icon,
    required this.color,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}
