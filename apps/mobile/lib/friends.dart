import 'dart:convert';
import 'dart:io';

import 'session.dart';

class BilibiliFriend {
  const BilibiliFriend({
    required this.mid,
    required this.name,
    required this.face,
    required this.sign,
  });

  final String mid;
  final String name;
  final String face;
  final String sign;
}

List<BilibiliFriend> parseBilibiliFriendsPayload(dynamic decoded) {
  if (decoded is! Map || decoded['code'] != 0) return const [];
  final data = decoded['data'];
  if (data is! Map) return const [];
  final list = data['list'];
  if (list is! List) return const [];
  final friends = <BilibiliFriend>[];
  for (final raw in list) {
    if (raw is! Map) continue;
    final mid = (raw['mid'] ?? '').toString().trim();
    final name = (raw['uname'] ?? '').toString().trim();
    if (mid.isEmpty || name.isEmpty) continue;
    var face = (raw['face'] ?? '').toString().trim();
    if (face.startsWith('//')) face = 'https:$face';
    if (face.startsWith('http://')) face = 'https://${face.substring(7)}';
    friends.add(
      BilibiliFriend(
        mid: mid,
        name: name,
        face: face,
        sign: (raw['sign'] ?? '').toString().trim(),
      ),
    );
  }
  return friends;
}

Future<List<BilibiliFriend>> loadBilibiliFriends() async {
  final cookie = BilibiliSession.cookie;
  if (cookie == null || cookie.isEmpty) return const [];
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client.getUrl(
      Uri.parse('https://api.bilibili.com/x/relation/friends?pn=1&ps=50'),
    );
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    );
    request.headers.set(HttpHeaders.cookieHeader, cookie);
    request.headers.set(HttpHeaders.refererHeader, 'https://www.bilibili.com/');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final body = await utf8.decoder.bind(response).join();
    final decoded = jsonDecode(body);
    if (decoded is! Map || decoded['code'] != 0) {
      throw StateError(
        decoded is Map ? '${decoded['message'] ?? decoded['code']}' : '返回格式异常',
      );
    }
    return parseBilibiliFriendsPayload(decoded);
  } finally {
    client.close(force: true);
  }
}
