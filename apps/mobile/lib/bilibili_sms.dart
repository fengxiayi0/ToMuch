import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'session.dart';

class BilibiliSmsException implements Exception {
  BilibiliSmsException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => message;
}

class BilibiliCaptchaData {
  const BilibiliCaptchaData({
    required this.token,
    required this.gt,
    required this.challenge,
  });

  final String token;
  final String gt;
  final String challenge;
}

class BilibiliSmsSent {
  const BilibiliSmsSent({required this.captchaKey, this.message = ''});

  final String captchaKey;
  final String message;
}

/// Minimal client for Bilibili's official web passport SMS flow.
///
/// The flow is:
/// 1. GET  /x/passport-login/captcha?source=main_web
/// 2. solve the returned Geetest challenge in an in-app WebView
/// 3. POST /x/passport-login/web/sms/send
/// 4. POST /x/passport-login/web/login/sms
///
/// No platform token/cookie is kept beyond this login flow. The login response
/// must set the usual web cookies (SESSDATA / bili_jct / DedeUserID).
class BilibiliSmsApi {
  BilibiliSmsApi();

  bool _fingerprintTried = false;

  static const _userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15);
  final Map<String, String> _cookies = <String, String>{};

  String get _cookieHeader =>
      _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  void close() {
    _client.close(force: true);
  }

  Future<BilibiliCaptchaData> fetchCaptcha() async {
    await _ensureFingerprint();
    final data = await _getJson(
      'https://passport.bilibili.com/x/passport-login/captcha?source=main_web',
      referer: 'https://passport.bilibili.com/login',
    );
    final code = _asInt(data['code']);
    if (code != 0) {
      throw BilibiliSmsException(
        _message(data, fallback: '获取验证码配置失败'),
        code: code,
      );
    }
    final body = _map(data['data']);
    final geetest = _map(body['geetest']);
    final token = '${body['token'] ?? ''}';
    final gt = '${geetest['gt'] ?? ''}';
    final challenge = '${geetest['challenge'] ?? ''}';
    if (token.isEmpty || gt.isEmpty || challenge.isEmpty) {
      throw BilibiliSmsException('验证码服务返回内容不完整，请稍后重试');
    }
    return BilibiliCaptchaData(token: token, gt: gt, challenge: challenge);
  }

  Future<BilibiliSmsSent> sendSms({
    required String cid,
    required String phone,
    required String token,
    required String challenge,
    required String validate,
    required String seccode,
  }) async {
    final data = await _postJson(
      'https://passport.bilibili.com/x/passport-login/web/sms/send',
      {
        'cid': cid,
        'tel': phone,
        'source': 'main_web',
        'token': token,
        'challenge': challenge,
        'validate': validate,
        'seccode': seccode,
      },
      referer: 'https://passport.bilibili.com/login',
    );
    final code = _asInt(data['code']);
    if (code != 0) {
      throw BilibiliSmsException(_sendErrorMessage(data, code), code: code);
    }
    final body = _map(data['data']);
    final captchaKey = '${body['captcha_key'] ?? ''}';
    if (captchaKey.isEmpty) {
      throw BilibiliSmsException('短信已请求，但未收到后续登录凭据，请重新获取');
    }
    return BilibiliSmsSent(captchaKey: captchaKey, message: _message(data));
  }

  Future<String> login({
    required String cid,
    required String phone,
    required String code,
    required String captchaKey,
  }) async {
    final data = await _postJson(
      'https://passport.bilibili.com/x/passport-login/web/login/sms',
      {
        'cid': cid,
        'tel': phone,
        'code': code,
        'source': 'main_web',
        'captcha_key': captchaKey,
        'keep': 'true',
      },
      referer: 'https://passport.bilibili.com/login',
    );
    final status = _asInt(data['code']);
    if (status != 0) {
      throw BilibiliSmsException(
        _loginErrorMessage(data, status),
        code: status,
      );
    }
    final cookie = _cookieHeader;
    final required = ['SESSDATA', 'bili_jct', 'DedeUserID'];
    final missing = required
        .where((name) => (cookieField(cookie, name) ?? '').isEmpty)
        .toList();
    if (missing.isNotEmpty) {
      throw BilibiliSmsException(
        '登录接口已返回成功，但未取得 ${missing.join('/')}，请检查网络后重试',
      );
    }
    return cookie;
  }

  Future<void> _ensureFingerprint() async {
    if (_fingerprintTried || (_cookies['buvid3'] ?? '').isNotEmpty) return;
    _fingerprintTried = true;
    try {
      final data = await _getJson(
        'https://api.bilibili.com/x/frontend/finger/spi',
        referer: 'https://www.bilibili.com/',
      );
      final body = _map(data['data']);
      final b3 = '${body['b_3'] ?? ''}';
      final b4 = '${body['b_4'] ?? ''}';
      if (b3.isNotEmpty) _cookies['buvid3'] = b3;
      if (b4.isNotEmpty) _cookies['buvid4'] = b4;
      _cookies['b_nut'] = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
    } catch (_) {
      // Non-fatal: the captcha/send requests can still work with server-issued
      // cookies. Keep the flow moving rather than failing before the captcha.
    }
  }

  Future<Map<String, dynamic>> _getJson(
    String url, {
    required String referer,
  }) async {
    final request = await _client.getUrl(Uri.parse(url));
    _decorate(request, referer: referer);
    final response = await request.close();
    return _readJson(response);
  }

  Future<Map<String, dynamic>> _postJson(
    String url,
    Map<String, String> body, {
    required String referer,
  }) async {
    final request = await _client.postUrl(Uri.parse(url));
    _decorate(request, referer: referer);
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.write(Uri(queryParameters: body).query);
    final response = await request.close();
    return _readJson(response);
  }

  void _decorate(HttpClientRequest request, {required String referer}) {
    request.headers.set('User-Agent', _userAgent);
    request.headers.set('Accept', 'application/json, text/plain, */*');
    request.headers.set('Accept-Language', 'zh-CN,zh;q=0.9');
    request.headers.set('Origin', 'https://passport.bilibili.com');
    request.headers.set('Referer', referer);
    if (_cookies.isNotEmpty) {
      request.headers.set('Cookie', _cookieHeader);
    }
  }

  Future<Map<String, dynamic>> _readJson(HttpClientResponse response) async {
    final text = await utf8.decoder.bind(response).join();
    _absorbCookies(response);
    if (text.trim().isEmpty) {
      throw BilibiliSmsException('平台返回空响应（HTTP ${response.statusCode}）');
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {
      // Fall through to the friendly error below.
    }
    throw BilibiliSmsException('平台返回了无法解析的响应，请稍后重试');
  }

  void _absorbCookies(HttpClientResponse response) {
    response.headers.forEach((name, values) {
      if (name.toLowerCase() != 'set-cookie') return;
      for (final raw in values) {
        final pair = raw.split(';').first;
        final eq = pair.indexOf('=');
        if (eq <= 0) continue;
        final key = pair.substring(0, eq).trim();
        final value = pair.substring(eq + 1).trim();
        if (key.isEmpty) continue;
        if (value.isEmpty) {
          _cookies.remove(key);
        } else {
          _cookies[key] = value;
        }
      }
    });
  }

  Map<String, dynamic> _map(Object? value) {
    if (value is Map) return value.cast<String, dynamic>();
    return const <String, dynamic>{};
  }

  int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? -1;
  }

  String _message(Map<String, dynamic> data, {String fallback = ''}) {
    final message = '${data['message'] ?? ''}'.trim();
    if (message.isEmpty || message == '0') return fallback;
    return message;
  }

  String _sendErrorMessage(Map<String, dynamic> data, int code) {
    final message = _message(data);
    final friendly = switch (code) {
      1002 => '手机号格式不正确',
      86203 => '该手机号今日发送验证码次数已达上限',
      1003 => '验证码刚刚已发送，请稍后再试',
      1025 => '该手机号无法用于登录',
      2400 => '验证码配置已失效，请重新获取',
      2406 => '人机验证失败，请重新获取验证码',
      86005 => 'B站拒绝了这次短信请求（86005），请确认手机号/区号后稍后再试',
      -400 => '请求参数有误，请重新获取验证码',
      _ => '',
    };
    if (friendly.isNotEmpty) return friendly;
    if (message.isNotEmpty) return '发送验证码失败：$message（$code）';
    return '发送验证码失败（$code）';
  }

  String _loginErrorMessage(Map<String, dynamic> data, int code) {
    final message = _message(data);
    final friendly = switch (code) {
      1006 => '短信验证码不正确',
      1007 => '短信验证码已过期，请重新获取',
      1002 => '手机号格式不正确',
      2400 => '登录凭据已失效，请重新获取验证码',
      _ => '',
    };
    if (friendly.isNotEmpty) return friendly;
    if (message.isNotEmpty) return '登录失败：$message（$code）';
    return '登录失败（$code）';
  }
}
