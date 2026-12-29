import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../l10n/l10n.dart';
import '../../../../models/app_preferences.dart';
import '../../../../models/equalizer_settings.dart';
import '../../../../models/playback_state.dart' show SpotifyRepeatMode;
import '../../../../providers/downloads_provider.dart';
import '../../../../providers/playback_provider.dart';
import '../../../../providers/preferences_provider.dart';
import '../../../../services/auth/playplay_desktop_auth_service.dart';
import '../../../../services/protocol/playplay_track_audio_source.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_modal.dart';
import '../../../widgets/flutify_dialog.dart';
import '../../../widgets/toast/app_toast.dart';
import '../../auth/playplay_auth_screen.dart';
import '../../player/equalizer_sheet.dart';
import '../widgets/settings_menu_field.dart';
import '../widgets/settings_section.dart';
import '../widgets/settings_slider_tile.dart';

/// Playback: auto-pause after several tracks in a row fail to play (on by
/// default), smart previous, volume normalization, overall gain, crossfade
/// between tracks.
///
/// All of these apply only to local playback; when controlling another device
/// (Spotify Connect), that device's own settings decide.
class PlaybackSection extends StatelessWidget {
  const PlaybackSection({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final playback = context.read<PlaybackProvider>();
    final preferences = context.read<PreferencesProvider>();
    final canvasEnabled = context.select<PreferencesProvider, bool>(
      (p) => p.prefs.canvasEnabled,
    );
    final appleMusicArtistMedia = context.select<PreferencesProvider, bool>(
      (p) => p.prefs.appleMusicArtistMedia,
    );
    final useDesktopPlayPlayApi = context.select<PreferencesProvider, bool>(
      (p) => p.prefs.useDesktopPlayPlayApi,
    );
    final stopPlaybackOnAppClose = context.select<PreferencesProvider, bool>(
      (p) => p.prefs.stopPlaybackOnAppClose,
    );
    final smartShuffleInterval = context.select<PreferencesProvider, int>(
      (p) => p.prefs.smartShuffleInterval,
    );
    final offlineMode = context.select<PreferencesProvider, bool>(
      (p) => p.prefs.offlineMode,
    );
    final downloadWifiOnly = context.select<PreferencesProvider, bool>(
      (p) => p.prefs.downloadOnWifiOnly,
    );
    final eqSettings = context.select<PreferencesProvider, EqualizerSettings>(
      (p) => p.prefs.equalizer,
    );
    final visualizerEnabled = context.select<PreferencesProvider, bool>(
      (p) => p.prefs.visualizerEnabled,
    );
    final playPlayAuth = context.read<PlayPlayDesktopAuthService?>();
    final audioLoader = playback.audioLoader;
    final playPlaySource = audioLoader is PlayPlayTrackAudioSource
        ? audioLoader
        : null;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final (
      autoplay,
      pauseAfterFailures,
      smartPrevious,
      normalize,
      gainEnabled,
      gainDb,
      fadeSeconds,
    ) = context
        .select<PlaybackProvider, (bool, bool, bool, bool, bool, int, int)>(
          (p) => (
            p.autoplay,
            p.pauseAfterFailures,
            p.smartPrevious,
            p.normalizeVolume,
            p.volumeGainEnabled,
            p.volumeGainDb,
            p.fadeSeconds,
          ),
        );

    return SettingsSection(
      title: l10n.settingsPlaybackSection,
      children: [
        SettingsSwitchTile(
          title: isZh
              ? '使用 Desktop API (PlayPlay v5) 播放'
              : 'Use Desktop API (PlayPlay v5) playback',
          subtitle: isZh
              ? '默认使用 WebView (EME) 播放。开启后绕过 WebView2/Widevine，使用本机纯 Rust 解密 Ogg 原生播放（存在封号风险）。'
              : 'Defaults to WebView (EME). When enabled, bypasses WebView2/Widevine with native Rust PlayPlay v5 Ogg decryption (account ban risk).',
          value: useDesktopPlayPlayApi,
          onChanged: (v) async {
            if (!v) {
              preferences.update(
                preferences.prefs.copyWith(useDesktopPlayPlayApi: false),
              );
              return;
            }
            final confirmed = await DesktopApiRiskDialog.show(
              context,
              isZh: isZh,
            );
            if (confirmed == true && context.mounted) {
              preferences.update(
                preferences.prefs.copyWith(useDesktopPlayPlayApi: true),
              );
              if (playPlayAuth != null && !playPlayAuth.hasDesktopCredentials) {
                final ok = await PlayPlayAuthScreen.open(context);
                if (!context.mounted) return;
                final err = playPlayAuth.lastAuthError;
                AppToast.show(
                  context,
                  ok
                      ? (isZh
                            ? 'Desktop PlayPlay 授权成功'
                            : 'Desktop PlayPlay authorized!')
                      : (err != null && err.isNotEmpty
                            ? (isZh
                                  ? '授权失败：$err'
                                  : 'Authorization failed: $err')
                            : (isZh
                                  ? '授权未完成，请重试'
                                  : 'Authorization was not completed')),
                  icon: ok
                      ? Icons.verified_rounded
                      : Icons.warning_amber_rounded,
                  tone: ok ? ToastTone.success : ToastTone.warning,
                );
              }
            }
          },
        ),
        if (useDesktopPlayPlayApi && playPlayAuth != null)
          PlayPlayStatusTile(
            auth: playPlayAuth,
            source: playPlaySource,
            isZh: isZh,
          ),
        const AudioQualityTile(),
        if (!kIsWeb && Platform.isAndroid)
          SettingsSwitchTile(
            title: isZh
                ? '关闭应用时停止播放'
                : 'Stop playback when app is closed',
            subtitle: isZh
                ? '从最近任务划掉应用时停止播放并清除通知；按主屏幕键切到后台仍会继续播放。'
                : 'Pause music and dismiss the notification when swiped away from Recents. Minimizing with Home still plays in the background.',
            value: stopPlaybackOnAppClose,
            onChanged: (v) => preferences.update(
              preferences.prefs.copyWith(stopPlaybackOnAppClose: v),
            ),
          ),
        SettingsSwitchTile(
          title: l10n.settingsCanvas,
          subtitle: l10n.settingsCanvasSubtitle,
          value: canvasEnabled,
          onChanged: (v) =>
              preferences.update(preferences.prefs.copyWith(canvasEnabled: v)),
        ),
        SettingsSwitchTile(
          title: l10n.settingsAppleMusicArtist,
          subtitle: l10n.settingsAppleMusicArtistSubtitle,
          value: appleMusicArtistMedia,
          onChanged: (v) => preferences.update(
            preferences.prefs.copyWith(appleMusicArtistMedia: v),
          ),
        ),
        const DefaultRepeatTile(),
        SettingsSwitchTile(
          title: l10n.settingsAutoplay,
          subtitle: l10n.settingsAutoplaySubtitle,
          value: autoplay,
          onChanged: playback.setAutoplay,
        ),
        SettingsSwitchTile(
          title: l10n.settingsOfflineMode,
          subtitle: l10n.settingsOfflineModeSubtitle,
          value: offlineMode,
          onChanged: (v) {
            preferences.update(preferences.prefs.copyWith(offlineMode: v));
            playback.setOfflineMode(v);
            context.read<DownloadsProvider?>()?.setOfflineMode(v);
          },
        ),
        SettingsSwitchTile(
          title: l10n.settingsDownloadWifiOnly,
          subtitle: l10n.settingsDownloadWifiOnlySubtitle,
          value: downloadWifiOnly,
          onChanged: (v) {
            preferences.update(
              preferences.prefs.copyWith(downloadOnWifiOnly: v),
            );
            context.read<DownloadsProvider?>()?.setDownloadOnWifiOnly(v);
          },
        ),
        SettingsTile(
          title: l10n.eqTitle,
          subtitle: eqSettings.enabled
              ? l10n.eqSubtitleActive(equalizerPresetLabel(l10n, eqSettings.preset))
              : l10n.eqSubtitleOff,
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => EqualizerSheet.show(context),
        ),
        SettingsSwitchTile(
          title: l10n.settingsVisualizer,
          subtitle: l10n.settingsVisualizerSubtitle,
          value: visualizerEnabled,
          onChanged: (v) => preferences.update(
            preferences.prefs.copyWith(visualizerEnabled: v),
          ),
        ),
        SettingsTile(
          title: l10n.settingsSmartShuffleInterval,
          subtitle: l10n.settingsSmartShuffleIntervalSubtitle,
          below: SettingsMenuField<int>(
            semanticLabel: l10n.settingsSmartShuffleInterval,
            icon: Icons.auto_awesome,
            value: smartShuffleInterval,
            options: [
              for (final count in AppPreferences.smartShuffleIntervalOptions)
                SettingsMenuOption(
                  value: count,
                  label: l10n.settingsSmartShuffleEveryN(count),
                ),
            ],
            onChanged: (v) {
              preferences.update(
                preferences.prefs.copyWith(smartShuffleInterval: v),
              );
              playback.setSmartShuffleInterval(v);
            },
          ),
        ),
        SettingsSwitchTile(
          title: l10n.settingsSmartPrevious,
          subtitle: l10n.settingsSmartPreviousSubtitle,
          value: smartPrevious,
          onChanged: playback.setSmartPrevious,
        ),
        SettingsSwitchTile(
          title: l10n.settingsPauseAfterFailures,
          subtitle: l10n.settingsPauseAfterFailuresSubtitle(
            PlaybackProvider.failureLimit,
          ),
          value: pauseAfterFailures,
          onChanged: playback.setPauseAfterFailures,
        ),
        SettingsSwitchTile(
          title: l10n.settingsNormalize,
          subtitle: l10n.settingsNormalizeSubtitle,
          value: normalize,
          onChanged: playback.setNormalizeVolume,
        ),
        SettingsSwitchTile(
          title: l10n.settingsVolumeGain,
          subtitle: l10n.settingsVolumeGainSubtitle,
          value: gainEnabled,
          onChanged: playback.setVolumeGainEnabled,
        ),
        if (gainEnabled)
          SettingsSliderTile(
            title: l10n.settingsVolumeGainAmount,
            value: gainDb.toDouble(),
            min: PlaybackProvider.minVolumeGainDb.toDouble(),
            max: PlaybackProvider.maxVolumeGainDb.toDouble(),
            divisions:
                PlaybackProvider.maxVolumeGainDb -
                PlaybackProvider.minVolumeGainDb,
            labelOf: (v) => l10n.settingsDecibels(_signedDb(v.round())),
            // Heard while dragging, so the level can be picked by ear
            onPreview: (v) {
              if (v != null) {
                playback.setVolumeGainDb(v.round(), persist: false);
              }
            },
            onChanged: (v) => playback.setVolumeGainDb(v.round()),
          ),
        SettingsSliderTile(
          title: l10n.settingsFade,
          subtitle: l10n.settingsFadeSubtitle,
          value: fadeSeconds.toDouble(),
          max: PlaybackProvider.maxFadeSeconds.toDouble(),
          divisions: PlaybackProvider.maxFadeSeconds,
          labelOf: (v) => v.round() == 0
              ? l10n.settingsOff
              : l10n.settingsSeconds(v.round()),
          onChanged: (v) => playback.setFadeSeconds(v.round()),
        ),
      ],
    );
  }
}

/// Minus sign instead of a hyphen, as wide as a digit, so the label doesn't
/// shift while dragging.
String _signedDb(int db) => db < 0 ? '\u2212${-db}' : '$db';

/// "Audio quality": shared by Settings → Playback and Onboarding.
class AudioQualityTile extends StatelessWidget {
  const AudioQualityTile({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final preferences = context.read<PreferencesProvider>();
    final quality = context.select<PreferencesProvider, AudioQuality>(
      (p) => p.prefs.audioQuality,
    );
    return SettingsTile(
      title: l10n.settingsAudioQuality,
      subtitle: l10n.settingsAudioQualitySubtitle,
      below: SettingsMenuField<AudioQuality>(
        semanticLabel: l10n.settingsAudioQuality,
        icon: Icons.high_quality_rounded,
        value: quality,
        options: [
          SettingsMenuOption(
            value: AudioQuality.veryHigh,
            label: l10n.audioQualityVeryHigh,
          ),
          SettingsMenuOption(
            value: AudioQuality.high,
            label: l10n.audioQualityHigh,
          ),
          SettingsMenuOption(
            value: AudioQuality.normal,
            label: l10n.audioQualityNormal,
          ),
        ],
        onChanged: (v) =>
            preferences.update(preferences.prefs.copyWith(audioQuality: v)),
      ),
    );
  }
}

/// "Default repeat mode": shared by the settings page and onboarding.
class DefaultRepeatTile extends StatelessWidget {
  const DefaultRepeatTile({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final playback = context.read<PlaybackProvider>();
    final preferences = context.read<PreferencesProvider>();
    final defaultRepeat = context
        .select<PreferencesProvider, SpotifyRepeatMode>(
          (p) => p.prefs.defaultRepeatMode,
        );
    return SettingsTile(
      title: l10n.settingsDefaultRepeat,
      subtitle: l10n.settingsDefaultRepeatSubtitle,
      below: SettingsMenuField<SpotifyRepeatMode>(
        semanticLabel: l10n.settingsDefaultRepeat,
        icon: Icons.repeat_rounded,
        value: defaultRepeat,
        options: [
          SettingsMenuOption(
            value: SpotifyRepeatMode.off,
            label: l10n.settingsRepeatOff,
          ),
          SettingsMenuOption(
            value: SpotifyRepeatMode.context,
            label: l10n.settingsRepeatList,
          ),
          SettingsMenuOption(
            value: SpotifyRepeatMode.track,
            label: l10n.settingsRepeatTrack,
          ),
        ],
        // Besides saving it, hand it to the player right away: the player is
        // what actually holds the repeat mode. Otherwise the user wouldn't see
        // the effect of their choice in settings until the next launch (or even
        // the next playlist).
        onChanged: (v) {
          preferences.update(preferences.prefs.copyWith(defaultRepeatMode: v));
          playback.updateDefaultRepeatMode(v);
        },
      ),
    );
  }
}

/// Risk confirmation dialog shown before enabling Desktop API (PlayPlay v5).
/// The confirm button stays disabled until the user explicitly ticks the
/// ban-risk acknowledgment checkbox.
class DesktopApiRiskDialog extends StatefulWidget {
  final bool isZh;

  const DesktopApiRiskDialog({super.key, required this.isZh});

  static Future<bool?> show(BuildContext context, {required bool isZh}) {
    return showAppDialog<bool>(
      context: context,
      builder: (_) => DesktopApiRiskDialog(isZh: isZh),
    );
  }

  @override
  State<DesktopApiRiskDialog> createState() => _DesktopApiRiskDialogState();
}

class _DesktopApiRiskDialogState extends State<DesktopApiRiskDialog> {
  bool _accepted = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isZh = widget.isZh;

    return FlutifyDialog(
      title: isZh ? '切换到 Desktop API 风险提示' : 'Desktop API Risk Warning',
      content: Material(
        type: MaterialType.transparency,
        child: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colorScheme.error.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: colorScheme.error,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isZh
                              ? 'Desktop API (PlayPlay v5) 属于非官方协议调用方式，可能违反 Spotify 服务条款，存在账号受限、冻结或永久封禁（封号）的风险。\n\n建议优先使用默认 WebView (EME) 模式，或仅在备用小号上启用此功能。'
                              : 'Desktop API (PlayPlay v5) uses unofficial protocol calls that may violate Spotify Terms of Service and carries a risk of account restriction, suspension, or permanent ban.\n\nUsing the default WebView (EME) mode or a secondary account is strongly recommended.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurface,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _accepted = !_accepted),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Checkbox(
                          value: _accepted,
                          onChanged: (v) =>
                              setState(() => _accepted = v ?? false),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            isZh
                                ? '我已知晓并自愿承担使用 Desktop API 可能带来的封号风险'
                                : 'I understand and accept the risk of account suspension or ban',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        AppButton.text(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.commonCancel),
        ),
        AppButton.filled(
          enabled: _accepted,
          onPressed: _accepted ? () => Navigator.pop(context, true) : null,
          child: Text(isZh ? '确认切换' : 'Confirm Switch'),
        ),
      ],
    );
  }
}

/// Shows live PlayPlay authorization status and provides 1-tap OAuth2 PKCE +
/// DPoP authorization reusing existing WebView cookies.
class PlayPlayStatusTile extends StatefulWidget {
  final PlayPlayDesktopAuthService auth;
  final PlayPlayTrackAudioSource? source;
  final bool isZh;

  const PlayPlayStatusTile({
    super.key,
    required this.auth,
    required this.source,
    required this.isZh,
  });

  @override
  State<PlayPlayStatusTile> createState() => _PlayPlayStatusTileState();
}

class _PlayPlayStatusTileState extends State<PlayPlayStatusTile> {
  Future<void> _openAuth(BuildContext context, {bool force = false}) async {
    final ok = await PlayPlayAuthScreen.open(context, force: force);
    if (!context.mounted) return;
    setState(() {});
    final err = widget.auth.lastAuthError;
    AppToast.show(
      context,
      ok
          ? (widget.isZh
                ? 'Desktop PlayPlay 授权成功'
                : 'Desktop PlayPlay authorized!')
          : (err != null && err.isNotEmpty
                ? (widget.isZh ? '授权失败：$err' : 'Authorization failed: $err')
                : (widget.isZh
                      ? '授权未完成，请重试'
                      : 'Authorization was not completed')),
      icon: ok ? Icons.verified_rounded : Icons.warning_amber_rounded,
      tone: ok ? ToastTone.success : ToastTone.warning,
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = Listenable.merge([
      widget.auth.credentialsVersion,
      if (widget.source != null) widget.source!.lastFailureNotifier,
    ]);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final colorScheme = Theme.of(context).colorScheme;
        final authorized = widget.auth.hasDesktopCredentials;
        final lastError =
            widget.source?.lastFailure ?? widget.auth.lastAuthError;
        final hasError = lastError != null && lastError.isNotEmpty;
        final title = widget.isZh
            ? (authorized ? 'Desktop PlayPlay 已授权' : '需要授权 Desktop PlayPlay')
            : (authorized
                  ? 'Desktop PlayPlay authorized'
                  : 'Authorize Desktop PlayPlay');
        final subtitle = authorized
            ? (hasError
                  ? (widget.isZh
                        ? '上次播放错误：$lastError（点击重新授权）'
                        : 'Last error: $lastError (tap to re-authorize)')
                  : (widget.isZh
                        ? '播放的歌曲会自动缓存为 .ogg 并支持离线下载。点击可重新授权。'
                        : 'Tracks played now cache as .ogg for offline play & downloads. Tap to manage or re-authorize.'))
            : (hasError
                  ? (widget.isZh
                        ? '授权错误：$lastError（点击重试授权）'
                        : 'Auth error: $lastError (tap to authorize)')
                  : (widget.isZh
                        ? '未完成授权时会回退到 Widevine（无法离线缓存）。点击一键授权。'
                        : 'Not authorized yet (falling back to Widevine, no offline cache). Tap to authorize.'));

        return SettingsTile(
          title: title,
          subtitle: subtitle,
          trailing: Icon(
            authorized && !hasError
                ? Icons.verified_rounded
                : hasError
                ? Icons.error_outline_rounded
                : Icons.login_rounded,
            color: authorized && !hasError
                ? colorScheme.primary
                : colorScheme.error,
          ),
          onTap: () async {
            if (!authorized) {
              await _openAuth(context);
              return;
            }
            if (hasError) {
              await _openAuth(context, force: true);
              return;
            }
            final l10n = context.l10n;
            final reauth = await showAppDialog<bool>(
              context: context,
              builder: (dialogContext) => FlutifyDialog(
                title: title,
                content: Material(
                  type: MaterialType.transparency,
                  child: Text(
                    widget.isZh
                        ? 'Desktop PlayPlay 当前已就绪。如果缓存或下载遇到异常，可以重新授权。'
                        : 'Desktop PlayPlay is active and ready. If caching or downloads stop working, you can re-authorize without signing out of Spotify.',
                  ),
                ),
                actions: [
                  AppButton.text(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: Text(l10n.commonClose),
                  ),
                  AppButton.filled(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: Text(l10n.downloadsReauthorizePlayPlay),
                  ),
                ],
              ),
            );
            if (reauth == true && context.mounted) {
              await _openAuth(context, force: true);
            }
          },
        );
      },
    );
  }
}
