import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Metadata captured for each watched video.
class VideoStatInfo {
  const VideoStatInfo({
    required this.platform,
    required this.id,
    required this.title,
    required this.author,
    required this.tags,
    required this.category,
    required this.contentType,
    required this.orientation,
    required this.durationMs,
  });

  final String platform;
  final String id;
  final String title;
  final String author;
  final List<String> tags;
  final String category;
  final String contentType;
  final String orientation;
  final int durationMs;
}

/// Local viewing analytics. Everything is persisted as one JSON document:
/// totals, per-video aggregate, tag/category/platform rankings and the recent
/// watch-session event log. No network calls are made here.
class VideoStats {
  static const _fileName = 'video_stats.json';
  static const _maxEvents = 1000;

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static Timer? _saveTimer;
  static Map<String, dynamic> _data = _empty();

  static Map<String, dynamic> _empty() => <String, dynamic>{
    'version': 1,
    'updatedAt': 0,
    'totalDwellMs': 0,
    'totalSessions': 0,
    'videos': <String, dynamic>{},
    'tags': <String, dynamic>{},
    'categories': <String, dynamic>{},
    'contentTypes': <String, dynamic>{},
    'platforms': <String, dynamic>{},
    'orientations': <String, dynamic>{},
    'events': <dynamic>[],
  };

  static Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      final loaded = <String, dynamic>{
        ..._empty(),
        ...decoded.cast<String, dynamic>(),
      };
      for (final key in [
        'videos',
        'tags',
        'categories',
        'contentTypes',
        'platforms',
        'orientations',
      ]) {
        final value = loaded[key];
        if (value is! Map) loaded[key] = <String, dynamic>{};
      }
      if (loaded['events'] is! List) loaded['events'] = <dynamic>[];
      final categories = loaded['categories'];
      if (categories is Map) {
        for (final fallback in ['B站视频', '抖音视频', '斗鱼视频']) {
          categories.remove(fallback);
        }
      }
      _data = loaded;
    } catch (_) {
      _data = _empty();
    }
  }

  static Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      await file.writeAsString(jsonEncode(_data));
    } catch (_) {
      // Analytics are best-effort; watching must never fail because of I/O.
    }
  }

  static void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), () {
      _saveTimer = null;
      unawaited(flush());
    });
  }

  static void record({
    required VideoStatInfo info,
    required int dwellMs,
    int positionMs = 0,
    int durationMs = 0,
  }) {
    if (dwellMs <= 0 || info.platform.isEmpty || info.id.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final videos = _map(_data, 'videos');
    final key = '${info.platform}:${info.id}';
    final video = _map(videos, key);
    final tags = _cleanTags(info.tags);
    final category = _cleanCategory(info.category);
    final contentType = info.contentType.trim().isEmpty
        ? 'video'
        : info.contentType.trim();
    final orientation = info.orientation.trim();
    final previousDwell = _int(video['dwellMs']);
    final previousSessions = _int(video['sessions']);
    final resolvedDuration = durationMs > 0
        ? durationMs
        : (info.durationMs > 0 ? info.durationMs : _int(video['durationMs']));
    video.addAll(<String, dynamic>{
      'platform': info.platform,
      'id': info.id,
      'title': _nonEmpty(info.title, _text(video['title'])),
      'author': _nonEmpty(info.author, _text(video['author'])),
      'tags': tags,
      'category': category,
      'contentType': contentType,
      'orientation': _nonEmpty(orientation, _text(video['orientation'])),
      'durationMs': resolvedDuration > 0
          ? resolvedDuration
          : _int(video['durationMs']),
      'dwellMs': previousDwell + dwellMs,
      'sessions': previousSessions + 1,
      'maxPositionMs': _int(video['maxPositionMs']) > positionMs
          ? _int(video['maxPositionMs'])
          : positionMs,
      'firstWatchedAt': _int(video['firstWatchedAt']) == 0
          ? now
          : _int(video['firstWatchedAt']),
      'lastWatchedAt': now,
    });
    videos[key] = video;

    _addBucket('tags', tags, dwellMs, now, info.platform);
    if (category.isNotEmpty) {
      _addBucket('categories', [category], dwellMs, now, info.platform);
    }
    _addBucket('contentTypes', [contentType], dwellMs, now, info.platform);
    _addBucket('platforms', [info.platform], dwellMs, now, info.platform);
    if (orientation.isNotEmpty) {
      _addBucket('orientations', [orientation], dwellMs, now, info.platform);
    }

    final events = _data['events'] is List
        ? (_data['events'] as List).cast<dynamic>()
        : <dynamic>[];
    events.add(<String, dynamic>{
      'at': now,
      'platform': info.platform,
      'id': info.id,
      'title': info.title,
      'dwellMs': dwellMs,
      'positionMs': positionMs,
      'durationMs': resolvedDuration,
      'tags': tags,
      'category': category,
    });
    while (events.length > _maxEvents) {
      events.removeAt(0);
    }
    _data['events'] = events;
    _data['totalDwellMs'] = _int(_data['totalDwellMs']) + dwellMs;
    _data['totalSessions'] = _int(_data['totalSessions']) + 1;
    _data['updatedAt'] = now;
    revision.value++;
    _scheduleSave();
  }

  static void _addBucket(
    String bucketName,
    List<String> names,
    int dwellMs,
    int now,
    String platform,
  ) {
    final bucket = _map(_data, bucketName);
    for (final rawName in names) {
      final name = rawName.trim();
      if (name.isEmpty) continue;
      final entry = _map(bucket, name);
      entry['dwellMs'] = _int(entry['dwellMs']) + dwellMs;
      entry['sessions'] = _int(entry['sessions']) + 1;
      entry['lastWatchedAt'] = now;
      final platforms = entry['platforms'] is Map
          ? (entry['platforms'] as Map).cast<String, dynamic>()
          : <String, dynamic>{};
      platforms[platform] = _int(platforms[platform]) + dwellMs;
      entry['platforms'] = platforms;
      bucket[name] = entry;
    }
  }

  static String _cleanCategory(String raw) {
    final value = raw.trim();
    if (value == 'B站视频' || value == '抖音视频' || value == '斗鱼视频') {
      return '';
    }
    return value;
  }

  static List<String> _cleanTags(Iterable<String> raw) {
    final result = <String>[];
    final seen = <String>{};
    for (final value in raw) {
      final tag = value.trim().replaceFirst(RegExp(r'^#+'), '');
      if (tag.isEmpty || tag.length > 40) continue;
      if (seen.add(tag)) result.add(tag);
    }
    return result;
  }

  static Map<String, dynamic> _map(Map<String, dynamic> parent, String key) {
    final existing = parent[key];
    if (existing is Map) {
      final map = existing.cast<String, dynamic>();
      parent[key] = map;
      return map;
    }
    final map = <String, dynamic>{};
    parent[key] = map;
    return map;
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  static String _text(Object? value) => value == null ? '' : value.toString();

  static String _nonEmpty(String preferred, String fallback) =>
      preferred.trim().isNotEmpty ? preferred : fallback;

  static int get totalDwellMs => _int(_data['totalDwellMs']);
  static int get totalSessions => _int(_data['totalSessions']);
  static int get videoCount => (_data['videos'] as Map?)?.length ?? 0;
  static Map<String, dynamic> get raw => _data;

  static List<Map<String, dynamic>> ranking(String bucket, {int limit = 10}) {
    final map = _data[bucket];
    if (map is! Map) return const [];
    final rows = <Map<String, dynamic>>[];
    map.forEach((key, value) {
      if (value is! Map) return;
      final row = Map<String, dynamic>.from(value);
      row['name'] = key.toString();
      rows.add(row);
    });
    rows.sort((a, b) => _int(b['dwellMs']).compareTo(_int(a['dwellMs'])));
    return rows.take(limit).toList();
  }

  static List<Map<String, dynamic>> recentVideos({int limit = 12}) {
    final map = _data['videos'];
    if (map is! Map) return const [];
    final rows = <Map<String, dynamic>>[];
    map.forEach((key, value) {
      if (value is! Map) return;
      final row = Map<String, dynamic>.from(value);
      row['key'] = key.toString();
      rows.add(row);
    });
    rows.sort(
      (a, b) => _int(b['lastWatchedAt']).compareTo(_int(a['lastWatchedAt'])),
    );
    return rows.take(limit).toList();
  }

  static String formatDuration(int milliseconds) {
    final seconds = milliseconds ~/ 1000;
    if (seconds < 60) return '$seconds秒';
    final minutes = seconds ~/ 60;
    if (minutes < 60) {
      final rest = seconds % 60;
      return rest == 0 ? '$minutes分' : '$minutes分$rest秒';
    }
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return rest == 0 ? '$hours小时' : '$hours小时$rest分';
  }
}
