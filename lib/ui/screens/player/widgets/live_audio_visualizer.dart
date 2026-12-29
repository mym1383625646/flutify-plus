import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../providers/playback_provider.dart';
import '../../../../providers/preferences_provider.dart';
import '../../../../services/audio/audio_rhythm.dart';
import '../../../../theme/flutify_tokens.dart';

/// Lightweight 24-bar audio spectrum visualizer painted directly on the
/// artwork overlay in artwork mode.
///
/// - On Windows (when [AudioRhythm] process loopback is available), modulates
///   the bars from real live beat/energy samples.
/// - On Android / fallback platforms, animates smooth multi-harmonic spectrum
///   bars scaled by the user's bass boost setting.
/// - Stops its animation ticker completely when paused, buffering, disabled,
///   in power-saving mode, or under reduced motion.
class LiveAudioVisualizer extends StatefulWidget {
  final double height;
  final int barCount;

  const LiveAudioVisualizer({
    super.key,
    this.height = 46,
    this.barCount = 24,
  });

  @override
  State<LiveAudioVisualizer> createState() => _LiveAudioVisualizerState();
}

class _LiveAudioVisualizerState extends State<LiveAudioVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  final AudioRhythmReader _reader = AudioRhythmReader();
  late final List<double> _levels = List<double>.filled(widget.barCount, 0.08);
  bool _holdingRhythm = false;
  bool _active = false;
  double _beatImpulse = 0.0;
  double _phase = 0.0;
  int _lastMicros = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_tick);
  }

  void _syncActive(bool wantActive) {
    if (wantActive == _active) return;
    _active = wantActive;
    if (wantActive) {
      if (AudioRhythm.available && !_holdingRhythm) {
        AudioRhythm.acquire();
        _holdingRhythm = true;
      }
      _lastMicros = 0;
      _controller.repeat();
    } else {
      if (_holdingRhythm) {
        AudioRhythm.release();
        _holdingRhythm = false;
      }
      _controller.stop();
      _beatImpulse = 0;
      for (var i = 0; i < _levels.length; i++) {
        _levels[i] = 0.08;
      }
    }
  }

  void _tick() {
    final nowMicros = DateTime.now().microsecondsSinceEpoch;
    final dt = _lastMicros == 0
        ? 0.016
        : ((nowMicros - _lastMicros) / 1000000.0).clamp(0.004, 0.05);
    _lastMicros = nowMicros;

    final sample = _reader.read();
    final hasLive = sample.live;
    if (hasLive && sample.beat > 0) {
      _beatImpulse = math.max(_beatImpulse, sample.beat);
    } else {
      _beatImpulse = math.max(0.0, _beatImpulse - dt * 2.8);
    }

    final bassBoost =
        context.read<PreferencesProvider?>()?.prefs.equalizer.bassBoost ?? 0.0;
    final energy = hasLive ? (0.35 + 0.65 * sample.energy) : 0.72;
    _phase += dt * (2.6 + energy * 3.1);

    final count = _levels.length;
    for (var i = 0; i < count; i++) {
      final norm = count <= 1 ? 0.0 : i / (count - 1);
      final bassWeight = math.exp(-norm * 3.2) * (1.0 + bassBoost * 0.45);
      final arch = 0.48 + 0.52 * math.sin(norm * math.pi);
      final waveA = 0.5 + 0.5 * math.sin(_phase * 1.4 + i * 0.55);
      final waveB = 0.5 + 0.5 * math.sin(_phase * 2.3 - i * 0.91 + 1.2);
      final waveC = 0.5 + 0.5 * math.cos(_phase * 0.9 + i * 0.31);
      final raw =
          (0.14 + (waveA * 0.45 + waveB * 0.35 + waveC * 0.20) * 0.62) *
          arch *
          energy;
      final kick = _beatImpulse * 0.38 * bassWeight;
      final target = (raw + kick).clamp(0.08, 1.0);
      final lerpRate = target > _levels[i] ? 0.34 : 0.14;
      _levels[i] = _levels[i] + (target - _levels[i]) * lerpRate;
    }
  }

  @override
  void dispose() {
    if (_holdingRhythm) {
      AudioRhythm.release();
      _holdingRhythm = false;
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = context.select<PreferencesProvider?, bool>(
      (p) => p?.prefs.visualizerEnabled ?? true,
    );
    final isPlaying = context.select<PlaybackProvider?, bool>(
      (p) => p != null && p.isPlaying && !p.isBuffering,
    );
    final tokens = context.tokens;
    final reduceMotion = context.reduceMotion || tokens.powerSaving;

    if (!enabled) {
      _syncActive(false);
      return const SizedBox.shrink();
    }

    _syncActive(isPlaying && !reduceMotion);

    final color = tokens.accent;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              Colors.black.withValues(alpha: 0.55),
              Colors.black.withValues(alpha: 0.0),
            ],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => CustomPaint(
                  painter: _VisualizerPainter(
                    levels: _levels,
                    color: color,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VisualizerPainter extends CustomPainter {
  final List<double> levels;
  final Color color;

  const _VisualizerPainter({
    required this.levels,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final count = levels.length;
    if (count == 0 || size.isEmpty) return;
    final totalGap = size.width * 0.36;
    final gap = count > 1 ? totalGap / (count - 1) : 0.0;
    final barWidth = ((size.width - totalGap) / count).clamp(2.0, 10.0);
    final usedWidth = barWidth * count + gap * (count - 1);
    final startX = (size.width - usedWidth) / 2;

    final shader = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [
        color.withValues(alpha: 0.92),
        Colors.white.withValues(alpha: 0.92),
      ],
    ).createShader(Offset.zero & size);

    final paint = Paint()
      ..shader = shader
      ..isAntiAlias = true;

    for (var i = 0; i < count; i++) {
      final level = levels[i].clamp(0.08, 1.0);
      final h = math.max(3.0, size.height * level);
      final left = startX + i * (barWidth + gap);
      final top = size.height - h;
      final r = Radius.circular(barWidth / 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, top, barWidth, h), r),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VisualizerPainter oldDelegate) => true;
}
