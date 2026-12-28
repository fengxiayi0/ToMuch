import 'dart:async';
import 'dart:io';

import 'design_tokens.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'douyu_sms_login.dart';
import 'glass.dart';
import 'platform_web_login.dart';
import 'session.dart';
import 'sms_captcha_page.dart';

/// Native phone + SMS login for Douyu. Phone/code are entered in ToMuch; the
/// official Geetest challenge is the only WebView step. Web login remains the
/// fallback for password / risk-control cases.
class DouyuSmsLoginPage extends StatefulWidget {
  const DouyuSmsLoginPage({super.key});

  @override
  State<DouyuSmsLoginPage> createState() => _DouyuSmsLoginPageState();
}

class _DouyuSmsLoginPageState extends State<DouyuSmsLoginPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  late final DouyuSmsLoginService _api = DouyuSmsLoginService();
  Timer? _countdown;
  int _seconds = 0;
  bool _sending = false;
  bool _loggingIn = false;
  bool _error = false;
  String _status = '输入手机号并获取短信验证码';
  String? _codeToken;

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

  String _decode(String raw) {
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw;
    }
  }

  Future<void> _sendCode() async {
    if (_sending || _seconds > 0) return;
    final phone = _digits(_phone);
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      _showStatus('请输入 11 位中国大陆手机号', error: true);
      return;
    }
    if (Platform.operatingSystem == 'ohos') {
      _showStatus('当前鸿蒙系统的人机验证组件无法在应用内交互，已切换到斗鱼官方网页登录');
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
      if (captcha.codeType != 1) {
        _showStatus('斗鱼当前要求图片验证码，切换到网页登录兜底');
        await _openWebFallback();
        return;
      }
      setState(() => _status = '请完成安全验证');
      final proof = await Navigator.of(context).push<BilibiliCaptchaResult>(
        MaterialPageRoute<BilibiliCaptchaResult>(
          builder: (_) => BilibiliCaptchaPage(
            gt: captcha.gt,
            challenge: captcha.challenge,
            baseUrl: 'https://passport.douyu.com/',
            newCaptcha: false,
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
      await _api.sendSms(
        phone: phone,
        codeToken: captcha.codeToken,
        challenge: captcha.challenge,
        validate: proof.validate,
        seccode: proof.seccode,
      );
      if (!mounted) return;
      _codeToken = captcha.codeToken;
      _startCountdown();
      _showStatus('验证码已发送，请填写斗鱼短信中的 6 位数字');
    } on DouyuSmsException catch (e) {
      _showStatus(e.message, error: true);
    } catch (e) {
      _showStatus('发送失败：$e', error: true);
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
    if (_codeToken == null) {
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
        phone: phone,
        smsCode: code,
        codeToken: _codeToken!,
      );
      final uid = cookieField(cookie, 'acf_uid') ?? '';
      await DouyuSession.save(
        cookie,
        profile: {
          'uid': uid,
          'nickname': _decode(
            cookieField(cookie, 'acf_nickname') ??
                cookieField(cookie, 'acf_username') ??
                '',
          ),
          'avatar': _decode(cookieField(cookie, 'acf_avatar') ?? ''),
        },
      );
      if (!mounted) return;
      _showStatus('登录成功');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted) Navigator.of(context).pop(true);
    } on DouyuSmsException catch (e) {
      if (e.code == 81 ||
          e.code == 130014 ||
          e.code == 130026 ||
          e.code == 131011) {
        _showStatus('${e.message.isEmpty ? '需要二次验证' : e.message}，切换到网页登录兜底');
        await _openWebFallback();
        return;
      }
      _showStatus(e.message, error: true);
    } catch (e) {
      _showStatus('登录失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _openWebFallback() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PlatformWebLoginPage(platform: 'douyu'),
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
      appBar: AppBar(
        title: const Text('斗鱼手机号登录'),
        actions: [
          TextButton(
            onPressed: busy ? null : _openWebFallback,
            child: const Text('网页登录'),
          ),
        ],
      ),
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
                '手机号和验证码在 ToMuch 内填写；短信由斗鱼官方接口发送，极验优先在应用内完成；鸿蒙系统无法交互时自动改用官方网页兜底。',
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
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 56,
                    child: OutlinedButton(
                      onPressed: busy || _seconds > 0 ? null : _sendCode,
                      child: Text(buttonText),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 52,
                child: FilledButton(
                  onPressed: busy ? null : _login,
                  child: _loggingIn
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('登录'),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _error
                      ? Theme.of(context).colorScheme.errorContainer
                      : Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Text(
                  _status,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '账号密码不在原生页处理；如遇风控或需要账号密码，请点右上角“网页登录”。',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
