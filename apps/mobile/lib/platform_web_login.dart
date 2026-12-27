import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'session.dart';

/// Official platform web login (password / phone / SMS) inside a WebView.
/// We only retain the cookies the app needs, so the platform itself owns the
/// captcha/risk-control experience and we don't attempt to bypass it.
class PlatformWebLoginPage extends StatefulWidget {
  const PlatformWebLoginPage({super.key, required this.platform});

  final String platform;

  @override
  State<PlatformWebLoginPage> createState() => _PlatformWebLoginPageState();
}

class _PlatformWebLoginPageState extends State<PlatformWebLoginPage> {
  static const MethodChannel _ohosCookieChannel = MethodChannel(
    'tomuch/webview_cookies',
  );

  late final WebViewController _controller;
  bool _checking = false;
  bool _finished = false;
  String _status = '请在页面内使用账号密码或手机号登录';

  String get _loginUrl => switch (widget.platform) {
    'bilibili' => 'https://passport.bilibili.com/login',
    'douyin' => 'https://live.douyin.com/',
    'huya' => 'https://aq.huya.com/m/login.html',
    _ => 'https://www.douyu.com/member/login',
  };

  String get _title => switch (widget.platform) {
    'bilibili' => 'B站网页登录',
    'douyin' => '抖音网页登录',
    'huya' => '虎牙网页登录',
    _ => '斗鱼网页登录',
  };

  @override
  void initState() {
    super.initState();
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) {
            if (_finished || _checking) return;
            Future<void>.delayed(
              const Duration(milliseconds: 900),
              () => _capture(silent: true),
            );
          },
        ),
      );
    _controller = controller;
    controller.loadRequest(Uri.parse(_loginUrl));
  }

  Future<Map<String, String>> _cookiesFor(String url) async {
    final result = <String, String>{};
    for (final domain in [url, 'https://www.${widget.platform}.com']) {
      if (Platform.operatingSystem == 'ohos') {
        // ArkWeb does not implement cookie enumeration; fetchCookie returns
        // the full Cookie request header for a URL, including HttpOnly cookies.
        try {
          final raw = await _ohosCookieChannel.invokeMethod<String>(
            'fetchCookie',
            {'url': _normalizeCookieUrl(domain)},
          );
          final native = _parseCookieHeader(raw);
          debugPrint(
            '[web-login] fetchCookie ${Uri.parse(domain).host} '
            'count=${native.length} names=${native.keys.join(",")}',
          );
          result.addAll(native);
        } catch (error) {
          debugPrint(
            '[web-login] fetchCookie ${Uri.parse(domain).host} failed: $error',
          );
          // Fall through to the cross-platform cookie manager below.
        }
      }
      try {
        final cookies = await WebViewCookieManager().getCookies(
          domain: Uri.parse(domain),
        );
        for (final cookie in cookies) {
          result[cookie.name] = cookie.value;
        }
      } catch (_) {
        // Some platform implementations reject a few host forms; try the next.
      }
    }
    return result;
  }

  String _normalizeCookieUrl(String url) {
    final uri = Uri.parse(url);
    if (uri.path.isNotEmpty && uri.path != '/') return url;
    return uri.replace(path: '/').toString();
  }

  Map<String, String> _parseCookieHeader(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const <String, String>{};
    final result = <String, String>{};
    for (final part in raw.split(';')) {
      final item = part.trim();
      final eq = item.indexOf('=');
      if (eq <= 0) continue;
      result[item.substring(0, eq).trim()] = item.substring(eq + 1).trim();
    }
    return result;
  }

  String _cookieHeader(Map<String, String> cookies) =>
      cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  String? _decoded(String? value) {
    if (value == null || value.isEmpty) return null;
    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  Future<void> _capture({bool silent = false}) async {
    if (_checking || _finished) return;
    _checking = true;
    try {
      if (widget.platform == 'bilibili') {
        final cookies = await _cookiesFor('https://www.bilibili.com');
        final required = ['SESSDATA', 'bili_jct', 'DedeUserID'];
        if (!required.every((name) => (cookies[name] ?? '').isNotEmpty)) {
          if (!silent && mounted) {
            setState(() => _status = '未检测到 B站登录态，请完成页面登录后重试');
          }
          return;
        }
        final cookie = _cookieHeader(cookies);
        await BilibiliSession.save(cookie: cookie, csrf: cookies['bili_jct']);
        await _done('B站网页登录成功');
      } else if (widget.platform == 'douyin') {
        final cookies = await _cookiesFor('https://www.douyin.com');
        final liveCookies = await _cookiesFor('https://live.douyin.com');
        cookies.addAll(liveCookies);
        cookies.addAll(await _cookiesFor('https://passport.douyin.com'));
        final sessionId = cookies['sessionid'] ?? cookies['sessionid_ss'] ?? '';
        if (sessionId.isEmpty) {
          if (!silent && mounted) {
            setState(() => _status = '未检测到抖音登录态，请在页面完成登录后重试');
          }
          return;
        }
        final cookie = _cookieHeader(cookies);
        final saved = await DouyinSession.saveWebCookie(cookie);
        if (!saved) {
          if (!silent && mounted) {
            setState(() => _status = '已取得抖音 Cookie，但会话初始化失败；请重试');
          }
          return;
        }
        if (!DouyinSession.hasTicketGuard) {
          if (mounted) {
            setState(
              () => _status =
                  '已获取网页会话，但未取得写操作证书（TicketGuard）。网页登录无法补齐证书，请返回使用手机号或扫码登录。',
            );
          }
          return;
        }
        await _done('抖音网页登录成功');
      } else if (widget.platform == 'huya') {
        final cookies = await _cookiesFor('https://www.huya.com');
        final uid = cookies['yyuid'] ?? cookies['udb_uid'] ?? '';
        final signed = [
          'udb_biztoken',
          'udb_passdata',
          'udb_l',
          'udb_n',
        ].any((name) => (cookies[name] ?? '').isNotEmpty);
        if (uid.isEmpty || !signed) {
          if (!silent && mounted) {
            setState(() => _status = '未检测到虎牙登录态，请在页面完成登录后重试');
          }
          return;
        }
        await HuyaSession.save(
          _cookieHeader(cookies),
          profile: {
            'uid': uid,
            'nickname':
                _decoded(cookies['udb_nick'] ?? cookies['udb_username']) ??
                '虎牙用户',
            'avatar': _decoded(cookies['udb_avatar_url']) ?? '',
          },
        );
        await _done('虎牙网页登录成功');
      } else {
        final cookies = await _cookiesFor('https://www.douyu.com');
        // dy_did lives on passport.douyu.com and is required for chat
        // signing; without it Douyu rejects chat login.
        cookies.addAll(await _cookiesFor('https://passport.douyu.com'));
        final uid = cookies['acf_uid'] ?? '';
        final auth = cookies['acf_auth'] ?? '';
        if (uid.isEmpty || auth.isEmpty) {
          if (!silent && mounted) {
            setState(() => _status = '未检测到斗鱼登录态，请完成页面登录后重试');
          }
          return;
        }
        final cookie = _cookieHeader(cookies);
        await DouyuSession.save(
          cookie,
          profile: {
            'uid': uid,
            'nickname': _decoded(cookies['acf_nickname']) ?? '斗鱼用户',
            'avatar': _decoded(cookies['acf_avatar']) ?? '',
          },
        );
        await _done('斗鱼网页登录成功');
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> _done(String status) async {
    if (_finished || !mounted) return;
    _finished = true;
    setState(() => _status = status);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          TextButton(
            onPressed: _checking ? null : _capture,
            child: const Text('完成登录'),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Text(_status),
          ),
          Expanded(child: WebViewWidget(controller: _controller)),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                widget.platform == 'douyin'
                    ? '抖音网页登录只能保存网页会话，不能生成写操作证书；评论、私信等写操作请返回使用手机号或扫码登录。'
                    : '账号密码和手机号登录由平台网页自行处理验证；登录成功会自动保存会话，若未自动识别请点右上角“完成登录”。',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
