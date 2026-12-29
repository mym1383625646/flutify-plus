import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import '../../models/equalizer_settings.dart';

/// Applies [EqualizerSettings] to the active platform audio backend:
/// - Android: `AudioEffectsPlugin` (`android.media.audiofx.Equalizer` & `BassBoost`)
/// - Windows / Linux: libmpv `af` filter chain via `JustAudioMediaKit`
class AudioEffectsService {
  AudioEffectsService._();

  static final AudioEffectsService instance = AudioEffectsService._();

  static const MethodChannel _channel = MethodChannel(
    'com.flutify/audio_effects',
  );

  bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isWindows || Platform.isLinux);

  Future<void> apply(EqualizerSettings settings) async {
    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<bool>('apply', {
          'enabled': settings.enabled,
          'bandsDb': settings.bands,
          'bassBoost': settings.bassBoost,
        });
      } on MissingPluginException {
        // Tests or unsupported hosts safely ignore.
      } on PlatformException {
        // Device denied global audio effects.
      }
      return;
    }
    if (Platform.isWindows || Platform.isLinux) {
      try {
        await JustAudioMediaKit.setAudioFilter(buildMpvAudioFilter(settings));
      } catch (_) {
        // Keep playback unaffected if libmpv refuses the filter.
      }
    }
  }

  Future<void> attachAndroidSession(int sessionId) async {
    if (kIsWeb || !Platform.isAndroid || sessionId <= 0) return;
    try {
      await _channel.invokeMethod<bool>('attachSession', {
        'sessionId': sessionId,
      });
    } on MissingPluginException {
      // Tests or unsupported hosts safely ignore.
    } on PlatformException {
      // Device denied audio effects for this session.
    }
  }

  Future<void> detachAndroidSession(int sessionId) async {
    if (kIsWeb || !Platform.isAndroid || sessionId <= 0) return;
    try {
      await _channel.invokeMethod<bool>('detachSession', {
        'sessionId': sessionId,
      });
    } on MissingPluginException {
      // Tests or unsupported hosts safely ignore.
    } on PlatformException {
      // Ignore cleanup errors.
    }
  }
}
