import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/utils/artwork_palette.dart';
import '../../../../l10n/l10n.dart';
import '../../../../models/lyrics.dart';
import '../../../../models/lyrics_query.dart';
import '../../../../models/share_target.dart';
import '../../../../models/track.dart';
import '../../../../providers/downloads_provider.dart';
import '../../../../providers/playback_provider.dart';
import '../../../../providers/preferences_provider.dart';
import '../../../../providers/spotify_provider.dart';
import '../../../../services/lyrics/lyric_card_exporter.dart';
import '../../../../services/lyrics/story_render_manager.dart';
import '../../../../services/lyrics/story_video_exporter.dart';
import '../../../../theme/flutify_tokens.dart';
import '../../../../theme/md3e_typography.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_modal.dart';
import '../../../widgets/cover_image.dart';
import '../../../widgets/filter_pill.dart';
import '../../../widgets/toast/app_toast.dart';
import '../../../widgets/track_actions/telegram_send_action.dart';

enum LyricCardFormat { card, story }

enum LyricCardStyle {
  hyperGlass,
  md3eDynamic,
  editorialPoster,
  vinylStudio,
  minimalPaper,
  minimalDark,
}

String _styleLabel(AppLocalizations l10n, LyricCardStyle style) =>
    switch (style) {
      LyricCardStyle.hyperGlass => l10n.lyricCardStyleGlass,
      LyricCardStyle.md3eDynamic => l10n.lyricCardStyleDynamic,
      LyricCardStyle.editorialPoster => l10n.lyricCardStylePoster,
      LyricCardStyle.vinylStudio => l10n.lyricCardStyleVinyl,
      LyricCardStyle.minimalPaper => l10n.lyricCardStyleMinimal,
      LyricCardStyle.minimalDark => l10n.lyricCardStyleDark,
    };

/// Bottom sheet for selecting 1–5 lyric lines (auto-synced to the currently
/// playing line) and exporting/sharing a song-matched PNG lyric card.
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
    useSafeArea: true,
    showDragHandle: true,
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
  static const int _maxSelectedLines = 20;
  static const double _estimatedRowHeight = 48.0;

  final GlobalKey _cardKey = GlobalKey();
  final GlobalKey _storyKey = GlobalKey();
  final GlobalKey _lineCaptureKey = GlobalKey();
  final ScrollController _listController = ScrollController();
  LyricCardFormat _format = LyricCardFormat.card;
  LyricCardStyle _style = LyricCardStyle.hyperGlass;
  List<LyricLine> _lines = const [];
  final Set<int> _selectedIndices = {};
  int _activeLineIndex = 0;
  bool _hasSyncedActiveLine = false;
  bool _includeAudio = true;
  bool _captureHideLyrics = false;
  int? _captureLineStripIdx;
  Color? _coverColor;
  bool _loading = false;
  bool _exporting = false;
  bool _sendingTelegram = false;

  @override
  void initState() {
    super.initState();
    _initCoverColor();
    final initial = widget.initialLines;
    if (initial != null && initial.isNotEmpty) {
      _applyLines(initial);
    } else {
      unawaited(_loadLyrics());
    }
  }

  @override
  void dispose() {
    _listController.dispose();
    super.dispose();
  }

  void _initCoverColor() {
    final url = widget.track.coverUrl;
    if (url.isEmpty) return;
    _coverColor =
        ArtworkPalette.cachedDominant(url) ?? ArtworkPalette.cached(url);
    unawaited(_resolveCoverColor(url));
  }

  Future<void> _resolveCoverColor(String url) async {
    try {
      final color =
          await ArtworkPalette.resolveDominant(url) ??
          await ArtworkPalette.resolve(url);
      if (mounted && color != null && color != _coverColor) {
        setState(() => _coverColor = color);
      }
    } catch (_) {}
  }

  PlaybackProvider? _readPlayback() {
    try {
      return context.read<PlaybackProvider?>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  DownloadsProvider? _readDownloads() {
    try {
      return context.read<DownloadsProvider?>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  DownloadsProvider? _watchDownloads() {
    try {
      return context.watch<DownloadsProvider?>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  StoryClipPlan get _storyPlan => StoryClipPlan.compute(
    allLines: _lines,
    selectedIndices: _selectedIndices,
    trackDurationMs: widget.track.durationMs,
  );

  String _audioBadgeLabel(AppLocalizations l10n, DownloadsProvider? downloads) {
    if (!_includeAudio) return l10n.lyricCardStoryAudioSilent;
    if (downloads != null &&
        (downloads.store.hasOfflineAudio(widget.track.id) ||
            (downloads.playPlaySource?.desktopAuth.hasDesktopCredentials ??
                false))) {
      return l10n.lyricCardStoryAudioSynced;
    }
    return l10n.lyricCardStoryAudioPreview;
  }

  int _resolveStartIndex(List<LyricLine> cleaned) {
    if (cleaned.isEmpty) return 0;
    if (widget.initialActiveIndex > 0) {
      _hasSyncedActiveLine = true;
      return widget.initialActiveIndex.clamp(0, cleaned.length - 1);
    }
    final playback = _readPlayback();
    if (playback != null &&
        playback.currentTrack?.id == widget.track.id &&
        cleaned.any((l) => l.startTimeMs > 0)) {
      final posMs = playback.positionNotifier.value.inMilliseconds;
      var active = 0;
      for (var i = 0; i < cleaned.length; i++) {
        if (cleaned[i].startTimeMs <= posMs) {
          active = i;
        } else {
          break;
        }
      }
      _hasSyncedActiveLine = true;
      return active;
    }
    _hasSyncedActiveLine = false;
    return 0;
  }

  void _scrollToActiveLine() {
    if (_activeLineIndex <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listController.hasClients) return;
      final target = (_activeLineIndex * _estimatedRowHeight) -
          _estimatedRowHeight;
      final maxExtent = _listController.position.maxScrollExtent;
      _listController.jumpTo(target.clamp(0.0, maxExtent));
    });
  }

  void _applyLines(List<LyricLine> raw) {
    final cleaned = [
      for (final line in raw)
        if (line.words.trim().isNotEmpty) line,
    ];
    _lines = cleaned;
    _selectedIndices.clear();
    if (cleaned.isNotEmpty) {
      _activeLineIndex = _resolveStartIndex(cleaned);
      final maxStart = math.max(0, cleaned.length - 3);
      final start = _activeLineIndex.clamp(0, maxStart);
      for (var i = start; i < cleaned.length && _selectedIndices.length < 3; i++) {
        _selectedIndices.add(i);
      }
      _scrollToActiveLine();
    } else {
      _activeLineIndex = 0;
      _hasSyncedActiveLine = false;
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
    final res = toggleContiguousLyricSelection(
      _selectedIndices,
      index,
      maxLines: _maxSelectedLines,
    );
    if (res.hitMaxLimit) {
      AppToast.show(context, l10n.lyricCardMaxLines(_maxSelectedLines));
      return;
    }
    setState(() {
      _selectedIndices
        ..clear()
        ..addAll(res.next);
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

  Future<void> _exportStoryPngDesktop() async {
    if (_exporting || _selectedTexts.isEmpty) return;
    setState(() => _exporting = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final png = await captureWidgetPng(_storyKey, pixelRatio: 2.0);
      if (png == null) throw StateError('Failed to render story image');
      final fileName = lyricCardFileName('${widget.track.name}_story');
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
          context.l10n.lyricCardStoryFailed,
          icon: Icons.error_outline_rounded,
          tone: ToastTone.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
  }

  Future<void> _exportStoryVideo({
    required StoryExportDestination destination,
  }) async {
    final manager = StoryRenderManager.instance;
    if (_exporting || manager.isRunning || _selectedTexts.isEmpty) return;
    final l10n = context.l10n;
    final plan = _storyPlan;
    final selectedTexts = _selectedTexts;
    final downloads = _readDownloads();
    final palette = _CardPalette.fromCover(_coverColor);
    final isRtl = containsRtlCharacters(selectedTexts.join('\n'));
    final shareText = '${widget.track.name} — ${widget.track.artistNames}';
    File? baseFile;
    final lineEntries = <({File file, int startMs, int endMs})>[];

    manager.beginJob(
      trackName: widget.track.name,
      shareText: shareText,
      coverUrl: widget.track.coverUrl,
      destination: destination,
    );
    setState(() => _exporting = true);

    try {
      final audio = await resolveStoryAudio(
        track: widget.track,
        plan: plan,
        downloads: downloads,
        includeAudio: _includeAudio,
      );

      if (!mounted) {
        manager.failJob();
        return;
      }
      final shareDir = await ensureShareCacheDir();
      final stamp = DateTime.now().microsecondsSinceEpoch;

      manager.setStage(StoryRenderStage.capturingFrames, progress: 0.08);

      // 1. Capture pure base frame (background + cover/header + footer, no lyrics).
      setState(() {
        _captureHideLyrics = true;
        _captureLineStripIdx = null;
      });
      await WidgetsBinding.instance.endOfFrame;
      final basePng = await captureWidgetPng(_storyKey, pixelRatio: 2.0);
      if (basePng == null) {
        throw StateError('Failed to capture story base frame');
      }
      baseFile = File(
        '${shareDir.path}${Platform.pathSeparator}story_base_$stamp.png',
      );
      await baseFile.writeAsBytes(basePng, flush: true);

      // 2. Capture each selected lyric line as a crisp transparent PNG strip.
      final totalLines = math.min(plan.segments.length, selectedTexts.length);
      for (var k = 0; k < totalLines; k++) {
        if (!mounted) {
          throw StateError('Sheet closed during frame capture');
        }
        setState(() => _captureLineStripIdx = k);
        await WidgetsBinding.instance.endOfFrame;
        final linePng = await captureWidgetPng(
          _lineCaptureKey,
          pixelRatio: 2.0,
        );
        if (linePng == null) {
          throw StateError('Failed to capture story line $k');
        }
        final lineFile = File(
          '${shareDir.path}${Platform.pathSeparator}story_line_${stamp}_$k.png',
        );
        await lineFile.writeAsBytes(linePng, flush: true);
        final seg = plan.segments[k];
        lineEntries.add((
          file: lineFile,
          startMs: seg.startMs,
          endMs: seg.endMs,
        ));
        manager.setStage(
          StoryRenderStage.capturingFrames,
          progress: 0.08 + ((k + 1) / math.max(1, totalLines)) * 0.07,
        );
      }

      if (mounted) {
        setState(() {
          _captureHideLyrics = false;
          _captureLineStripIdx = null;
        });
      }

      // Hand off to app-wide background render manager so leaving this sheet
      // never interrupts rendering or progress/ETA updates.
      final handedBase = baseFile;
      final handedLines = List<({File file, int startMs, int endMs})>.from(
        lineEntries,
      );
      baseFile = null;
      lineEntries.clear();

      unawaited(
        manager.runNativeRender(
          baseFrameFile: handedBase,
          lineFrames: handedLines,
          durationMs: plan.durationMs,
          accentColor: palette.accent.toARGB32(),
          outputFileName: storyVideoFileName(widget.track.name),
          rtl: isRtl,
          lyricsTop: _style == LyricCardStyle.vinylStudio ? 390 : 295,
          lyricsBottom: 1085,
          audioFile: audio.file,
          audioStartMs: audio.audioStartMs,
          audioEndMs: audio.audioEndMs,
        ),
      );
    } catch (_) {
      try {
        if (baseFile != null && await baseFile.exists()) {
          await baseFile.delete();
        }
      } catch (_) {}
      for (final f in lineEntries) {
        try {
          if (await f.file.exists()) await f.file.delete();
        } catch (_) {}
      }
      manager.failJob();
      if (mounted) {
        AppToast.show(
          context,
          l10n.lyricCardStoryFailed,
          icon: Icons.error_outline_rounded,
          tone: ToastTone.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _captureHideLyrics = false;
          _captureLineStripIdx = null;
          _exporting = false;
        });
      }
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
    final tokens = context.tokens;
    final isAndroid = !kIsWeb && Platform.isAndroid;
    PreferencesProvider? prefsProvider;
    try {
      prefsProvider = context.watch<PreferencesProvider?>();
    } on ProviderNotFoundException {
      prefsProvider = null;
    }
    final telegramConfigured =
        (prefsProvider?.prefs.telegramTarget.trim() ?? '').isNotEmpty &&
        ShareTarget.track(widget.track).isShareable;
    final downloads = _watchDownloads();
    final isStory = _format == LyricCardFormat.story;
    final storyPlan = isStory ? _storyPlan : null;
    final storySeconds = storyPlan == null
        ? 0
        : (storyPlan.durationMs / 1000).round().clamp(1, 60);

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.88,
      child: Stack(
        children: [
          if (_captureLineStripIdx != null &&
              _captureLineStripIdx! < _selectedTexts.length)
            Positioned(
              left: 0,
              top: 0,
              child: IgnorePointer(
                child: Opacity(
                  opacity: 0.01,
                  child: SizedBox(
                    width: 304,
                    child: RepaintBoundary(
                      key: _lineCaptureKey,
                      child: _StoryLineStrip(
                        text: _selectedTexts[_captureLineStripIdx!],
                        style: _style,
                        rtl: containsRtlCharacters(_selectedTexts.join('\n')),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 8, 6),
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
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(
                children: [
                  FilterPill(
                    label: l10n.lyricCardModeCard,
                    isSelected: !isStory,
                    onTap: _exporting
                        ? () {}
                        : () => setState(() => _format = LyricCardFormat.card),
                  ),
                  const SizedBox(width: 8),
                  FilterPill(
                    label: l10n.lyricCardModeStory,
                    isSelected: isStory,
                    onTap: _exporting
                        ? () {}
                        : () => setState(() => _format = LyricCardFormat.story),
                  ),
                ],
              ),
            ),
            if (!isStory)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: SingleChildScrollView(
                    child: RepaintBoundary(
                      key: _cardKey,
                      child: _LyricCardPreview(
                        track: widget.track,
                        lines: _selectedTexts,
                        style: _style,
                        coverColor: _coverColor,
                      ),
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      height: 220,
                      child: AspectRatio(
                        aspectRatio: 9 / 16,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: FittedBox(
                            fit: BoxFit.contain,
                            child: SizedBox(
                              width: 360,
                              height: 640,
                              child: RepaintBoundary(
                                key: _storyKey,
                                child: _StoryCardCanvas(
                                  track: widget.track,
                                  lines: _selectedTexts,
                                  style: _style,
                                  coverColor: _coverColor,
                                  hideLyrics: _captureHideLyrics,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              l10n.lyricCardStoryDuration(
                                storySeconds,
                                _selectedTexts.length,
                              ),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: tokens.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (isAndroid) ...[
                            Row(
                              children: [
                                Icon(
                                  _includeAudio
                                      ? Icons.graphic_eq_rounded
                                      : Icons.volume_off_rounded,
                                  size: 16,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    _audioBadgeLabel(l10n, downloads),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurface,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            FilterPill(
                              label: l10n.lyricCardStoryAudioToggle,
                              isSelected: _includeAudio,
                              onTap: _exporting
                                  ? () {}
                                  : () => setState(
                                      () => _includeAudio = !_includeAudio,
                                    ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          Text(
                            l10n.lyricCardStoryHint,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: LyricCardStyle.values.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final s = LyricCardStyle.values[i];
                  return FilterPill(
                    label: _styleLabel(l10n, s),
                    isSelected: _style == s,
                    onTap: () => setState(() => _style = s),
                  );
                },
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
                controller: _listController,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _lines.length,
                itemBuilder: (context, index) {
                  final line = _lines[index].words.trim();
                  final selected = _selectedIndices.contains(index);
                  final isCurrentLine =
                      _hasSyncedActiveLine && index == _activeLineIndex;
                  final rtl = containsRtlCharacters(line);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Material(
                      color: selected
                          ? tokens.accent.withValues(alpha: 0.18)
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
                                if (isCurrentLine) ...[
                                  Icon(
                                    Icons.graphic_eq_rounded,
                                    size: 16,
                                    color: tokens.accent,
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Expanded(
                                  child: Text(
                                    line,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: selected
                                          ? colorScheme.onSurface
                                          : colorScheme.onSurfaceVariant,
                                      fontWeight: selected
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      fontFamilyFallback:
                                          MD3ETypography.fontFamilyFallback,
                                    ),
                                  ),
                                ),
                                if (selected) ...[
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.check_circle_rounded,
                                    size: 18,
                                    color: tokens.accent,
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
                MediaQuery.paddingOf(context).bottom + 14,
              ),
              child: isStory
                  ? ListenableBuilder(
                      listenable: StoryRenderManager.instance,
                      builder: (context, _) {
                        final manager = StoryRenderManager.instance;
                        final busy = _exporting || manager.isRunning;
                        final pct = (manager.progress * 100).round().clamp(
                          0,
                          100,
                        );
                        final eta = manager.remainingSeconds;
                        final statusLabel =
                            manager.stage == StoryRenderStage.preparingAudio
                            ? l10n.lyricCardStoryPreparingAudio
                            : manager.stage == StoryRenderStage.capturingFrames
                            ? l10n.lyricCardStoryRendering
                            : l10n.lyricCardStoryProgress(pct);

                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (busy) ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      statusLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  if (eta != null && eta > 0) ...[
                                    const SizedBox(width: 8),
                                    Text(
                                      l10n.lyricCardStoryEtaSeconds(eta),
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: tokens.accent,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: manager.progress > 0
                                      ? manager.progress
                                      : null,
                                  minHeight: 4,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                l10n.lyricCardStoryBgHint,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  fontSize: 11,
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            if (isAndroid)
                              Row(
                                children: [
                                  Expanded(
                                    child: AppButton.outlined(
                                      onPressed: busy || _sendingTelegram
                                          ? null
                                          : () => unawaited(
                                              _exportStoryVideo(
                                                destination:
                                                    StoryExportDestination
                                                        .shareVideo,
                                              ),
                                            ),
                                      child: Text(
                                        l10n.lyricCardShareVideo,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: AppButton.filled(
                                      onPressed: busy || _sendingTelegram
                                          ? null
                                          : () => unawaited(
                                              _exportStoryVideo(
                                                destination:
                                                    StoryExportDestination
                                                        .saveToGallery,
                                              ),
                                            ),
                                      child: Text(
                                        l10n.lyricCardSaveGallery,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            else
                              SizedBox(
                                width: double.infinity,
                                child: AppButton.filled(
                                  onPressed: _exporting
                                      ? null
                                      : () =>
                                            unawaited(_exportStoryPngDesktop()),
                                  child: Text(l10n.lyricCardSaveStoryPng),
                                ),
                              ),
                          ],
                        );
                      },
                    )
                  : Row(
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
        ],
      ),
    );
  }
}

/// Song-matched palette computed strictly from the cover artwork's dominant
/// color (keeps monochrome covers neutral graphite/silver instead of green).
class _CardPalette {
  final Color baseDark;
  final Color midTone;
  final Color glow;
  final Color accent;
  final Color paper;

  const _CardPalette({
    required this.baseDark,
    required this.midTone,
    required this.glow,
    required this.accent,
    required this.paper,
  });

  factory _CardPalette.fromCover(Color? raw) {
    if (raw == null) {
      return const _CardPalette(
        baseDark: Color(0xFF16171D),
        midTone: Color(0xFF2B2D36),
        glow: Color(0xFF4B4F5E),
        accent: Color(0xFFB6BAC8),
        paper: Color(0xFFF3F2EF),
      );
    }
    final hsl = HSLColor.fromColor(raw);
    final mono = hsl.saturation < 0.12;
    if (mono) {
      return const _CardPalette(
        baseDark: Color(0xFF121316),
        midTone: Color(0xFF282A30),
        glow: Color(0xFF565A64),
        accent: Color(0xFFC5C7CE),
        paper: Color(0xFFF4F4F2),
      );
    }
    final sat = hsl.saturation.clamp(0.28, 0.72);
    final baseDark = hsl.withSaturation(sat * 0.8).withLightness(0.16).toColor();
    final midTone = hsl.withSaturation(sat * 0.9).withLightness(0.30).toColor();
    final glow = hsl.withSaturation(sat).withLightness(0.46).toColor();
    final accent = hsl.withSaturation(sat.clamp(0.45, 0.82)).withLightness(0.62).toColor();
    final paper = Color.alphaBlend(
      hsl.withSaturation(0.22).withLightness(0.65).toColor().withValues(alpha: 0.08),
      const Color(0xFFF6F4EF),
    );
    return _CardPalette(
      baseDark: baseDark,
      midTone: midTone,
      glow: glow,
      accent: accent,
      paper: paper,
    );
  }
}

class _LyricCardPreview extends StatelessWidget {
  final SpotifyTrack track;
  final List<String> lines;
  final LyricCardStyle style;
  final Color? coverColor;

  const _LyricCardPreview({
    required this.track,
    required this.lines,
    required this.style,
    required this.coverColor,
  });

  Widget _lyricsBlock({
    required List<String> lines,
    required Color color,
    required bool rtl,
    double? fontSize,
    TextAlign? align,
  }) => Directionality(
    textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(
              line,
              textAlign: align ?? (rtl ? TextAlign.right : TextAlign.left),
              style: TextStyle(
                color: color,
                fontSize: fontSize ??
                    (lines.length >= 14
                        ? 12.5
                        : lines.length >= 9
                        ? 14.0
                        : lines.length >= 6
                        ? 15.5
                        : lines.length >= 4
                        ? 17.0
                        : 20.0),
                height: 1.45,
                fontWeight: FontWeight.w700,
                fontFamilyFallback: MD3ETypography.fontFamilyFallback,
              ),
            ),
          ),
      ],
    ),
  );

  Widget _watermark(Color color) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      Icon(Icons.music_note_rounded, size: 13, color: color),
      const SizedBox(width: 4),
      Text(
        'Flutify+',
        style: TextStyle(
          color: color,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    ],
  );

  Widget _headerRow({
    required Color fgColor,
    required Color subColor,
    double coverSize = 46,
  }) => Row(
    children: [
      CoverImage(
        url: track.coverUrl,
        size: coverSize,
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
                fontSize: coverSize >= 56 ? 16 : 15,
                fontFamilyFallback: MD3ETypography.fontFamilyFallback,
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
                fontFamilyFallback: MD3ETypography.fontFamilyFallback,
              ),
            ),
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final palette = _CardPalette.fromCover(coverColor);
    final joined = lines.join('\n');
    final rtl = containsRtlCharacters(joined);

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: switch (style) {
        LyricCardStyle.hyperGlass => _buildGlass(palette, rtl),
        LyricCardStyle.md3eDynamic => _buildDynamic(palette, rtl),
        LyricCardStyle.editorialPoster => _buildPoster(palette, rtl),
        LyricCardStyle.vinylStudio => _buildVinyl(palette, rtl),
        LyricCardStyle.minimalPaper => _buildPaper(palette, rtl),
        LyricCardStyle.minimalDark => _buildDark(palette, rtl),
      },
    );
  }

  Widget _buildGlass(_CardPalette palette, bool rtl) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: palette.baseDark,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
    ),
    child: Stack(
      children: [
        if (track.coverUrl.isNotEmpty)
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
                  Colors.black.withValues(alpha: 0.42),
                  Colors.black.withValues(alpha: 0.28),
                  Colors.black.withValues(alpha: 0.58),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _headerRow(fgColor: Colors.white, subColor: Colors.white70),
              const SizedBox(height: 18),
              _lyricsBlock(lines: lines, color: Colors.white, rtl: rtl),
              const SizedBox(height: 16),
              _watermark(Colors.white70),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildDynamic(_CardPalette palette, bool rtl) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [palette.glow, palette.midTone, palette.baseDark],
        stops: const [0.0, 0.48, 1.0],
      ),
    ),
    child: Stack(
      children: [
        Positioned(
          top: -40,
          left: -40,
          child: Container(
            width: 180,
            height: 180,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _headerRow(fgColor: Colors.white, subColor: Colors.white70),
              const SizedBox(height: 18),
              _lyricsBlock(lines: lines, color: Colors.white, rtl: rtl),
              const SizedBox(height: 16),
              _watermark(Colors.white70),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildPoster(_CardPalette palette, bool rtl) => Container(
    width: double.infinity,
    color: palette.baseDark,
    padding: const EdgeInsets.all(22),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.4),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: CoverImage(
                url: track.coverUrl,
                size: 62,
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 16.5,
                      height: 1.2,
                      fontFamilyFallback: MD3ETypography.fontFamilyFallback,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    track.artistNames,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.accent,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      fontFamilyFallback: MD3ETypography.fontFamilyFallback,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: rtl ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(
            '“',
            style: TextStyle(
              color: palette.accent.withValues(alpha: 0.6),
              fontSize: 36,
              height: 0.7,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        _lyricsBlock(lines: lines, color: Colors.white, rtl: rtl),
        const SizedBox(height: 14),
        Container(height: 1, color: Colors.white.withValues(alpha: 0.14)),
        const SizedBox(height: 10),
        _watermark(Colors.white60),
      ],
    ),
  );

  Widget _buildVinyl(_CardPalette palette, bool rtl) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: const Color(0xFF111216),
      gradient: RadialGradient(
        center: const Alignment(-0.75, -0.7),
        radius: 1.35,
        colors: [
          palette.glow.withValues(alpha: 0.42),
          const Color(0xFF111216),
        ],
      ),
    ),
    padding: const EdgeInsets.all(22),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 88,
              height: 58,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  Positioned(
                    left: 30,
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: CustomPaint(
                        painter: _VinylDiscPainter(labelColor: palette.accent),
                      ),
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.55),
                          blurRadius: 10,
                          offset: const Offset(2, 3),
                        ),
                      ],
                    ),
                    child: CoverImage(
                      url: track.coverUrl,
                      size: 56,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 15.5,
                      fontFamilyFallback: MD3ETypography.fontFamilyFallback,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.artistNames,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      fontFamilyFallback: MD3ETypography.fontFamilyFallback,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _lyricsBlock(lines: lines, color: Colors.white, rtl: rtl),
        const SizedBox(height: 16),
        _watermark(Colors.white54),
      ],
    ),
  );

  Widget _buildPaper(_CardPalette palette, bool rtl) => Container(
    width: double.infinity,
    color: palette.paper,
    padding: const EdgeInsets.all(22),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _headerRow(
          fgColor: const Color(0xFF18181C),
          subColor: const Color(0xFF5A5C66),
        ),
        const SizedBox(height: 18),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!rtl) ...[
                Container(
                  width: 3.5,
                  decoration: BoxDecoration(
                    color: palette.midTone,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: _lyricsBlock(
                  lines: lines,
                  color: const Color(0xFF18181C),
                  rtl: rtl,
                ),
              ),
              if (rtl) ...[
                const SizedBox(width: 12),
                Container(
                  width: 3.5,
                  decoration: BoxDecoration(
                    color: palette.midTone,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        _watermark(const Color(0xFF6B6D78)),
      ],
    ),
  );

  Widget _buildDark(_CardPalette palette, bool rtl) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: const Color(0xFF0D0E12),
      gradient: RadialGradient(
        center: const Alignment(-0.8, -0.8),
        radius: 1.2,
        colors: [
          palette.midTone.withValues(alpha: 0.45),
          const Color(0xFF0D0E12),
        ],
      ),
    ),
    padding: const EdgeInsets.all(22),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _headerRow(fgColor: Colors.white, subColor: Colors.white60),
        const SizedBox(height: 18),
        _lyricsBlock(lines: lines, color: Colors.white, rtl: rtl),
        const SizedBox(height: 16),
        _watermark(Colors.white54),
      ],
    ),
  );
}

class _StoryLineStrip extends StatelessWidget {
  final String text;
  final LyricCardStyle style;
  final bool rtl;

  const _StoryLineStrip({
    required this.text,
    required this.style,
    required this.rtl,
  });

  @override
  Widget build(BuildContext context) {
    final isPaper = style == LyricCardStyle.minimalPaper;
    final fg = isPaper ? const Color(0xFF18181C) : Colors.white;
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          text,
          textAlign: rtl ? TextAlign.right : TextAlign.left,
          style: TextStyle(
            color: fg,
            fontSize: 22.5,
            height: 1.38,
            fontWeight: FontWeight.w800,
            fontFamilyFallback: MD3ETypography.fontFamilyFallback,
          ),
        ),
      ),
    );
  }
}

class _StoryCardCanvas extends StatelessWidget {
  final SpotifyTrack track;
  final List<String> lines;
  final LyricCardStyle style;
  final Color? coverColor;
  final int? activeLineIndex;
  final bool hideLyrics;

  const _StoryCardCanvas({
    required this.track,
    required this.lines,
    required this.style,
    required this.coverColor,
    this.activeLineIndex,
    this.hideLyrics = false,
  });

  Widget _storyLyricsBlock({
    required Color activeColor,
    required Color inactiveColor,
    required Color highlightBg,
    required bool rtl,
  }) {
    const maxVisible = 5;
    final hasWindow = lines.length > maxVisible;
    final focus = activeLineIndex == null
        ? 0
        : activeLineIndex!.clamp(0, lines.length - 1);
    final windowStart = hasWindow
        ? (focus - 1).clamp(0, lines.length - maxVisible)
        : 0;
    final windowEnd = hasWindow ? windowStart + maxVisible : lines.length;
    final visibleCount = windowEnd - windowStart;
    final fontSize = visibleCount >= 5
        ? 21.0
        : visibleCount >= 4
        ? 23.0
        : 26.0;
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = windowStart; i < windowEnd; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Builder(
                builder: (_) {
                  final hasFocus = activeLineIndex != null;
                  final isHighlighted = hasFocus
                      ? i == focus
                      : true;
                  return Container(
                    padding: hasFocus && isHighlighted
                        ? const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          )
                        : EdgeInsets.zero,
                    decoration: hasFocus && isHighlighted
                        ? BoxDecoration(
                            color: highlightBg,
                            borderRadius: BorderRadius.circular(12),
                          )
                        : null,
                    child: Text(
                      lines[i],
                      textAlign: rtl ? TextAlign.right : TextAlign.left,
                      style: TextStyle(
                        color: isHighlighted ? activeColor : inactiveColor,
                        fontSize: isHighlighted ? fontSize : fontSize - 2,
                        height: 1.4,
                        fontWeight: isHighlighted
                            ? FontWeight.w800
                            : FontWeight.w500,
                        fontFamilyFallback: MD3ETypography.fontFamilyFallback,
                      ),
                    ),
                  );
                },
              ),
            ),
          if (activeLineIndex == null && windowEnd < lines.length)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '• • •',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: inactiveColor,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _storyHeader({
    required Color fgColor,
    required Color subColor,
    required Color accentColor,
  }) {
    if (style == LyricCardStyle.vinylStudio) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 152,
            height: 102,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                Positioned(
                  left: 52,
                  child: SizedBox(
                    width: 96,
                    height: 96,
                    child: CustomPaint(
                      painter: _VinylDiscPainter(labelColor: accentColor),
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: CoverImage(
                    url: track.coverUrl,
                    size: 98,
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            track.name,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: fgColor,
              fontSize: 19,
              fontWeight: FontWeight.w800,
              fontFamilyFallback: MD3ETypography.fontFamilyFallback,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            track.artistNames,
            maxLines: 1,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: subColor,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              fontFamilyFallback: MD3ETypography.fontFamilyFallback,
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: CoverImage(
            url: track.coverUrl,
            size: style == LyricCardStyle.editorialPoster ? 72 : 60,
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fgColor,
                  fontSize: style == LyricCardStyle.editorialPoster ? 19 : 17.5,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                  fontFamilyFallback: MD3ETypography.fontFamilyFallback,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                track.artistNames,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: subColor,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  fontFamilyFallback: MD3ETypography.fontFamilyFallback,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _storyFooter(Color color) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(Icons.music_note_rounded, size: 15, color: color),
      const SizedBox(width: 5),
      Text(
        'Flutify+',
        style: TextStyle(
          color: color,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final palette = _CardPalette.fromCover(coverColor);
    final rtl = containsRtlCharacters(lines.join('\n'));
    final isPaper = style == LyricCardStyle.minimalPaper;
    final fg = isPaper ? const Color(0xFF18181C) : Colors.white;
    final sub = isPaper
        ? const Color(0xFF5A5C66)
        : (style == LyricCardStyle.editorialPoster
              ? palette.accent
              : Colors.white70);
    final inactive = isPaper
        ? const Color(0xFF18181C).withValues(alpha: 0.36)
        : Colors.white.withValues(alpha: 0.42);
    final highlightBg = isPaper
        ? palette.midTone.withValues(alpha: 0.1)
        : Colors.white.withValues(alpha: 0.11);

    final backgroundDecoration = switch (style) {
      LyricCardStyle.hyperGlass => BoxDecoration(color: palette.baseDark),
      LyricCardStyle.md3eDynamic => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.glow, palette.midTone, palette.baseDark],
          stops: const [0.0, 0.45, 1.0],
        ),
      ),
      LyricCardStyle.editorialPoster => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [palette.midTone, palette.baseDark],
        ),
      ),
      LyricCardStyle.vinylStudio => BoxDecoration(
        color: const Color(0xFF101115),
        gradient: RadialGradient(
          center: const Alignment(0, -0.55),
          radius: 1.15,
          colors: [
            palette.glow.withValues(alpha: 0.45),
            const Color(0xFF101115),
          ],
        ),
      ),
      LyricCardStyle.minimalPaper => BoxDecoration(color: palette.paper),
      LyricCardStyle.minimalDark => BoxDecoration(
        color: const Color(0xFF0D0E12),
        gradient: RadialGradient(
          center: const Alignment(-0.7, -0.65),
          radius: 1.25,
          colors: [
            palette.midTone.withValues(alpha: 0.5),
            const Color(0xFF0D0E12),
          ],
        ),
      ),
    };

    return SizedBox(
      width: 360,
      height: 640,
      child: DecoratedBox(
        decoration: backgroundDecoration,
        child: Stack(
          children: [
            if (style == LyricCardStyle.hyperGlass &&
                track.coverUrl.isNotEmpty) ...[
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
                  child: Transform.scale(
                    scale: 1.3,
                    child: CoverImage(
                      url: track.coverUrl,
                      size: 640,
                      borderRadius: BorderRadius.zero,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.45),
                        Colors.black.withValues(alpha: 0.28),
                        Colors.black.withValues(alpha: 0.65),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            if (style == LyricCardStyle.md3eDynamic)
              Positioned(
                top: -60,
                right: -60,
                child: Container(
                  width: 240,
                  height: 240,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
            Padding(
              // Respect Instagram Story top & bottom safe zones.
              padding: const EdgeInsets.fromLTRB(28, 72, 28, 76),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _storyHeader(
                    fgColor: fg,
                    subColor: sub,
                    accentColor: palette.accent,
                  ),
                  if (hideLyrics)
                    const Spacer()
                  else
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.center,
                          child: SizedBox(
                            width: 304,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (style == LyricCardStyle.editorialPoster) ...[
                                  Align(
                                    alignment: rtl
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    child: Text(
                                      '“',
                                      style: TextStyle(
                                        color: palette.accent
                                            .withValues(alpha: 0.7),
                                        fontSize: 52,
                                        height: 0.65,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                ],
                                if (isPaper)
                                  IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (!rtl) ...[
                                          Container(
                                            width: 4,
                                            decoration: BoxDecoration(
                                              color: palette.midTone,
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                          const SizedBox(width: 14),
                                        ],
                                        Expanded(
                                          child: _storyLyricsBlock(
                                            activeColor: fg,
                                            inactiveColor: inactive,
                                            highlightBg: highlightBg,
                                            rtl: rtl,
                                          ),
                                        ),
                                        if (rtl) ...[
                                          const SizedBox(width: 14),
                                          Container(
                                            width: 4,
                                            decoration: BoxDecoration(
                                              color: palette.midTone,
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  )
                                else
                                  _storyLyricsBlock(
                                    activeColor: fg,
                                    inactiveColor: inactive,
                                    highlightBg: highlightBg,
                                    rtl: rtl,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  _storyFooter(
                    isPaper ? const Color(0xFF6B6D78) : Colors.white70,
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

class _VinylDiscPainter extends CustomPainter {
  final Color labelColor;

  const _VinylDiscPainter({required this.labelColor});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    canvas.drawCircle(center, radius, Paint()..color = const Color(0xFF0A0A0D));

    final groovePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (final factor in const [0.88, 0.76, 0.64, 0.52]) {
      canvas.drawCircle(center, radius * factor, groovePaint);
    }

    canvas.drawCircle(center, radius * 0.34, Paint()..color = labelColor);
    canvas.drawCircle(
      center,
      radius * 0.1,
      Paint()..color = const Color(0xFF111216),
    );
  }

  @override
  bool shouldRepaint(_VinylDiscPainter oldDelegate) =>
      oldDelegate.labelColor != labelColor;
}
