import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design_tokens.dart';
import 'glass.dart';
import 'login_errors.dart';
import 'platform_web_login.dart';
import 'session.dart';
import 'src/rust/api/simple.dart';

/// Native Douyin phone + SMS login. The phone/code form and login request are
/// handled in-app; we only fall back to the official QR flow when Douyin asks
/// for extra verification.
class DouyinSmsLoginPage extends StatefulWidget {
  const DouyinSmsLoginPage({super.key});

  @override
  State<DouyinSmsLoginPage> createState() => _DouyinSmsLoginPageState();
}

class _DouyinSmsLoginPageState extends State<DouyinSmsLoginPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _mfaCode = TextEditingController();
  Timer? _countdown;
  Map<String, dynamic>? _mfaDecision;
  Map<String, dynamic>? _mfaWay;
  bool _mfaSending = false;
  bool _mfaVerifying = false;
  int _seconds = 0;
  bool _preparing = false;
  bool _prepared = false;
  bool _sending = false;
  bool _loggingIn = false;
  bool _needsMfa = false;
  bool _error = false;
  String _status = '正在准备短信登录环境…';

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _countdown?.cancel();
    _phone.dispose();
    _code.dispose();
    _mfaCode.dispose();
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

  int _errorCode(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  String _errorText(int code, String message) {
    switch (code) {
      case 1003:
        return '手机号错误，请检查后重试';
      case 7:
        return '平台提示访问太频繁，请稍后再试';
      case 2046:
        return '平台要求二次安全验证，请完成验证码验证';
      case 4031:
        return '平台安全风险拦截，请改用扫码登录';
    }
    if (message.isNotEmpty) return message;
    return code == 0 ? '操作失败，请重试' : '平台返回错误（$code）';
  }

  Future<void> _openWebFallback() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PlatformWebLoginPage(platform: 'douyin'),
      ),
    );
    if (!mounted) return;
    if (ok == true) Navigator.of(context).pop(true);
  }

  Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  Map<String, dynamic>? _mfaSmsWay(Map<String, dynamic>? mfa) {
    final ways = mfa?['verify_ways'] ?? mfa?['verifyWays'];
    if (ways is! List) return null;
    for (final item in ways) {
      final way = _asMap(item);
      if (way != null &&
          '${way['verify_way'] ?? way['verifyWay'] ?? ''}' ==
              'mobile_sms_verify') {
        return way;
      }
    }
    return null;
  }

  String _mfaValue(Map<String, dynamic> mfa, String key) {
    final value = mfa[key];
    if (value == null) return '';
    if (value is Map) {
      return '${value['verify_scene'] ?? ''}';
    }
    return '$value';
  }

  Future<void> _sendMfaCode() async {
    if (_mfaSending) return;
    final mfa = _mfaDecision;
    final way = _mfaWay;
    if (mfa == null || way == null) return;
    setState(() {
      _mfaSending = true;
      _error = false;
      _status = '正在发送二次安全验证码…';
    });
    try {
      final raw = await douyinSmsMfaSendJson(
        encryptUid: '${mfa['encrypt_uid'] ?? mfa['encryptUid'] ?? ''}',
        verifyTicket: '${mfa['verify_ticket'] ?? mfa['verifyTicket'] ?? ''}',
        verifyWay:
            '${way['verify_way'] ?? way['verifyWay'] ?? 'mobile_sms_verify'}',
        verifyType:
            way['is_safe_mobile'] == true ||
                '${way['is_safe_mobile'] ?? ''}' == '1'
            ? 301
            : 300,
        verifyScene: _mfaValue(mfa, 'event_params'),
        verifyFlowId:
            '${mfa['std_verify_flow_id'] ?? mfa['stdVerifyFlowId'] ?? ''}',
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['ok'] == true) {
        _showStatus('二次验证码已发送，请填写绑定手机收到的 6 位数字');
      } else {
        _showStatus(
          '发送二次验证码失败：${decoded['message'] ?? decoded['errorCode'] ?? ''}',
          error: true,
        );
      }
    } catch (e) {
      _showStatus('发送二次验证码失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _mfaSending = false);
    }
  }

  Future<void> _verifyMfa() async {
    if (_mfaVerifying) return;
    final mfa = _mfaDecision;
    final way = _mfaWay;
    final mfaCode = _digits(_mfaCode);
    if (mfa == null || way == null) return;
    if (!RegExp(r'^\d{6}$').hasMatch(mfaCode)) {
      _showStatus('请输入 6 位二次安全验证码', error: true);
      return;
    }
    setState(() {
      _mfaVerifying = true;
      _error = false;
      _status = '正在验证二次安全验证码…';
    });
    try {
      final raw = await douyinSmsMfaVerifyJson(
        encryptUid: '${mfa['encrypt_uid'] ?? mfa['encryptUid'] ?? ''}',
        verifyTicket: '${mfa['verify_ticket'] ?? mfa['verifyTicket'] ?? ''}',
        verifyWay:
            '${way['verify_way'] ?? way['verifyWay'] ?? 'mobile_sms_verify'}',
        verifyScene: _mfaValue(mfa, 'event_params'),
        verifyFlowId:
            '${mfa['std_verify_flow_id'] ?? mfa['stdVerifyFlowId'] ?? ''}',
        code: mfaCode,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['ok'] != true) {
        _showStatus(
          '二次安全验证失败：${decoded['message'] ?? decoded['errorCode'] ?? ''}',
          error: true,
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _mfaDecision = null;
        _mfaWay = null;
        _mfaCode.clear();
        _needsMfa = false;
        _status = '二次安全验证通过，正在继续登录…';
      });
      await _login();
    } catch (e) {
      _showStatus('二次安全验证失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _mfaVerifying = false);
    }
  }

  Future<bool> _prepare() async {
    if (_preparing) return _prepared;
    if (_prepared) return true;
    setState(() {
      _preparing = true;
      _error = false;
      _status = '正在准备短信登录环境…';
    });
    try {
      final raw = await douyinSmsStartJson();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['message'] != 'success') {
        throw StateError('${decoded['message'] ?? '初始化失败'}');
      }
      if (!mounted) return false;
      setState(() {
        _prepared = true;
        _needsMfa = false;
        _status = '输入手机号并获取短信验证码';
      });
      return true;
    } catch (e) {
      if (!mounted) return false;
      _showStatus('登录环境准备失败：$e', error: true);
      return false;
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _sendCode() async {
    if (_sending || _seconds > 0) return;
    final phone = _digits(_phone);
    if (!RegExp(r'^1[3-9]\d{9}$').hasMatch(phone)) {
      _showStatus('请输入 11 位中国大陆手机号', error: true);
      return;
    }
    setState(() {
      _sending = true;
      _needsMfa = false;
      _error = false;
      _status = '正在发送短信验证码…';
    });
    try {
      if (!_prepared && !await _prepare()) return;
      final raw = await douyinSmsSendCodeJson(phone: phone);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final ok = decoded['ok'] == true;
      final code = _errorCode(decoded['errorCode']);
      if (!ok) {
        _showStatus(
          _errorText(code, '${decoded['message'] ?? ''}'),
          error: true,
        );
        return;
      }
      _startCountdown();
      _showStatus('验证码已发送，请填写抖音短信中的 6 位数字');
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
    if (!RegExp(r'^1[3-9]\d{9}$').hasMatch(phone)) {
      _showStatus('请输入 11 位中国大陆手机号', error: true);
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
      if (!_prepared && !await _prepare()) return;
      final raw = await douyinSmsLoginJson(phone: phone, code: code);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final loggedIn = decoded['loggedIn'] == true;
      final errorCode = _errorCode(decoded['errorCode']);
      if (!loggedIn) {
        if (douyinNeedsAppMfa(errorCode)) {
          final mfa = _asMap(decoded['mfa']);
          final way = _mfaSmsWay(mfa);
          if (mfa != null && way != null) {
            setState(() {
              _needsMfa = true;
              _mfaDecision = mfa;
              _mfaWay = way;
              _error = true;
              _status = '抖音要求二次安全验证，请先用下方验证码完成二次验证；无需重新发送登录短信。';
            });
            return;
          }
          setState(() {
            _needsMfa = true;
            _mfaDecision = null;
            _mfaWay = null;
            _error = true;
            _status = '抖音要求二次安全验证：请打开抖音 App 完成验证，然后回到本页点击“重试登录”；无需重新发送短信。';
          });
          return;
        }
        _needsMfa = false;
        _mfaDecision = null;
        _mfaWay = null;
        _showStatus(
          _errorText(errorCode, '${decoded['message'] ?? ''}'),
          error: true,
        );
        return;
      }
      await DouyinSession.saveFromRust();
      if (!mounted) return;
      if (!DouyinSession.hasTicketGuard) {
        _showStatus('已建立会话，但平台没有下发写操作证书，未完成登录；请改用扫码登录', error: true);
        return;
      }
      _showStatus('登录成功');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _showStatus('登录失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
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
    final busy =
        _preparing || _sending || _loggingIn || _mfaSending || _mfaVerifying;
    final buttonText = _seconds > 0 ? '重新获取 (${_seconds}s)' : '获取验证码';
    return GlassScaffold(
      appBar: AppBar(
        title: const Text('抖音手机号登录'),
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
                '手机号和验证码在 ToMuch 内填写；短信由抖音官方接口发送。若平台要求二次验证或原生登录失败，可改用扫码登录或网页登录兜底。',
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
                        label: '验证码',
                        hint: '6 位短信验证码',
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
              if (_mfaDecision != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '二次安全验证',
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '验证码将发送到 ${(_mfaWay?['mobile'] ?? '').toString().isEmpty ? '绑定手机号' : _mfaWay!['mobile']}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _mfaCode,
                              enabled: !_mfaVerifying && !_mfaSending,
                              keyboardType: TextInputType.number,
                              maxLength: 6,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                labelText: '二次验证码',
                                hintText: '6 位数字',
                                border: OutlineInputBorder(),
                                counterText: '',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton(
                            onPressed: _mfaSending || _mfaVerifying
                                ? null
                                : _sendMfaCode,
                            child: Text(_mfaSending ? '发送中…' : '发送验证码'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              FilledButton(
                onPressed: busy
                    ? null
                    : (_mfaDecision != null ? _verifyMfa : _login),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                child: _loggingIn || _mfaVerifying
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        _mfaDecision != null
                            ? '验证并继续登录'
                            : (_needsMfa ? '重试登录' : '登录'),
                      ),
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
                '验证码 5 分钟内有效。若平台触发额外风控，会以抖音返回的提示为准；扫码登录仍可用。',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('改用扫码登录'),
              ),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                onPressed: busy ? null : _openWebFallback,
                icon: const Icon(Icons.public, size: 18),
                label: const Text('网页登录兜底'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
