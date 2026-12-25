import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Persistent per-source metadata queue for the home feed.
///
/// The queue stores resolved direct URLs as well as the selected quality and
/// mix ratio, so a cold start can reuse the last queue without re-running the
/// platform resolvers. It still does not persist the video bytes themselves.
class FeedCache {
  static const maxAge = Duration(hours: 2);

  static String _safeKey(String source) =>
      source.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  static Future<File> _file(String source) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/feed_queue_${_safeKey(source)}.json');
  }

  static Future<File> _legacyFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/feed_queue.json');
  }

  static bool _ratioMatches(Map<String, dynamic> decoded, double? ratio) {
    if (ratio == null) return true;
    final saved = decoded['mixBiliRatio'];
    if (saved is! num) {
      // Legacy queues predate the ratio controller and were built 50/50.
      return (ratio - 0.5).abs() < 0.0005;
    }
    return (saved.toDouble() - ratio).abs() < 0.0005;
  }

  static Future<List<Map<String, dynamic>>> load(
    String source, {
    double? mixBiliRatio,
  }) async {
    try {
      var file = await _file(source);
      if (!await file.exists()) {
        final legacy = await _legacyFile();
        if (!await legacy.exists()) return const [];
        final legacyRaw = jsonDecode(await legacy.readAsString());
        if (legacyRaw is! Map) return const [];
        final legacyDecoded = Map<String, dynamic>.from(legacyRaw);
        if ('${legacyDecoded['source'] ?? ''}' != source ||
            !_ratioMatches(legacyDecoded, mixBiliRatio)) {
          return const [];
        }
        file = legacy;
      }
      final decodedRaw = jsonDecode(await file.readAsString());
      if (decodedRaw is! Map) return const [];
      final decoded = Map<String, dynamic>.from(decodedRaw);
      if ('${decoded['source'] ?? ''}' != source) return const [];
      final savedAt = (decoded['savedAt'] as num?)?.toInt() ?? 0;
      final age = DateTime.now().millisecondsSinceEpoch - savedAt;
      if (savedAt <= 0 || age < 0 || age > maxAge.inMilliseconds) {
        await file.delete();
        return const [];
      }
      if (!_ratioMatches(decoded, mixBiliRatio)) {
        await file.delete();
        return const [];
      }
      final rawItems = decoded['items'];
      if (rawItems is! List) return const [];
      return rawItems
          .whereType<Map>()
          .map((item) => item.cast<String, dynamic>())
          .toList();
    } catch (_) {
      // Corrupt queues are dropped; the normal network flow takes over.
      try {
        await (await _file(source)).delete();
      } catch (_) {}
      return const [];
    }
  }

  static Future<void> save(
    String source,
    List<Map<String, dynamic>> items, {
    double? mixBiliRatio,
  }) async {
    try {
      final file = await _file(source);
      if (items.isEmpty) {
        if (await file.exists()) await file.delete();
        return;
      }
      await file.writeAsString(
        jsonEncode({
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'source': source,
          'mixBiliRatio': mixBiliRatio,
          'items': items,
        }),
      );
    } catch (_) {
      // The queue is best-effort and must never block playback.
    }
  }
}
