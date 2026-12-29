import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../models/equalizer_settings.dart';
import '../../../providers/preferences_provider.dart';
import '../../../services/audio/audio_effects_service.dart';
import '../../../theme/flutify_tokens.dart';
import '../../../theme/md3e_shapes.dart';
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

const List<String> _compactBandLabels = ['60', '230', '910', '3.6k', '14k'];

/// 5-band Equalizer, Bass Boost, and Live Visualizer bottom sheet styled
/// natively for both MD3E and Hyper Glass themes.
class EqualizerSheet extends StatefulWidget {
  const EqualizerSheet({super.key});

  static Future<void> show(BuildContext context) => showAppBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const EqualizerSheet(),
  );

  @override
  State<EqualizerSheet> createState() => _EqualizerSheetState();
}

class _EqualizerSheetState extends State<EqualizerSheet> {
  EqualizerSettings? _draft;

  void _preview(EqualizerSettings next) {
    setState(() => _draft = next);
    unawaited(AudioEffectsService.instance.apply(next));
  }

  void _commit(PreferencesProvider prefsProvider, EqualizerSettings next) {
    setState(() => _draft = null);
    prefsProvider.update(prefsProvider.prefs.copyWith(equalizer: next));
  }

  BoxDecoration _cardDecoration(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.tokens;
    final isDark = theme.brightness == Brightness.dark;
    return BoxDecoration(
      color: tokens.hyperMaterial
          ? scheme.onSurface.withValues(alpha: isDark ? 0.075 : 0.05)
          : scheme.surfaceContainerHighest.withValues(alpha: 0.52),
      borderRadius: tokens.radius(MD3EShapes.radiusLarge),
      border: Border.all(
        color: scheme.outlineVariant.withValues(alpha: isDark ? 0.24 : 0.34),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.tokens;
    final prefsProvider = context.read<PreferencesProvider>();
    final (savedEq, visualizerOn) = context
        .select<PreferencesProvider, (EqualizerSettings, bool)>(
          (p) => (p.prefs.equalizer, p.prefs.visualizerEnabled),
        );
    final eq = _draft ?? savedEq;
    final canReset = !eq.isAllZero || eq.preset != EqualizerPreset.flat;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: tokens.accent.withValues(alpha: 0.14),
                    borderRadius: tokens.radius(12),
                  ),
                  child: Icon(
                    Icons.equalizer_rounded,
                    color: tokens.accent,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.eqTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.eqReset,
                  icon: const Icon(Icons.restart_alt_rounded, size: 22),
                  onPressed: canReset
                      ? () => _commit(
                          prefsProvider,
                          EqualizerSettings.defaults.copyWith(
                            enabled: eq.enabled,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 2),
                AppSwitch(
                  value: eq.enabled,
                  onChanged: (v) =>
                      _commit(prefsProvider, eq.copyWith(enabled: v)),
                ),
              ],
            ),
            const SizedBox(height: 14),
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
                    onTap: () => _commit(
                      prefsProvider,
                      eq.withPreset(preset).copyWith(enabled: true),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            AnimatedOpacity(
              duration: context.motion(const Duration(milliseconds: 180)),
              opacity: eq.enabled ? 1.0 : 0.45,
              child: IgnorePointer(
                ignoring: !eq.enabled,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
                      decoration: _cardDecoration(context),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: 72,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: _EqResponseCurve(
                                bands: eq.bands,
                                accent: tokens.accent,
                                gridColor: scheme.outlineVariant.withValues(
                                  alpha: 0.42,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 172,
                            child: Row(
                              children: [
                                for (
                                  var i = 0;
                                  i < EqualizerSettings.bandCount;
                                  i++
                                )
                                  Expanded(
                                    child: _EqBandFader(
                                      label: _compactBandLabels[i],
                                      gainDb: i < eq.bands.length
                                          ? eq.bands[i]
                                          : 0,
                                      accent: tokens.accent,
                                      thumbCore: tokens.onAccent,
                                      trackWidth: tokens.hyperMaterial
                                          ? 14
                                          : 10,
                                      onChanged: (v) =>
                                          _preview(eq.withBand(i, v)),
                                      onChangeEnd: (v) => _commit(
                                        prefsProvider,
                                        eq.withBand(i, v),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                      decoration: _cardDecoration(context),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.speaker_rounded,
                                size: 20,
                                color: tokens.accent,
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
                                  color: eq.bassBoost > 0.005
                                      ? tokens.accent
                                      : scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (tokens.hyperMaterial)
                            _HyperCapsuleSlider(
                              value: eq.bassBoost.clamp(0.0, 1.0),
                              accent: tokens.accent,
                              trackColor: scheme.onSurface.withValues(
                                alpha: 0.12,
                              ),
                              onChanged: (v) =>
                                  _preview(eq.copyWith(bassBoost: v)),
                              onChangeEnd: (v) => _commit(
                                prefsProvider,
                                eq.copyWith(bassBoost: v),
                              ),
                            )
                          else
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: tokens.accent,
                                thumbColor: tokens.accent,
                                inactiveTrackColor: scheme.onSurface.withValues(
                                  alpha: 0.14,
                                ),
                                tickMarkShape: SliderTickMarkShape.noTickMark,
                                showValueIndicator: ShowValueIndicator.never,
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 16,
                                ),
                              ),
                              child: Slider(
                                value: eq.bassBoost.clamp(0.0, 1.0),
                                min: 0.0,
                                max: 1.0,
                                onChanged: (v) =>
                                    _preview(eq.copyWith(bassBoost: v)),
                                onChangeEnd: (v) => _commit(
                                  prefsProvider,
                                  eq.copyWith(bassBoost: v),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: _cardDecoration(context),
              child: Row(
                children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 20,
                    color: visualizerOn
                        ? tokens.accent
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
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
            ),
          ],
        ),
      ),
    );
  }
}

class _EqResponseCurve extends StatelessWidget {
  final List<double> bands;
  final Color accent;
  final Color gridColor;

  const _EqResponseCurve({
    required this.bands,
    required this.accent,
    required this.gridColor,
  });

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _EqResponseCurvePainter(
      bands: bands,
      accent: accent,
      gridColor: gridColor,
    ),
    child: const SizedBox.expand(),
  );
}

class _EqResponseCurvePainter extends CustomPainter {
  final List<double> bands;
  final Color accent;
  final Color gridColor;

  const _EqResponseCurvePainter({
    required this.bands,
    required this.accent,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const padV = 10.0;
    final usableH = h - padV * 2;
    final midY = h / 2;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final y in [padV, midY, h - padV]) {
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);
    }

    const count = EqualizerSettings.bandCount;
    final points = <Offset>[];
    for (var i = 0; i < count; i++) {
      final gain = i < bands.length
          ? bands[i].clamp(
              EqualizerSettings.minGainDb,
              EqualizerSettings.maxGainDb,
            )
          : 0.0;
      final t = (gain - EqualizerSettings.minGainDb) /
          (EqualizerSettings.maxGainDb - EqualizerSettings.minGainDb);
      final x = count == 1 ? w / 2 : (i / (count - 1)) * w;
      final y = (h - padV) - t * usableH;
      points.add(Offset(x, y));
    }

    final curve = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final cx = (p0.dx + p1.dx) / 2;
      curve.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }

    final fill = Path.from(curve)
      ..lineTo(points.last.dx, midY)
      ..lineTo(points.first.dx, midY)
      ..close();
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accent.withValues(alpha: 0.28),
          accent.withValues(alpha: 0.04),
          accent.withValues(alpha: 0.22),
        ],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawPath(fill, fillPaint);

    final strokePaint = Paint()
      ..color = accent
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(curve, strokePaint);

    final haloPaint = Paint()..color = accent.withValues(alpha: 0.22);
    final dotPaint = Paint()..color = accent;
    for (final pt in points) {
      canvas.drawCircle(pt, 7, haloPaint);
      canvas.drawCircle(pt, 3.6, dotPaint);
    }
  }

  @override
  bool shouldRepaint(_EqResponseCurvePainter oldDelegate) =>
      oldDelegate.accent != accent ||
      oldDelegate.gridColor != gridColor ||
      !_sameBands(oldDelegate.bands, bands);

  static bool _sameBands(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 0.001) return false;
    }
    return true;
  }
}

class _EqBandFader extends StatelessWidget {
  final String label;
  final double gainDb;
  final Color accent;
  final Color thumbCore;
  final double trackWidth;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _EqBandFader({
    required this.label,
    required this.gainDb,
    required this.accent,
    required this.thumbCore,
    required this.trackWidth,
    required this.onChanged,
    required this.onChangeEnd,
  });

  double _valueAt(double dy, double height) {
    const thumbRadius = 9.0;
    final usable = math.max(1.0, height - thumbRadius * 2);
    final t = ((dy - thumbRadius) / usable).clamp(0.0, 1.0);
    final raw =
        EqualizerSettings.maxGainDb -
        t * (EqualizerSettings.maxGainDb - EqualizerSettings.minGainDb);
    return (raw * 2).round() / 2.0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final clamped = gainDb.clamp(
      EqualizerSettings.minGainDb,
      EqualizerSettings.maxGainDb,
    );
    final rounded = clamped.round();
    final dbText = rounded > 0 ? '+$rounded' : '$rounded';
    final isActive = clamped.abs() > 0.25;

    return Column(
      children: [
        Text(
          dbText,
          style: theme.textTheme.labelSmall?.copyWith(
            color: isActive ? accent : scheme.onSurfaceVariant,
            fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final height = constraints.maxHeight;
              const thumbSize = 18.0;
              const thumbRadius = thumbSize / 2;
              final usable = math.max(1.0, height - thumbSize);
              final midY = height / 2;
              final t =
                  (EqualizerSettings.maxGainDb - clamped) /
                  (EqualizerSettings.maxGainDb - EqualizerSettings.minGainDb);
              final thumbCenterY = thumbRadius + t * usable;
              final fillTop = math.min(midY, thumbCenterY);
              final fillHeight = (midY - thumbCenterY).abs();

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (d) =>
                    onChanged(_valueAt(d.localPosition.dy, height)),
                onVerticalDragUpdate: (d) =>
                    onChanged(_valueAt(d.localPosition.dy, height)),
                onVerticalDragEnd: (_) => onChangeEnd(clamped),
                onVerticalDragCancel: () => onChangeEnd(clamped),
                onTapUp: (d) =>
                    onChangeEnd(_valueAt(d.localPosition.dy, height)),
                onDoubleTap: () => onChangeEnd(0.0),
                child: SizedBox(
                  width: 44,
                  height: height,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: trackWidth,
                        height: height,
                        decoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(trackWidth / 2),
                        ),
                      ),
                      Positioned(
                        top: midY - 0.75,
                        child: Container(
                          width: trackWidth + 10,
                          height: 1.5,
                          decoration: BoxDecoration(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.45,
                            ),
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                      ),
                      if (fillHeight > 0.5)
                        Positioned(
                          top: fillTop,
                          child: Container(
                            width: trackWidth,
                            height: fillHeight,
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(
                                trackWidth / 2,
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        top: thumbCenterY - thumbRadius,
                        child: Container(
                          width: thumbSize,
                          height: thumbSize,
                          decoration: BoxDecoration(
                            color: thumbCore,
                            shape: BoxShape.circle,
                            border: Border.all(color: accent, width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.22),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _HyperCapsuleSlider extends StatelessWidget {
  final double value;
  final Color accent;
  final Color trackColor;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _HyperCapsuleSlider({
    required this.value,
    required this.accent,
    required this.trackColor,
    required this.onChanged,
    required this.onChangeEnd,
  });

  double _at(double dx, double width) =>
      (dx / math.max(1.0, width)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) =>
                onChanged(_at(d.localPosition.dx, width)),
            onHorizontalDragUpdate: (d) =>
                onChanged(_at(d.localPosition.dx, width)),
            onHorizontalDragEnd: (_) => onChangeEnd(value),
            onHorizontalDragCancel: () => onChangeEnd(value),
            onTapUp: (d) => onChangeEnd(_at(d.localPosition.dx, width)),
            child: Container(
              height: 24,
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: trackColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: FractionallySizedBox(
                widthFactor: value.clamp(0.0, 1.0),
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
