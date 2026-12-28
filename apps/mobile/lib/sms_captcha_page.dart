import 'dart:convert';

import 'design_tokens.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

class BilibiliCaptchaResult {
  const BilibiliCaptchaResult({required this.validate, required this.seccode});

  final String validate;
  final String seccode;
}

/// Renders Bilibili's Geetest challenge in an in-app WebView and returns only
/// the two short proof fields the native SMS form needs.
class BilibiliCaptchaPage extends StatefulWidget {
  const BilibiliCaptchaPage({
    super.key,
    required this.gt,
    required this.challenge,
    this.baseUrl = 'https://passport.bilibili.com/',
    this.newCaptcha = true,
    this.product = 'popup',
  });

  final String gt;
  final String challenge;
  final String baseUrl;
  final bool newCaptcha;
  final String product;

  @override
  State<BilibiliCaptchaPage> createState() => _BilibiliCaptchaPageState();
}

class _BilibiliCaptchaPageState extends State<BilibiliCaptchaPage> {
  late final WebViewController _controller;
  String _status = '正在加载人机验证…';
  bool _failed = false;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('BiliSmsCaptcha', onMessageReceived: _onMessage)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted && _status == '正在加载人机验证…') {
              setState(() => _status = '请完成下方的极验人机验证');
            }
          },
          onWebResourceError: (error) {
            if (!mounted || _finished) return;
            setState(() {
              _failed = true;
              _status = '验证页面加载失败：${error.description}';
            });
          },
        ),
      );
    _load();
  }

  Future<void> _load() async {
    final loader = await rootBundle.loadString('assets/captcha/gt.js');
    final safeLoader = loader.replaceAll('</script>', r'<\/script>');
    final gt = jsonEncode(widget.gt);
    final challenge = jsonEncode(widget.challenge);
    final html =
        '''<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
  <style>
    html, body { margin: 0; padding: 0; background: #ffffff; color: #222; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
    #caption { padding: 18px 14px 6px; font-size: 14px; color: #666; text-align: center; }
    #captcha { min-height: 260px; display: flex; align-items: center; justify-content: center; }
    #wait { padding-top: 36px; color: #999; font-size: 13px; text-align: center; }
  </style>
</head>
<body>
  <div id="caption">请完成安全验证以接收短信验证码</div>
  <div id="wait">正在加载极验服务…</div>
  <div id="captcha"></div>
  <script>$safeLoader</script>
  <script>
    (function () {
      function post(obj) {
        try { BiliSmsCaptcha.postMessage(JSON.stringify(obj)); } catch (e) {}
      }
      window.addEventListener('error', function (event) {
        post({ event: 'error', message: String(event.message || '页面脚本错误') });
      });
      window.addEventListener('unhandledrejection', function (event) {
        post({ event: 'error', message: String(event.reason || '页面请求失败') });
      });
      var wait = document.getElementById('wait');
      var start = function () {
        if (!window.initGeetest) {
          post({ event: 'error', message: '极验组件未加载' });
          return;
        }
        try {
          initGeetest({
            gt: $gt,
            challenge: $challenge,
            offline: false,
            new_captcha: ${widget.newCaptcha ? 'true' : 'false'},
            product: '${widget.product}',
            width: '300px',
            https: true
          }, function (captchaObj) {
            if (wait) wait.style.display = 'none';
            if (captchaObj.onReady) {
              captchaObj.onReady(function () { post({ event: 'ready' }); });
            }
            if (captchaObj.onSuccess) {
              captchaObj.onSuccess(function () {
                var result = captchaObj.getValidate && captchaObj.getValidate();
                if (!result) {
                  post({ event: 'error', message: '未取得人机验证结果' });
                  return;
                }
                post({
                  event: 'success',
                  validate: result.geetest_validate || '',
                  seccode: result.geetest_seccode || ''
                });
              });
            }
            if (captchaObj.onError) {
              captchaObj.onError(function () {
                post({ event: 'error', message: '人机验证失败，请重试' });
              });
            }
            captchaObj.appendTo('#captcha');
          });
        } catch (e) {
          post({ event: 'error', message: String(e) });
        }
      };
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', start);
      } else {
        start();
      }
    })();
  </script>
</body>
</html>''';
    await _controller.loadHtmlString(html, baseUrl: widget.baseUrl);
  }

  void _onMessage(JavaScriptMessage message) {
    if (!mounted || _finished) return;
    Map<String, dynamic> data;
    try {
      data = (jsonDecode(message.message) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    final event = '${data['event'] ?? ''}';
    if (event == 'ready') {
      if (mounted) setState(() => _status = '请完成下方的极验人机验证');
      return;
    }
    if (event == 'success') {
      final validate = '${data['validate'] ?? ''}'.trim();
      final seccode = '${data['seccode'] ?? ''}'.trim();
      if (validate.isEmpty || seccode.isEmpty) {
        if (mounted) {
          setState(() {
            _failed = true;
            _status = '人机验证结果不完整，请重试';
          });
        }
        return;
      }
      _finished = true;
      Navigator.of(context)
          .pop(BilibiliCaptchaResult(validate: validate, seccode: seccode));
      return;
    }
    if (event == 'error') {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _status = '${data['message'] ?? '人机验证失败，请重试'}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.black,
      appBar: AppBar(
        title: const Text('B站安全验证'),
        actions: [
          IconButton(
            tooltip: '重新加载',
            onPressed: () {
              setState(() {
                _failed = false;
                _status = '正在加载人机验证…';
              });
              _load();
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              _status,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _failed ? AppColors.orangeAccent : AppColors.white70,
                fontSize: AppTextSize.bodySmall,
              ),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppRadius.chip),
              ),
              child: WebViewWidget(controller: _controller),
            ),
          ),
        ],
      ),
    );
  }
}
