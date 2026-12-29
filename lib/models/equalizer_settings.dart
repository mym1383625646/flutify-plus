import 'package:flutter/foundation.dart';

enum EqualizerPreset {
  flat,
  bassBoost,
  vocal,
  rock,
  pop,
  electronic,
  classical,
  custom,
}

/// 5-band Equalizer & Bass Boost preferences (stored inside [AppPreferences]).
@immutable
class EqualizerSettings {
  static const int bandCount = 5;
  static const List<int> frequenciesHz = [60, 230, 910, 3600, 14000];
  static const List<String> bandLabels = ['60Hz', '230Hz', '910Hz', '3.6kHz', '14kHz'];
  static const double minGainDb = -12.0;
  static const double maxGainDb = 12.0;

  final bool enabled;
  final EqualizerPreset preset;

  /// Gains in dB for [frequenciesHz], always length [bandCount], clamped to
  /// [minGainDb]..[maxGainDb].
  final List<double> bands;

  /// Bass boost strength in `0.0..1.0`.
  final double bassBoost;

  const EqualizerSettings({
    this.enabled = false,
    this.preset = EqualizerPreset.flat,
    this.bands = const [0, 0, 0, 0, 0],
    this.bassBoost = 0.0,
  });

  static const EqualizerSettings defaults = EqualizerSettings();

  static List<double> bandsForPreset(EqualizerPreset preset) => switch (preset) {
    EqualizerPreset.flat => const [0, 0, 0, 0, 0],
    EqualizerPreset.bassBoost => const [6, 4, 0, 0, 1],
    EqualizerPreset.vocal => const [-2, 1, 5, 4, 1],
    EqualizerPreset.rock => const [5, 2, -1, 3, 5],
    EqualizerPreset.pop => const [-1, 3, 4, 2, -1],
    EqualizerPreset.electronic => const [6, 3, 0, 2, 5],
    EqualizerPreset.classical => const [4, 2, -2, 2, 4],
    EqualizerPreset.custom => const [0, 0, 0, 0, 0],
  };

  static double bassBoostForPreset(EqualizerPreset preset) => switch (preset) {
    EqualizerPreset.bassBoost => 0.7,
    EqualizerPreset.electronic => 0.45,
    EqualizerPreset.rock => 0.25,
    _ => 0.0,
  };

  static List<double> _normalizeBands(List<double> raw) {
    final result = List<double>.filled(bandCount, 0.0);
    for (var i = 0; i < bandCount && i < raw.length; i++) {
      final v = raw[i];
      result[i] = v.isFinite ? v.clamp(minGainDb, maxGainDb).toDouble() : 0.0;
    }
    return List.unmodifiable(result);
  }

  EqualizerSettings withPreset(EqualizerPreset next) {
    if (next == EqualizerPreset.custom) {
      return copyWith(preset: EqualizerPreset.custom);
    }
    return copyWith(
      preset: next,
      bands: bandsForPreset(next),
      bassBoost: bassBoostForPreset(next),
    );
  }

  EqualizerSettings withBand(int index, double gainDb) {
    final next = List<double>.of(_normalizeBands(bands));
    if (index >= 0 && index < bandCount) {
      next[index] = gainDb.clamp(minGainDb, maxGainDb).toDouble();
    }
    return copyWith(preset: EqualizerPreset.custom, bands: next);
  }

  EqualizerSettings copyWith({
    bool? enabled,
    EqualizerPreset? preset,
    List<double>? bands,
    double? bassBoost,
  }) => EqualizerSettings(
    enabled: enabled ?? this.enabled,
    preset: preset ?? this.preset,
    bands: bands == null ? this.bands : _normalizeBands(bands),
    bassBoost: bassBoost != null
        ? (bassBoost.isFinite ? bassBoost.clamp(0.0, 1.0).toDouble() : 0.0)
        : this.bassBoost,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'preset': preset.name,
    'bands': [for (final g in _normalizeBands(bands)) g],
    'bassBoost': bassBoost,
  };

  factory EqualizerSettings.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final presetName = raw['preset'];
    final preset = EqualizerPreset.values.firstWhere(
      (p) => p.name == presetName,
      orElse: () => EqualizerPreset.flat,
    );
    final rawBands = raw['bands'];
    final parsedBands = rawBands is List
        ? [
            for (final v in rawBands)
              v is num && v.isFinite ? v.toDouble() : 0.0,
          ]
        : bandsForPreset(preset);
    final rawBass = raw['bassBoost'];
    return EqualizerSettings(
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : false,
      preset: preset,
      bands: _normalizeBands(parsedBands),
      bassBoost: rawBass is num && rawBass.isFinite
          ? rawBass.toDouble().clamp(0.0, 1.0)
          : 0.0,
    );
  }

  bool get isAllZero {
    if (bassBoost > 0.001) return false;
    for (var i = 0; i < bandCount && i < bands.length; i++) {
      if (bands[i].abs() > 0.01) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is EqualizerSettings &&
      other.enabled == enabled &&
      other.preset == preset &&
      other.bassBoost == bassBoost &&
      listEquals(other.bands, bands);

  @override
  int get hashCode =>
      Object.hash(enabled, preset, bassBoost, Object.hashAll(bands));
}

/// Builds a libmpv `af` filter chain string for [settings] (used on Windows /
/// Linux via `just_audio_media_kit`). Returns empty string when disabled or
/// flat with zero bass boost.
String buildMpvAudioFilter(EqualizerSettings settings) {
  if (!settings.enabled || settings.isAllZero) return '';
  final filters = <String>[];
  for (var i = 0; i < EqualizerSettings.bandCount; i++) {
    final gain = i < settings.bands.length
        ? settings.bands[i].clamp(
            EqualizerSettings.minGainDb,
            EqualizerSettings.maxGainDb,
          )
        : 0.0;
    if (gain.abs() < 0.05) continue;
    final hz = EqualizerSettings.frequenciesHz[i];
    filters.add(
      'equalizer=f=$hz:t=q:w=1.2:g=${gain.toStringAsFixed(1)}',
    );
  }
  final bassDb = (settings.bassBoost.clamp(0.0, 1.0) * 10.0);
  if (bassDb >= 0.1) {
    filters.add('bass=g=${bassDb.toStringAsFixed(1)}:f=100');
  }
  if (filters.isEmpty) return '';
  return 'lavfi=[${filters.join(',')}]';
}
