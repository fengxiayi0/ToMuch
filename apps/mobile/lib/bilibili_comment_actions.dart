import 'dart:convert';
import 'dart:io';

/// Like or un-like one Bilibili comment (rpid). Requires the web cookie and
/// bili_jct csrf token. Returns the decoded Bilibili JSON object.
Future<Map<String, dynamic>> bilibiliCommentLike({
  required String cookie,
  required String csrf,
  required int aid,
  required String rpid,
  required bool like,
}) {
  return _bilibiliCommentAction(
    cookie: cookie,
    csrf: csrf,
    aid: aid,
    rpid: rpid,
    action: like ? 1 : 0,
    path: '/x/v2/reply/action',
  );
}

/// Downvote or remove a downvote from one Bilibili comment (rpid).
Future<Map<String, dynamic>> bilibiliCommentHate({
  required String cookie,
  required String csrf,
  required int aid,
  required String rpid,
  required bool hate,
}) {
  return _bilibiliCommentAction(
    cookie: cookie,
    csrf: csrf,
    aid: aid,
    rpid: rpid,
    action: hate ? 1 : 0,
    path: '/x/v2/reply/hate',
  );
}

Future<Map<String, dynamic>> _bilibiliCommentAction({
  required String cookie,
  required String csrf,
  required int aid,
  required String rpid,
  required int action,
  required String path,
}) async {
  if (cookie.trim().isEmpty || csrf.trim().isEmpty) {
    throw StateError('登录信息缺失');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final request = await client.postUrl(
      Uri.parse('https://api.bilibili.com$path'),
    );
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    );
    request.headers.set(HttpHeaders.cookieHeader, cookie);
    request.headers.set(HttpHeaders.refererHeader, 'https://www.bilibili.com/');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set('origin', 'https://www.bilibili.com');
    request.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/x-www-form-urlencoded',
    );
    final body = Uri(
      queryParameters: {
        'type': '1',
        'oid': '$aid',
        'rpid': rpid,
        'action': '$action',
        'csrf': csrf,
      },
    ).query;
    request.write(body);
    final response = await request.close().timeout(const Duration(seconds: 10));
    final text = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(text);
    if (decoded is! Map) {
      throw const FormatException('评论操作返回格式异常');
    }
    return Map<String, dynamic>.from(decoded);
  } finally {
    client.close(force: true);
  }
}
