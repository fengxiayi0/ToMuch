import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'session.dart';

class BiliTvQr {
  const BiliTvQr({required this.authCode, required this.url});

  final String authCode;
  final String url;
}

class BiliTvPollResult {
  const BiliTvPollResult({required this.status, required this.message});

  final String status;
  final String message;

  bool get success => status == 'success';
  bool get expired => status == 'expired';
}

/// Bilibili TV/APP QR login + scan authorization.
///
/// Web QR cookies do not carry the APP access_key required by Bilibili's
/// confirmation APIs. A TV-login QR gives the app access_key + cookies, then
/// the same flow can confirm a scanned web/TV login QR on another device.
class BiliTvAuth {
  static const _tvKey = '4409e2ce8ffd12b8';
  static const _tvSec = '59b43e04ad6965f34319062b478f83dd';
  static const _appUa =
      'Mozilla/5.0 BiliDroid/8.43.0 (bbcallen@gmail.com) os/android model/android mobi_app/android build/8430300 channel/master innerVer/8430300 osVer/15 network/2';

  static String _signedForm(Map<String, String> input) {
    final params = <String, String>{'appkey': _tvKey, ...input};
    final keys = params.keys.toList()..sort();
    final encoded = keys
        .map(
          (key) =>
              '${Uri.encodeComponent(key)}=${Uri.encodeComponent(params[key]!)}',
        )
        .join('&');
    final sign = md5.convert(utf8.encode('$encoded$_tvSec')).toString();
    return '$encoded&sign=$sign';
  }

  static Future<Map<String, dynamic>> _request(
    String method,
    String url, {
    String? form,
    Map<String, String>? headers,
    bool withCookie = true,
  }) async {
    final client = HttpClient();
    try {
      final request = await client.openUrl(method, Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, _appUa);
      request.headers.set(
        HttpHeaders.refererHeader,
        'https://www.bilibili.com/',
      );
      if (withCookie && (BilibiliSession.cookie ?? '').isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, BilibiliSession.cookie!);
      }
      headers?.forEach((key, value) => request.headers.set(key, value));
      if (form != null) {
        request.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        request.write(form);
      }
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('B站接口 HTTP ${response.statusCode}：$body');
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) throw StateError('B站接口返回异常：$body');
      return decoded.cast<String, dynamic>();
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, String> _appHeaders() => {
    'app-key': 'android64',
    'env': 'prod',
    'Origin': 'https://passport.bilibili.com',
  };

  static Future<BiliTvQr> requestQr() async {
    final form = _signedForm({
      'local_id': '0',
      'ts': '${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
    });
    final decoded = await _request(
      'POST',
      'https://passport.bilibili.com/x/passport-tv-login/qrcode/auth_code',
      form: form,
    );
    if (decoded['code'] != 0) {
      throw StateError('B站TV登录二维码失败：${decoded['message'] ?? decoded['code']}');
    }
    final data = (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
    final authCode = '${data['auth_code'] ?? ''}';
    final url = '${data['url'] ?? ''}';
    if (authCode.isEmpty || url.isEmpty) {
      throw StateError('B站TV登录二维码返回为空');
    }
    return BiliTvQr(authCode: authCode, url: url);
  }

  static Future<BiliTvPollResult> poll(String authCode) async {
    final form = _signedForm({
      'auth_code': authCode,
      'local_id': '0',
      'ts': '${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
    });
    final decoded = await _request(
      'POST',
      'https://passport.bilibili.com/x/passport-tv-login/qrcode/poll',
      form: form,
    );
    final code = int.tryParse('${decoded['code'] ?? ''}') ?? -1;
    if (code == 0) {
      final data =
          (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
      final tokenInfo =
          (data['token_info'] as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      final accessToken =
          '${data['access_token'] ?? tokenInfo['access_token'] ?? ''}';
      final refreshToken =
          '${data['refresh_token'] ?? tokenInfo['refresh_token'] ?? ''}';
      final cookieInfo =
          (data['cookie_info'] as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      final list = (cookieInfo['cookies'] as List? ?? const []);
      final map = <String, String>{};
      for (final item in list) {
        if (item is! Map) continue;
        final name = '${item['name'] ?? ''}'.trim();
        final value = '${item['value'] ?? ''}'.trim();
        if (name.isNotEmpty && value.isNotEmpty) map[name] = value;
      }
      final cookie = map.entries
          .where(
            (entry) => const [
              'SESSDATA',
              'bili_jct',
              'DedeUserID',
              'DedeUserID__ckMd5',
              'sid',
            ].contains(entry.key),
          )
          .map((entry) => '${entry.key}=${entry.value}')
          .join('; ');
      if (accessToken.isEmpty || cookie.isEmpty) {
        return const BiliTvPollResult(
          status: 'error',
          message: '登录确认但未取得 APP 凭证，请重新扫码',
        );
      }
      await BilibiliSession.save(
        cookie: cookie,
        csrf: map['bili_jct'],
        accessKey: accessToken,
        refreshToken: refreshToken.isEmpty ? null : refreshToken,
      );
      return const BiliTvPollResult(status: 'success', message: 'APP 凭证已保存');
    }
    if (code == 86038) {
      return const BiliTvPollResult(status: 'expired', message: '二维码已过期，请刷新');
    }
    if (code == 86090) {
      return const BiliTvPollResult(
        status: 'scanned',
        message: '已扫码，请在 B站 App 中确认',
      );
    }
    if (code == 86039) {
      return const BiliTvPollResult(status: 'waiting', message: '等待扫码…');
    }
    return BiliTvPollResult(
      status: 'error',
      message: 'B站TV登录异常：${decoded['message'] ?? code}',
    );
  }

  static Map<String, String> _baseParams(String accessKey) => {
    'access_key': accessKey,
    'build': '8430300',
    'csrf': BilibiliSession.csrf ?? '',
    'disable_rcmd': '0',
    'mobi_app': 'android',
    'platform': 'android',
    'statistics': '{"appId":1,"platform":3,"version":"8.43.0","abtest":""}',
    'ts': '${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
  };

  /// Confirm a scanned Bilibili web (`qrcode_key`) or TV (`auth_code`) login QR.
  static Future<String> confirmScan(String raw) async {
    final accessKey = BilibiliSession.accessKey;
    if (accessKey == null || accessKey.isEmpty) {
      throw StateError('当前 B站登录没有 APP 授权凭证，请先获取 B站APP凭证');
    }
    final authMatch = RegExp(r'auth_code=([0-9A-Za-z]+)').firstMatch(raw);
    final keyMatch = RegExp(r'qrcode_key=([0-9A-Za-z]+)').firstMatch(raw);
    var authCode = authMatch?.group(1);
    final qrKey = keyMatch?.group(1);
    if (authCode == null &&
        qrKey == null &&
        RegExp(r'^[0-9A-Fa-f]{32}$').hasMatch(raw)) {
      authCode = raw;
    }
    if (authCode == null && (qrKey == null || qrKey.isEmpty)) {
      throw StateError('未识别到 B站二维码的 auth_code 或 qrcode_key');
    }
    if (qrKey != null && qrKey.isNotEmpty) {
      final base = _baseParams(accessKey);
      base['qrcode_key'] = qrKey;
      final checkForm = _signedForm(base);
      final check = await _request(
        'GET',
        'https://passport.bilibili.com/x/passport-login/web/qrcode/check?$checkForm',
        headers: _appHeaders(),
      );
      final checkCode = int.tryParse('${check['code'] ?? ''}') ?? -1;
      if (checkCode != 0 && checkCode != 86090) {
        throw StateError('B站网页授权 check 失败：${check['message'] ?? checkCode}');
      }
      final sceneBase = _baseParams(accessKey)..['qrcode_key'] = qrKey;
      final scene = await _request(
        'GET',
        'https://passport.bilibili.com/x/passport-login/web/qrcode/scene?${_signedForm(sceneBase)}',
        headers: _appHeaders(),
      );
      if (scene['code'] != 0) {
        throw StateError(
          'B站网页授权 scene 失败：${scene['message'] ?? scene['code']}',
        );
      }
      final sceneData =
          (scene['data'] as Map?)?.cast<String, dynamic>() ?? const {};
      final transient = sceneData['transient'] == true;
      final confirmBase = _baseParams(accessKey)
        ..['qrcode_key'] = qrKey
        ..['transient'] = '$transient'
        ..['env_key'] = ''
        ..['verify_type'] = 'verify_tel'
        ..['verify_code'] = ''
        ..['verify_key'] = '';
      final confirm = await _request(
        'POST',
        'https://passport.bilibili.com/x/passport-login/web/qrcode/confirm',
        form: _signedForm(confirmBase),
        headers: _appHeaders(),
      );
      if (confirm['code'] != 0) {
        throw StateError('B站网页授权失败：${confirm['message'] ?? confirm['code']}');
      }
      return '已确认网页/客户端登录，对方设备即将完成登录';
    }
    final params = _baseParams(accessKey)
      ..['auth_code'] = authCode!
      ..['scanning_type'] = '1';
    final confirm = await _request(
      'POST',
      'https://passport.bilibili.com/x/passport-tv-login/h5/qrcode/confirm',
      form: _signedForm(params),
      headers: _appHeaders(),
    );
    if (confirm['code'] != 0) {
      throw StateError('B站TV设备授权失败：${confirm['message'] ?? confirm['code']}');
    }
    return '已授权该设备登录';
  }
}
