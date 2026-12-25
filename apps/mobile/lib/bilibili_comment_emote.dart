import 'dart:convert';
import 'dart:io';

import 'session.dart';

class BilibiliCommentEmote {
  const BilibiliCommentEmote({required this.text, required this.url});

  final String text;
  final String url;
}

class BilibiliCommentEmotePackage {
  const BilibiliCommentEmotePackage({required this.name, required this.emotes});

  final String name;
  final List<BilibiliCommentEmote> emotes;
}

List<BilibiliCommentEmotePackage> parseBilibiliCommentEmotes(dynamic decoded) {
  if (decoded is! Map) return const [];
  final data = decoded['data'];
  if (data is! Map) return const [];
  final packages = data['packages'];
  if (packages is! List) return const [];
  final result = <BilibiliCommentEmotePackage>[];
  for (final raw in packages) {
    if (raw is! Map) continue;
    final name = (raw['text'] ?? '').toString().trim();
    final rawEmotes = raw['emote'];
    if (name.isEmpty || rawEmotes is! List) continue;
    final emotes = <BilibiliCommentEmote>[];
    final seen = <String>{};
    for (final item in rawEmotes) {
      if (item is! Map) continue;
      final text = (item['text'] ?? '').toString().trim();
      final url = (item['url'] ?? '').toString().trim();
      if (text.isEmpty || url.isEmpty) continue;
      final normalized = url.startsWith('//')
          ? 'https:$url'
          : url.startsWith('http://')
          ? 'https://${url.substring(7)}'
          : url;
      if (!seen.add(text)) continue;
      emotes.add(BilibiliCommentEmote(text: text, url: normalized));
    }
    if (emotes.isNotEmpty) {
      result.add(BilibiliCommentEmotePackage(name: name, emotes: emotes));
    }
  }
  return result;
}

Future<List<BilibiliCommentEmotePackage>> loadBilibiliCommentEmotes() async {
  final cookie = BilibiliSession.cookie;
  if (cookie == null || cookie.isEmpty) return const [];
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final request = await client.getUrl(
      Uri.parse(
        'https://api.bilibili.com/x/emote/user/panel/web?business=reply',
      ),
    );
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    );
    request.headers.set(HttpHeaders.cookieHeader, cookie);
    request.headers.set(HttpHeaders.refererHeader, 'https://www.bilibili.com/');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) return const [];
    final body = await utf8.decoder.bind(response).join();
    final decoded = jsonDecode(body);
    if (decoded is! Map || decoded['code'] != 0) return const [];
    return parseBilibiliCommentEmotes(decoded);
  } catch (_) {
    return const [];
  } finally {
    client.close(force: true);
  }
}
