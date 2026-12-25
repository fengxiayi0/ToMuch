import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Persistent disk cache for images embedded in chat messages.
///
/// Network URLs in Bilibili/Douyin messages often expire; once downloaded, a
/// local file is preferred so reopening a cached conversation is instant and
/// does not depend on image CDN reachability.
class ChatMediaCache {
  static const int _maxBytes = 24 * 1024 * 1024;
  static final Map<String, Future<File?>> _inFlight = {};

  static Future<File?> resolve(String url, {Map<String, String>? headers}) {
    final cleaned = url.trim();
    if (cleaned.isEmpty) return Future<File?>.value(null);
    final existing = _inFlight[cleaned];
    if (existing != null) return existing;
    final future = _load(cleaned, headers);
    _inFlight[cleaned] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inFlight[cleaned], future)) {
          _inFlight.remove(cleaned);
        }
      }),
    );
    return future;
  }

  static Future<File?> _load(String url, Map<String, String>? headers) async {
    final key = _cacheKey(url);
    try {
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/chat_media');
      await folder.create(recursive: true);
      final file = File('${folder.path}/$key.img');
      if (await file.exists() && await file.length() > 0) return file;

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final request = await client.getUrl(Uri.parse(url));
        headers?.forEach((name, value) {
          request.headers.set(name, value);
        });
        final response = await request.close();
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return null;
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response) {
          builder.add(chunk);
          if (builder.length > _maxBytes) return null;
        }
        final bytes = builder.takeBytes();
        if (bytes.isEmpty) return null;
        final part = File('${file.path}.part');
        await part.writeAsBytes(bytes, flush: true);
        await part.rename(file.path);
        return file;
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      return null;
    }
  }

  static String _cacheKey(String url) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(url)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return '${hash.toRadixString(16).padLeft(8, '0')}_${url.length}';
  }
}
