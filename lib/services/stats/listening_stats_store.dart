import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Time window for on-device listening statistics.
enum StatsPeriod { week, month, allTime }

/// Single recorded listening session stored strictly on-device.
@immutable
class ListeningEvent {
  final String trackId;
  final String title;
  final String artistNames;
  final String albumName;
  final String coverUrl;
  final int playedMs;
  final int timestampMs;

  const ListeningEvent({
    required this.trackId,
    required this.title,
    required this.artistNames,
    this.albumName = '',
    this.coverUrl = '',
    required this.playedMs,
    required this.timestampMs,
  });

  Map<String, dynamic> toJson() => {
    'trackId': trackId,
    'title': title,
    'artistNames': artistNames,
    'albumName': albumName,
    'coverUrl': coverUrl,
    'playedMs': playedMs,
    'timestampMs': timestampMs,
  };

  factory ListeningEvent.fromJson(Map<String, dynamic> json) => ListeningEvent(
    trackId: json['trackId'] as String? ?? '',
    title: json['title'] as String? ?? '',
    artistNames: json['artistNames'] as String? ?? '',
    albumName: json['albumName'] as String? ?? '',
    coverUrl: json['coverUrl'] as String? ?? '',
    playedMs: (json['playedMs'] as num?)?.toInt() ?? 0,
    timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
  );
}

@immutable
class RankedTrackStat {
  final String trackId;
  final String title;
  final String artistNames;
  final String albumName;
  final String coverUrl;
  final int playCount;
  final int totalMs;

  const RankedTrackStat({
    required this.trackId,
    required this.title,
    required this.artistNames,
    required this.albumName,
    required this.coverUrl,
    required this.playCount,
    required this.totalMs,
  });
}

@immutable
class RankedArtistStat {
  final String artistName;
  final int playCount;
  final int totalMs;

  const RankedArtistStat({
    required this.artistName,
    required this.playCount,
    required this.totalMs,
  });
}

@immutable
class DailyListeningStat {
  final DateTime day;
  final int totalMs;
  final int playCount;

  const DailyListeningStat({
    required this.day,
    required this.totalMs,
    required this.playCount,
  });
}

@immutable
class ListeningStatsSummary {
  final int totalPlayedMs;
  final int totalPlays;
  final int uniqueTrackCount;
  final int uniqueArtistCount;
  final int activeDays;
  final List<RankedTrackStat> topTracks;
  final List<RankedArtistStat> topArtists;
  final List<DailyListeningStat> dailyActivity;

  const ListeningStatsSummary({
    required this.totalPlayedMs,
    required this.totalPlays,
    required this.uniqueTrackCount,
    required this.uniqueArtistCount,
    required this.activeDays,
    required this.topTracks,
    required this.topArtists,
    required this.dailyActivity,
  });

  static const ListeningStatsSummary empty = ListeningStatsSummary(
    totalPlayedMs: 0,
    totalPlays: 0,
    uniqueTrackCount: 0,
    uniqueArtistCount: 0,
    activeDays: 0,
    topTracks: [],
    topArtists: [],
    dailyActivity: [],
  );
}

DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

/// Pure aggregation computing Mini Wrapped statistics for [period].
ListeningStatsSummary computeListeningStats(
  List<ListeningEvent> events, {
  required StatsPeriod period,
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final today = _dateOnly(current);
  final cutoff = switch (period) {
    StatsPeriod.week => today.subtract(const Duration(days: 6)),
    StatsPeriod.month => today.subtract(const Duration(days: 29)),
    StatsPeriod.allTime => null,
  };

  final filtered = <ListeningEvent>[
    for (final e in events)
      if (e.playedMs > 0 &&
          (cutoff == null ||
              !DateTime.fromMillisecondsSinceEpoch(e.timestampMs)
                  .isBefore(cutoff)))
        e,
  ];

  final bucketDays = period == StatsPeriod.week ? 7 : 14;
  final dailyMap = <DateTime, ({int ms, int plays})>{
    for (var i = bucketDays - 1; i >= 0; i--)
      today.subtract(Duration(days: i)): (ms: 0, plays: 0),
  };

  if (filtered.isEmpty) {
    return ListeningStatsSummary(
      totalPlayedMs: 0,
      totalPlays: 0,
      uniqueTrackCount: 0,
      uniqueArtistCount: 0,
      activeDays: 0,
      topTracks: const [],
      topArtists: const [],
      dailyActivity: [
        for (final entry in dailyMap.entries)
          DailyListeningStat(day: entry.key, totalMs: 0, playCount: 0),
      ],
    );
  }

  var totalMs = 0;
  final activeDayKeys = <DateTime>{};
  final trackMap =
      <
        String,
        ({
          String trackId,
          String title,
          String artistNames,
          String albumName,
          String coverUrl,
          int playCount,
          int totalMs,
        })
      >{};
  final artistMap = <String, ({int playCount, int totalMs})>{};

  for (final e in filtered) {
    totalMs += e.playedMs;
    final day = _dateOnly(DateTime.fromMillisecondsSinceEpoch(e.timestampMs));
    activeDayKeys.add(day);

    if (dailyMap.containsKey(day)) {
      final prev = dailyMap[day]!;
      dailyMap[day] = (ms: prev.ms + e.playedMs, plays: prev.plays + 1);
    }

    final trackKey = e.trackId.isNotEmpty
        ? e.trackId
        : '${e.title}::${e.artistNames}';
    final prevTrack = trackMap[trackKey];
    trackMap[trackKey] = (
      trackId: e.trackId,
      title: e.title.isNotEmpty ? e.title : (prevTrack?.title ?? ''),
      artistNames: e.artistNames.isNotEmpty
          ? e.artistNames
          : (prevTrack?.artistNames ?? ''),
      albumName: e.albumName.isNotEmpty
          ? e.albumName
          : (prevTrack?.albumName ?? ''),
      coverUrl: e.coverUrl.isNotEmpty
          ? e.coverUrl
          : (prevTrack?.coverUrl ?? ''),
      playCount: (prevTrack?.playCount ?? 0) + 1,
      totalMs: (prevTrack?.totalMs ?? 0) + e.playedMs,
    );

    final artists = e.artistNames
        .split(',')
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toSet();
    for (final artist in artists) {
      final prevArtist = artistMap[artist];
      artistMap[artist] = (
        playCount: (prevArtist?.playCount ?? 0) + 1,
        totalMs: (prevArtist?.totalMs ?? 0) + e.playedMs,
      );
    }
  }

  final topTracks =
      [
        for (final t in trackMap.values)
          RankedTrackStat(
            trackId: t.trackId,
            title: t.title,
            artistNames: t.artistNames,
            albumName: t.albumName,
            coverUrl: t.coverUrl,
            playCount: t.playCount,
            totalMs: t.totalMs,
          ),
      ]..sort((a, b) {
        final byTime = b.totalMs.compareTo(a.totalMs);
        return byTime != 0 ? byTime : b.playCount.compareTo(a.playCount);
      });

  final topArtists =
      [
        for (final entry in artistMap.entries)
          RankedArtistStat(
            artistName: entry.key,
            playCount: entry.value.playCount,
            totalMs: entry.value.totalMs,
          ),
      ]..sort((a, b) {
        final byTime = b.totalMs.compareTo(a.totalMs);
        return byTime != 0 ? byTime : b.playCount.compareTo(a.playCount);
      });

  return ListeningStatsSummary(
    totalPlayedMs: totalMs,
    totalPlays: filtered.length,
    uniqueTrackCount: trackMap.length,
    uniqueArtistCount: artistMap.length,
    activeDays: activeDayKeys.length,
    topTracks: topTracks.take(10).toList(),
    topArtists: topArtists.take(10).toList(),
    dailyActivity: [
      for (final entry in dailyMap.entries)
        DailyListeningStat(
          day: entry.key,
          totalMs: entry.value.ms,
          playCount: entry.value.plays,
        ),
    ],
  );
}

/// On-device JSON persistence for private listening history (never uploaded).
class ListeningStatsStore {
  static const String _fileName = 'listening_stats.json';
  static const int _maxEvents = 5000;

  final Directory? _directory;
  List<ListeningEvent> _events = [];
  bool _loaded = false;
  Future<void>? _writeChain;

  ListeningStatsStore({Directory? directory}) : _directory = directory;

  List<ListeningEvent> get events => List.unmodifiable(_events);
  bool get isLoaded => _loaded;

  Future<File> _resolveFile() async {
    final dir = _directory ?? await getApplicationSupportDirectory();
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(p.join(dir.path, _fileName));
  }

  Future<void> load() async {
    try {
      final file = await _resolveFile();
      if (!await file.exists()) {
        _events = [];
        _loaded = true;
        return;
      }
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _events = [
          for (final item in decoded)
            if (item is Map<String, dynamic>) ListeningEvent.fromJson(item),
        ];
      }
    } catch (_) {
      _events = [];
    } finally {
      _loaded = true;
    }
  }

  Future<void> record(ListeningEvent event) async {
    if (event.playedMs <= 0) return;
    if (!_loaded) await load();
    _events.add(event);
    if (_events.length > _maxEvents) {
      _events = _events.sublist(_events.length - _maxEvents);
    }
    await _persist();
  }

  Future<void> clear() async {
    _events = [];
    _loaded = true;
    await _persist();
  }

  Future<void> _persist() {
    final previous = _writeChain ?? Future<void>.value();
    final next = previous.then((_) async {
      try {
        final file = await _resolveFile();
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(
          jsonEncode([for (final e in _events) e.toJson()]),
          flush: true,
        );
        await tmp.rename(file.path);
      } catch (_) {}
    });
    _writeChain = next;
    return next;
  }
}
