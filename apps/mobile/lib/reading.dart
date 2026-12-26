import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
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
    this.author = '',
    this.publishedAt = '',
    this.meta = '',
  });

  final ReadingPlatform platform;
  final String title;
  final String url;
  final int rank;
  final String summary;
  final String hot;
  final String cover;
  final String author;
  final String publishedAt;
  final String meta;

  String get id => '${platform.key}:$url';

  String get metaLine => [
    if (author.isNotEmpty) author,
    if (meta.isNotEmpty) meta,
    if (publishedAt.isNotEmpty) publishedAt,
  ].join(' · ');

  Map<String, dynamic> toJson() => {
    'platform': platform.key,
    'title': title,
    'url': url,
    'rank': rank,
    'summary': summary,
    'hot': hot,
    'cover': cover,
    'author': author,
    'publishedAt': publishedAt,
    'meta': meta,
  };

  factory ReadingItem.fromJson(Map<String, dynamic> json) => ReadingItem(
    platform: _readingPlatformFromKey(json['platform']?.toString() ?? ''),
    title: (json['title'] ?? '').toString(),
    url: (json['url'] ?? '').toString(),
    rank: (json['rank'] as num?)?.toInt() ?? 0,
    summary: (json['summary'] ?? '').toString(),
    hot: (json['hot'] ?? '').toString(),
    cover: (json['cover'] ?? '').toString(),
    author: (json['author'] ?? '').toString(),
    publishedAt: (json['publishedAt'] ?? '').toString(),
    meta: (json['meta'] ?? '').toString(),
  );
}

ReadingPlatform _readingPlatformFromKey(String key) => switch (key) {
  'zhihu' => ReadingPlatform.zhihu,
  'weibo' => ReadingPlatform.weibo,
  'xiaohongshu' => ReadingPlatform.xiaohongshu,
  _ => ReadingPlatform.all,
};

class ReadingFetchResult {
  const ReadingFetchResult({required this.items, required this.errors});

  final List<ReadingItem> items;
  final Map<ReadingPlatform, String> errors;

  bool get hasError => errors.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'items': [for (final item in items) item.toJson()],
    'errors': {for (final entry in errors.entries) entry.key.key: entry.value},
  };

  factory ReadingFetchResult.fromJson(Map<String, dynamic> json) {
    final items = (json['items'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => ReadingItem.fromJson(row.cast<String, dynamic>()))
        .where((item) => item.title.isNotEmpty)
        .toList(growable: false);
    final errors = <ReadingPlatform, String>{};
    final rawErrors = json['errors'];
    if (rawErrors is Map) {
      for (final entry in rawErrors.entries) {
        final platform = _readingPlatformFromKey(entry.key.toString());
        if (platform == ReadingPlatform.all) continue;
        errors[platform] = entry.value.toString();
      }
    }
    return ReadingFetchResult(items: items, errors: errors);
  }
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
    final authorRaw = row['author'];
    final author = authorRaw is Map
        ? (authorRaw['name'] ?? '').toString().trim()
        : (row['author_name'] ?? '').toString().trim();
    final answerCount = (row['answer_cnt'] as num?)?.toInt() ?? 0;
    final followerCount = (row['follower_cnt'] as num?)?.toInt() ?? 0;
    final commentCount = (row['comment_cnt'] as num?)?.toInt() ?? 0;
    final wordType = (row['word_type'] ?? '').toString().trim();
    final stats = <String>[
      if (answerCount > 0) '$answerCount 回答',
      if (followerCount > 0) '$followerCount 关注',
      if (commentCount > 0) '$commentCount 评论',
      if (wordType.isNotEmpty) wordType,
    ];
    items.add(
      ReadingItem(
        platform: platform,
        title: title,
        url: url,
        rank: i + 1,
        summary: (row['detail'] ?? row['description'] ?? '').toString().trim(),
        hot:
            (row['hot_value_desc'] ??
                    row['hot_value'] ??
                    row['hot'] ??
                    row['score'] ??
                    '')
                .toString()
                .trim(),
        cover: (row['cover'] ?? '').toString().trim(),
        author: author == '用户' ? '' : author,
        publishedAt: _readingTimeLabel(row),
        meta: stats.join(' · '),
      ),
    );
  }
  return items;
}

String _readingTimeLabel(Map<dynamic, dynamic> row) {
  final created = (row['created'] ?? '').toString().trim();
  if (created.isNotEmpty)
    return created.length >= 16 ? created.substring(0, 16) : created;
  final raw = row['created_at'];
  final ms = raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}');
  if (ms == null || ms <= 0) return '';
  final value = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: false);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
}

/// Zhihu's public hot-list endpoint. Used only as a fallback when the
/// aggregated source is rate-limited or unreachable.
List<ReadingItem> parseZhihuHotPayload(dynamic decoded) {
  if (decoded is! Map) return const [];
  final data = decoded['data'];
  if (data is! List) return const [];
  final items = <ReadingItem>[];
  for (var i = 0; i < data.length; i++) {
    final row = data[i];
    if (row is! Map) continue;
    final target = row['target'];
    if (target is! Map) continue;
    final title = (target['title'] ?? '').toString().trim();
    if (title.isEmpty) continue;
    final id = (target['id'] ?? '').toString().trim();
    final targetUrl = (target['url'] ?? row['url'] ?? '').toString().trim();
    final url = id.isNotEmpty
        ? 'https://www.zhihu.com/question/$id'
        : targetUrl;
    items.add(
      ReadingItem(
        platform: ReadingPlatform.zhihu,
        title: title,
        url: url,
        rank: i + 1,
        summary: (target['excerpt'] ?? '').toString().trim(),
        hot: (row['detail_text'] ?? '').toString().trim(),
      ),
    );
  }
  return items;
}

/// Weibo's public hot-search endpoint. Used as a direct fallback when the
/// shared aggregate host is slow or rate-limited.
List<ReadingItem> parseWeiboHotPayload(dynamic decoded) {
  if (decoded is! Map) return const [];
  final data = decoded['data'];
  if (data is! Map) return const [];
  final realtime = data['realtime'];
  if (realtime is! List) return const [];
  final items = <ReadingItem>[];
  for (var i = 0; i < realtime.length; i++) {
    final row = realtime[i];
    if (row is! Map) continue;
    final word = (row['word'] ?? row['note'] ?? '').toString().trim();
    if (word.isEmpty) continue;
    final scheme = (row['word_scheme'] ?? '').toString().trim();
    final query = scheme.isNotEmpty ? scheme : word;
    items.add(
      ReadingItem(
        platform: ReadingPlatform.weibo,
        title: word,
        url: 'https://s.weibo.com/weibo?q=${Uri.encodeQueryComponent(query)}',
        rank: i + 1,
        summary: (row['note'] ?? '').toString().trim(),
        hot: (row['num'] ?? '').toString().trim(),
      ),
    );
  }
  return items;
}

class ReadingCache {
  static const _fileName = 'archipelago_reading_cache.json';
  static final Map<ReadingPlatform, ReadingFetchResult> _results = {};
  static ReadingPlatform _lastPlatform = ReadingPlatform.all;
  static const Duration maxAge = Duration(minutes: 10);
  static DateTime? _updatedAt;
  static bool _loaded = false;
  static Future<void> _writeChain = Future<void>.value();

  static ReadingPlatform get lastPlatform => _lastPlatform;

  static set lastPlatform(ReadingPlatform value) {
    if (_lastPlatform == value) return;
    _lastPlatform = value;
    _schedulePersist();
  }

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
    _schedulePersist();
  }

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      final savedPlatform = _readingPlatformFromKey(
        decoded['lastPlatform']?.toString() ?? '',
      );
      if (savedPlatform != ReadingPlatform.all) {
        _lastPlatform = savedPlatform;
      }
      final savedAt = DateTime.tryParse(decoded['savedAt']?.toString() ?? '');
      if (savedAt == null || DateTime.now().difference(savedAt) > maxAge) {
        return;
      }
      final platforms = decoded['platforms'];
      if (platforms is! Map) return;
      var restored = false;
      for (final platform in ReadingPlatform.values) {
        if (platform == ReadingPlatform.all) continue;
        final raw = platforms[platform.key];
        if (raw is! Map) continue;
        final result = ReadingFetchResult.fromJson(raw.cast<String, dynamic>());
        if (result.items.isEmpty) continue;
        _results[platform] = result;
        restored = true;
      }
      if (restored) _updatedAt = savedAt;
    } catch (_) {
      // Disk cache is an enhancement; network loading remains the source of truth.
    }
  }

  static void _schedulePersist() {
    _writeChain = _writeChain.then((_) => _persist()).catchError((_) {});
  }

  static Future<void> _persist() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      final payload = <String, dynamic>{
        'savedAt': (_updatedAt ?? DateTime.now()).toIso8601String(),
        'lastPlatform': _lastPlatform.key,
        'platforms': {
          for (final entry in _results.entries)
            entry.key.key: entry.value.toJson(),
        },
      };
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(payload), flush: true);
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
    } catch (_) {
      // Ignore cache write failures; the in-memory cache still works.
    }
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

  static Future<ReadingFetchResult> fetch(
    ReadingPlatform platform, {
    void Function(
      ReadingPlatform source,
      List<ReadingItem> items,
      String? error,
    )?
    onSource,
  }) async {
    final targets = platform == ReadingPlatform.all
        ? const [
            ReadingPlatform.zhihu,
            ReadingPlatform.weibo,
            ReadingPlatform.xiaohongshu,
          ]
        : [platform];
    final results = await Future.wait(
      targets.map((source) async {
        final result = await _fetchOne(source);
        onSource?.call(source, result.$1, result.$2);
        return result;
      }),
    );
    final items = <ReadingItem>[];
    final errors = <ReadingPlatform, String>{};
    for (final result in results) {
      var sourceItems = result.$1;
      String? error = result.$2;
      final source = result.$3;
      if (source == ReadingPlatform.weibo && sourceItems.isEmpty) {
        final direct = await _fetchWeiboDirect();
        if (direct.$1.isNotEmpty) {
          sourceItems = direct.$1;
          error = null;
        } else if (error == null) {
          error = direct.$2;
        }
      }
      items.addAll(sourceItems);
      if (error != null) errors[source] = error;
    }
    return ReadingFetchResult(items: items, errors: errors);
  }

  static Future<(List<ReadingItem>, String?, ReadingPlatform)>
  _fetchZhihuDirect() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(
        Uri.parse('https://api.zhihu.com/topstory/hot-list?limit=20'),
      );
      _headers.forEach(request.headers.set);
      request.headers.set(
        HttpHeaders.refererHeader,
        'https://www.zhihu.com/hot',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode != 200) {
        return (
          <ReadingItem>[],
          '知乎直连 HTTP ${response.statusCode}',
          ReadingPlatform.zhihu,
        );
      }
      final items = parseZhihuHotPayload(jsonDecode(body));
      return (items, items.isEmpty ? '知乎直连返回空列表' : null, ReadingPlatform.zhihu);
    } catch (e) {
      final text = e.toString().replaceFirst('FormatException: ', '');
      return (<ReadingItem>[], '知乎直连 $text', ReadingPlatform.zhihu);
    } finally {
      client.close(force: true);
    }
  }

  static Future<(List<ReadingItem>, String?, ReadingPlatform)>
  _fetchWeiboDirect() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(
        Uri.parse('https://weibo.com/ajax/side/hotSearch'),
      );
      _headers.forEach(request.headers.set);
      request.headers.set(HttpHeaders.refererHeader, 'https://weibo.com/');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode != 200) {
        return (
          <ReadingItem>[],
          '微博直连 HTTP ${response.statusCode}',
          ReadingPlatform.weibo,
        );
      }
      final items = parseWeiboHotPayload(jsonDecode(body));
      return (items, items.isEmpty ? '微博直连返回空列表' : null, ReadingPlatform.weibo);
    } catch (e) {
      final text = e.toString().replaceFirst('FormatException: ', '');
      return (<ReadingItem>[], '微博直连 $text', ReadingPlatform.weibo);
    } finally {
      client.close(force: true);
    }
  }

  static Future<(List<ReadingItem>, String?, ReadingPlatform)> _fetchOne(
    ReadingPlatform platform,
  ) async {
    if (platform == ReadingPlatform.zhihu) {
      // The direct endpoint is more reliable on HarmonyOS; the aggregate
      // payload (cover / counts / time) is still used when direct fails.
      final direct = await _fetchZhihuDirect();
      if (direct.$1.isNotEmpty) return direct;
    }
    return _fetchAggregate(platform);
  }

  static Future<(List<ReadingItem>, String?, ReadingPlatform)> _fetchAggregate(
    ReadingPlatform platform, {
    int maxAttempts = 2,
  }) async {
    // HarmonyOS devices can have high packet loss / slow TLS handshakes to the
    // public aggregate host. Retry one transient transport failure before
    // surfacing an error so a single lost connection does not empty a source.
    // The rednote endpoint is much slower than the others; give it a longer
    // connect/read window so a slow-but-successful fetch is not turned into a
    // hard error on HarmonyOS.
    String? lastError;
    final isXhs = platform == ReadingPlatform.xiaohongshu;
    final connectTimeout = Duration(seconds: isXhs ? 20 : 10);
    final responseTimeout = Duration(seconds: isXhs ? 24 : 12);
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final client = HttpClient()..connectionTimeout = connectTimeout;
      try {
        final request = await client.getUrl(Uri.parse(endpointFor(platform)));
        _headers.forEach(request.headers.set);
        final response = await request.close().timeout(responseTimeout);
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
      if (attempt + 1 < maxAttempts) {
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
  int _loadToken = 0;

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
    final platform = _platform;
    final token = ++_loadToken;
    final cached = ReadingCache.get(platform);
    if (mounted) {
      setState(() {
        _loading = true;
        if (cached != null) {
          _items = cached.items;
          _errors = cached.errors;
        }
      });
    }
    final partialItems = <ReadingPlatform, List<ReadingItem>>{};
    final partialErrors = <ReadingPlatform, String>{};
    final result = await ReadingFetcher.fetch(
      platform,
      onSource: (source, items, error) {
        if (!mounted || token != _loadToken || _platform != platform) return;
        partialItems[source] = items;
        if (error == null) {
          partialErrors.remove(source);
        } else {
          partialErrors[source] = error;
        }
        setState(() {
          _items = _orderedItems(platform, partialItems);
          _errors = Map<ReadingPlatform, String>.from(partialErrors);
        });
      },
    );
    if (!mounted || token != _loadToken || _platform != platform) return;
    if (result.items.isNotEmpty || cached == null) {
      ReadingCache.put(platform, result);
    }
    setState(() {
      _items = result.items.isEmpty && cached != null
          ? cached.items
          : result.items;
      _errors = result.errors;
      _loading = false;
    });
  }

  static List<ReadingItem> _orderedItems(
    ReadingPlatform platform,
    Map<ReadingPlatform, List<ReadingItem>> partial,
  ) {
    final order = platform == ReadingPlatform.all
        ? const [
            ReadingPlatform.zhihu,
            ReadingPlatform.weibo,
            ReadingPlatform.xiaohongshu,
          ]
        : [platform];
    return [for (final source in order) ...?partial[source]];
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
                      AppSpacing.xxxl + 16,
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
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppColors.transparent,
                  AppColors.background,
                  AppColors.background,
                ],
                stops: const [0, 0.35, 1],
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                12,
                AppSpacing.lg,
                10,
              ),
              child: Text(
                '热点数据来自知乎/微博/小红书公开接口与聚合服务；点击条目在应用内打开',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textTertiary,
                ),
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
          if (item.cover.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Image.network(
                item.cover,
                width: 64,
                height: 64,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  width: 64,
                  height: 64,
                  color: AppColors.white10,
                  child: Icon(
                    Icons.image_outlined,
                    size: AppIconSize.md,
                    color: AppColors.textTertiary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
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
                if (item.metaLine.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    item.metaLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.textTertiary,
                      fontSize: AppTextSize.caption,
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
