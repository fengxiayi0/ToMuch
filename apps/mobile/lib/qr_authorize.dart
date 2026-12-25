import 'dart:convert';

import 'design_tokens.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'bili_tv_auth.dart';
import 'bili_tv_login.dart';
import 'session.dart';

/// Camera QR scanner for authorizing another Bilibili / Douyin / Douyu device.
/// The scanned login URL is opened in the platform's own confirmation page,
/// with the app's current platform cookies injected into the WebView.
class QrAuthorizeEntryPage extends StatefulWidget {
  const QrAuthorizeEntryPage({super.key});

  @override
  State<QrAuthorizeEntryPage> createState() => _QrAuthorizeEntryPageState();
}

class _QrAuthorizeEntryPageState extends State<QrAuthorizeEntryPage> {
  final _controller = MobileScannerController();
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _useValue(String raw, {bool fromCamera = false}) async {
    final value = raw.trim();
    if (value.isEmpty || _handled) return;
    _handled = true;
    if (fromCamera) await _controller.stop();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlatformQrAuthorizePage(rawValue: value),
      ),
    );
    if (!mounted) return;
    _handled = false;
    if (fromCamera) await _controller.start();
  }

  Future<void> _manualInput() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('输入登录二维码链接'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'https://...'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('打开'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value != null && value.trim().isNotEmpty) {
      await _useValue(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('扫码授权其他设备'),
        actions: [
          TextButton(onPressed: _manualInput, child: const Text('输入链接')),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              for (final barcode in capture.barcodes) {
                final raw = barcode.rawValue;
                if (raw != null && raw.trim().isNotEmpty) {
                  _useValue(raw, fromCamera: true);
                  break;
                }
              }
            },
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '相机不可用：${error.errorCode}',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 230,
                height: 230,
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.white, width: 2),
                  borderRadius: BorderRadius.circular(AppRadius.chip),
                ),
              ),
            ),
          ),
          const Positioned(
            left: 20,
            right: 20,
            bottom: 36,
            child: SafeArea(
              top: false,
              child: Text(
                '扫描另一台设备上的 B站 / 抖音 / 斗鱼登录二维码，随后在平台确认页完成授权。',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PlatformQrAuthorizePage extends StatefulWidget {
  const PlatformQrAuthorizePage({super.key, required this.rawValue});

  final String rawValue;

  @override
  State<PlatformQrAuthorizePage> createState() =>
      _PlatformQrAuthorizePageState();
}

class _PlatformQrAuthorizePageState extends State<PlatformQrAuthorizePage> {
  WebViewController? _web;
  String? _platform;
  String? _error;
  String? _message;
  bool _loading = true;
  bool _needBiliCredential = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  String? _detectPlatform(String value) {
    final lower = value.toLowerCase();
    if (lower.contains('bilibili.com') ||
        lower.contains('bilibili') ||
        lower.contains('b23.tv')) {
      return 'bilibili';
    }
    if (lower.contains('douyin.com') || lower.contains('iesdouyin.com')) {
      return 'douyin';
    }
    if (lower.contains('douyu.com')) return 'douyu';
    return null;
  }

  Future<void> _confirmBili(String raw) async {
    if (!mounted) return;
    setState(() {
      _platform = 'bilibili';
      _loading = true;
      _error = null;
      _message = null;
      _needBiliCredential = false;
    });
    try {
      final message = await BiliTvAuth.confirmScan(raw);
      if (!mounted) return;
      setState(() {
        _message = message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final text = '$e';
      setState(() {
        _error = text;
        _needBiliCredential = text.contains('APP 授权凭证');
        _loading = false;
      });
    }
  }

  Future<void> _openBiliCredential() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const BiliTvLoginPage()),
    );
    if (!mounted) return;
    if (ok == true) await _confirmBili(widget.rawValue);
  }

  Future<void> _open() async {
    final raw = widget.rawValue.trim();
    final platform = _detectPlatform(raw);
    if (platform == null) {
      if (!mounted) return;
      setState(() {
        _error = '未识别的二维码内容。请扫描平台官方登录二维码。';
        _loading = false;
      });
      return;
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme) {
      if (!mounted) return;
      setState(() {
        _error = '二维码不是可打开的登录链接；可复制后到对应平台 App 处理。';
        _loading = false;
      });
      return;
    }
    if (platform == 'bilibili') {
      await _confirmBili(raw);
      return;
    }
    final cookies = switch (platform) {
      'bilibili' => BilibiliSession.cookie ?? '',
      'douyin' => DouyinSession.cookie,
      'douyu' => DouyuSession.cookie,
      _ => '',
    };
    if (cookies.isEmpty) {
      if (!mounted) return;
      setState(() {
        _error = '请先登录对应平台账号后再授权其他设备。';
        _loading = false;
      });
      return;
    }
    final domain = switch (platform) {
      'bilibili' => '.bilibili.com',
      'douyin' => '.douyin.com',
      'douyu' => '.douyu.com',
      _ => '',
    };
    for (final part in cookies.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final name = part.substring(0, idx).trim();
      final value = part.substring(idx + 1).trim();
      if (name.isEmpty || value.isEmpty) continue;
      try {
        await WebViewCookieManager().setCookie(
          WebViewCookie(name: name, value: value, domain: domain, path: '/'),
        );
      } catch (_) {
        // Keep going; the official page may still work with partial cookies.
      }
    }
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..loadRequest(uri);
    if (!mounted) return;
    setState(() {
      _web = controller;
      _platform = platform;
      _loading = false;
    });
  }

  String get _title => switch (_platform) {
    'bilibili' => 'B站设备授权',
    'douyin' => '抖音设备授权',
    'douyu' => '斗鱼设备授权',
    _ => '设备授权',
  };

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.rawValue));
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('二维码链接已复制')));
              }
            },
            child: const Text('复制链接'),
          ),
        ],
      ),
      body: web != null
          ? WebViewWidget(controller: web)
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_loading) const CircularProgressIndicator(),
                    if (_message != null)
                      Text(_message!, textAlign: TextAlign.center),
                    if (_error != null)
                      Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    if (_needBiliCredential)
                      FilledButton.icon(
                        onPressed: _openBiliCredential,
                        icon: const Icon(Icons.key_rounded),
                        label: const Text('获取 B站 APP 凭证'),
                      ),
                    if (_error != null)
                      SelectableText(
                        widget.rawValue,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}
