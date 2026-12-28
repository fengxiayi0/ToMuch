import 'dart:async';
import 'dart:io';

import 'design_tokens.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bilibili_sms.dart';
import 'glass.dart';
import 'platform_web_login.dart';
import 'session.dart';
import 'sms_captcha_page.dart';

/// Native phone + SMS login for Bilibili. Phone number and code are entered
/// here; only the platform-required Geetest challenge is rendered in an
/// in-app WebView.
class BilibiliSmsLoginPage extends StatefulWidget {
  const BilibiliSmsLoginPage({super.key});

  @override
  State<BilibiliSmsLoginPage> createState() => _BilibiliSmsLoginPageState();
}

class _BilibiliSmsLoginPageState extends State<BilibiliSmsLoginPage> {
  final _api = BilibiliSmsApi();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  Timer? _countdown;
  int _seconds = 0;
  bool _sending = false;
  bool _loggingIn = false;
  String? _captchaKey;
  String _status = '输入手机号并获取短信验证码';
  bool _error = false;

  @override
  void dispose() {
    _countdown?.cancel();
    _phone.dispose();
    _code.dispose();
    _api.close();
    super.dispose();
  }

  void _showStatus(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _status = message;
      _error = error;
    });
  }

  String _digits(TextEditingController controller) =>
      controller.text.replaceAll(RegExp(r'\D'), '');

  Future<void> _sendCode() async {
    if (_sending || _seconds > 0) return;
    final phone = _digits(_phone);
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      _showStatus('请输入 11 位中国大陆手机号', error: true);
      return;
    }
    if (Platform.operatingSystem == 'ohos') {
      _showStatus('当前鸿蒙系统的人机验证组件无法在应用内交互，已切换到 B站 官方网页登录');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted) await _openWebFallback();
      return;
    }
    setState(() {
      _sending = true;
      _error = false;
      _status = '正在准备人机验证…';
    });
    try {
      final captcha = await _api.fetchCaptcha();
      if (!mounted) return;
      setState(() => _status = '请完成安全验证');
      final proof = await Navigator.of(context).push<BilibiliCaptchaResult>(
        MaterialPageRoute<BilibiliCaptchaResult>(
          builder: (_) => BilibiliCaptchaPage(
            gt: captcha.gt,
            challenge: captcha.challenge,
            product: 'float',
          ),
        ),
      );
      if (!mounted) return;
      if (proof == null) {
        _showStatus('已取消安全验证');
        return;
      }
      setState(() => _status = '正在发送短信验证码…');
      final sent = await _api.sendSms(
        cid: '86',
        phone: phone,
        token: captcha.token,
        challenge: captcha.challenge,
        validate: proof.validate,
        seccode: proof.seccode,
      );
      if (!mounted) return;
      _captchaKey = sent.captchaKey;
      _startCountdown();
      _showStatus('验证码已发送，请填写 B站 短信中的 6 位数字');
    } catch (e) {
      _showStatus('$e', error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _startCountdown() {
    _countdown?.cancel();
    setState(() => _seconds = 60);
    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _seconds = _seconds <= 1 ? 0 : _seconds - 1;
        if (_seconds == 0) timer.cancel();
      });
    });
  }

  Future<void> _login() async {
    if (_loggingIn) return;
    final phone = _digits(_phone);
    final code = _digits(_code);
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      _showStatus('请输入 11 位中国大陆手机号', error: true);
      return;
    }
    if (_captchaKey == null) {
      _showStatus('请先获取短信验证码', error: true);
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      _showStatus('请输入 6 位短信验证码', error: true);
      return;
    }
    setState(() {
      _loggingIn = true;
      _error = false;
      _status = '正在验证短信验证码…';
    });
    try {
      final cookie = await _api.login(
        cid: '86',
        phone: phone,
        code: code,
        captchaKey: _captchaKey!,
      );
      await BilibiliSession.save(
        cookie: cookie,
        csrf: cookieField(cookie, 'bili_jct'),
      );
      if (!mounted) return;
      _showStatus('登录成功');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _showStatus('$e', error: true);
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _openWebFallback() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PlatformWebLoginPage(platform: 'bilibili'),
      ),
    );
    if (!mounted) return;
    if (ok == true) Navigator.of(context).pop(true);
  }

  InputDecoration _decoration({
    required String label,
    required String hint,
    required IconData icon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon),
      border: const OutlineInputBorder(),
      counterText: '',
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _sending || _loggingIn;
    final buttonText = _seconds > 0 ? '重新获取 (${_seconds}s)' : '获取验证码';
    return GlassScaffold(
      appBar: AppBar(title: const Text('B站手机号登录')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '手机短信登录',
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                '手机号和验证码在 ToMuch 内填写；短信由 B站 官方接口发送，人机验证优先在应用内完成；鸿蒙系统无法交互时自动改用官方网页兜底。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _phone,
                enabled: !busy,
                keyboardType: TextInputType.phone,
                autofillHints: const [AutofillHints.telephoneNumber],
                textInputAction: TextInputAction.next,
                maxLength: 11,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: _decoration(
                  label: '手机号',
                  hint: '中国大陆 +86',
                  icon: Icons.phone_iphone_rounded,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _code,
                      enabled: !busy,
                      keyboardType: TextInputType.number,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      textInputAction: TextInputAction.done,
                      maxLength: 6,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: _decoration(
                        label: '短信验证码',
                        hint: '6 位数字',
                        icon: Icons.sms_outlined,
                      ),
                      onSubmitted: (_) => _login(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 58,
                    child: OutlinedButton(
                      onPressed: busy || _seconds > 0 ? null : _sendCode,
                      child: Text(buttonText),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: busy ? null : _login,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                child: _loggingIn
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('登录'),
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _error
                        ? Icons.error_outline_rounded
                        : Icons.info_outline_rounded,
                    size: 16,
                    color: _error
                        ? AppColors.orangeAccent
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _status,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: _error
                            ? AppColors.orangeAccent
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '验证码 5 分钟内有效。若平台触发额外风控，会以 B站 返回的提示为准；扫码登录仍可用。',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: busy ? null : _openWebFallback,
                child: const Text('短信发送失败？改用官方网页登录'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
