import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

final RegExp _rtlPattern = RegExp(
  r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
);

/// Returns true when [text] contains Persian/Arabic RTL script characters.
bool containsRtlCharacters(String text) => _rtlPattern.hasMatch(text);

/// Captures a [RepaintBoundary] widget as a high-resolution PNG byte buffer.
Future<Uint8List?> captureWidgetPng(
  GlobalKey boundaryKey, {
  double pixelRatio = 3.0,
}) async {
  final context = boundaryKey.currentContext;
  if (context == null) return null;
  final renderObject = context.findRenderObject();
  if (renderObject is! RenderRepaintBoundary) return null;
  final image = await renderObject.toImage(pixelRatio: pixelRatio);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Sanitizes a filename stem for lyric card PNG exports.
String lyricCardFileName(String trackName) {
  final cleaned = trackName
      .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
      .trim()
      .replaceAll(RegExp(r'\s+'), '_');
  final stem = cleaned.isEmpty ? 'flutify_lyric_card' : cleaned;
  return 'flutify_lyrics_${stem.length > 40 ? stem.substring(0, 40) : stem}.png';
}

/// Exports PNG lyric card bytes:
/// - On Android: shares via native `FileProvider` (`flutify/share`) and returns `'shared'`.
/// - On Desktop: opens native Save dialog via `file_selector` and returns the saved path.
Future<String?> exportLyricCardPng(
  Uint8List pngBytes, {
  required String suggestedFileName,
  String? shareText,
}) async {
  if (kIsWeb) return null;
  if (Platform.isAndroid) {
    final temp = await getTemporaryDirectory();
    final dir = Directory(p.join(temp.path, 'flutify-shares'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final safeName = suggestedFileName.endsWith('.png')
        ? suggestedFileName
        : '$suggestedFileName.png';
    final file = File(p.join(dir.path, safeName));
    await file.writeAsBytes(pngBytes, flush: true);
    const channel = MethodChannel('flutify/share');
    await channel.invokeMethod<bool>('shareImage', {
      'path': file.path,
      'text': shareText,
    });
    return 'shared';
  }

  final location = await getSaveLocation(
    suggestedName: suggestedFileName,
    acceptedTypeGroups: const [
      XTypeGroup(label: 'PNG Image', extensions: ['png']),
    ],
  );
  if (location == null) return null;
  final file = File(location.path);
  await file.writeAsBytes(pngBytes, flush: true);
  return file.path;
}
