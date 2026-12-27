import 'package:http/http.dart' as http;

import '../../models/track.dart';

final RegExp _previewUrlPattern = RegExp(
  r'https://p\.scdn\.co/mp3-preview/[a-zA-Z0-9_-]+',
);

/// Extracts the first 30-second MP3 preview URL from Spotify embed HTML.
String? extractPreviewUrlFromEmbedHtml(String html) {
  if (html.isEmpty) return null;
  final normalized = html.replaceAll(r'\/', '/');
  return _previewUrlPattern.firstMatch(normalized)?.group(0);
}

/// Resolves 30-second MP3 preview URLs for tracks with in-memory caching.
class TrackPreviewResolver {
  final http.Client _client;
  final bool _ownsClient;
  final Map<String, String?> _cache = {};
  final Map<String, Future<String?>> _inFlight = {};

  TrackPreviewResolver({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  Future<String?> resolve(SpotifyTrack track) async {
    final direct = track.previewUrl?.trim();
    if (direct != null && direct.isNotEmpty) return direct;

    final id = track.id.trim();
    if (id.isEmpty) return null;
    if (_cache.containsKey(id)) return _cache[id];

    final pending = _inFlight[id];
    if (pending != null) return pending;

    final future = _fetchFromEmbed(id);
    _inFlight[id] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[id], future)) {
        final removed = _inFlight.remove(id);
        if (removed != null) removed.ignore();
      }
    }
  }

  Future<String?> _fetchFromEmbed(String trackId) async {
    try {
      final response = await _client
          .get(Uri.https('open.spotify.com', '/embed/track/$trackId'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final url = extractPreviewUrlFromEmbedHtml(response.body);
        _cache[trackId] = url;
        return url;
      }
      if (response.statusCode == 404) {
        _cache[trackId] = null;
      }
      return null;
    } catch (_) {
      // Transient failure: do not cache null so the user can retry.
      return null;
    }
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
