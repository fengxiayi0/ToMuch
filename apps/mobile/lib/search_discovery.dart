import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// The currently playing Douyin video, used by the search mid-page for
/// "大家都在搜" related keywords. Kept in a tiny shared holder so the search
/// route does not need to duplicate the feed's full entry model.
class CurrentDouyinVideo {
  static String title = '';
  static List<String> tags = const [];

  static void update({required String title, required List<String> tags}) {
    CurrentDouyinVideo.title = title;
    CurrentDouyinVideo.tags = List<String>.unmodifiable(tags);
  }

  static void clear() {
    title = '';
    tags = const [];
  }

  static List<String> get relatedTerms {
    final terms = <String>[];
    void add(String value) {
      final clean = value
          .replaceAll('#', '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (clean.length < 2 || clean.length > 30) return;
      if (!terms.contains(clean)) terms.add(clean);
    }

    for (final tag in tags) {
      add(tag);
    }
    for (final match in RegExp(r'#([^\s#]+)').allMatches(title)) {
      add(match.group(1)!);
    }
    for (final part in title.split(RegExp(r'[\s#]+'))) {
      add(part);
    }
    return terms.take(6).toList(growable: false);
  }
}

class SearchHotSection {
  const SearchHotSection({
    required this.platform,
    required this.label,
    required this.keywords,
    this.error,
  });

  final String platform;
  final String label;
  final List<String> keywords;
  final String? error;
}

class SearchDiscovery {
  SearchDiscovery({required this.sections, required this.loading});

  final List<SearchHotSection> sections;
  final bool loading;

  bool get hasData => sections.any((section) => section.keywords.isNotEmpty);
  bool get hasError => sections.any((section) => section.error != null);
}

List<String> parseBilibiliHotWords(dynamic decoded) {
  if (decoded is! Map) return const [];
  final raw = decoded['list'];
  if (raw is! List) return const [];
  final result = <String>[];
  for (final row in raw) {
    if (row is! Map) continue;
    final text = (row['show_name'] ?? row['keyword'] ?? '').toString().trim();
    if (text.isNotEmpty && !result.contains(text)) result.add(text);
  }
  return result.take(10).toList(growable: false);
}

List<String> parseDouyinHotWords(dynamic decoded) {
  if (decoded is! Map) return const [];
  final raw = decoded['data'];
  final Iterable<dynamic> rows = raw is List ? raw : const [];
  final result = <String>[];
  for (final row in rows) {
    if (row is! Map) continue;
    final text = (row['title'] ?? row['word'] ?? '').toString().trim();
    if (text.isNotEmpty && !result.contains(text)) result.add(text);
  }
  return result.take(10).toList(growable: false);
}

List<String> parseDouyuHotWords(dynamic decoded) {
  if (decoded is! Map) return const [];
  final data = decoded['data'];
  if (data is! Map) return const [];
  final raw = data['list'];
  if (raw is! List) return const [];
  final result = <String>[];
  for (final row in raw) {
    if (row is! Map) continue;
    final text = (row['kw'] ?? '').toString().trim();
    if (text.isNotEmpty && !result.contains(text)) result.add(text);
  }
  return result.take(10).toList(growable: false);
}

class SearchDiscoveryService {
  static const _ua =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static Future<List<String>> _getJson(
    String url,
    List<String> Function(dynamic) parse,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, _ua);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/json,text/plain,*/*',
      );
      request.headers.set(
        HttpHeaders.refererHeader,
        'https://www.bilibili.com/',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final body = await utf8.decoder.bind(response).join();
      return parse(jsonDecode(body));
    } finally {
      client.close(force: true);
    }
  }

  static Future<SearchDiscovery> load() async {
    Future<SearchHotSection> one(
      String platform,
      String label,
      String url,
      List<String> Function(dynamic) parse,
    ) async {
      try {
        final words = await _getJson(url, parse);
        return SearchHotSection(
          platform: platform,
          label: label,
          keywords: words,
          error: words.isEmpty ? '暂无热搜' : null,
        );
      } catch (e) {
        return SearchHotSection(
          platform: platform,
          label: label,
          keywords: const [],
          error: e.toString().replaceFirst('HttpException: ', ''),
        );
      }
    }

    final sections = await Future.wait([
      one(
        'bilibili',
        'B站热搜',
        'https://s.search.bilibili.com/main/hotword?limit=10',
        parseBilibiliHotWords,
      ),
      one(
        'douyin',
        '抖音热搜',
        'https://60s.viki.moe/v2/douyin',
        parseDouyinHotWords,
      ),
      one(
        'douyu',
        '斗鱼热搜',
        'https://www.douyu.com/wgapi/livenc/search/searchWordDefault',
        parseDouyuHotWords,
      ),
    ]);
    return SearchDiscovery(sections: sections, loading: false);
  }
}

/// Keep this helper available to tests and future keyword-based sections.
bool containsSearchTerm(List<String> terms, String value) =>
    terms.any((term) => term.toLowerCase().contains(value.toLowerCase()));
