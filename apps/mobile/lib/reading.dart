import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'design_tokens.dart';
import 'glass.dart';

enum ReadingPlatform { all, zhihu, weibo, xiaohongshu }

extension ReadingPlatformInfo on ReadingPlatform {
  String get key => switch (this) {
    ReadingPlatform.all => 'all',
    ReadingPlatform.zhihu => 'zhihu',
    ReadingPlatform.weibo => 'weibo',
    ReadingPlatform.xiaohongshu => 'xiaohongshu',
  };

  String get label => switch (this) {
    ReadingPlatform.all => '全部',
    ReadingPlatform.zhihu => '知乎',
    ReadingPlatform.weibo => '微博',
    ReadingPlatform.xiaohongshu => '小红书',
  };

  String get sourceLabel => switch (this) {
    ReadingPlatform.all => '全部',
    ReadingPlatform.zhihu => '知乎',
    ReadingPlatform.weibo => '微博',
    ReadingPlatform.xiaohongshu => '小红书',
  };
}

class ReadingItem {
  const ReadingItem({
    required this.platform,
    required this.title,
    required this.url,
    required this.rank,
    this.summary = '',
    this.hot = '',
    this.cover = '',
  });

  final ReadingPlatform platform;
  final String title;
  final String url;
  final int rank;
  final String summary;
  final String hot;
  final String cover;

  String get id => '${platform.key}:$url';
}

class ReadingFetchResult {
  const ReadingFetchResult({required this.items, required this.errors});

  final List<ReadingItem> items;
  final Map<ReadingPlatform, String> errors;

  bool get hasError => errors.isNotEmpty;
}

List<ReadingItem> parseReadingPayload(String platformKey, dynamic decoded) {
  final platform = switch (platformKey) {
    'zhihu' => ReadingPlatform.zhihu,
    'weibo' => ReadingPlatform.weibo,
    'xiaohongshu' => ReadingPlatform.xiaohongshu,
    _ => throw FormatException('unknown reading platform: $platformKey'),
  };
  if (decoded is! Map)
    throw const FormatException('reading response is not an object');
  if (decoded['code'] != 200) {
    throw FormatException('${decoded['message'] ?? 'reading upstream error'}');
  }
  final rawData = decoded['data'];
  final List<dynamic> raw;
  if (rawData is List) {
    raw = rawData;
  } else if (rawData is Map && rawData['data'] is List) {
    raw = rawData['data'] as List;
  } else {
    return const [];
  }
  final items = <ReadingItem>[];
  for (var i = 0; i < raw.length; i++) {
    final row = raw[i];
    if (row is! Map) continue;
    final title = (row['title'] ?? '').toString().trim();
    final url = (row['link'] ?? row['url'] ?? '').toString().trim();
    if (title.isEmpty) continue;
    items.add(
      ReadingItem(
        platform: platform,
        title: title,
        url: url,
        rank: i + 1,
        summary: (row['detail'] ?? row['description'] ?? '').toString().trim(),
        hot: (row['hot_value_desc'] ?? row['hot_value'] ?? row['hot'] ?? '')
            .toString()
            .trim(),
        cover: (row['cover'] ?? '').toString().trim(),
      ),
    );
  }
  return items;
}

class ReadingCache {
  static final Map<ReadingPlatform, ReadingFetchResult> _results = {};
  static ReadingPlatform lastPlatform = ReadingPlatform.all;
  static const Duration maxAge = Duration(minutes: 10);
  static DateTime? _updatedAt;

  static ReadingFetchResult? get(ReadingPlatform platform) {
    final updated = _updatedAt;
    if (updated == null || DateTime.now().difference(updated) > maxAge) {
      return null;
    }
    return _results[platform];
  }

  static void put(ReadingPlatform platform, ReadingFetchResult result) {
    if (result.items.isEmpty) return;
    _results[platform] = result;
    _updatedAt = DateTime.now();
  }
}

class ReadingFetcher {
  static const _headers = {
    'user-agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'accept': 'application/json,text/plain,*/*',
  };

  static String endpointFor(ReadingPlatform platform) => switch (platform) {
    ReadingPlatform.all => 'https://60s.viki.moe/v2/zhihu',
    ReadingPlatform.zhihu => 'https://60s.viki.moe/v2/zhihu',
    ReadingPlatform.weibo => 'https://60s.viki.moe/v2/weibo',
    ReadingPlatform.xiaohongshu => 'https://60s.viki.moe/v2/rednote',
  };

  static Future<ReadingFetchResult> fetch(ReadingPlatform platform) async {
    final targets = platform == ReadingPlatform.all
        ? const [
            ReadingPlatform.zhihu,
            ReadingPlatform.weibo,
            ReadingPlatform.xiaohongshu,
          ]
        : [platform];
    final results = await Future.wait(targets.map(_fetchOne));
    final items = <ReadingItem>[];
    final errors = <ReadingPlatform, String>{};
    for (final result in results) {
      items.addAll(result.$1);
      final error = result.$2;
      if (error != null) errors[result.$3] = error;
    }
    return ReadingFetchResult(items: items, errors: errors);
  }

  static Future<(List<ReadingItem>, String?, ReadingPlatform)> _fetchOne(
    ReadingPlatform platform,
  ) async {
    // HarmonyOS devices can have high packet loss / slow TLS handshakes to the
    // public aggregate host. Retry one transient transport failure before
    // surfacing an error so a single lost connection does not empty a source.
    String? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final request = await client.getUrl(Uri.parse(endpointFor(platform)));
        _headers.forEach(request.headers.set);
        final response = await request.close().timeout(
          const Duration(seconds: 12),
        );
        final body = await utf8.decoder.bind(response).join();
        if (response.statusCode != 200) {
          return (<ReadingItem>[], 'HTTP ${response.statusCode}', platform);
        }
        final decoded = jsonDecode(body);
        return (parseReadingPayload(platform.key, decoded), null, platform);
      } catch (e) {
        lastError = e.toString().replaceFirst('FormatException: ', '');
      } finally {
        client.close(force: true);
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }
    return (<ReadingItem>[], lastError ?? '网络错误', platform);
  }
}

class ReadingPage extends StatefulWidget {
  const ReadingPage({super.key});

  @override
  State<ReadingPage> createState() => _ReadingPageState();
}

class _ReadingPageState extends State<ReadingPage> {
  late ReadingPlatform _platform;
  List<ReadingItem> _items = const [];
  Map<ReadingPlatform, String> _errors = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _platform = ReadingCache.lastPlatform;
    final cached = ReadingCache.get(_platform);
    if (cached != null) {
      _items = cached.items;
      _errors = cached.errors;
      _loading = false;
    }
    unawaited(_load());
  }

  Future<void> _load() async {
    final cached = ReadingCache.get(_platform);
    if (mounted) {
      setState(() {
        _loading = true;
        if (cached != null) {
          _items = cached.items;
          _errors = cached.errors;
        }
      });
    }
    final result = await ReadingFetcher.fetch(_platform);
    if (!mounted) return;
    if (result.items.isNotEmpty || cached == null) {
      ReadingCache.put(_platform, result);
    }
    setState(() {
      _items = result.items.isEmpty && cached != null
          ? cached.items
          : result.items;
      _errors = result.errors;
      _loading = false;
    });
  }

  void _select(ReadingPlatform platform) {
    if (_platform == platform) return;
    ReadingCache.lastPlatform = platform;
    final cached = ReadingCache.get(platform);
    setState(() {
      _platform = platform;
      _items = cached?.items ?? const [];
      _errors = cached?.errors ?? const {};
    });
    unawaited(_load());
  }

  Future<void> _open(ReadingItem item) async {
    if (item.url.isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReadingWebPage(title: item.title, url: item.url),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassScaffold(
      appBar: AppBar(
        title: const Text('阅读'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _load,
            icon: _loading
                ? const SizedBox(
                    width: AppIconSize.sm,
                    height: AppIconSize.sm,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final platform in ReadingPlatform.values) ...[
                    _FilterChip(
                      label: platform.label,
                      selected: _platform == platform,
                      onTap: () => _select(platform),
                    ),
                    if (platform != ReadingPlatform.values.last)
                      const SizedBox(width: AppSpacing.xs),
                  ],
                ],
              ),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_errors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: AppInlineNotice(
                message: _errors.entries
                    .map((entry) => '${entry.key.label}：${entry.value}')
                    .join('；'),
                compact: true,
                actionLabel: _loading ? null : '重试',
                onAction: _loading ? null : _load,
              ),
            ),
          Expanded(
            child: _items.isEmpty && !_loading
                ? Center(
                    child: Text(
                      '暂无可显示内容',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.xxxl,
                    ),
                    itemCount: _items.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.sm),
                    itemBuilder: (context, index) {
                      final item = _items[index];
                      return _ReadingTile(item: item, onTap: () => _open(item));
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              '热点数据来自公开聚合服务 60s；点击条目在应用内打开',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      labelStyle: TextStyle(
        fontSize: AppTextSize.label,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      ),
      labelPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onSelected: (value) {
        if (value) onTap();
      },
    );
  }
}

class _ReadingTile extends StatelessWidget {
  const _ReadingTile({required this.item, required this.onTap});

  final ReadingItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = switch (item.platform) {
      ReadingPlatform.zhihu => AppColors.zhihuBrand,
      ReadingPlatform.weibo => AppColors.weiboBrand,
      ReadingPlatform.xiaohongshu => AppColors.xiaohongshuBrand,
      ReadingPlatform.all => AppColors.primary,
    };
    return GlassPanel(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 32,
            child: Text(
              '${item.rank}',
              style: TextStyle(
                color: item.rank <= 3 ? color : AppColors.textTertiary,
                fontSize: AppTextSize.title,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.xxs,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(AppRadius.badge),
                        border: Border.all(
                          color: color.withValues(alpha: 0.5),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        item.platform.sourceLabel,
                        style: TextStyle(
                          color: Color.lerp(AppColors.white, color, 0.22),
                          fontSize: AppTextSize.caption,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (item.hot.isNotEmpty) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Icon(
                        Icons.local_fire_department_rounded,
                        size: AppIconSize.caption,
                        color: AppColors.warningOrange,
                      ),
                      const SizedBox(width: 2),
                      Flexible(
                        child: Text(
                          item.hot,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: AppTextSize.caption,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  item.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: AppTextSize.bodyLarge,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
                if (item.summary.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    item.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: AppTextSize.bodySmall,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          const Icon(
            Icons.chevron_right_rounded,
            color: AppColors.textTertiary,
            size: AppIconSize.md,
          ),
        ],
      ),
    );
  }
}

class ReadingWebPage extends StatefulWidget {
  const ReadingWebPage({super.key, required this.title, required this.url});

  final String title;
  final String url;

  @override
  State<ReadingWebPage> createState() => _ReadingWebPageState();
}

class _ReadingWebPageState extends State<ReadingWebPage> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..loadRequest(Uri.parse(widget.url));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}
