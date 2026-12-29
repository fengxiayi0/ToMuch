import 'dart:async';

import 'startup_priority.dart';

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:streaming_video_cache/streaming_video_cache.dart';

const int kVideoCachePoolBytes = 200 * 1024 * 1024;
const int kVideoCachePrefetchBytes = 3 * 1024 * 1024;

String videoCacheKey({
  required String platform,
  required String id,
  required int quality,
}) => '${platform}_${id}_$quality';

class _PooledCacheStore implements CacheStore {
  _PooledCacheStore({
    required this.unseen,
    required this.seen,
    required this.seenFile,
  });

  final RangeCacheStore unseen;
  final RangeCacheStore seen;
  final File seenFile;
  final Set<String> _seenKeys = <String>{};

  Future<void> init() async {
    try {
      if (await seenFile.exists()) {
        final decoded = jsonDecode(await seenFile.readAsString());
        if (decoded is List) {
          _seenKeys.addAll(decoded.map((e) => '$e'));
        }
      }
    } catch (_) {
      // A damaged pool index only loses the seen/unseen classification.
    }
  }

  @override
  int get chunkSize => unseen.chunkSize;

  bool _isSeen(String key) => _seenKeys.contains(key);

  CacheStore _storeOf(String key) => _isSeen(key) ? seen : unseen;

  @override
  bool hasChunk(String key, int index) => _storeOf(key).hasChunk(key, index);

  @override
  Future<Uint8List?> readChunk(String key, int index) =>
      _storeOf(key).readChunk(key, index);

  @override
  Future<void> putChunk(String key, int index, List<int> bytes) =>
      _storeOf(key).putChunk(key, index, bytes);

  @override
  int? totalLength(String key) => _storeOf(key).totalLength(key);

  @override
  Future<void> setTotalLength(String key, int length) =>
      _storeOf(key).setTotalLength(key, length);

  @override
  void pin(Iterable<String> keys) {
    final list = keys.toList();
    unseen.pin(list);
    seen.pin(list);
  }

  @override
  CacheUsage usage() {
    final a = unseen.usage();
    final b = seen.usage();
    return CacheUsage(
      usedBytes: a.usedBytes + b.usedBytes,
      maxBytes: a.maxBytes + b.maxBytes,
      entryCount: a.entryCount + b.entryCount,
    );
  }

  @override
  Future<void> evictKey(String key) async {
    await unseen.evictKey(key);
    await seen.evictKey(key);
    if (_seenKeys.remove(key)) {
      await _saveSeen();
    }
  }

  @override
  Future<void> clear() async {
    await unseen.clear();
    await seen.clear();
    _seenKeys.clear();
    await _saveSeen();
  }

  String _encode(String key) =>
      base64Url.encode(utf8.encode(key)).replaceAll('=', '');

  Future<void> _saveSeen() async {
    try {
      await seenFile.parent.create(recursive: true);
      await seenFile.writeAsString(jsonEncode(_seenKeys.toList()));
    } catch (_) {}
  }

  Future<void> _copyCachedEntry(String key) async {
    final encoded = _encode(key);
    final source = Directory('${unseen.directory.path}/$encoded');
    if (!await source.exists()) return;
    try {
      await for (final entity in source.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.startsWith('c')) continue;
        final index = int.tryParse(name.substring(1));
        if (index == null) continue;
        await seen.putChunk(key, index, await entity.readAsBytes());
      }
      final total = unseen.totalLength(key);
      if (total != null) await seen.setTotalLength(key, total);
    } catch (_) {
      // Partial migration is safe: missing chunks are fetched again.
    }
    await unseen.evictKey(key);
  }

  /// Moves the cached entry from the unseen pool to the recently-watched
  /// pool. New chunks for this key are written to the seen pool afterwards.
  Future<void> promote(String key) async {
    if (_seenKeys.contains(key)) return;
    await _copyCachedEntry(key);
    _seenKeys.add(key);
    await _saveSeen();
  }
}

/// Persistent, two-pool video byte cache and localhost range proxy.
///
/// Unseen/preloaded videos and recently watched videos have independent
/// 200 MiB LRU pools. The proxy transparently caches byte ranges the player
/// reads; the app additionally warms the first few MiB of each local URL so
/// the current/preloaded queue can start without waiting for the network.
class VideoCacheService {
  static final VideoCacheService instance = VideoCacheService._();

  VideoCacheService._();

  VideoCacheServer? _server;
  _PooledCacheStore? _store;
  Future<void>? _startFuture;
  HttpServer? _edgeServer;
  HttpClient? _edgeClient;
  Uri? _innerBase;
  final Map<String, int> _pinRefs = <String, int>{};
  final LinkedHashSet<String> _pinOrder = LinkedHashSet<String>();
  final Set<String> _prefetching = <String>{};
  Future<void> _lowPriorityPrefetchTail = Future<void>.value();

  bool get isReady => _server != null;

  Future<void> ensureReady() {
    _startFuture ??= _start();
    return _startFuture!;
  }

  Future<void> _start() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final root = Directory('${docs.path}/video_cache');
      await root.create(recursive: true);
      final unseen = RangeCacheStore(
        directory: Directory('${root.path}/unseen'),
        maxBytes: kVideoCachePoolBytes,
      );
      final seen = RangeCacheStore(
        directory: Directory('${root.path}/seen'),
        maxBytes: kVideoCachePoolBytes,
      );
      await unseen.init();
      await seen.init();
      final store = _PooledCacheStore(
        unseen: unseen,
        seen: seen,
        seenFile: File('${root.path}/seen_keys.json'),
      );
      await store.init();
      // RangeCacheStore enforces its cap only when writing. A pre-existing
      // over-quota pool would otherwise stay oversized until the next miss.
      await _trimPool(unseen);
      await _trimPool(seen);
      final server = VideoCacheServer(
        store: store,
        onCacheStatus: (key, servedFromCache) {
          debugPrint('[video-cache] ${servedFromCache ? 'HIT' : 'MISS'} $key');
        },
      );
      await server.start();
      _store = store;
      _server = server;
      _innerBase = Uri.parse('http://127.0.0.1:${server.port}');
      await _startEdge();
      store.pin(_pinRefs.keys);
      debugPrint(
        '[video-cache] ready ${store.usage()} pins=${_pinRefs.length}',
      );
    } catch (e) {
      debugPrint('[video-cache] init failed: $e');
    }
  }

  Future<void> _trimPool(RangeCacheStore store) async {
    try {
      await store.putChunk('__trim__', 0, const <int>[0]);
      await store.evictKey('__trim__');
    } catch (_) {}
  }

  Future<void> _startEdge() async {
    try {
      final edge = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _edgeServer = edge;
      _edgeClient = HttpClient();
      edge.listen(_handleEdge, onError: (_) {});
      debugPrint('[video-cache] edge ready port=${edge.port}');
    } catch (e) {
      debugPrint('[video-cache] edge server failed: $e');
    }
  }

  Uri _edgeUrlFor(String key) {
    final encoded = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
    final edge = _edgeServer;
    if (edge == null) {
      final inner = _innerBase!;
      return inner.replace(
        path: '/v',
        queryParameters: <String, String>{'k': key},
      );
    }
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: edge.port,
      path: '/v/$encoded',
    );
  }

  Future<void> _handleEdge(HttpRequest req) async {
    final res = req.response;
    try {
      String? key;
      final segments = req.uri.pathSegments;
      if (segments.length >= 2) {
        try {
          final raw = base64Url.decode(base64Url.normalize(segments[1]));
          key = utf8.decode(raw);
        } catch (_) {}
      }
      key ??= req.uri.queryParameters['k'];
      final client = _edgeClient;
      final innerBase = _innerBase;
      if (key == null || client == null || innerBase == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final innerUri = innerBase.replace(
        path: '/v',
        queryParameters: <String, String>{'k': key},
      );
      final innerReq = await client.openUrl(req.method, innerUri);
      for (final name in const <String>[
        HttpHeaders.rangeHeader,
        HttpHeaders.ifRangeHeader,
        HttpHeaders.acceptHeader,
        HttpHeaders.userAgentHeader,
        HttpHeaders.refererHeader,
      ]) {
        final value = req.headers.value(name);
        if (value != null) innerReq.headers.set(name, value);
      }
      final innerRes = await innerReq.close();
      res.statusCode = innerRes.statusCode;
      for (final name in const <String>[
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.cacheControlHeader,
        HttpHeaders.etagHeader,
        HttpHeaders.lastModifiedHeader,
      ]) {
        final value = innerRes.headers.value(name);
        if (value != null) res.headers.set(name, value);
      }
      res.bufferOutput = false;
      if (req.method == 'HEAD') {
        await innerRes.drain<void>();
        await res.close();
        return;
      }
      await res.addStream(innerRes);
      await res.close();
    } catch (e) {
      debugPrint('[video-cache-edge] error: $e');
      try {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
      } catch (_) {}
    }
  }

  Future<String?> localUrl({
    required String key,
    required String url,
    required Map<String, String> headers,
  }) async {
    await ensureReady();
    final server = _server;
    if (server == null || url.trim().isEmpty) return null;
    try {
      server.localUrlFor(url, headers: headers, cacheKey: key);
      return _edgeUrlFor(key).toString();
    } catch (e) {
      debugPrint('[video-cache] localUrl failed: $e');
      return null;
    }
  }

  /// Warm the first [kVideoCachePrefetchBytes] through the local proxy so the
  /// queue's next video can start immediately even after a cold launch.
  Future<void> prefetch({
    required String key,
    required String url,
    required Map<String, String> headers,
    int durationMs = 0,
    bool lowPriority = false,
  }) async {
    if (lowPriority) {
      await StartupPriority.waitForFirstFrame();
      final completer = Completer<void>();
      _lowPriorityPrefetchTail = _lowPriorityPrefetchTail.then((_) async {
        try {
          await _prefetchNow(
            key: key,
            url: url,
            headers: headers,
            durationMs: durationMs,
          );
        } finally {
          if (!completer.isCompleted) completer.complete();
        }
      });
      return completer.future;
    }
    return _prefetchNow(
      key: key,
      url: url,
      headers: headers,
      durationMs: durationMs,
    );
  }

  Future<void> _prefetchNow({
    required String key,
    required String url,
    required Map<String, String> headers,
    int durationMs = 0,
  }) async {
    await ensureReady();
    final server = _server;
    if (server == null || url.trim().isEmpty) return;
    if (!_prefetching.add(key)) return;
    try {
      server.localUrlFor(url, headers: headers, cacheKey: key);
      final local = _edgeUrlFor(key);
      final client = HttpClient();
      Future<void> warm(int bytes) async {
        final request = await client.getUrl(local);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${bytes - 1}');
        final response = await request.close();
        await response.drain<void>();
      }

      var warmedBytes = kVideoCachePrefetchBytes;
      await warm(kVideoCachePrefetchBytes);
      if (durationMs > 0) {
        final total = _store?.totalLength(key);
        if (total != null && total > 0) {
          final tenSecondBytes = (total * 10000 / durationMs).ceil();
          final target = tenSecondBytes.clamp(kVideoCachePrefetchBytes, total);
          if (target > kVideoCachePrefetchBytes) {
            warmedBytes = target;
            await warm(target);
          }
        }
      }
      client.close(force: true);
      debugPrint('[video-cache] prefetch done $key target=$warmedBytes');
    } catch (e) {
      debugPrint('[video-cache] prefetch failed: $e');
    } finally {
      _prefetching.remove(key);
    }
  }

  Future<void> markSeen(String key) async {
    await ensureReady();
    await _store?.promote(key);
  }

  void pin(String key) {
    _pinRefs[key] = (_pinRefs[key] ?? 0) + 1;
    _pinOrder.remove(key);
    _pinOrder.add(key);
    // The feed keeps only a handful of pages alive; cap stale references so a
    // pager rebuild can never pin enough entries to disable pool eviction.
    if (_pinOrder.length > 8) {
      _pinOrder.remove(_pinOrder.first);
    }
    _store?.pin(_pinOrder);
  }

  void unpin(String key) {
    final next = (_pinRefs[key] ?? 0) - 1;
    if (next <= 0) {
      _pinRefs.remove(key);
      _pinOrder.remove(key);
    } else {
      _pinRefs[key] = next;
    }
    _store?.pin(_pinOrder);
  }

  void reset() {
    _startFuture = null;
    _server = null;
    _store = null;
    _pinRefs.clear();
    _pinOrder.clear();
    _prefetching.clear();
  }
}
