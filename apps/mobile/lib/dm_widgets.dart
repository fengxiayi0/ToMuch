import 'dart:convert';

import 'design_tokens.dart';

import 'dart:io';
import 'dart:math' as math;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'chat_media_cache.dart';
import 'douyin_emoji.dart';
import 'video_view_type.dart';

const Color _dmMineColor = AppColors.dmMineBubble;
const Color _dmCardColor = AppColors.dmCard;
const Color _dmCardBorder = AppColors.borderSubtle;

String _textValue(Object? value) => (value ?? '').toString();

String _normalizeMediaUrl(String value) {
  var out = value.trim();
  if (out.startsWith('//')) out = 'https:$out';
  if (out.startsWith('http://')) out = 'https://${out.substring(7)}';
  return out;
}

String _decodeEntities(String value) {
  return value
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
}

int _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

double _doubleValue(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse('${value ?? ''}') ?? 0;
}

Map<String, dynamic>? _mapValue(Object? value) {
  if (value is Map) {
    return value.map((key, item) => MapEntry('$key', item));
  }
  if (value is String && value.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        return decoded.map((key, item) => MapEntry('$key', item));
      }
    } catch (_) {
      // Not JSON: callers fall back to the raw string.
    }
  }
  return null;
}

String _firstUrlFrom(Object? value) {
  if (value == null) return '';
  if (value is String) return _normalizeMediaUrl(value);
  if (value is List) {
    for (final item in value) {
      final url = _firstUrlFrom(item);
      if (url.isNotEmpty) return url;
    }
    return '';
  }
  if (value is Map) {
    for (final key in const [
      'origin_url_list',
      'originUrlList',
      'url_list',
      'urlList',
      'urls',
    ]) {
      final url = _firstUrlFrom(value[key]);
      if (url.isNotEmpty) return url;
    }
    for (final key in const [
      'origin_url',
      'originUrl',
      'url',
      'uri',
      'src',
      'origin_uri',
    ]) {
      final url = _firstUrlFrom(value[key]);
      if (url.isNotEmpty) return url;
    }
  }
  return '';
}

Map<String, String> _headersForUrl(String url) {
  if (url.contains('hdslb.com') ||
      url.contains('biliimg.com') ||
      url.contains('bilibili.com')) {
    return const {'Referer': 'https://www.bilibili.com/'};
  }
  if (url.contains('douyin') ||
      url.contains('douyinpic.com') ||
      url.contains('byteimg.com') ||
      url.contains('bytedance.com')) {
    return const {'Referer': 'https://www.douyin.com/'};
  }
  return const {};
}

Size _boundedImageSize(
  double width,
  double height, {
  required double maxWidth,
  required double maxHeight,
}) {
  if (width <= 0 || height <= 0) {
    return Size(maxWidth, maxWidth * 0.72);
  }
  final scale = math.min(maxWidth / width, maxHeight / height);
  return Size(width * scale, height * scale);
}

String _biliSourceLabel(Object? source, {String fallback = '分享'}) {
  switch (_intValue(source)) {
    case 2:
      return '相簿';
    case 3:
      return '文字';
    case 4:
      return '直播';
    case 5:
      return '视频';
    case 6:
      return '专栏';
    case 7:
    case 16:
    case 17:
      return '番剧';
    case 8:
      return '音乐';
    case 9:
      return '动画';
    case 10:
      return '图片';
    case 11:
      return '动态';
    default:
      return fallback;
  }
}

String? _firstNonEmptyText(Map<String, dynamic>? data, List<String> keys) {
  if (data == null) return null;
  for (final key in keys) {
    final value = data[key];
    if (value == null) continue;
    final text = _decodeEntities(value.toString()).trim();
    if (text.isNotEmpty) return text;
  }
  return null;
}

String _biliTextFromData(Map<String, dynamic>? data, String raw) {
  if (data != null) {
    final content = data['content'];
    if (content is String && content.isNotEmpty) return content;
    if (content is Map) {
      final nested = _firstNonEmptyText(
        content.map((key, value) => MapEntry('$key', value)),
        const ['text', 'content', 'title', 'desc', 'headline'],
      );
      if (nested != null) return nested;
    }
    final root = _firstNonEmptyText(data, const [
      'title',
      'text',
      'desc',
      'headline',
    ]);
    if (root != null) return root;
    return '';
  }
  final trimmed = raw.trim();
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) return '';
  return raw;
}

/// Preview text for a Bilibili last-message row. Used by the inbox tile.
String biliDmPreview(Map<String, dynamic>? message) {
  if (message == null) return '';
  final type = _intValue(message['msg_type']);
  if (_intValue(message['msg_status']) == 1) return '[消息已撤回]';
  final raw = _textValue(message['content']);
  final data = _mapValue(raw);
  if (type == 2) return '[图片]';
  if (type == 5 || type == 8) return '[消息已撤回]';
  if (type == 6) return '[表情]';
  if (type == 9 || type == 19) return '该消息暂不支持';
  if (type == 10) {
    final title = _firstNonEmptyText(data, const ['title', 'headline']) ?? '';
    return title.isEmpty ? '该消息暂不支持' : '[通知] $title';
  }
  if (type == 12) {
    final title = _firstNonEmptyText(data, const ['title', 'headline']) ?? '';
    return title.isEmpty ? '[专栏]' : '[专栏] $title';
  }
  if (type == 13) {
    final title = _firstNonEmptyText(data, const ['title']) ?? '';
    return title.isEmpty ? '[图片]' : '[图片] $title';
  }
  if (type == 14) {
    final source = _firstNonEmptyText(data, const ['source']) ?? '分享';
    final title = _firstNonEmptyText(data, const ['title', 'desc']) ?? '';
    return title.isEmpty ? '[$source]' : '[$source] $title';
  }
  if (type == 16) {
    final title = _firstNonEmptyText(data, const ['main_title', 'title']) ?? '';
    return title.isEmpty ? '[推荐]' : '[推荐] $title';
  }
  if (type == 18 || (type >= 301 && type <= 306)) {
    final hints = _biliHintTexts(data);
    return hints.isEmpty ? '该消息暂不支持' : hints.join(' ');
  }
  if (type == 7 || type == 11) {
    final title =
        _firstNonEmptyText(data, const ['headline', 'title', 'desc']) ??
        _firstNonEmptyText(data, const ['content']);
    final source = data?['source'] ?? data?['type_'];
    final badge = _biliSourceLabel(source);
    if (title != null && title.isNotEmpty) return '[$badge] $title';
    return '[$badge]';
  }
  if (type == 1) {
    final text = _biliTextFromData(data, raw);
    return text.isEmpty ? '该消息暂不支持' : text;
  }
  return '该消息暂不支持';
}

List<String> _biliHintTexts(Map<String, dynamic>? data) {
  final value = data?['content'];
  Object? decoded = value;
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return const [];
    if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
      try {
        decoded = jsonDecode(trimmed);
      } catch (_) {
        return [trimmed];
      }
    } else {
      return [trimmed];
    }
  }
  if (decoded is List) {
    final out = <String>[];
    for (final item in decoded) {
      if (item is Map) {
        final text = _textValue(item['text'] ?? item['content']).trim();
        if (text.isNotEmpty) out.add(text);
      } else if (item is String && item.trim().isNotEmpty) {
        out.add(item.trim());
      }
    }
    return out;
  }
  if (decoded is String && decoded.trim().isNotEmpty) return [decoded.trim()];
  return const [];
}

String _douyinTextFromContent(String raw, Map<String, dynamic>? content) {
  if (content != null) {
    for (final key in const ['text', 'content', 'title']) {
      final text = _textValue(content[key]);
      if (text.isNotEmpty) return text;
    }
  }
  return raw;
}

class _DmNetworkImage extends StatefulWidget {
  const _DmNetworkImage({
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.radius = 14,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final double radius;

  @override
  State<_DmNetworkImage> createState() => _DmNetworkImageState();
}

class _DmNetworkImageState extends State<_DmNetworkImage> {
  late String _normalized;
  Future<File?>? _future;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _DmNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _resolve();
  }

  void _resolve() {
    _normalized = _normalizeMediaUrl(widget.url);
    _future = _normalized.isEmpty
        ? Future<File?>.value(null)
        : ChatMediaCache.resolve(
            _normalized,
            headers: _headersForUrl(_normalized),
          );
  }

  @override
  Widget build(BuildContext context) {
    if (_normalized.isEmpty) {
      return _ImagePlaceholder(width: widget.width, height: widget.height);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: FutureBuilder<File?>(
        future: _future,
        builder: (context, snapshot) {
          final file = snapshot.data;
          if (file != null) {
            return Image.file(
              file,
              width: widget.width,
              height: widget.height,
              fit: widget.fit,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) =>
                  _ImagePlaceholder(width: widget.width, height: widget.height),
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return _ImagePlaceholder(
              width: widget.width,
              height: widget.height,
            );
          }
          return Image.network(
            _normalized,
            width: widget.width,
            cacheWidth: widget.width == null
                ? null
                : (widget.width! * 2).round(),
            height: widget.height,
            fit: widget.fit,
            headers: _headersForUrl(_normalized),
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) =>
                _ImagePlaceholder(width: widget.width, height: widget.height),
          );
        },
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({this.width, this.height});

  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width ?? 160,
      height: height ?? 120,
      decoration: BoxDecoration(
        color: AppColors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppRadius.cardSmall),
        border: Border.all(
          color: AppColors.white.withValues(alpha: 0.1),
          width: 0.8,
        ),
      ),
      child: const Icon(
        Icons.image_outlined,
        color: AppColors.white38,
        size: 30,
      ),
    );
  }
}

class _DmEmojiText extends StatelessWidget {
  const _DmEmojiText({required this.text, required this.emojis});

  final String text;
  final Map<String, String> emojis;

  @override
  Widget build(BuildContext context) {
    if (emojis.isEmpty || !text.contains('[')) {
      return Text(text);
    }
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'\[[^\[\]]+\]');
    var last = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > last) {
        spans.add(TextSpan(text: text.substring(last, match.start)));
      }
      final token = match.group(0)!;
      final path = emojis[token];
      if (path == null) {
        spans.add(TextSpan(text: token));
      } else {
        final Widget child = path.startsWith('assets/')
            ? Image.asset(
                path,
                width: 22,
                height: 22,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Text(token),
              )
            : Image.network(
                _normalizeMediaUrl(path),
                width: 22,
                height: 22,
                fit: BoxFit.contain,
                headers: _headersForUrl(path),
                errorBuilder: (_, __, ___) => Text(token),
              );
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 0.5),
              child: child,
            ),
          ),
        );
      }
      last = match.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last)));
    }
    return Text.rich(TextSpan(children: spans));
  }
}

class _DmBubble extends StatelessWidget {
  const _DmBubble({required this.child, required this.mine});

  final Widget child;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.72,
        ),
        decoration: BoxDecoration(
          color: mine ? _dmMineColor : AppColors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(AppRadius.cardSmall),
          border: Border.all(
            color: AppColors.white.withValues(alpha: 0.11),
            width: 0.8,
          ),
        ),
        child: child,
      ),
    );
  }
}

class _DmShareCard extends StatelessWidget {
  const _DmShareCard({
    required this.badge,
    required this.title,
    this.subtitle,
    this.coverUrl,
    this.onTap,
    this.showPlay = false,
  });

  final String badge;
  final String title;
  final String? subtitle;
  final String? coverUrl;
  final VoidCallback? onTap;
  final bool showPlay;

  @override
  Widget build(BuildContext context) {
    final cover = _normalizeMediaUrl(coverUrl ?? '');
    final hasCover = cover.isNotEmpty;
    final badgeChip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.black.withValues(alpha: 0.64),
        borderRadius: BorderRadius.circular(AppRadius.avatar),
        border: Border.all(
          color: AppColors.white.withValues(alpha: 0.18),
          width: 0.7,
        ),
      ),
      child: Text(
        badge,
        style: const TextStyle(
          color: AppColors.white,
          fontSize: AppTextSize.label,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    final coverWidget = AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.network(
            cover,
            fit: BoxFit.cover,
            headers: _headersForUrl(cover),
            errorBuilder: (_, __, ___) => const _ImagePlaceholder(),
          ),
          Positioned(left: 9, top: 9, child: badgeChip),
          if (showPlay)
            Center(
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.black.withValues(alpha: 0.5),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.white.withValues(alpha: 0.25),
                    width: 0.8,
                  ),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: AppColors.white,
                  size: 28,
                ),
              ),
            ),
        ],
      ),
    );
    final footer = Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!hasCover) ...[badgeChip, const SizedBox(height: 7)],
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
                if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.white.withValues(alpha: 0.56),
                      fontSize: AppTextSize.label,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onTap != null)
            const Padding(
              padding: EdgeInsets.only(left: 4, top: 1),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: AppColors.white38,
              ),
            ),
        ],
      ),
    );
    final card = Container(
      width: 200,
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: _dmCardColor,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: _dmCardBorder, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: AppColors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [if (hasCover) coverWidget, footer],
          ),
        ),
      ),
    );
    return card;
  }
}

class _DmUserCard extends StatelessWidget {
  const _DmUserCard({required this.name, required this.avatarUrl});

  final String name;
  final String avatarUrl;

  @override
  Widget build(BuildContext context) {
    final avatar = _normalizeMediaUrl(avatarUrl);
    final avatarWidget = ClipOval(
      child: SizedBox(
        width: 42,
        height: 42,
        child: avatar.isEmpty
            ? Container(
                color: AppColors.white.withValues(alpha: 0.08),
                child: const Icon(
                  Icons.person,
                  color: AppColors.white54,
                  size: 22,
                ),
              )
            : Image.network(
                avatar,
                fit: BoxFit.cover,
                cacheWidth: 96,
                headers: _headersForUrl(avatar),
                errorBuilder: (_, __, ___) => Container(
                  color: AppColors.white.withValues(alpha: 0.08),
                  child: const Icon(
                    Icons.person,
                    color: AppColors.white54,
                    size: 22,
                  ),
                ),
              ),
      ),
    );
    return Container(
      width: 200,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _dmCardColor,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: _dmCardBorder, width: 0.8),
      ),
      child: Row(
        children: [
          avatarWidget,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? '抖音用户' : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '抖音用户 · 分享名片',
                  style: TextStyle(
                    color: AppColors.white.withValues(alpha: 0.5),
                    fontSize: AppTextSize.label,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _dmSystemNotice(String text) {
  return Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: AppColors.white54,
          fontSize: AppTextSize.label,
          height: 1.4,
        ),
      ),
    ),
  );
}

Widget _dmUnsupportedNotice() => _dmSystemNotice('该消息暂不支持');

class _DouyinVoiceBubble extends StatefulWidget {
  const _DouyinVoiceBubble({
    required this.mine,
    required this.url,
    required this.seconds,
  });

  final bool mine;
  final String url;
  final int seconds;

  @override
  State<_DouyinVoiceBubble> createState() => _DouyinVoiceBubbleState();
}

class _DouyinVoiceBubbleState extends State<_DouyinVoiceBubble> {
  VideoPlayerController? _controller;
  bool _busy = false;
  bool _playing = false;
  bool _failed = false;

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onPlayerState);
      unawaited(controller.dispose());
    }
    super.dispose();
  }

  void _onPlayerState() {
    final controller = _controller;
    if (!mounted || controller == null) return;
    final value = controller.value;
    if (value.isCompleted) {
      unawaited(controller.seekTo(Duration.zero));
      if (mounted) setState(() => _playing = false);
      return;
    }
    if (_playing != value.isPlaying && mounted) {
      setState(() => _playing = value.isPlaying);
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    if (widget.url.trim().isEmpty) {
      setState(() => _failed = true);
      return;
    }
    var controller = _controller;
    if (controller == null) {
      setState(() {
        _busy = true;
        _failed = false;
      });
      controller = VideoPlayerController.networkUrl(
        Uri.parse(widget.url),
        httpHeaders: _headersForUrl(widget.url),
        viewType: preferredVideoViewType,
      );
      try {
        await controller.initialize();
        controller.addListener(_onPlayerState);
        _controller = controller;
      } catch (_) {
        await controller.dispose();
        if (mounted) {
          setState(() {
            _busy = false;
            _failed = true;
          });
        }
        return;
      }
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    try {
      if (controller.value.isPlaying) {
        await controller.pause();
      } else {
        await controller.play();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.seconds > 0 ? '语音 ${widget.seconds}″' : '语音';
    return _DmBubble(
      mine: widget.mine,
      child: InkWell(
        onTap: _toggle,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: _busy
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : Icon(
                      _failed
                          ? Icons.cloud_off_rounded
                          : (_playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded),
                      size: 18,
                    ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.graphic_eq_rounded, size: AppIconSize.subtitle),
            const SizedBox(width: 5),
            Text(label),
          ],
        ),
      ),
    );
  }
}

Widget _alignMessage(bool mine, Widget child) {
  return Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: child,
  );
}

Widget buildBiliDmMessage({
  required BuildContext context,
  required Map<String, dynamic> message,
  required bool mine,
  required Map<String, String> emojis,
  void Function(String bvid, String title)? onOpenVideo,
}) {
  final type = _intValue(message['msg_type']);
  final status = _intValue(message['msg_status']);
  final raw = _textValue(message['content']);
  final data = _mapValue(raw);
  if (status == 1 || type == 5 || type == 8) {
    return _dmSystemNotice('消息已撤回');
  }
  if (type == 9 || type == 19) return _dmUnsupportedNotice();
  if (type == 18 || (type >= 301 && type <= 306)) {
    final hints = _biliHintTexts(data);
    return hints.isEmpty
        ? _dmUnsupportedNotice()
        : _dmSystemNotice(hints.join('\n'));
  }
  if (type == 10) {
    final title = _firstNonEmptyText(data, const ['title', 'headline']) ?? '';
    final text = _firstNonEmptyText(data, const ['text', 'desc']) ?? '';
    final biz = data?['biz_content'];
    final cover = _firstUrlFrom(
      (biz is Map ? biz['cover'] ?? biz['backup_cover'] : null) ??
          data?['cover'],
    );
    if (title.isEmpty && text.isEmpty && cover.isEmpty) {
      return _dmUnsupportedNotice();
    }
    return _alignMessage(
      mine,
      _DmShareCard(
        badge: '通知',
        title: title.isEmpty ? '通知' : title,
        subtitle: text.isEmpty ? null : text,
        coverUrl: cover,
      ),
    );
  }
  if (type == 12) {
    final title = _firstNonEmptyText(data, const ['title', 'headline']) ?? '';
    final author = _firstNonEmptyText(data, const ['author']) ?? '';
    final summary = _firstNonEmptyText(data, const ['summary', 'desc']) ?? '';
    final cover = _firstUrlFrom(data?['image_urls']);
    if (title.isEmpty && author.isEmpty && summary.isEmpty && cover.isEmpty) {
      return _dmUnsupportedNotice();
    }
    return _alignMessage(
      mine,
      _DmShareCard(
        badge: '专栏',
        title: title.isEmpty ? '专栏分享' : title,
        subtitle: author.isNotEmpty
            ? author
            : (summary.isEmpty ? null : summary),
        coverUrl: cover,
      ),
    );
  }
  if (type == 13) {
    final title = _firstNonEmptyText(data, const ['title']) ?? '';
    final cover = _firstUrlFrom(data?['pic_url'] ?? data?['cover']);
    if (title.isEmpty && cover.isEmpty) return _dmUnsupportedNotice();
    return _alignMessage(
      mine,
      _DmShareCard(
        badge: '图片',
        title: title.isEmpty ? '图片分享' : title,
        coverUrl: cover,
      ),
    );
  }
  if (type == 14) {
    final title = _firstNonEmptyText(data, const ['title', 'desc']) ?? '';
    final source = _firstNonEmptyText(data, const ['source']) ?? '分享';
    final author = _firstNonEmptyText(data, const ['author']) ?? '';
    final desc = _firstNonEmptyText(data, const ['desc']) ?? '';
    final cover = _firstUrlFrom(data?['cover'] ?? data?['thumb']);
    if (title.isEmpty && author.isEmpty && desc.isEmpty && cover.isEmpty) {
      return _dmUnsupportedNotice();
    }
    return _alignMessage(
      mine,
      _DmShareCard(
        badge: source,
        title: title.isEmpty
            ? (author.isEmpty ? '分享' : '来自 $author 的分享')
            : title,
        subtitle: author.isNotEmpty ? author : (desc.isEmpty ? null : desc),
        coverUrl: cover,
      ),
    );
  }
  if (type == 16) {
    final title = _firstNonEmptyText(data, const ['main_title', 'title']) ?? '';
    final reply = _firstNonEmptyText(data, const ['reply_content']) ?? '';
    String cover = '';
    final cards = data?['sub_cards'];
    if (cards is List && cards.isNotEmpty) {
      final first = cards.first;
      if (first is Map) cover = _firstUrlFrom(first['cover_url']);
    }
    if (title.isEmpty && reply.isEmpty && cover.isEmpty) {
      return _dmUnsupportedNotice();
    }
    return _alignMessage(
      mine,
      _DmShareCard(
        badge: '推荐',
        title: title.isEmpty ? '推荐内容' : title,
        subtitle: reply.isEmpty ? null : reply,
        coverUrl: cover,
      ),
    );
  }
  if (type == 2 || type == 6) {
    final url = _normalizeMediaUrl(_textValue(data?['url']));
    if (url.isEmpty) return _dmUnsupportedNotice();
    final size = _boundedImageSize(
      _doubleValue(data?['width']),
      _doubleValue(data?['height']),
      maxWidth: MediaQuery.sizeOf(context).width * 0.58,
      maxHeight: type == 6 ? 200 : 300,
    );
    return _alignMessage(
      mine,
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: _DmNetworkImage(
          url: url,
          width: size.width,
          height: size.height,
          fit: type == 6 ? BoxFit.contain : BoxFit.cover,
        ),
      ),
    );
  }
  if (type == 7 || type == 11) {
    final title =
        _firstNonEmptyText(data, const ['headline', 'title', 'desc']) ??
        _firstNonEmptyText(data, const ['content']) ??
        '';
    final author = _firstNonEmptyText(data, const ['author']) ?? '';
    final cover = _firstUrlFrom(
      data?['thumb'] ?? data?['cover'] ?? data?['cover_url'] ?? data?['pic'],
    );
    final bvid = _firstNonEmptyText(data, const ['bvid']) ?? '';
    final source = data?['source'] ?? data?['type_'];
    var badge = _biliSourceLabel(source);
    if (bvid.isNotEmpty) badge = '视频';
    if (title.isNotEmpty || cover.isNotEmpty || author.isNotEmpty) {
      return _alignMessage(
        mine,
        _DmShareCard(
          badge: badge,
          title: title.isEmpty
              ? (author.isEmpty ? '分享' : '来自 $author 的分享')
              : title,
          subtitle: author.isEmpty ? null : author,
          coverUrl: cover,
          onTap: bvid.isEmpty ? null : () => onOpenVideo?.call(bvid, title),
        ),
      );
    }
    return _dmUnsupportedNotice();
  }
  if (type == 1) {
    var text = _biliTextFromData(data, raw);
    final localEmojis = <String, String>{};
    final emots = data?['emots'];
    if (emots is Map) {
      for (final entry in emots.entries) {
        final key = entry.key.toString();
        final url = _firstUrlFrom(entry.value);
        if (url.isNotEmpty) localEmojis[key] = url;
      }
    }
    if (text.isEmpty) return _dmUnsupportedNotice();
    final merged = <String, String>{...emojis, ...localEmojis};
    return _alignMessage(
      mine,
      _DmBubble(
        mine: mine,
        child: _DmEmojiText(text: text, emojis: merged),
      ),
    );
  }
  return _dmUnsupportedNotice();
}

Map<String, dynamic> _douyinDetails(Map<String, dynamic> content) {
  var details = Map<String, dynamic>.from(content);
  for (final key in const ['aweme_info', 'aweme_detail', 'detail', 'item']) {
    final nested = _mapValue(content[key]);
    if (nested == null) continue;
    details = <String, dynamic>{...nested, ...details};
    final author = _mapValue(nested['author']);
    final authorName = _textValue(author?['nickname'] ?? author?['name']);
    if ((details['content_name'] ?? '').toString().isEmpty &&
        authorName.isNotEmpty) {
      details['content_name'] = authorName;
    }
    if ((details['cover_url'] ?? '').toString().isEmpty) {
      final video = _mapValue(nested['video']);
      if (video != null) {
        final cover = video['cover'] ?? video['origin_cover'];
        if (cover != null) details['cover_url'] = cover;
      }
    }
    if ((details['cover_url'] ?? '').toString().isEmpty) {
      final images = nested['images'];
      if (images is List && images.isNotEmpty) {
        details['cover_url'] = images.first;
      }
    }
  }
  return details;
}

String _douyinTitle(Map<String, dynamic>? content) {
  return _firstNonEmptyText(content, const [
        'content_title',
        'title',
        'desc',
        'content',
      ]) ??
      '';
}

String _douyinAuthor(Map<String, dynamic>? content) {
  return _firstNonEmptyText(content, const [
        'content_name',
        'author',
        'nickname',
        'name',
      ]) ??
      '';
}

String _douyinCover(Map<String, dynamic>? content) {
  if (content == null) return '';
  for (final key in const [
    'cover_url',
    'content_thumb',
    'cover_url_v2',
    'cover',
    'thumb',
  ]) {
    final url = _firstUrlFrom(content[key]);
    if (url.isNotEmpty) return url;
  }
  return '';
}

Widget? _douyinVideoCard(
  Map<String, dynamic> content, {
  required bool mine,
  required String badge,
  bool showPlay = true,
}) {
  final details = _douyinDetails(content);
  final title = _douyinTitle(details);
  final author = _douyinAuthor(details);
  final cover = _douyinCover(details);
  if (title.isEmpty && author.isEmpty && cover.isEmpty) {
    return null;
  }
  return _alignMessage(
    mine,
    _DmShareCard(
      badge: badge,
      title: title.isEmpty ? '视频分享' : title,
      subtitle: author.isEmpty ? null : author,
      coverUrl: cover,
      showPlay: showPlay,
    ),
  );
}

Widget? _douyinLinkCard(Map<String, dynamic> content, {required bool mine}) {
  final details = _douyinDetails(content);
  final title = _douyinTitle(details);
  final desc = _firstNonEmptyText(details, const ['desc']) ?? '';
  final cover = _douyinCover(details);
  if (title.isEmpty && desc.isEmpty && cover.isEmpty) {
    return null;
  }
  return _alignMessage(
    mine,
    _DmShareCard(
      badge: '链接',
      title: title.isEmpty ? '网页分享' : title,
      subtitle: desc.isEmpty ? null : desc,
      coverUrl: cover,
    ),
  );
}

String? _douyinSystemText(Map<String, dynamic>? content) {
  if (content == null) return null;
  final resources = content['locale_resources'];
  if (resources is! List || resources.isEmpty) return null;
  String? text;
  for (final item in resources.whereType<Map>()) {
    if (item['lang'] == 'zh-Hans') {
      text = _textValue(item['text']);
      break;
    }
  }
  if (text == null || text.isEmpty) {
    final first = resources.whereType<Map>().firstOrNull;
    text = _textValue(first?['text']);
  }
  if (text.isEmpty) return null;
  String name(String key) {
    final list = content[key];
    if (list is List && list.isNotEmpty && list.first is Map) {
      return _textValue((list.first as Map)['nickname']);
    }
    return '';
  }

  return text
      .replaceAll('{0}', name('active_users'))
      .replaceAll('{1}', name('passive_users'));
}

Widget buildDouyinDmMessage({
  required BuildContext context,
  required Map<String, dynamic> message,
  required bool mine,
}) {
  final type = _intValue(message['type']);
  final content =
      _mapValue(message['content']) ?? _mapValue(message['contentRaw']);
  final displayText = _textValue(message['displayText']);
  final tips = _firstNonEmptyText(content, const ['tips', 'msg_hint']);
  if (type == 7 && displayText.trim().toLowerCase() == 'recall content hided') {
    return _dmSystemNotice('消息已撤回');
  }
  final systemText = _douyinSystemText(content);
  if (systemText != null) return _dmSystemNotice(systemText);

  if (type == 17 || type == 109 || type == 501) {
    final rawDuration = _intValue(
      content?['duration'] ?? content?['voice_time'],
    );
    final seconds = rawDuration > 1000
        ? (rawDuration / 1000).round()
        : rawDuration;
    final url = _firstUrlFrom(content?['resource_url'] ?? content?['url']);
    return _alignMessage(
      mine,
      _DouyinVoiceBubble(mine: mine, url: url, seconds: seconds),
    );
  }
  if (type == 73) {
    final seconds = _intValue(content?['duration']);
    return _dmSystemNotice(seconds > 0 ? '语音通话 $seconds″' : '语音通话');
  }
  if (type == 5) {
    final url = _firstUrlFrom(content?['url'] ?? content?['url_list']);
    if (url.isNotEmpty) {
      final width = _doubleValue(content?['width']);
      final height = _doubleValue(content?['height']);
      final size = _boundedImageSize(
        width,
        height,
        maxWidth: 140,
        maxHeight: 140,
      );
      return _alignMessage(
        mine,
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: _DmNetworkImage(
            url: url,
            width: width > 0 ? size.width : 120,
            height: height > 0 ? size.height : 120,
            fit: BoxFit.contain,
            radius: 10,
          ),
        ),
      );
    }
    return _dmUnsupportedNotice();
  }
  if (type == 27) {
    final url = _firstUrlFrom(content?['resource_url'] ?? content?['url_list']);
    if (url.isEmpty) return _dmUnsupportedNotice();
    final width = _doubleValue(content?['width']);
    final height = _doubleValue(content?['height']);
    final size = _boundedImageSize(
      width,
      height,
      maxWidth: MediaQuery.sizeOf(context).width * 0.58,
      maxHeight: 320,
    );
    return _alignMessage(
      mine,
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: _DmNetworkImage(
          url: url,
          width: size.width,
          height: size.height,
          fit: BoxFit.cover,
        ),
      ),
    );
  }
  if (type == 8 || type == 30) {
    final card = _douyinVideoCard(content ?? const {}, mine: mine, badge: '视频');
    return card ?? _dmUnsupportedNotice();
  }
  if (type == 77) {
    final count = _intValue(content?['image_count']);
    final card = _douyinVideoCard(
      content ?? const {},
      mine: mine,
      badge: count > 0 ? '图文 $count' : '图文',
      showPlay: false,
    );
    return card ?? _dmUnsupportedNotice();
  }
  if (type == 26) {
    final card = _douyinLinkCard(content ?? const {}, mine: mine);
    return card ?? _dmUnsupportedNotice();
  }
  if (type == 25) {
    final name = _firstNonEmptyText(content, const ['name', 'nickname']);
    final avatar = _firstUrlFrom(
      content?['avatar'] ?? content?['avatar_thumb'],
    );
    if ((name != null && name.isNotEmpty) || avatar.isNotEmpty) {
      return _alignMessage(
        mine,
        _DmUserCard(name: name ?? '', avatarUrl: avatar),
      );
    }
    return _dmUnsupportedNotice();
  }
  if (type == 105 || type == 110) {
    final card = _douyinVideoCard(
      content ?? const {},
      mine: mine,
      badge: type == 105 ? '作品' : '视频',
    );
    return card ?? _dmUnsupportedNotice();
  }
  if (type == 168) {
    final card = _douyinVideoCard(
      content ?? const {},
      mine: mine,
      badge: '文章',
      showPlay: false,
    );
    return card ?? _dmUnsupportedNotice();
  }
  if (type == 6) {
    final name = _firstNonEmptyText(content, const [
      'file_name',
      'name',
      'title',
      'content_title',
    ]);
    final cover = _firstUrlFrom(content?['cover_url'] ?? content?['cover']);
    if ((name == null || name.isEmpty) && cover.isEmpty) {
      return _dmUnsupportedNotice();
    }
    final size = _intValue(content?['size'] ?? content?['file_size']);
    final subtitle = size > 0 ? '${(size / 1024).toStringAsFixed(1)} KB' : null;
    return _alignMessage(
      mine,
      _DmShareCard(
        badge: '文件',
        title: name == null || name.isEmpty ? '文件' : name,
        subtitle: subtitle,
        coverUrl: cover,
      ),
    );
  }
  if (type == 7) {
    var text = displayText;
    if (text.isEmpty) {
      text = _douyinTextFromContent(_textValue(message['contentRaw']), content);
    }
    if (text.isEmpty) return _dmUnsupportedNotice();
    return _alignMessage(
      mine,
      _DmBubble(
        mine: mine,
        child: _DmEmojiText(text: text, emojis: kDouyinBuiltinEmojis),
      ),
    );
  }
  if (tips != null && tips.isNotEmpty) return _dmSystemNotice(tips);
  if (type == 1 || type == 1001 || type == 40001) {
    return _dmSystemNotice('系统消息');
  }
  return _dmUnsupportedNotice();
}

bool biliDmMessageIsShare(Map<String, dynamic> message) {
  final type = _intValue(message['msg_type']);
  return type == 7 ||
      type == 10 ||
      type == 11 ||
      type == 12 ||
      type == 13 ||
      type == 14 ||
      type == 16;
}

bool douyinDmMessageIsShare(Map<String, dynamic> message) {
  final type = _intValue(message['type']);
  return type == 6 ||
      type == 8 ||
      type == 77 ||
      type == 26 ||
      type == 25 ||
      type == 30 ||
      type == 105 ||
      type == 110 ||
      type == 168;
}

class _DmSenderAvatar extends StatelessWidget {
  const _DmSenderAvatar({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final normalized = _normalizeMediaUrl(url);
    return ClipOval(
      child: SizedBox(
        width: 30,
        height: 30,
        child: normalized.isEmpty
            ? Container(
                color: AppColors.white.withValues(alpha: 0.08),
                child: const Icon(
                  Icons.person,
                  color: AppColors.white54,
                  size: 17,
                ),
              )
            : Image.network(
                normalized,
                fit: BoxFit.cover,
                headers: _headersForUrl(normalized),
                errorBuilder: (_, __, ___) => Container(
                  color: AppColors.white.withValues(alpha: 0.08),
                  child: const Icon(
                    Icons.person,
                    color: AppColors.white54,
                    size: 17,
                  ),
                ),
              ),
      ),
    );
  }
}

Widget wrapDmSender({
  required Widget child,
  required bool show,
  required String name,
  required String avatarUrl,
}) {
  if (!show) return child;
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _DmSenderAvatar(url: avatarUrl),
      const SizedBox(width: 8),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (name.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 2, bottom: 4),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.white.withValues(alpha: 0.62),
                    fontSize: AppTextSize.label,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            child,
          ],
        ),
      ),
    ],
  );
}
