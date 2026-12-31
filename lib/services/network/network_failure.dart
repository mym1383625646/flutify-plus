import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../models/track_playback_exception.dart';
import '../audio/audio_engine.dart';

/// Retry connection failures, not every error classified as a playback error.
bool isConnectionFailure(Object? error) {
  if (error is TrackPlaybackException) {
    return error.kind == TrackPlaybackFailure.network &&
        isConnectionFailure(error.cause);
  }
  if (error is EmePlaybackException) {
    if (error.isWidevineMissing || error.webSignInSuggested) return false;
    return isConnectionFailure(error.cause) ||
        _connectionMessage(error.message);
  }
  if (error is SocketException || error is TimeoutException) return true;
  if (error is HttpException) return _connectionMessage(error.message);
  // IOClient preserves SocketException on native platforms. Other adapters and
  // native media engines sometimes only preserve the error message.
  if (error is http.ClientException) return _connectionMessage(error.message);
  return false;
}

/// Spotify rate-limited the DRM license request (HTTP 429): the track and the
/// connection are fine, and only waiting helps.
bool isLicenseThrottled(Object? error) {
  if (error is TrackPlaybackException) return isLicenseThrottled(error.cause);
  return error is EmePlaybackException && error.licenseThrottled;
}

bool _connectionMessage(String message) {
  final text = message.toLowerCase();
  return const [
    'socketexception',
    'failed host lookup',
    'network is unreachable',
    'network unreachable',
    'no route to host',
    'connection refused',
    'connection reset',
    'connection closed',
    'connection abort',
    'connection timed out',
    'connection timeout',
    'read timed out',
    'timed out',
    'timeoutexception',
    'broken pipe',
    'eofexception',
    'unexpected end of stream',
    'handshakeexception',
    'sslhandshakeexception',
    'tlsexception',
    'error_code_io_',
    'httpdatasourceexception',
    'err_internet_disconnected',
    'err_network_changed',
    'err_name_not_resolved',
    'unknownhostexception',
    'sockettimeoutexception',
    'connectexception',
    'drm 反代 http 5',
    'http 502',
    'http 503',
    'http 504',
    '流式下载等待超时',
    '流式下载失败',
    '分段响应提前结束',
    '下载意外中断',
  ].any(text.contains);
}
