import 'dart:convert';

import 'package:archipelago/src/rust/api/simple.dart';
import 'package:flutter/foundation.dart';

import 'session.dart';

/// Raw first page of a video's comments. Parsing into CommentData happens in
/// the comment sheet so cached data never shares mutable UI objects.
class CommentFirstPage {
  const CommentFirstPage({
    required this.items,
    required this.total,
    required this.next,
    required this.hasMore,
  });

  final List<Map<String, dynamic>> items;
  final int total;
  final String next;
  final bool hasMore;
}

class _CacheEntry {
  _CacheEntry(this.page, this.fetchedAt);

  final CommentFirstPage page;
  final DateTime fetchedAt;
}

/// Preloads the first comment page for the active video so opening the
/// comments panel does not start at a spinner. A small TTL/LRU keeps the
/// memory bounded and lets comments refresh after a while.
class CommentPrefetch {
  CommentPrefetch._();

  static final CommentPrefetch instance = CommentPrefetch._();
  static const Duration ttl = Duration(minutes: 5);
  static const int maxEntries = 8;

  final Map<String, _CacheEntry> _cache = {};
  final Map<String, Future<CommentFirstPage>> _inflight = {};
  int _epoch = 0;

  static String keyFor(String platform, String id) => '$platform:$id';

  CommentFirstPage? peek({required String platform, required String id}) {
    final key = keyFor(platform, id);
    final entry = _cache[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.fetchedAt) > ttl) {
      _cache.remove(key);
      return null;
    }
    // Touch for a tiny LRU.
    _cache.remove(key);
    _cache[key] = entry;
    return entry.page;
  }

  bool hasFresh({required String platform, required String id}) {
    final key = keyFor(platform, id);
    final entry = _cache[key];
    if (entry == null) return false;
    if (DateTime.now().difference(entry.fetchedAt) > ttl) {
      _cache.remove(key);
      return false;
    }
    return true;
  }

  /// Returns the cached first page, joins an in-flight prefetch, or fetches it.
  Future<CommentFirstPage> ensure({
    required String platform,
    required String id,
    required int aid,
    bool force = false,
  }) async {
    final key = keyFor(platform, id);
    if (!force) {
      final cached = peek(platform: platform, id: id);
      if (cached != null) {
        debugPrint('[comments] prefetch hit $key total=${cached.total}');
        return cached;
      }
      final existing = _inflight[key];
      if (existing != null) {
        debugPrint('[comments] prefetch join $key');
        return existing;
      }
    }

    debugPrint('[comments] prefetch start $key');
    final epoch = _epoch;
    final inner = _fetch(platform: platform, id: id, aid: aid);
    _inflight[key] = inner;
    try {
      final page = await inner;
      if (epoch == _epoch) {
        _cache[key] = _CacheEntry(page, DateTime.now());
        _trim();
      }
      debugPrint(
        '[comments] prefetch ready $key total=${page.total} items=${page.items.length}',
      );
      return page;
    } catch (error) {
      debugPrint('[comments] prefetch failed $key: $error');
      rethrow;
    } finally {
      if (identical(_inflight[key], inner)) {
        _inflight.remove(key);
      }
    }
  }

  Future<CommentFirstPage> _fetch({
    required String platform,
    required String id,
    required int aid,
  }) async {
    if (platform == 'douyin') {
      var raw = await douyinCommentsPageJson(
        cookie: '',
        awemeId: id,
        cursor: '0',
        count: 10,
      );
      var decoded = jsonDecode(raw) as Map<String, dynamic>;
      var items = (decoded['items'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final total = _asInt(decoded['total']);
      if (items.length <= 1 && (total > 1 || items.isEmpty)) {
        // Match the sheet's guard for the occasional truncated Douyin page.
        final retryRaw = await douyinCommentsPageJson(
          cookie: '',
          awemeId: id,
          cursor: '0',
          count: 10,
        );
        final retryDecoded = jsonDecode(retryRaw) as Map<String, dynamic>;
        final retryItems = (retryDecoded['items'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
        if (retryItems.length > items.length) {
          raw = retryRaw;
          decoded = retryDecoded;
          items = retryItems;
        }
      }
      final next = _text(decoded['next']);
      return CommentFirstPage(
        items: items,
        total: total > 0 ? total : _asInt(decoded['total']),
        next: next,
        hasMore: decoded['has_more'] == true && next.isNotEmpty,
      );
    }
    if (platform == 'bilibili') {
      if (aid <= 0) {
        throw StateError('评论预加载缺少 B站 aid');
      }
      final raw = await bilibiliCommentsJson(
        cookie: BilibiliSession.cookie ?? '',
        aid: aid,
        page: 1,
        pageSize: 10,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final items = (decoded['items'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final next = _text(decoded['next']);
      return CommentFirstPage(
        items: items,
        total: _asInt(decoded['total']),
        next: next,
        hasMore: decoded['has_more'] == true && next.isNotEmpty,
      );
    }
    throw UnsupportedError('unsupported comment platform: $platform');
  }

  void invalidate({required String platform, required String id}) {
    _cache.remove(keyFor(platform, id));
  }

  void clear() {
    _epoch++;
    _cache.clear();
    _inflight.clear();
  }

  void _trim() {
    while (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }
}

String _text(Object? value) => value == null ? '' : value.toString();

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
