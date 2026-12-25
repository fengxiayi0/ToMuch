import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class BilibiliUploadedImage {
  const BilibiliUploadedImage({
    required this.url,
    required this.width,
    required this.height,
    required this.size,
  });

  final String url;
  final int width;
  final int height;
  final double size;
}

/// Uploads one image to Bilibili BFS. The returned URL is attached to a reply
/// as `pictures` JSON by the caller. Only used for top-level comments.
Future<BilibiliUploadedImage> uploadBilibiliCommentImage({
  required String cookie,
  required String csrf,
  required Uint8List bytes,
  required String filename,
}) async {
  if (cookie.trim().isEmpty || csrf.trim().isEmpty) {
    throw StateError('登录信息缺失');
  }
  if (bytes.isEmpty) throw StateError('图片为空');
  if (bytes.length > 10 * 1024 * 1024) throw StateError('图片超过 10MB');
  final lower = filename.toLowerCase();
  final mime = lower.endsWith('.png')
      ? 'image/png'
      : (lower.endsWith('.gif') ? 'image/gif' : 'image/jpeg');
  final safeName = filename.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final boundary = '----ToMuchBoundary${DateTime.now().microsecondsSinceEpoch}';
  final body = BytesBuilder(copy: false);
  void text(String value) => body.add(utf8.encode(value));
  text(
    '--$boundary\r\n'
    'Content-Disposition: form-data; name="file_up"; filename="$safeName"\r\n'
    'Content-Type: $mime\r\n\r\n',
  );
  body.add(bytes);
  for (final field in const [('category', 'daily'), ('biz', 'new_dyn')]) {
    text(
      '\r\n--$boundary\r\n'
      'Content-Disposition: form-data; name="${field.$1}"\r\n\r\n'
      '${field.$2}',
    );
  }
  text(
    '\r\n--$boundary\r\n'
    'Content-Disposition: form-data; name="csrf"\r\n\r\n'
    '$csrf\r\n'
    '--$boundary--\r\n',
  );
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.postUrl(
      Uri.parse('https://api.bilibili.com/x/dynamic/feed/draw/upload_bfs'),
    );
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    );
    request.headers.set(HttpHeaders.cookieHeader, cookie);
    request.headers.set(HttpHeaders.refererHeader, 'https://www.bilibili.com/');
    request.headers.set('origin', 'https://www.bilibili.com');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(
      HttpHeaders.contentTypeHeader,
      'multipart/form-data; boundary=$boundary',
    );
    request.add(body.takeBytes());
    final response = await request.close().timeout(const Duration(seconds: 25));
    final responseText = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(responseText);
    if (decoded is! Map) throw const FormatException('图片上传返回格式异常');
    final result = Map<String, dynamic>.from(decoded);
    final code = result['code'];
    if (code != 0) {
      throw StateError('${result['message'] ?? code}');
    }
    final data = result['data'];
    if (data is! Map) throw const FormatException('图片上传缺少 data');
    var url = (data['image_url'] ?? '').toString().trim();
    if (url.startsWith('//')) url = 'https:$url';
    if (url.startsWith('http://')) url = 'https://${url.substring(7)}';
    if (url.isEmpty) throw const FormatException('图片上传缺少 URL');
    return BilibiliUploadedImage(
      url: url,
      width: (data['image_width'] as num?)?.toInt() ?? 0,
      height: (data['image_height'] as num?)?.toInt() ?? 0,
      size: (data['img_size'] as num?)?.toDouble() ?? 0,
    );
  } finally {
    client.close(force: true);
  }
}
