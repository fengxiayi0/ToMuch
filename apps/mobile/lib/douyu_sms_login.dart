import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A Douyu passport error surfaced by [DouyuSmsLoginService].
class DouyuSmsException implements Exception {
  DouyuSmsException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => message;
}

/// A fresh Geetest v3 challenge returned by `POST /iframe/checkGeeTest`.
///
/// The caller must solve it in an in-app WebView and feed the plugin's
/// `getValidate()` values back to [DouyuSmsLoginService.sendSms].
class DouyuCaptchaData {
  const DouyuCaptchaData({
    required this.codeToken,
    required this.gt,
    required this.challenge,
    this.codeType = 1,
    this.offline = false,
    this.raw = const <String, dynamic>{},
  });

  /// Server token (`code_token`) that binds the solved proof to this challenge.
  final String codeToken;

  /// Geetest public key (`code_data.gt`).
  final String gt;

  /// Geetest challenge (`code_data.challenge`).
  final String challenge;

  /// Captcha flavour: `1` = Geetest v3 slider, `2` = image captcha.
  ///
  /// Only Geetest v3 is supported by this service; [fetchCaptcha] throws when
  /// Douyu switches the session to an image captcha.
  final int codeType;

  /// True when Geetest reported `success != 1` (offline fallback challenge).
  final bool offline;

  /// Raw `data` object returned by `checkGeeTest`, useful for diagnostics.
  final Map<String, dynamic> raw;
}

/// Pure-Dart client for Douyu's web (H5) phone + SMS login.
///
/// The flow mirrors the minified H5 login bundle served from
/// `https://passport.douyu.com/h5/loginActivity`:
///
/// 1. `POST /iframe/checkGeeTest` with `op_type=23&gt_version=v3_bk` returns
///    `{code_type, code_token, code_data: {gt, challenge, success}}`.
/// 2. The caller solves the Geetest v3 challenge in a WebView. The plugin's
///    `getValidate()` yields `geetest_challenge`, `geetest_validate` and
///    `geetest_seccode`.
/// 3. `POST /iframe/loginCaptcha` sends the SMS. The H5 form field set is:
///
///    ```text
///    type=2
///    biz_type=<window.client_id>
///    areaCode=0086
///    uniqueKey=
///    phoneNum=<11-digit phone>
///    code_verify_data[gt_version]=v3
///    code_verify_data[code_type]=<code_type from step 1>
///    code_verify_data[code_token]=<code_token from step 1>
///    code_verify_data[code_data][geetest_challenge]=<challenge>
///    code_verify_data[code_data][geetest_validate]=<validate>
///    code_verify_data[code_data][geetest_seccode]=<seccode>
///    code_verify_data[code_data][gt_version]=v3
///    ```
///
/// 4. `POST /wgapi/member/passport/login` with the SMS code returns
///    `data.url`, a one-time login callback. SMS fields in the H5 are:
///
///    ```text
///    type=1
///    biz_type=<window.client_id>
///    mt=0
///    lang=cn
///    redirect_url=https://www.douyu.com/
///    areaCodeEncrypt=<RC4(areaCode)>
///    phoneNumEncrypt=<RC4(phone)>
///    phoneCaptcha=<SMS code>
///    ```
///
///    `login` also forwards the caller's `codeToken` as `code_token`.
/// 5. The callback URL is fetched hop by hop (redirects are handled manually)
///    while accumulating every `Set-Cookie`; the resulting [cookieHeader] is
///    the logged-in Douyu session.
///
/// Wire-format notes, verified against the live endpoints and the H5 JS:
///
/// * `window.client_id` on the H5 page is `'1'`, so `biz_type=1`. The JS
///   fallback `|| 86` is not what the H5 sends; with `biz_type=86` the login
///   endpoint rejects the H5 callback with `error=2` ("redirect_uri error,
///   domain doesn't match").
/// * The H5 page mode for fast SMS login is `_t.type == 3`, but
///   `getLoginParams()` posts `type: t.type || At[loginParamType] || ...`
///   where `At = {2: 1, 3: 1}`. The wire value is therefore `1`. Posting
///   `type=3` makes `/wgapi/member/passport/login` answer `error=3`
///   ("必须传入唯一标识符"); `type=1` reaches SMS-code validation
///   (`error=180006` for a bad code).
/// * `/iframe/loginCaptcha` expects plain `phoneNum` (not encrypted). This
///   client also includes `phoneNumEncrypt`, the same RC4 value used by the
///   login endpoint, so both shapes are present.
/// * The RC4 key is `7TkbRSEWvVWebXbr`; output is Base64, exactly like
///   CryptoJS `RC4.encrypt(Utf8.parse(value), Utf8.parse(key))` in the H5.
///
/// Only mainland China (`0086`) phones and Geetest v3 are supported. A login
/// that triggers the server's extra verification (`error=81` Geetest,
/// `error=130014` security quiz/email/phone verification,
/// `130026`/`131011` forced phone binding) cannot be completed here and
/// should fall back to the official QR flow.
class DouyuSmsLoginService {
  DouyuSmsLoginService();

  static const String _baseUrl = 'https://passport.douyu.com';
  static const String _h5PageUrl =
      'https://passport.douyu.com/h5/loginActivity';
  static const String _webCallbackUrl = 'https://www.douyu.com/';
  static const String _encryptKey = '7TkbRSEWvVWebXbr';
  static const String _clientId = '1';
  static const String _smsCaptchaType = '2';
  static const String _smsLoginType = '1';
  static const String _userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';
  static const Duration _requestTimeout = Duration(seconds: 20);

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15);
  final Map<String, String> _cookies = <String, String>{};

  String? _lastCaptchaCodeToken;
  int? _lastCaptchaCodeType;
  bool _deviceIdTried = false;

  /// Cookie header of the in-memory session jar.
  ///
  /// It contains cookies accumulated across [fetchCaptcha], [sendSms] and
  /// [login] (including the Geetest/device cookies and, after a successful
  /// login, the `acf_*` session cookies). Persist the value returned by
  /// [login] to restore the session later.
  String get cookieHeader =>
      _cookies.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');

  /// Releases the underlying HTTP client.
  ///
  /// The caller owns the service and must call this when the login page is
  /// disposed.
  void close() {
    _client.close(force: true);
  }

  /// Fetches a fresh Geetest v3 challenge for the SMS login flow.
  ///
  /// The H5 sends this as a form request, but Douyu does not attach any state
  /// to the returned challenge beyond `code_token`; the token is returned in
  /// [DouyuCaptchaData.codeToken].
  Future<DouyuCaptchaData> fetchCaptcha() async {
    await _ensureDeviceId();
    final root = await _postForm('/iframe/checkGeeTest', <String, String>{
      'op_type': '23',
      'gt_version': 'v3_bk',
    });
    final code = _errorCode(root);
    if (code != 0) {
      throw DouyuSmsException(
        _actionError('获取人机验证失败', _errorMessage(root), code),
        code: code,
      );
    }
    final data = _map(root['data']);
    final codeToken = '${data['code_token'] ?? ''}'.trim();
    final codeType = _intValue(data['code_type']) ?? 1;
    final codeData = _map(data['code_data']);
    if (codeType != 1) {
      throw DouyuSmsException(
        '斗鱼当前要求图形验证码（code_type=$codeType），本流程仅支持极验滑块，'
        '请改用斗鱼 App 扫码登录',
        code: codeType,
      );
    }
    final gt = '${codeData['gt'] ?? ''}'.trim();
    final challenge = '${codeData['challenge'] ?? ''}'.trim();
    if (codeToken.isEmpty || gt.isEmpty || challenge.isEmpty) {
      throw DouyuSmsException('斗鱼人机验证返回内容不完整，请稍后重试');
    }
    _lastCaptchaCodeToken = codeToken;
    _lastCaptchaCodeType = codeType;
    return DouyuCaptchaData(
      codeToken: codeToken,
      gt: gt,
      challenge: challenge,
      codeType: codeType,
      offline: !_isTruthy(codeData['success']),
      raw: data,
    );
  }

  /// Sends the SMS code to [phone] after the Geetest challenge was solved.
  ///
  /// [codeToken], [challenge] are taken from the latest [fetchCaptcha] result.
  /// [validate] and [seccode] are the Geetest v3 values returned by the
  /// WebView: `getValidate().geetest_validate` and
  /// `getValidate().geetest_seccode` (the latter normally looks like
  /// `<validate>|jordan`). `geetest_challenge` is the same [challenge].
  ///
  /// Call this with the [codeToken] from the most recent [fetchCaptcha]; the
  /// service uses that challenge's `code_type` when building
  /// `code_verify_data`. All proof values must be non-empty.
  Future<void> sendSms({
    required String phone,
    required String codeToken,
    required String challenge,
    required String validate,
    required String seccode,
  }) async {
    final normalizedPhone = _requirePhone(phone);
    final token = codeToken.trim();
    final proofChallenge = challenge.trim();
    final proofValidate = validate.trim();
    final proofSeccode = seccode.trim();
    if (token.isEmpty ||
        proofChallenge.isEmpty ||
        proofValidate.isEmpty ||
        proofSeccode.isEmpty) {
      throw DouyuSmsException('缺少人机验证结果，请重新完成安全验证');
    }
    await _ensureDeviceId();
    final codeType = _lastCaptchaCodeToken == token
        ? (_lastCaptchaCodeType ?? 1)
        : 1;
    final root = await _postForm('/iframe/loginCaptcha', <String, String>{
      'type': _smsCaptchaType,
      'biz_type': _clientId,
      'areaCode': '0086',
      'uniqueKey': '',
      'phoneNum': normalizedPhone,
      'phoneNumEncrypt': _encrypt(normalizedPhone),
      'code_verify_data[gt_version]': 'v3',
      'code_verify_data[code_type]': '$codeType',
      'code_verify_data[code_token]': token,
      'code_verify_data[code_data][geetest_challenge]': proofChallenge,
      'code_verify_data[code_data][geetest_validate]': proofValidate,
      'code_verify_data[code_data][geetest_seccode]': proofSeccode,
      'code_verify_data[code_data][gt_version]': 'v3',
    });
    final code = _errorCode(root);
    if (code != 0) {
      throw DouyuSmsException(
        _sendSmsErrorText(code, _errorMessage(root)),
        code: code,
      );
    }
  }

  /// Logs in with the SMS code and returns the full Douyu cookie header.
  ///
  /// On success the one-time login callback URL returned by Douyu is fetched
  /// and every `Set-Cookie` along the redirect chain is merged into
  /// [cookieHeader]. The caller should persist the returned value with
  /// `DouyuSession.save` (or equivalent).
  ///
  /// [codeToken] is forwarded as `code_token` for compatibility with callers
  /// that keep the challenge state; the verified H5 login form does not use
  /// it unless the server demands a second Geetest (`error=81`), which this
  /// service surfaces as an error instead of attempting to submit.
  Future<String> login({
    required String phone,
    required String smsCode,
    required String codeToken,
  }) async {
    final normalizedPhone = _requirePhone(phone);
    final code = smsCode.trim();
    if (code.isEmpty) {
      throw DouyuSmsException('请输入短信验证码');
    }
    await _ensureDeviceId();
    final fields = <String, String>{
      'type': _smsLoginType,
      'biz_type': _clientId,
      'mt': '0',
      'lang': 'cn',
      'redirect_url': _webCallbackUrl,
      'areaCodeEncrypt': _encrypt('0086'),
      'phoneNumEncrypt': _encrypt(normalizedPhone),
      'phoneCaptcha': code,
    };
    final token = codeToken.trim();
    if (token.isNotEmpty) {
      fields['code_token'] = token;
    }
    final root = await _postForm('/wgapi/member/passport/login', fields);
    final error = _errorCode(root);
    if (error != 0) {
      throw DouyuSmsException(
        _loginErrorText(error, _errorMessage(root)),
        code: error,
      );
    }
    final data = _map(root['data']);
    final callbackUrl = '${data['url'] ?? root['url'] ?? ''}'.trim();
    if (callbackUrl.isEmpty) {
      throw DouyuSmsException('登录接口已返回成功，但未返回登录回调地址，请稍后重试');
    }
    await _exchangeLogin(callbackUrl);
    final hasSession = <String>[
      'acf_uid',
      'acf_username',
      'acf_auth',
      'acf_ltkid',
      'acf_stk',
    ].any((name) => (_cookies[name] ?? '').isNotEmpty);
    if (!hasSession) {
      throw DouyuSmsException(
        '登录回调没有下发斗鱼登录 Cookie，可能触发了风控；'
        '请稍后重试或改用斗鱼 App 扫码登录',
      );
    }
    return cookieHeader;
  }

  /// The H5 page's inline `douyu-did.js` obtains a device id and sets
  /// `acf_did` on passport.douyu.com plus `dy_did` on the douyu.com root.
  /// Chat signing and subsequent cookie refresh need that id, so mimic it
  /// best-effort. Failures must not block login.
  Future<void> _ensureDeviceId() async {
    if (_deviceIdTried) return;
    _deviceIdTried = true;
    if ((_cookies['dy_did'] ?? '').isNotEmpty ||
        (_cookies['acf_did'] ?? '').isNotEmpty) {
      return;
    }
    try {
      final text = await _getText(
        Uri.parse('$_baseUrl/lapi/did/api/get?client_id=$_clientId'),
      );
      final root = _decodeJsonObject(text);
      if (_errorCode(root) != 0) return;
      final data = _map(root['data']);
      final did = '${data['did'] ?? ''}'.trim();
      if (did.isEmpty) return;
      _cookies['acf_did'] = did;
      _cookies['dy_did'] = did;
    } catch (_) {
      // Best-effort browser fingerprint; the login flow works without it.
    }
  }

  /// Follows the one-time login callback manually so `Set-Cookie` headers on
  /// every hop (not just the final one) are captured.
  Future<void> _exchangeLogin(String rawUrl) {
    return _guard(() async {
      var uri = Uri.parse(rawUrl);
      if (!uri.hasScheme) {
        uri = Uri.parse('$_baseUrl/').resolve(rawUrl);
      }
      if (uri.scheme == 'http') {
        uri = uri.replace(scheme: 'https');
      }
      if (uri.scheme != 'https' || !_isDouyuHost(uri.host)) {
        throw DouyuSmsException('斗鱼登录回调地址异常，已拒绝跳转');
      }
      for (var hop = 0; hop < 12; hop++) {
        final request = await _client.getUrl(uri);
        request.followRedirects = false;
        _decorate(
          request,
          referer: _h5PageUrl,
          accept:
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          origin: false,
        );
        final response = await request.close();
        final status = response.statusCode;
        final location = response.headers.value(HttpHeaders.locationHeader);
        _absorbCookies(response);
        await response.drain<void>();
        if (status >= 300 && status < 400) {
          if (location == null || location.isEmpty) {
            throw DouyuSmsException('斗鱼登录回调返回 HTTP $status 但没有跳转地址，请稍后重试');
          }
          var next = uri.resolve(location);
          if (next.scheme == 'http') {
            next = next.replace(scheme: 'https');
          }
          if (next.scheme != 'https' || !_isDouyuHost(next.host)) {
            throw DouyuSmsException('斗鱼登录回调跳转到了非斗鱼地址，已拒绝');
          }
          uri = next;
          continue;
        }
        if (status >= 400) {
          throw DouyuSmsException('斗鱼登录回调失败（HTTP $status），请稍后重试');
        }
        return;
      }
      throw DouyuSmsException('斗鱼登录回调跳转次数过多，请稍后重试');
    });
  }

  Future<String> _getText(Uri uri) {
    return _guard(() async {
      final request = await _client.getUrl(uri);
      _decorate(request, referer: _h5PageUrl, accept: '*/*', origin: false);
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      _absorbCookies(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw DouyuSmsException('斗鱼接口返回 HTTP ${response.statusCode}，请稍后重试');
      }
      return text;
    });
  }

  Future<Map<String, dynamic>> _postForm(
    String path,
    Map<String, String> fields,
  ) {
    return _guard(() async {
      final request = await _client.postUrl(Uri.parse('$_baseUrl$path'));
      _decorate(request, referer: _h5PageUrl, xhr: true);
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      request.write(Uri(queryParameters: fields).query);
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      _absorbCookies(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw DouyuSmsException('斗鱼接口返回 HTTP ${response.statusCode}，请稍后重试');
      }
      return _decodeJsonObject(text);
    });
  }

  void _decorate(
    HttpClientRequest request, {
    required String referer,
    String accept = 'application/json, text/plain, */*',
    bool xhr = false,
    bool origin = true,
  }) {
    request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
    request.headers.set(HttpHeaders.acceptHeader, accept);
    request.headers.set(
      HttpHeaders.acceptLanguageHeader,
      'zh-CN,zh;q=0.9,en;q=0.8',
    );
    if (origin) {
      request.headers.set('Origin', 'https://passport.douyu.com');
    }
    request.headers.set(HttpHeaders.refererHeader, referer);
    if (xhr) {
      request.headers.set('X-Requested-With', 'XMLHttpRequest');
    }
    if (_cookies.isNotEmpty) {
      request.headers.set(HttpHeaders.cookieHeader, cookieHeader);
    }
  }

  void _absorbCookies(HttpClientResponse response) {
    response.headers.forEach((name, values) {
      if (name.toLowerCase() != 'set-cookie') return;
      for (final raw in values) {
        final first = raw.split(';').first;
        final eq = first.indexOf('=');
        if (eq <= 0) continue;
        final key = first.substring(0, eq).trim();
        final value = first.substring(eq + 1).trim();
        if (key.isEmpty) continue;
        if (value.isEmpty) {
          _cookies.remove(key);
        } else {
          _cookies[key] = value;
        }
      }
    });
  }

  Map<String, dynamic> _decodeJsonObject(String text) {
    final body = text.replaceFirst('\uFEFF', '').trim();
    if (body.isEmpty) {
      throw DouyuSmsException('斗鱼返回空响应，请稍后重试');
    }
    if (body.startsWith('<')) {
      throw DouyuSmsException('斗鱼返回了网页内容，可能触发了风控，请稍后重试或改用扫码登录');
    }
    try {
      return _asJsonObject(jsonDecode(body));
    } on FormatException {
      // Some passport endpoints answer JSONP (`callback({...})`); unwrap it.
      final start = body.indexOf('{');
      final end = body.lastIndexOf('}');
      if (start >= 0 && end > start) {
        try {
          return _asJsonObject(jsonDecode(body.substring(start, end + 1)));
        } on FormatException {
          // Fall through to the friendly error below.
        }
      }
    }
    throw DouyuSmsException('斗鱼返回了无法解析的响应，请稍后重试');
  }

  Map<String, dynamic> _asJsonObject(Object? value) {
    if (value is Map) return value.cast<String, dynamic>();
    throw FormatException('not a JSON object');
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action().timeout(_requestTimeout);
    } on DouyuSmsException {
      rethrow;
    } on TimeoutException {
      throw DouyuSmsException('斗鱼请求超时，请检查网络后重试');
    } on TlsException {
      throw DouyuSmsException('无法与斗鱼建立安全连接，请检查网络后重试');
    } on SocketException {
      throw DouyuSmsException('无法连接斗鱼，请检查网络后重试');
    } on HttpException {
      throw DouyuSmsException('斗鱼请求异常，请稍后重试');
    } on IOException {
      throw DouyuSmsException('斗鱼请求异常，请稍后重试');
    } on FormatException {
      throw DouyuSmsException('斗鱼返回了无法解析的响应，请稍后重试');
    }
  }

  int _errorCode(Map<String, dynamic> root) {
    final raw = root['error'];
    final parsed = _intValue(raw);
    if (parsed != null) return parsed;
    return '${raw ?? ''}'.trim().isEmpty ? 0 : -1;
  }

  String _errorMessage(Map<String, dynamic> root) {
    final raw = root['msg'] ?? root['message'] ?? '';
    return '$raw'.trim();
  }

  String _actionError(String action, String serverMessage, int code) {
    if (serverMessage.isEmpty) return '$action（$code）';
    return '$action：$serverMessage（$code）';
  }

  String _sendSmsErrorText(int code, String serverMessage) {
    final friendly = switch (code) {
      1 => '人机验证未通过，请重新完成安全验证',
      2 => '人机验证参数不完整，请重新获取验证码',
      -1004 => '人机验证已失效，请重新获取验证码',
      5 => '该手机号存在使用异常，请稍后重试或改用斗鱼 App 扫码登录',
      31 => '该账号已被限制登录',
      130027 || 180003 => '该手机号绑定状态异常，请改用斗鱼 App 扫码登录',
      130029 => '账号存在安全风险，请稍后重试或改用斗鱼 App 扫码登录',
      _ => '',
    };
    if (friendly.isNotEmpty) return friendly;
    if (serverMessage.isNotEmpty) return '发送验证码失败：$serverMessage（$code）';
    return '发送验证码失败（$code）';
  }

  String _loginErrorText(int code, String serverMessage) {
    final friendly = switch (code) {
      180006 => '短信验证码失效或错误，请重新获取验证码',
      130014 => '斗鱼要求额外安全验证（安全问答、邮箱或手机验证），请改用斗鱼 App 扫码登录',
      81 => '斗鱼要求先完成人机验证，请重新获取验证码后再试，或改用扫码登录',
      130026 || 131011 => '该账号需要先绑定手机号，请改用斗鱼 App 扫码登录',
      120013 => '登录信息已过期，请重新获取验证码',
      5 => '该手机号存在使用异常，请稍后重试或改用斗鱼 App 扫码登录',
      130029 => '账号存在安全风险，请稍后重试或改用斗鱼 App 扫码登录',
      130027 || 180003 => '该手机号绑定状态异常，请改用斗鱼 App 扫码登录',
      31 => '账号已被限制登录',
      _ => '',
    };
    if (friendly.isNotEmpty) {
      if (code == 31 && serverMessage.isNotEmpty) {
        return '$friendly：$serverMessage';
      }
      return friendly;
    }
    if (serverMessage.isNotEmpty) return '登录失败：$serverMessage（$code）';
    return '登录失败（$code）';
  }

  String _requirePhone(String phone) {
    final raw = phone.trim();
    if (raw.isEmpty) throw DouyuSmsException('请输入手机号');
    var digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 15 && digits.startsWith('0086')) {
      digits = digits.substring(4);
    } else if (digits.length == 13 && digits.startsWith('86')) {
      digits = digits.substring(2);
    }
    if (!RegExp(r'^1\d{10}$').hasMatch(digits)) {
      throw DouyuSmsException('请输入 11 位中国大陆手机号');
    }
    return digits;
  }

  /// CryptoJS-compatible RC4 + Base64, using the H5 bundle's key.
  String _encrypt(String value) {
    final key = utf8.encode(_encryptKey);
    final input = utf8.encode(value);
    final state = List<int>.generate(256, (index) => index);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + state[i] + key[i % key.length]) & 0xff;
      final swap = state[i];
      state[i] = state[j];
      state[j] = swap;
    }
    var i = 0;
    j = 0;
    final output = List<int>.filled(input.length, 0);
    for (var k = 0; k < input.length; k++) {
      i = (i + 1) & 0xff;
      j = (j + state[i]) & 0xff;
      final swap = state[i];
      state[i] = state[j];
      state[j] = swap;
      output[k] = input[k] ^ state[(state[i] + state[j]) & 0xff];
    }
    return base64Encode(output);
  }

  bool _isTruthy(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    final text = '${value ?? ''}'.trim().toLowerCase();
    return text == '1' || text == 'true';
  }

  int? _intValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}'.trim());
  }

  Map<String, dynamic> _map(Object? value) {
    if (value is Map) return value.cast<String, dynamic>();
    return const <String, dynamic>{};
  }

  bool _isDouyuHost(String host) {
    final lower = host.toLowerCase();
    return lower == 'douyu.com' || lower.endsWith('.douyu.com');
  }
}
