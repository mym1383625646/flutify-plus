import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../l10n/l10n.dart';
import '../../../../models/lyrics.dart';
import '../../../../models/lyrics_query.dart';
import '../../../../models/share_target.dart';
import '../../../../models/track.dart';
import '../../../../providers/preferences_provider.dart';
import '../../../../providers/spotify_provider.dart';
import '../../../../services/lyrics/lyric_card_exporter.dart';
import '../../../../theme/flutify_tokens.dart';
import '../../../../theme/md3e_shapes.dart';
import '../../../../theme/md3e_typography.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_modal.dart';
import '../../../widgets/cover_image.dart';
import '../../../widgets/toast/app_toast.dart';
import '../../../widgets/track_actions/telegram_send_action.dart';

enum LyricCardStyle { hyperGlass, md3eDynamic, minimalDark }

/// Bottom sheet for selecting 1–5 lyric lines and exporting/sharing a
/// styled MD3E / Hyper Glass PNG lyric card with Persian RTL support.
class LyricCardSheet extends StatefulWidget {
  final SpotifyTrack track;
  final List<LyricLine>? initialLines;
  final int initialActiveIndex;

  const LyricCardSheet({
    super.key,
    required this.track,
    this.initialLines,
    this.initialActiveIndex = 0,
  });

  static Future<void> show(
    BuildContext context, {
    required SpotifyTrack track,
    List<LyricLine>? initialLines,
    int initialActiveIndex = 0,
  }) => showAppBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: false,
    builder: (_) => LyricCardSheet(
      track: track,
      initialLines: initialLines,
      initialActiveIndex: initialActiveIndex,
    ),
  );

  @override
  State<LyricCardSheet> createState() => _LyricCardSheetState();
}

class _LyricCardSheetState extends State<LyricCardSheet> {
  static const int _maxSelectedLines = 5;

  final GlobalKey _cardKey = GlobalKey();
  LyricCardStyle _style = LyricCardStyle.hyperGlass;
  List<LyricLine> _lines = const [];
  final Set<int> _selectedIndices = {};
  bool _loading = false;
  bool _exporting = false;
  bool _sendingTelegram = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLines;
    if (initial != null && initial.isNotEmpty) {
      _applyLines(initial);
    } else {
      unawaited(_loadLyrics());
    }
  }

  void _applyLines(List<LyricLine> raw) {
    final cleaned = [
      for (final line in raw)
        if (line.words.trim().isNotEmpty) line,
    ];
    _lines = cleaned;
    _selectedIndices.clear();
    if (cleaned.isNotEmpty) {
      final start = widget.initialActiveIndex.clamp(0, cleaned.length - 1);
      for (var i = start; i < cleaned.length && _selectedIndices.length < 3; i++) {
        _selectedIndices.add(i);
      }
    }
  }

  Future<void> _loadLyrics() async {
    setState(() => _loading = true);
    try {
      final spotify = context.read<SpotifyProvider?>();
      final result = await spotify?.fetchLyrics(
        LyricsQuery.fromTrack(widget.track),
      );
      if (!mounted) return;
      setState(() {
        _applyLines(result?.lines ?? const []);
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _toggleLine(int index) {
    final l10n = context.l10n;
    setState(() {
      if (_selectedIndices.contains(index)) {
        if (_selectedIndices.length > 1) _selectedIndices.remove(index);
      } else if (_selectedIndices.length < _maxSelectedLines) {
        _selectedIndices.add(index);
      } else {
        AppToast.show(context, l10n.lyricCardMaxLines(_maxSelectedLines));
      }
    });
  }

  List<String> get _selectedTexts {
    final sorted = _selectedIndices.toList()..sort();
    return [for (final i in sorted) _lines[i].words.trim()];
  }

  Future<void> _export() async {
    if (_exporting || _selectedTexts.isEmpty) return;
    setState(() => _exporting = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final png = await captureWidgetPng(_cardKey, pixelRatio: 3.0);
      if (png == null) throw StateError('Failed to render lyric card');
      final fileName = lyricCardFileName(widget.track.name);
      final result = await exportLyricCardPng(
        png,
        suggestedFileName: fileName,
        shareText: '${widget.track.name} — ${widget.track.artistNames}',
      );
      if (!mounted) return;
      if (result != null && result != 'shared') {
        AppToast.show(
          context,
          context.l10n.lyricCardSaved,
          icon: Icons.check_circle_outline_rounded,
          tone: ToastTone.success,
        );
      }
    } catch (_) {
      if (mounted) {
        AppToast.show(
          context,
          context.l10n.updatesFailed,
          icon: Icons.error_outline_rounded,
          tone: ToastTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _sendToTelegram() async {
    if (_sendingTelegram || _exporting || _selectedTexts.isEmpty) return;
    setState(() => _sendingTelegram = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final png = await captureWidgetPng(_cardKey, pixelRatio: 2.5);
      if (png == null) throw StateError('Failed to render lyric card');
      if (!mounted) return;
      await sendTrackToTelegramWithFeedback(
        context,
        widget.track,
        lyricCardPng: png,
      );
    } catch (_) {
      if (mounted) {
        AppToast.show(
          context,
          context.l10n.telegramSendFailed,
          icon: Icons.error_outline_rounded,
          tone: ToastTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _sendingTelegram = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isAndroid = !kIsWeb && Platform.isAndroid;
    final telegramConfigured =
        (context.watch<PreferencesProvider?>()?.prefs.telegramTarget.trim() ??
                '')
            .isNotEmpty &&
        ShareTarget.track(widget.track).isShareable;

    return Material(
      color: colorScheme.surfaceContainerHigh,
      shape: const RoundedRectangleBorder(borderRadius: MD3EShapes.topSheet),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.88,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.lyricCardTitle,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            if (_loading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (_lines.isEmpty)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      l10n.lyricCardNoLyrics,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: RepaintBoundary(
                  key: _cardKey,
                  child: _LyricCardPreview(
                    track: widget.track,
                    lines: _selectedTexts,
                    style: _style,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SegmentedButton<LyricCardStyle>(
                  segments: [
                    ButtonSegment(
                      value: LyricCardStyle.hyperGlass,
                      label: Text(l10n.lyricCardStyleGlass),
                    ),
                    ButtonSegment(
                      value: LyricCardStyle.md3eDynamic,
                      label: Text(l10n.lyricCardStyleDynamic),
                    ),
                    ButtonSegment(
                      value: LyricCardStyle.minimalDark,
                      label: Text(l10n.lyricCardStyleDark),
                    ),
                  ],
                  selected: {_style},
                  onSelectionChanged: (s) => setState(() => _style = s.first),
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    l10n.lyricCardSelectHint,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _lines.length,
                  itemBuilder: (context, index) {
                    final line = _lines[index].words.trim();
                    final selected = _selectedIndices.contains(index);
                    final rtl = containsRtlCharacters(line);
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Material(
                        color: selected
                            ? colorScheme.primaryContainer.withValues(alpha: 0.7)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _toggleLine(index),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Directionality(
                              textDirection: rtl
                                  ? TextDirection.rtl
                                  : TextDirection.ltr,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      line,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: selected
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            fontFamilyFallback: MD3ETypography
                                                .fontFamilyFallback,
                                          ),
                                    ),
                                  ),
                                  if (selected) ...[
                                    const SizedBox(width: 8),
                                    Icon(
                                      Icons.check_circle_rounded,
                                      size: 18,
                                      color: colorScheme.primary,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  10,
                  20,
                  MediaQuery.paddingOf(context).bottom + 16,
                ),
                child: Row(
                  children: [
                    if (telegramConfigured) ...[
                      Expanded(
                        child: AppButton.outlined(
                          onPressed: _sendingTelegram || _exporting
                              ? null
                              : () => unawaited(_sendToTelegram()),
                          child: _sendingTelegram
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(l10n.lyricCardSendTelegram),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: AppButton.filled(
                        onPressed: _exporting || _sendingTelegram
                            ? null
                            : () => unawaited(_export()),
                        child: _exporting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(
                                isAndroid
                                    ? l10n.lyricCardExportAndroid
                                    : l10n.lyricCardExportDesktop,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LyricCardPreview extends StatelessWidget {
  final SpotifyTrack track;
  final List<String> lines;
  final LyricCardStyle style;

  const _LyricCardPreview({
    required this.track,
    required this.lines,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final joined = lines.join('\n');
    final rtl = containsRtlCharacters(joined);
    final accent = context.tokens.accent;

    final Color bgColor;
    final Color fgColor;
    final Color subColor;
    switch (style) {
      case LyricCardStyle.hyperGlass:
        bgColor = Color.alphaBlend(
          accent.withValues(alpha: 0.42),
          const Color(0xFF10131C),
        );
        fgColor = Colors.white;
        subColor = Colors.white70;
      case LyricCardStyle.md3eDynamic:
        bgColor = scheme.primaryContainer;
        fgColor = scheme.onPrimaryContainer;
        subColor = scheme.onPrimaryContainer.withValues(alpha: 0.78);
      case LyricCardStyle.minimalDark:
        bgColor = const Color(0xFF141519);
        fgColor = Colors.white;
        subColor = Colors.white60;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Container(
        width: double.infinity,
        color: bgColor,
        child: Stack(
          children: [
            if (style == LyricCardStyle.hyperGlass &&
                track.coverUrl.isNotEmpty) ...[
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                  child: Transform.scale(
                    scale: 1.25,
                    child: CoverImage(
                      url: track.coverUrl,
                      size: 320,
                      borderRadius: BorderRadius.zero,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.black.withValues(alpha: 0.38),
                        accent.withValues(alpha: 0.25),
                        Colors.black.withValues(alpha: 0.56),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      CoverImage(
                        url: track.coverUrl,
                        size: 46,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: fgColor,
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                fontFamilyFallback:
                                    MD3ETypography.fontFamilyFallback,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              track.artistNames,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: subColor,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                fontFamilyFallback:
                                    MD3ETypography.fontFamilyFallback,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Directionality(
                    textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final line in lines)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Text(
                              line,
                              textAlign: rtl ? TextAlign.right : TextAlign.left,
                              style: TextStyle(
                                color: fgColor,
                                fontSize: lines.length >= 4 ? 17 : 20,
                                height: 1.45,
                                fontWeight: FontWeight.w700,
                                fontFamilyFallback:
                                    MD3ETypography.fontFamilyFallback,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Icon(
                        Icons.music_note_rounded,
                        size: 13,
                        color: subColor,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Flutify+',
                        style: TextStyle(
                          color: subColor,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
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
