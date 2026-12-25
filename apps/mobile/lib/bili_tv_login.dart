import 'dart:async';

import 'design_tokens.dart';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'bili_tv_auth.dart';

/// Provides the Bilibili APP access_key needed to confirm another device's
/// web/TV login QR. Web QR login only stores cookies and cannot authorize.
class BiliTvLoginPage extends StatefulWidget {
  const BiliTvLoginPage({super.key});

  @override
  State<BiliTvLoginPage> createState() => _BiliTvLoginPageState();
}

class _BiliTvLoginPageState extends State<BiliTvLoginPage> {
  String? _url;
  String? _authCode;
  String _status = '正在获取 B站 APP 登录二维码…';
  bool _working = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    if (_working) return;
    _timer?.cancel();
    _working = true;
    if (mounted) {
      setState(() {
        _url = null;
        _authCode = null;
        _status = '正在获取 B站 APP 登录二维码…';
      });
    }
    try {
      final qr = await BiliTvAuth.requestQr();
      if (!mounted) return;
      setState(() {
        _url = qr.url;
        _authCode = qr.authCode;
        _status = '请用 B站 App 扫码，获取本机的 APP 授权凭证';
      });
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (e) {
      if (mounted) setState(() => _status = '获取二维码失败：$e');
    } finally {
      _working = false;
    }
  }

  Future<void> _poll() async {
    final authCode = _authCode;
    if (_working || authCode == null) return;
    _working = true;
    try {
      final result = await BiliTvAuth.poll(authCode);
      if (!mounted) return;
      if (result.success) {
        _timer?.cancel();
        setState(() => _status = result.message);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (mounted) Navigator.of(context).pop(true);
      } else if (result.expired) {
        _timer?.cancel();
        setState(() => _status = result.message);
      } else if (result.status == 'scanned' || result.status == 'waiting') {
        setState(() => _status = result.message);
      } else {
        _timer?.cancel();
        setState(() => _status = result.message);
      }
    } catch (e) {
      if (mounted) setState(() => _status = '确认状态失败：$e');
    } finally {
      _working = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    return Scaffold(
      appBar: AppBar(title: const Text('获取 B站 APP 凭证')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'B站网页扫码登录只有 Cookie，不能替其它设备确认登录；需要先用 B站 App 扫一次 TV 登录二维码获取 APP 凭证。',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              if (url != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: QrImageView(
                    data: url,
                    version: QrVersions.auto,
                    size: 250,
                  ),
                )
              else
                const SizedBox(
                  width: 250,
                  height: 250,
                  child: Center(child: CircularProgressIndicator()),
                ),
              const SizedBox(height: 16),
              Text(_status, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: _working ? null : _start,
                child: const Text('刷新二维码'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
