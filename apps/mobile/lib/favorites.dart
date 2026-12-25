import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Local-only bookmarks. No platform favorite API is available for all three
/// sources, so the UI must make it clear these are stored on this device.
class FavoriteStore {
  static const _fileName = 'favorites.json';
  static const maxEntries = 200;

  static final ValueNotifier<List<Map<String, dynamic>>> items =
      ValueNotifier<List<Map<String, dynamic>>>(const []);

  static String keyOf(String platform, String id) => '$platform:$id';

  static bool contains(String platform, String id) {
    final key = keyOf(platform, id);
    return items.value.any(
      (entry) => keyOf('${entry['platform']}', '${entry['id']}') == key,
    );
  }

  static Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return;
      final entries = <Map<String, dynamic>>[];
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        final platform = '${map['platform'] ?? ''}'.trim();
        final id = '${map['id'] ?? ''}'.trim();
        if (platform.isEmpty || id.isEmpty) continue;
        entries.add(map);
        if (entries.length >= maxEntries) break;
      }
      items.value = List<Map<String, dynamic>>.unmodifiable(entries);
    } catch (_) {
      // Missing/corrupt bookmark file must not block startup.
    }
  }

  static Future<bool> toggle(Map<String, dynamic> entry) async {
    final platform = '${entry['platform'] ?? ''}'.trim();
    final id = '${entry['id'] ?? ''}'.trim();
    if (platform.isEmpty || id.isEmpty) return false;
    final key = keyOf(platform, id);
    final next = List<Map<String, dynamic>>.from(items.value);
    final existed = next.any(
      (item) => keyOf('${item['platform']}', '${item['id']}') == key,
    );
    if (existed) {
      next.removeWhere(
        (item) => keyOf('${item['platform']}', '${item['id']}') == key,
      );
    } else {
      next.insert(0, Map<String, dynamic>.from(entry));
      if (next.length > maxEntries) next.removeRange(maxEntries, next.length);
    }
    items.value = List<Map<String, dynamic>>.unmodifiable(next);
    await _save();
    return !existed;
  }

  static Future<void> remove(String platform, String id) async {
    final key = keyOf(platform, id);
    final next = items.value
        .where((item) => keyOf('${item['platform']}', '${item['id']}') != key)
        .toList();
    if (next.length == items.value.length) return;
    items.value = List<Map<String, dynamic>>.unmodifiable(next);
    await _save();
  }

  static Future<void> _save() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      await file.writeAsString(jsonEncode(items.value));
    } catch (_) {
      // Keep the in-memory list if disk persistence is unavailable.
    }
  }
}
