import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'bilibili_live_emoji.dart';
import 'douyin_emoji.dart';
import 'douyin_remote_emoji.dart';
import 'douyu_live_emoji.dart';
import 'live_emoji_cache.dart';

/// One renderable live-chat emoji. Assets are used for the bundled Douyin
/// emotes; network URLs cover Bilibili room emotes and Douyin fallbacks.
class LiveEmoji {
  const LiveEmoji({
    required this.key,
    this.asset,
    this.url,
    required this.width,
    required this.height,
    this.headers,
  });

  final String key;
  final String? asset;
  final String? url;
  final double width;
  final double height;
  final Map<String, String>? headers;
}

/// Shared token registry for live chat list and scrolling danmaku.
class LiveEmojiRegistry {
  LiveEmojiRegistry();

  final Map<String, LiveEmoji> _byToken = {};
  final Map<String, LiveEmoji> _byExact = {};

  static LiveEmojiRegistry? _douyinCache;
  static LiveEmojiRegistry? _douyuCache;

  /// Douyin assets + remote fallback map. Reused for the whole process.
  factory LiveEmojiRegistry.douyin() {
    final cached = _douyinCache;
    if (cached != null) return cached;
    final registry = LiveEmojiRegistry();
    for (final entry in kDouyinBuiltinEmojis.entries) {
      final emoji = LiveEmoji(
        key: entry.key,
        asset: entry.value,
        width: 21,
        height: 21,
      );
      registry._byToken[entry.key] = emoji;
      registry._byExact[entry.key] = emoji;
    }
    for (final entry in kDouyinRemoteEmojis.entries) {
      if (registry._byToken.containsKey(entry.key)) continue;
      final emoji = LiveEmoji(
        key: entry.key,
        url: entry.value,
        width: 24,
        height: 24,
        headers: const {
          'Referer': 'https://www.douyin.com/',
          'User-Agent': 'Mozilla/5.0',
        },
      );
      registry._byToken[entry.key] = emoji;
      registry._byExact[entry.key] = emoji;
    }
    _douyinCache = registry;
    return registry;
  }

  /// Douyu's public chat emote list. Tokens use the [名称] form; the list is
  /// fetched from msg.douyu.com/wbapi/web/emotion and contains GIF/PNG URLs.
  factory LiveEmojiRegistry.douyuLive() {
    final cached = _douyuCache;
    if (cached != null) return cached;
    final registry = LiveEmojiRegistry();
    for (final entry in kDouyuLiveEmojis.entries) {
      final emoji = LiveEmoji(
        key: entry.key,
        url: entry.value,
        width: 24,
        height: 24,
      );
      registry._byToken[entry.key] = emoji;
      registry._byExact[entry.key] = emoji;
      registry._byExact[entry.key.substring(1, entry.key.length - 1)] = emoji;
    }
    _douyuCache = registry;
    return registry;
  }

  /// Bilibili's official live small emojis (same official_* set in every room).
  factory LiveEmojiRegistry.bilibili() {
    final registry = LiveEmojiRegistry();
    for (final entry in kBilibiliLiveDefaultEmojis.entries) {
      final spec = entry.value;
      final ratio = spec.height > 0 ? spec.width / spec.height : 1.0;
      final height = 20.0;
      final emoji = LiveEmoji(
        key: entry.key,
        url: spec.url,
        width: (height * ratio).clamp(20.0, 80.0).toDouble(),
        height: height,
        headers: const {'Referer': 'https://live.bilibili.com/'},
      );
      registry._byToken[entry.key] = emoji;
      registry._byExact[entry.key] = emoji;
      registry._byExact[entry.key.substring(1, entry.key.length - 1)] = emoji;
    }
    return registry;
  }

  /// Room-specific Bilibili emote from gethistory's `emoticon` field. Bilibili
  /// sometimes sends the emote name as plain text without brackets.
  void addBilibiliRoomEmote({
    required String text,
    required String url,
    double width = 0,
    double height = 0,
    String unique = '',
  }) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || url.isEmpty) return;
    final emoji = LiveEmoji(
      key: '[${unique.isEmpty ? trimmed : unique}]',
      url: url.replaceFirst('http://', 'https://'),
      width: width > 0 ? width.clamp(16.0, 48.0).toDouble() : 24,
      height: height > 0 ? height.clamp(16.0, 48.0).toDouble() : 24,
      headers: const {'Referer': 'https://live.bilibili.com/'},
    );
    _byExact[trimmed] = emoji;
    _byToken['[$trimmed]'] = emoji;
  }

  /// Bilibili's gethistory `emots` map supplies the URL for global live
  /// emojis such as [dog] / [妙] that are not part of the room catalog.
  void addBilibiliTokenEmoji({
    required String token,
    required String url,
    double width = 0,
    double height = 0,
  }) {
    if (!token.startsWith('[') || url.isEmpty) return;
    final emoji = LiveEmoji(
      key: token,
      url: url.replaceFirst('http://', 'https://'),
      width: width > 0 ? width.clamp(16.0, 80.0).toDouble() : 20,
      height: height > 0 ? height.clamp(16.0, 80.0).toDouble() : 20,
      headers: const {'Referer': 'https://live.bilibili.com/'},
    );
    _byToken[token] = emoji;
    _byExact[token] = emoji;
  }

  LiveEmoji? exact(String text) => _byExact[text.trim()];
  LiveEmoji? lookup(String token) => _byToken[token];

  List<LiveEmojiSpan> spans(String text) {
    if (text.isEmpty) return const [];
    final direct = _byExact[text.trim()];
    if (direct != null) return [LiveEmojiSpan('', emoji: direct)];
    final result = <LiveEmojiSpan>[];
    final pattern = RegExp(r'\[[^\[\]]+\]');
    var last = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > last) {
        result.add(LiveEmojiSpan(text.substring(last, match.start)));
      }
      final token = match.group(0)!;
      final emoji = _byToken[token];
      if (emoji != null) {
        result.add(LiveEmojiSpan('', emoji: emoji));
      } else {
        result.add(LiveEmojiSpan(token));
      }
      last = match.end;
    }
    if (last < text.length) result.add(LiveEmojiSpan(text.substring(last)));
    return result;
  }
}

class LiveEmojiSpan {
  const LiveEmojiSpan(this.text, {this.emoji});

  final String text;
  final LiveEmoji? emoji;
}

/// Renders live code-emotes as images with readable text fallback.
class LiveEmojiText extends StatelessWidget {
  const LiveEmojiText({
    super.key,
    required this.text,
    this.style,
    this.registry,
    this.leading = const [],
  });

  final String text;
  final TextStyle? style;
  final LiveEmojiRegistry? registry;
  final List<InlineSpan> leading;

  WidgetSpan _image(String fallback, LiveEmoji emoji) {
    final child = FutureBuilder<Uint8List?>(
      future: LiveEmojiCache.bytes(emoji),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return Text(fallback, style: style);
        }
        return Image.memory(
          bytes,
          width: emoji.width,
          height: emoji.height,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => Text(fallback, style: style),
        );
      },
    );
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reg = registry;
    if (reg == null || (!text.contains('[') && reg.exact(text) == null)) {
      if (leading.isEmpty) return Text(text, style: style);
      return Text.rich(
        TextSpan(
          children: [
            ...leading,
            if (text.isNotEmpty) TextSpan(text: text),
          ],
        ),
        style: style,
      );
    }
    final spans = <InlineSpan>[...leading];
    for (final span in reg.spans(text)) {
      final emoji = span.emoji;
      if (emoji == null) {
        if (span.text.isNotEmpty) {
          spans.add(TextSpan(text: span.text));
        }
      } else {
        spans.add(_image(span.text, emoji));
      }
    }
    return Text.rich(TextSpan(children: spans), style: style);
  }
}
