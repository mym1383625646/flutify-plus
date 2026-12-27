import '../../models/track.dart';

/// Result of scanning a playlist track list for duplicate tracks.
class PlaylistDedupeResult {
  final List<SpotifyTrack> uniqueTracks;
  final List<int> duplicateIndices;

  const PlaylistDedupeResult({
    required this.uniqueTracks,
    required this.duplicateIndices,
  });

  int get duplicateCount => duplicateIndices.length;
}

/// Stable deduplication key for a track inside a playlist or queue.
String playlistTrackDedupKey(SpotifyTrack track) {
  final id = track.id.trim();
  if (id.isNotEmpty) return id;
  final uri = track.uri.trim();
  if (uri.isNotEmpty) return uri;
  return '';
}

/// Keeps the first occurrence of each track and records later duplicate indices.
PlaylistDedupeResult findPlaylistDuplicates(List<SpotifyTrack> tracks) {
  final seen = <String>{};
  final unique = <SpotifyTrack>[];
  final duplicates = <int>[];

  for (var i = 0; i < tracks.length; i++) {
    final track = tracks[i];
    final key = playlistTrackDedupKey(track);
    if (key.isEmpty || seen.add(key)) {
      unique.add(track);
    } else {
      duplicates.add(i);
    }
  }

  return PlaylistDedupeResult(
    uniqueTracks: unique,
    duplicateIndices: duplicates,
  );
}

/// Merges [primary] and [secondary], preserving order and deduplicating tracks.
List<SpotifyTrack> mergePlaylistTracks(
  List<SpotifyTrack> primary,
  List<SpotifyTrack> secondary,
) {
  final seen = <String>{};
  final merged = <SpotifyTrack>[];

  for (final track in [...primary, ...secondary]) {
    final key = playlistTrackDedupKey(track);
    if (key.isEmpty || seen.add(key)) {
      merged.add(track);
    }
  }

  return merged;
}

/// Returns unique tracks present in [secondary] that do not appear in [primary].
List<SpotifyTrack> uniqueTracksOnlyInSecondary(
  List<SpotifyTrack> primary,
  List<SpotifyTrack> secondary,
) {
  final existing = <String>{
    for (final track in primary)
      if (playlistTrackDedupKey(track) case final key when key.isNotEmpty) key,
  };
  final additions = <SpotifyTrack>[];

  for (final track in secondary) {
    final key = playlistTrackDedupKey(track);
    if (key.isEmpty || existing.add(key)) {
      additions.add(track);
    }
  }

  return additions;
}

/// Builds a deduplicated snapshot of the current playback queue in play order.
List<SpotifyTrack> buildQueueSnapshotTracks({
  required SpotifyTrack? current,
  required List<SpotifyTrack> userQueue,
  required List<SpotifyTrack> upNext,
}) {
  return findPlaylistDuplicates([
    if (current != null) current,
    ...userQueue,
    ...upNext,
  ]).uniqueTracks;
}
