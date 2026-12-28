import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Result of requesting an SMS verification code from Huya.
///
/// A risk-control response is not an exception: when [needCaptcha] is true,
/// [safeAuthUrl] points at the official slider/verification page. That page is
/// intentionally not implemented here; the caller opens a WebView, reads the
/// `authId` it hands back, then calls [HuyaPhoneLoginService.sendCode] again
/// with `authcode` set. [sessionData] is the risk-control session that must be
/// echoed back when logging in (it is also stored as the `udb_wession` cookie).
class HuyaSmsCodeResult {
  const HuyaSmsCodeResult({
    required this.ok,
    required this.code,
    required this.message,
    this.authId = '',
    this.needCaptcha = false,
    this.sessionData = '',
    this.safeAuthUrl = '',
  });

  final bool ok;

  /// Server `returnCode`, or -1 when the response had no numeric code.
  final int code;
  final String message;

  /// Credential to send back to [HuyaPhoneLoginService.login].
  final String authId;

  /// True when the server asked for extra verification (slider/risk control).
  final bool needCaptcha;

  /// Risk-control session; written to the `udb_wession` cookie automatically.
  final String sessionData;

  /// Official verification page URL (server `dataType == 4`), if provided.
  final String safeAuthUrl;
}

/// Result of signing in with a Huya SMS verification code.
///
/// [ok] is true only after the SMS login response *and* the main-site
/// callback/check both confirm the identity. A false result never exposes a
/// cookie, even when the SMS step itself succeeded.
class HuyaSmsLoginResult {
  const HuyaSmsLoginResult({
    required this.ok,
    required this.code,
    required this.message,
    this.cookie = '',
    this.cookieMetadata,
  });

  final bool ok;

  /// `returnCode` from the SMS login endpoint; 0 for failures caused by the
  /// main-site confirmation step, -1 when the request itself failed.
  final int code;
  final String message;

  /// Full cookie header (only when [ok] is true).
  final String cookie;

  /// Scoped cookie metadata (`version`/`header`/`cookies`) for session
  /// persistence; pass it back to the app's Huya account store.
  final Object? cookieMetadata;
}

/// Pure-Dart Huya "phone + SMS code" login service.
///
/// This is a direct port of the official UDB web SDK flow (appId 5002,
/// version 2.6) shared with Huya QR login:
///
/// * send code: `POST https://udblgn.huya.com/web/v2/smsCode`, envelope
///   `uri=60027`, `data={phone, authcode?, behavior, page}`
/// * sign in: `POST https://udblgn.huya.com/web/v2/smsLogin`, envelope
///   `uri=60025`, `data={phone, authId, authcode, sessionData, domainList, remember, behavior, page}`
///
/// `returnCode == 0` only means the SMS code was accepted. The service then
/// synchronizes `data.domainUrlList`, calls the main-site `huyaCallback`, and
/// verifies `checkLogin` reports the same `udb_uid`. Cookies come straight
/// from the server's `Set-Cookie` headers; there is no ticket exchange redirect.
///
/// No Flutter, Dio, or logging dependencies are used. The only non-SDK import
/// is the already-listed `package:crypto`, used to derive the static UDB
/// `appSign = md5(appId_version_appKey)`.
class HuyaPhoneLoginService {
  HuyaPhoneLoginService({String? userAgent})
    : userAgent = userAgent ?? defaultUserAgent;

  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// User agent sent with every request (also useful for the safe-auth WebView).
  final String userAgent;

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);

  /// One cookie jar per login attempt: bootstrap, send-code and login must
  /// share the same session or the server-issued `udb_uid` is not bound to it.
  final _HuyaCookieJar _jar = _HuyaCookieJar();

  bool _sessionInited = false;
  bool _transportInited = false;
  bool _closed = false;
  late final String _exchangeId = _newExchangeId();

  /// Snapshot of all cookies currently held, keyed by name.
  Map<String, String> get cookies => Map.unmodifiable(_jar);

  /// Full cookie header (all cookies, joined by `; `), for session persistence.
  String get cookieHeader => _jar.header;

  /// Scoped cookie metadata matching [HuyaSmsLoginResult.cookieMetadata].
  Object get cookieMetadata => _jar.metadata;

  /// Releases the underlying HTTP client. Idempotent.
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _client.close(force: true);
  }

  String get _wbContext =>
      'WB-${_jar['udb_guiddata'] ?? ''}-${_jar['__yamid_new'] ?? ''}'
      '-${_jar['guid'] ?? ''}';

  String get _sdid => _jar['sdid'] ?? '';

  static String _newGuid() {
    final random = Random.secure();
    const chars = '0123456789abcdef';
    final buffer = StringBuffer();
    for (var i = 0; i < 32; i++) {
      if (i == 12) {
        buffer.write('4');
      } else if (i == 16) {
        buffer.write(chars[8 + random.nextInt(4)]);
      } else {
        buffer.write(chars[random.nextInt(16)]);
      }
    }
    return buffer.toString();
  }

  /// The official `exchange` id is fixed per client instance; each POST gets a
  /// fresh `requestId`.
  static String _newExchangeId() {
    final now = DateTime.now();
    return (((now.hour * 60 + now.minute) * 60 + now.second) * 1000 +
            now.millisecond)
        .toString();
  }

  Uri get _loginMiddleUri => Uri.parse(
    '${_HuyaUdb.baseUrl}/web/middle/${_HuyaUdb.version}/'
    '$_exchangeId/https/${_jar['udb_guiddata'] ?? ''}',
  );

  void _ensureOpen() {
    if (_closed) {
      throw StateError('HuyaPhoneLoginService is closed');
    }
  }

  void _ensureSession() {
    if (_sessionInited) {
      return;
    }
    _sessionInited = true;
    // The official page sets this first; it is a routing marker, not an
    // identity credential.
    _jar['udb_passdata'] = '3';
    _jar['guid'] ??= _newGuid();
    _jar['__yamid_new'] ??= _newGuid().toUpperCase();
    _jar['udb_guiddata'] ??= _newGuid();
    _jar['sdid'] ??= '${_newGuid()}-${_newGuid()}';
  }

  /// Performs the official login transport initialization once per session,
  /// keeping any device cookies issued by the server.
  Future<void> _bootstrap() async {
    if (_transportInited) {
      return;
    }
    if (_jar.isEmpty) {
      await _get('https://i.huya.com/');
    }
    _ensureSession();
    await _getFollowingRedirects(_loginMiddleUri);
    _transportInited = true;
  }

  Map<String, String> _headersFor(Uri requestUri, String uri, String reqid) => {
    'accept': '*/*',
    'content-type': 'application/json;charset=UTF-8',
    'user-agent': userAgent,
    'origin': _HuyaUdb.baseUrl,
    'context': _wbContext,
    'uri': uri,
    'reqid': reqid,
    'referer': _loginMiddleUri.toString(),
    if (_jar.isNotEmpty) 'cookie': _jar.headerFor(requestUri),
  };

  Map<String, dynamic> _asMap(Object? value) {
    if (value is Map) {
      return value.map((key, item) => MapEntry('$key', item));
    }
    if (value is! String) {
      return <String, dynamic>{};
    }
    final text = value.trim();
    if (text.isEmpty) {
      return <String, dynamic>{};
    }
    try {
      final decoded = json.decode(text);
      return decoded is Map
          ? decoded.map((key, item) => MapEntry('$key', item))
          : <String, dynamic>{};
    } on FormatException {
      return <String, dynamic>{};
    }
  }

  int _int(Object? value) {
    if (value is int) {
      return value;
    }
    return int.tryParse('${value ?? ''}') ?? -1;
  }

  Future<Map<String, dynamic>> _post(
    String path,
    String uri,
    Map<String, dynamic> data, {
    Set<String>? responseUids,
  }) async {
    final requestUri = Uri.parse('${_HuyaUdb.baseUrl}$path');
    final reqid = DateTime.now().millisecondsSinceEpoch.toString();
    final raw = await _send(
      method: 'POST',
      uri: requestUri,
      headers: _headersFor(requestUri, uri, reqid),
      body: jsonEncode(
        _HuyaUdb.envelope(
          uri: uri,
          data: data,
          context: _wbContext,
          sdid: _sdid,
          requestId: reqid,
        ),
      ),
      timeout: const Duration(seconds: 10),
    );
    if (raw.statusCode < 200 || raw.statusCode >= 300) {
      throw const FormatException('Huya request failed');
    }
    _jar.collect(raw.setCookies, requestUri);
    responseUids?.addAll(_responseUids(raw.setCookies));
    return _asMap(raw.body);
  }

  static bool _isAllowedHuyaUri(Uri uri) {
    final host = uri.host.toLowerCase();
    return uri.scheme == 'https' &&
        uri.port == 443 &&
        uri.userInfo.isEmpty &&
        !uri.hasFragment &&
        (host == 'huya.com' || host.endsWith('.huya.com'));
  }

  Future<_RawResponse> _getFollowingRedirects(
    Uri initialUri, {
    DateTime? deadline,
    String? expectedUid,
  }) async {
    var current = initialUri;
    for (var redirect = 0; ; redirect++) {
      if (!_isAllowedHuyaUri(current)) {
        throw const FormatException('Rejected Huya URL');
      }
      var timeout = const Duration(seconds: 8);
      if (deadline != null) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          throw TimeoutException('Huya session deadline reached');
        }
        if (remaining < timeout) {
          timeout = remaining;
        }
      }
      final raw = await _send(
        method: 'GET',
        uri: current,
        headers: {
          'user-agent': userAgent,
          if (current.host == _HuyaMainSession.checkUri.host)
            'referer': 'https://www.huya.com/',
          if (_jar.isNotEmpty) 'cookie': _jar.headerFor(current),
        },
        timeout: timeout,
      );
      _jar.collect(raw.setCookies, current);
      if (expectedUid != null && !_hasOnlyUid(expectedUid)) {
        throw const FormatException('Huya identity changed');
      }
      final status = raw.statusCode;
      if (status >= 300 && status < 400) {
        if (redirect >= 3) {
          throw const FormatException('Too many Huya redirects');
        }
        final location = raw.location;
        if (location == null || location.trim().isEmpty) {
          throw const FormatException('Invalid Huya redirect');
        }
        final next = current.resolve(location.trim());
        if (!_isAllowedHuyaUri(next)) {
          throw const FormatException('Rejected Huya redirect');
        }
        current = next;
        continue;
      }
      if (status < 200 || status >= 300) {
        throw const FormatException('Huya request failed');
      }
      return raw;
    }
  }

  Future<void> _get(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      throw const FormatException('Invalid Huya URL');
    }
    await _getFollowingRedirects(uri);
  }

  /// Sends one HTTP request with the same no-auto-redirect and hard-timeout
  /// behavior as the reference Dio client. On timeout the request is aborted.
  Future<_RawResponse> _send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    required Duration timeout,
    String? body,
  }) async {
    final payload = body == null ? null : utf8.encode(body);
    HttpClientRequest? request;

    Future<_RawResponse> run() async {
      final req = method == 'POST'
          ? await _client.postUrl(uri)
          : await _client.getUrl(uri);
      request = req;
      req.followRedirects = false;
      headers.forEach((name, value) => req.headers.set(name, value));
      if (payload != null) {
        req.contentLength = payload.length;
        req.add(payload);
      }
      final response = await req.close();
      final statusCode = response.statusCode;
      final setCookies = List<String>.from(
        response.headers[HttpHeaders.setCookieHeader] ?? const <String>[],
      );
      final location = response.headers.value(HttpHeaders.locationHeader);
      final text = await const Utf8Decoder(allowMalformed: true)
          .bind(response)
          .join();
      return _RawResponse(
        statusCode: statusCode,
        body: text,
        setCookies: setCookies,
        location: location,
      );
    }

    try {
      return await run().timeout(timeout);
    } on TimeoutException {
      request?.abort();
      throw TimeoutException('Huya request timeout');
    }
  }

  static Set<String> _responseUids(Iterable<String> setCookieHeaders) {
    final values = <String>{};
    for (final header in setCookieHeaders) {
      final first = header.split(';').first;
      final separator = first.indexOf('=');
      if (separator <= 0 || first.substring(0, separator).trim() != 'udb_uid') {
        continue;
      }
      values.add(first.substring(separator + 1).trim());
    }
    return values;
  }

  bool _hasOnlyUid(String expected) {
    final cookies = _jar.metadata['cookies'];
    if (cookies is! List) {
      return false;
    }
    final values = cookies
        .whereType<Map>()
        .where((cookie) => cookie['name'] == 'udb_uid')
        .map((cookie) => cookie['value'])
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    return values.length == 1 && values.single == expected;
  }

  List<Uri>? _domainSyncUris(Map<String, dynamic> data) {
    if (!data.containsKey('domainUrlList') || data['domainUrlList'] == null) {
      return const <Uri>[];
    }
    final raw = data['domainUrlList'];
    if (raw is! List || raw.length > 8) {
      return null;
    }
    final urls = <Uri>[];
    for (final item in raw) {
      final value = item is String ? item : (item is Map ? item['url'] : null);
      if (value is! String || value.trim().isEmpty || value.length > 2048) {
        return null;
      }
      final uri = Uri.tryParse(value.trim());
      if (uri == null || !_isAllowedHuyaUri(uri)) {
        return null;
      }
      if (!urls.contains(uri)) {
        urls.add(uri);
      }
    }
    return urls;
  }

  /// Requests an SMS verification code.
  ///
  /// Risk control (for example `returnCode=10030`) is returned normally with
  /// [HuyaSmsCodeResult.needCaptcha] / [HuyaSmsCodeResult.safeAuthUrl]. Network
  /// failures, timeouts and malformed HTTP responses are thrown
  /// ([TimeoutException], [FormatException], [HttpException],
  /// [SocketException]), matching the reference API; [login] converts the same
  /// failures into a failed result.
  ///
  /// Pass the `authId` returned by the official safe-auth page as [authcode]
  /// to retry sending after a risk-control challenge.
  Future<HuyaSmsCodeResult> sendCode(
    String phone, {
    String authcode = '',
  }) async {
    _ensureOpen();
    await _bootstrap();
    final result = await _post('/web/v2/smsCode', '60027', {
      'phone': phone,
      if (authcode.isNotEmpty) 'authcode': authcode,
      'behavior': _HuyaUdb.behavior(),
      'page': _HuyaUdb.page,
    });
    final code = _int(result['returnCode']);
    final message = (result['description'] ?? result['message'] ?? '')
        .toString();
    final data = _asMap(result['data']);
    final authId = (data['authId'] ?? '').toString();
    final sessionData = (data['sessionData'] ?? '').toString();
    final strategys = data['strategys'];
    var safeAuthUrl = '';
    if (strategys is List) {
      for (final item in strategys) {
        if (item is! Map) {
          continue;
        }
        final dataType = _int(item['dataType']);
        final url = (item['data'] ?? '').toString();
        if (dataType == 4 && url.isNotEmpty) {
          safeAuthUrl = url;
          break;
        }
      }
    }
    if (sessionData.isNotEmpty) {
      // The official page writes the risk-control session into a cookie; a
      // retry after verification is only accepted when it is present.
      _jar['udb_wession'] = sessionData;
    }
    final needCaptcha =
        safeAuthUrl.isNotEmpty || (strategys is List && strategys.isNotEmpty);
    return HuyaSmsCodeResult(
      ok: code == 0,
      code: code,
      message: message,
      authId: authId,
      needCaptcha: needCaptcha,
      sessionData: sessionData,
      safeAuthUrl: safeAuthUrl,
    );
  }

  /// Signs in with an SMS code.
  ///
  /// `returnCode == 0` from the SMS endpoint is not enough: the service also
  /// synchronizes the domain list, calls the main-site callback, checks
  /// `isLogined`, and requires the checked `uid` (and every stored `udb_uid`)
  /// to match the UID issued by the SMS response. Only then does it return a
  /// cookie. [authId] comes from [sendCode]; [sessionData] falls back to the
  /// stored `udb_wession` cookie when omitted.
  Future<HuyaSmsLoginResult> login({
    required String phone,
    required String code,
    String authId = '',
    String sessionData = '',
  }) async {
    _ensureOpen();
    late Map<String, dynamic> result;
    final responseUids = <String>{};
    try {
      await _bootstrap();
      // The official SDK sends the raw sessionData, not the whole cookie.
      final sessionCookie = (_jar['udb_wession'] ?? '').trim();
      result = await _post('/web/v2/smsLogin', '60025', {
        'phone': phone,
        'authId': authId,
        'authcode': code,
        'sessionData': sessionData.isNotEmpty ? sessionData : sessionCookie,
        'domainList': '',
        'remember': '1',
        'behavior': _HuyaUdb.behavior(),
        'page': _HuyaUdb.page,
      }, responseUids: responseUids);
    } catch (_) {
      return const HuyaSmsLoginResult(
        ok: false,
        code: -1,
        message: '登录请求失败，请检查网络后重试',
      );
    }
    final returnCode = _int(result['returnCode']);
    if (returnCode != 0) {
      return HuyaSmsLoginResult(
        ok: false,
        code: returnCode,
        message: (result['description'] ?? result['message'] ?? '').toString(),
      );
    }
    // The official SDK's success path removes the risk-control session before
    // synchronizing the domain list.
    _jar.remove('udb_wession');
    // Anchor on the UID issued by this SMS response; later sync requests must
    // not be able to overwrite it.
    if (responseUids.length != 1 ||
        responseUids.single.isEmpty ||
        !_hasOnlyUid(responseUids.single)) {
      return _mainFailure('短信验证成功，但主站身份尚未确认，请重试或改用扫码/Cookie 登录');
    }
    final expectedUid = responseUids.single;
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    try {
      final domainUris = _domainSyncUris(_asMap(result['data']));
      if (domainUris == null) {
        return _mainFailure('短信验证成功，但主站会话同步未完成，请重试或改用扫码/Cookie 登录');
      }
      for (final uri in domainUris) {
        await _getFollowingRedirects(
          uri,
          deadline: deadline,
          expectedUid: expectedUid,
        );
      }

      final callback = await _getFollowingRedirects(
        _HuyaMainSession.callbackUri,
        deadline: deadline,
        expectedUid: expectedUid,
      );
      final callbackBody = _HuyaMainSession.decode(callback.body);
      final callbackData = callbackBody?['data'];
      if (callback.statusCode != 200 ||
          _int(callbackBody?['status']) != 200 ||
          callbackData is! Map ||
          _int(callbackData['suc']) != 0) {
        return _mainFailure('短信验证成功，但主站登录确认未完成，请重试或改用扫码/Cookie 登录');
      }

      final check = await _getFollowingRedirects(
        _HuyaMainSession.checkUri,
        deadline: deadline,
        expectedUid: expectedUid,
      );
      final checked = _HuyaMainSession.decode(check.body);
      if (check.statusCode != 200 || checked == null) {
        return _mainFailure('短信验证成功，但主站登录状态无法确认，请重试或改用扫码/Cookie 登录');
      }
      if (checked['isLogined'] != true) {
        return _mainFailure('短信验证成功，但主站尚未确认登录，请重试或改用扫码/Cookie 登录');
      }
      final rawUid = checked['uid'];
      final uid = rawUid is String || rawUid is int
          ? rawUid.toString().trim()
          : '';
      if (uid.isEmpty || uid != expectedUid || !_hasOnlyUid(expectedUid)) {
        return _mainFailure('短信验证成功，但主站身份校验未通过，请重试或改用扫码/Cookie 登录');
      }
      return HuyaSmsLoginResult(
        ok: true,
        code: returnCode,
        message: '登录成功',
        cookie: cookieHeader,
        cookieMetadata: _jar.metadata,
      );
    } catch (_) {
      return _mainFailure('短信验证成功，但主站登录尚未完成，请重试或改用扫码/Cookie 登录');
    }
  }

  HuyaSmsLoginResult _mainFailure(String message) =>
      HuyaSmsLoginResult(ok: false, code: 0, message: message);
}

/// UDB login envelope (web SDK 2.6 / appId 5002).
///
/// Browser body: `{uri, version, context, appId, appSign, authId, sdid, lcid,
/// byPass, requestId, data}`. `appSign` is the static
/// `md5(appId_version_appKey)`; `context` is
/// `WB-udb_guiddata-__yamid_new-guid`; `requestId` also appears in the `reqid`
/// header and in the middle-path referer.
class _HuyaUdb {
  static const String appId = '5002';
  static const String version = '2.6';
  static const String appKey = 'bfd434f70d40433c6b57a781dbcee91a';
  static const String baseUrl = 'https://udblgn.huya.com';

  static final String appSign = md5
      .convert(utf8.encode('${appId}_${version}_$appKey'))
      .toString();

  static Map<String, dynamic> envelope({
    required String uri,
    required Map<String, dynamic> data,
    required String context,
    required String sdid,
    required String requestId,
  }) {
    return {
      'uri': uri,
      'version': version,
      'context': context,
      'appId': appId,
      'appSign': appSign,
      'authId': '',
      'sdid': sdid,
      'lcid': '2052',
      'byPass': '3',
      'requestId': requestId,
      'data': data,
    };
  }

  /// Behavior tracking payload (web format: URL-encoded JSON).
  static String behavior() {
    return Uri.encodeComponent(
      jsonEncode({
        'furl': 'https://i.huya.com/',
        'curl': 'https://i.huya.com/',
        'user_action': <dynamic>[],
      }),
    );
  }

  /// The `page` parameter is likewise a URL-encoded address.
  static String get page => Uri.encodeComponent('https://i.huya.com/');
}

/// Public Huya main-site session endpoints and strict JSON/JSONP decoding.
class _HuyaMainSession {
  static final Uri checkUri = Uri.https(
    'l.huya.com',
    '/udb_web/udbport2.php',
    const {'m': 'HuyaLogin', 'do': 'checkLogin', 'callback': 'simpleLiveHuya'},
  );

  static final Uri callbackUri = Uri.https(
    'l.huya.com',
    '/udb_web/udbport2.php',
    const {
      'm': 'HuyaLogin',
      'do': 'huyaCallback',
      'callback': 'simpleLiveHuya',
    },
  );

  /// Decodes a map, JSON object, or JSONP object for the fixed callback name.
  /// Returns null for malformed, non-object, or differently wrapped input.
  static Map<String, dynamic>? decode(Object? body) {
    if (body is Map) {
      try {
        return Map<String, dynamic>.from(body);
      } on TypeError {
        return null;
      }
    }
    if (body is! String) {
      return null;
    }

    final text = body.trim();
    if (text.isEmpty) {
      return null;
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      final match = RegExp(
        r'^(?:/\*\*/\s*)?simpleLiveHuya\s*\(\s*(\{[\s\S]*\})\s*\)\s*;?$',
      ).firstMatch(text);
      if (match == null) {
        return null;
      }
      try {
        decoded = jsonDecode(match.group(1)!);
      } on FormatException {
        return null;
      }
    }

    if (decoded is! Map) {
      return null;
    }
    try {
      return Map<String, dynamic>.from(decoded);
    } on TypeError {
      return null;
    }
  }
}

/// Lightweight cookie jar for Huya login.
///
/// Server-provided scope and expiry are preserved; the `Map` interface exists
/// for legacy values and the UDB `context` field, while HTTP requests must use
/// [headerFor] so cookies are matched by domain/path/secure.
class _HuyaCookieJar extends MapBase<String, String> {
  _HuyaCookieJar({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final List<Map<String, dynamic>> _items = [];

  void _prune() {
    final time = _now().millisecondsSinceEpoch;
    _items.removeWhere((e) => e['expires'] is int && e['expires'] <= time);
  }

  @override
  String? operator [](Object? key) {
    _prune();
    for (final item in _items.reversed) {
      if (item['name'] == key) {
        return item['value'] as String;
      }
    }
    return null;
  }

  @override
  void operator []=(String key, String value) {
    remove(key);
    if (value.isEmpty) {
      return;
    }
    _items.add({
      'name': key,
      'value': value,
      'domain': 'huya.com',
      'path': '/',
      'hostOnly': false,
      'legacy': true,
    });
  }

  @override
  Iterable<String> get keys {
    _prune();
    return _items.map((e) => e['name'] as String).toSet();
  }

  @override
  void clear() => _items.clear();

  @override
  String? remove(Object? key) {
    final value = this[key];
    _items.removeWhere((e) => e['name'] == key);
    return value;
  }

  static bool _isHuya(String host) =>
      host == 'huya.com' || host.endsWith('.huya.com');

  /// Parses each `Set-Cookie` separately so commas inside `Expires` are safe.
  void collect(Iterable<String> headers, Uri source) {
    if (!_isHuya(source.host)) {
      return;
    }
    for (final header in headers) {
      try {
        final parsed = Cookie.fromSetCookieValue(header);
        final domain = (parsed.domain ?? source.host)
            .toLowerCase()
            .replaceFirst(RegExp(r'^\.'), '');
        if (!_isHuya(domain) ||
            (source.host != domain && !source.host.endsWith('.$domain'))) {
          continue;
        }
        final slash = source.path.lastIndexOf('/');
        final defaultPath = slash <= 0 ? '/' : source.path.substring(0, slash);
        final path = parsed.path?.startsWith('/') == true
            ? parsed.path!
            : defaultPath;
        DateTime? expires = parsed.expires;
        if (parsed.maxAge != null) {
          expires = _now().add(Duration(seconds: parsed.maxAge!));
        }
        _items.removeWhere(
          (e) =>
              e['name'] == parsed.name &&
              ((e['domain'] == domain && e['path'] == path) ||
                  e['legacy'] == true),
        );
        if (parsed.value.isEmpty ||
            (expires != null && !expires.isAfter(_now()))) {
          continue;
        }
        _items.add({
          'name': parsed.name,
          'value': parsed.value,
          'domain': domain,
          'path': path,
          'hostOnly': parsed.domain == null,
          'secure': parsed.secure,
          'httpOnly': parsed.httpOnly,
          if (expires != null) 'expires': expires.millisecondsSinceEpoch,
        });
      } catch (_) {
        // One malformed attribute must not discard other valid cookies from
        // the same response.
      }
    }
    _prune();
  }

  static bool _matches(Map<String, dynamic> item, Uri uri) {
    final domain = item['domain'] as String;
    final domainMatch =
        uri.host == domain ||
        (item['hostOnly'] != true && uri.host.endsWith('.$domain'));
    final path = item['path'] as String;
    final actualPath = uri.path.isEmpty ? '/' : uri.path;
    final pathMatch =
        actualPath == path ||
        (actualPath.startsWith(path) &&
            (path.endsWith('/') ||
                actualPath.substring(path.length).startsWith('/')));
    return domainMatch &&
        pathMatch &&
        (item['secure'] != true || uri.scheme == 'https');
  }

  String headerFor(Uri uri) {
    _prune();
    final selected = _items.where((item) => _matches(item, uri)).toList()
      ..sort(
        (a, b) => (b['path'] as String).length.compareTo(
          (a['path'] as String).length,
        ),
      );
    return selected.map((e) => '${e['name']}=${e['value']}').join('; ');
  }

  /// Merged header for compatibility with the existing Huya session storage;
  /// scoped copies live in [metadata].
  String get header {
    _prune();
    return _items.map((e) => '${e['name']}=${e['value']}').join('; ');
  }

  Map<String, dynamic> get metadata {
    final value = header;
    return {
      'version': 1,
      'header': value,
      'cookies': _items.map((e) => Map<String, dynamic>.from(e)).toList(),
    };
  }
}

class _RawResponse {
  const _RawResponse({
    required this.statusCode,
    required this.body,
    required this.setCookies,
    required this.location,
  });

  final int statusCode;
  final String body;
  final List<String> setCookies;
  final String? location;
}
