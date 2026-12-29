import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../models/equalizer_settings.dart';
import '../../../providers/preferences_provider.dart';
import '../../../theme/md3e_shapes.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_modal.dart';
import '../../widgets/app_switch.dart';
import '../../widgets/filter_pill.dart';

/// Display label for an [EqualizerPreset].
String equalizerPresetLabel(AppLocalizations l10n, EqualizerPreset preset) =>
    switch (preset) {
      EqualizerPreset.flat => l10n.eqPresetFlat,
      EqualizerPreset.bassBoost => l10n.eqPresetBassBoost,
      EqualizerPreset.vocal => l10n.eqPresetVocal,
      EqualizerPreset.rock => l10n.eqPresetRock,
      EqualizerPreset.pop => l10n.eqPresetPop,
      EqualizerPreset.electronic => l10n.eqPresetElectronic,
      EqualizerPreset.classical => l10n.eqPresetClassical,
      EqualizerPreset.custom => l10n.eqPresetCustom,
    };

/// 5-band Equalizer, Bass Boost, and Live Visualizer bottom sheet.
class EqualizerSheet extends StatelessWidget {
  const EqualizerSheet({super.key});

  static Future<void> show(BuildContext context) => showAppBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: false,
    builder: (_) => const EqualizerSheet(),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final prefsProvider = context.read<PreferencesProvider>();
    final (eq, visualizerOn) = context
        .select<PreferencesProvider, (EqualizerSettings, bool)>(
          (p) => (p.prefs.equalizer, p.prefs.visualizerEnabled),
        );

    void updateEq(EqualizerSettings next) {
      prefsProvider.update(prefsProvider.prefs.copyWith(equalizer: next));
    }

    return Material(
      color: scheme.surfaceContainerHigh,
      shape: const RoundedRectangleBorder(borderRadius: MD3EShapes.topSheet),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.eqTitle,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  AppButton.text(
                    onPressed: () => updateEq(
                      EqualizerSettings.defaults.copyWith(enabled: eq.enabled),
                    ),
                    child: Text(l10n.eqReset),
                  ),
                  AppSwitch(
                    value: eq.enabled,
                    onChanged: (v) => updateEq(eq.copyWith(enabled: v)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 38,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: EqualizerPreset.values.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final preset = EqualizerPreset.values[index];
                    return FilterPill(
                      label: equalizerPresetLabel(l10n, preset),
                      isSelected: eq.preset == preset,
                      onTap: () => updateEq(
                        eq.withPreset(preset).copyWith(enabled: true),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 20),
              Opacity(
                opacity: eq.enabled ? 1.0 : 0.48,
                child: IgnorePointer(
                  ignoring: !eq.enabled,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 210,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            for (var i = 0; i < EqualizerSettings.bandCount; i++)
                              Expanded(
                                child: _BandSlider(
                                  label: EqualizerSettings.bandLabels[i],
                                  gainDb: i < eq.bands.length ? eq.bands[i] : 0,
                                  onChanged: (v) => updateEq(eq.withBand(i, v)),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 20,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.eqBassBoost,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '${(eq.bassBoost * 100).round()}%',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: eq.bassBoost.clamp(0.0, 1.0),
                        min: 0.0,
                        max: 1.0,
                        divisions: 20,
                        onChanged: (v) => updateEq(eq.copyWith(bassBoost: v)),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.settingsVisualizer,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.settingsVisualizerSubtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  AppSwitch(
                    value: visualizerOn,
                    onChanged: (v) => prefsProvider.update(
                      prefsProvider.prefs.copyWith(visualizerEnabled: v),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BandSlider extends StatelessWidget {
  final String label;
  final double gainDb;
  final ValueChanged<double> onChanged;

  const _BandSlider({
    required this.label,
    required this.gainDb,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rounded = gainDb.round();
    final dbText = rounded > 0 ? '+$rounded' : '$rounded';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${dbText}dB',
          style: theme.textTheme.labelSmall?.copyWith(
            color: rounded == 0 ? scheme.onSurfaceVariant : scheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
        Expanded(
          child: RotatedBox(
            quarterTurns: 3,
            child: Slider(
              value: gainDb.clamp(
                EqualizerSettings.minGainDb,
                EqualizerSettings.maxGainDb,
              ),
              min: EqualizerSettings.minGainDb,
              max: EqualizerSettings.maxGainDb,
              divisions: 24,
              onChanged: onChanged,
            ),
          ),
        ),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
