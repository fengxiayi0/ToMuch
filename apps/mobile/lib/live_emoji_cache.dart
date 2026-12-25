import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import 'live_emoji.dart';

/// Disk-backed cache for live emoji images. Bundled assets are read directly;
/// Bilibili/Douyu URLs are downloaded once and reused across sessions.
class LiveEmojiCache {
  static final Map<String, Future<Uint8List?>> _bytesPending = {};
  static final Map<String, Future<ui.Image?>> _imagePending = {};
  static final Map<String, ui.Image> _images = {};
  static Directory? _cacheDir;
  static bool _cacheDirChecked = false;

  static String keyOf(LiveEmoji emoji) => emoji.asset ?? emoji.url ?? emoji.key;

  static Future<Directory?> _directory() async {
    if (_cacheDirChecked) return _cacheDir;
    _cacheDirChecked = true;
    try {
      final base = await getApplicationSupportDirectory();
      final directory = Directory('${base.path}/live_emoji');
      await directory.create(recursive: true);
      _cacheDir = directory;
    } catch (_) {
      _cacheDir = null;
    }
    return _cacheDir;
  }

  static Future<Uint8List?> bytes(LiveEmoji emoji) async {
    final asset = emoji.asset;
    if (asset != null) {
      try {
        final data = await rootBundle.load(asset);
        return data.buffer.asUint8List();
      } catch (_) {
        return null;
      }
    }
    final url = emoji.url;
    if (url == null || url.isEmpty) return null;
    return _bytesPending.putIfAbsent(
      url,
      () => _loadNetwork(url, emoji.headers),
    );
  }

  static Future<Uint8List?> _loadNetwork(
    String url,
    Map<String, String>? headers,
  ) async {
    File? file;
    try {
      final directory = await _directory();
      if (directory != null) {
        final name = md5.convert(utf8.encode(url)).toString();
        file = File('${directory.path}/$name.img');
        if (await file.exists()) {
          final existing = await file.readAsBytes();
          if (existing.isNotEmpty) return existing;
        }
      }
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      try {
        final request = await client.getUrl(Uri.parse(url));
        headers?.forEach(request.headers.set);
        final response = await request.close().timeout(
          const Duration(seconds: 10),
        );
        if (response.statusCode != 200) return null;
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response) {
          builder.add(chunk);
        }
        final bytes = builder.takeBytes();
        if (bytes.isEmpty) return null;
        if (file != null) {
          try {
            await file.writeAsBytes(bytes, flush: true);
          } catch (_) {}
        }
        return bytes;
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      return null;
    }
  }

  static Future<ui.Image?> image(LiveEmoji emoji) {
    final key = keyOf(emoji);
    final cached = _images[key];
    if (cached != null) return Future<ui.Image?>.value(cached);
    return _imagePending.putIfAbsent(key, () async {
      final bytes = await LiveEmojiCache.bytes(emoji);
      if (bytes == null) return null;
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        final image = frame.image;
        _images[key] = image;
        return image;
      } catch (_) {
        return null;
      }
    });
  }
}
