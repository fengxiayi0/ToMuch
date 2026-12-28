import 'dart:async';

import 'design_tokens.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass.dart';
import 'huya_phone_login.dart';
import 'platform_web_login.dart';
import 'session.dart';

/// Native phone + SMS login for Huya. Phone and code are entered in ToMuch;
/// only risk-control / safe-auth falls back to the in-app web login page.
class HuyaSmsLoginPage extends StatefulWidget {
  const HuyaSmsLoginPage({super.key});

  @override
  State<HuyaSmsLoginPage> createState() => _HuyaSmsLoginPageState();
}

class _HuyaSmsLoginPageState extends State<HuyaSmsLoginPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  HuyaPhoneLoginService? _service;
  Timer? _countdown;
  int _seconds = 0;
  bool _sending = false;
  bool _loggingIn = false;
  bool _error = false;
  String _status = '输入手机号并获取短信验证码';
  String _authId = '';
  String _sessionData = '';

  @override
  void dispose() {
    _countdown?.cancel();
    _phone.dispose();
    _code.dispose();
    _service?.close();
    super.dispose();
  }

  HuyaPhoneLoginService get _api => _service ??= HuyaPhoneLoginService();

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
    setState(() {
      _sending = true;
      _error = false;
      _status = '正在发送短信验证码…';
    });
    try {
      final result = await _api.sendCode(phone);
      if (!mounted) return;
      if (result.needCaptcha) {
        _showStatus('虎牙要求安全验证，切换到网页登录兜底');
        await _openWebFallback();
        return;
      }
      if (!result.ok) {
        _showStatus(
          result.message.isEmpty ? '发送验证码失败（${result.code}）' : result.message,
          error: true,
        );
        return;
      }
      _authId = result.authId;
      _sessionData = result.sessionData;
      _startCountdown();
      _showStatus('验证码已发送，请填写虎牙短信中的 6 位数字');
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
    if (!RegExp(r'^\d{4,8}$').hasMatch(code)) {
      _showStatus('请输入短信验证码', error: true);
      return;
    }
    setState(() {
      _loggingIn = true;
      _error = false;
      _status = '正在确认虎牙登录…';
    });
    try {
      final result = await _api.login(
        phone: phone,
        code: code,
        authId: _authId,
        sessionData: _sessionData,
      );
      if (!mounted) return;
      if (!result.ok) {
        _showStatus(
          result.message.isEmpty ? '登录失败（${result.code}）' : result.message,
          error: true,
        );
        return;
      }
      final cookie = result.cookie;
      final uid =
          cookieField(cookie, 'yyuid') ?? cookieField(cookie, 'udb_uid') ?? '';
      await HuyaSession.save(
        cookie,
        profile: {
          'uid': uid,
          'nickname': _decode(
            cookieField(cookie, 'udb_nick') ??
                cookieField(cookie, 'udb_username') ??
                '',
          ),
          'avatar': _decode(cookieField(cookie, 'udb_avatar_url') ?? ''),
        },
      );
      if (!mounted) return;
      _showStatus('登录成功');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _showStatus('登录失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _openWebFallback() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PlatformWebLoginPage(platform: 'huya'),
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
        title: const Text('虎牙手机号登录'),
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
                '手机号和验证码在 ToMuch 内填写，短信由虎牙官方接口发送；只有虎牙触发安全验证时才使用网页登录兜底。',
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
                '账号密码不在原生页处理；如遇风险控制或需要账号密码，请点右上角“网页登录”。',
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
