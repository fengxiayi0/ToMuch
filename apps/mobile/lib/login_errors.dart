/// Clear, retry-oriented text for Douyin QR-login errors.
///
/// The platform risk-control result (2046) used to surface as a generic
/// "登录状态异常" message. Keep the guidance actionable without trying to
/// bypass the platform check.
String douyinQrErrorText(Object? code, String message) {
  final numeric = int.tryParse('${code ?? ''}') ?? -1;
  final detail = message.trim();
  final suffix = detail.isEmpty ? '' : '（$detail）';
  if (numeric == 7) return '请求过于频繁，请稍后刷新二维码';
  if (numeric == 2046) {
    return '抖音触发风控（2046，需二次验证）：请改用手机号登录，或等待 5–10 分钟/切换网络后刷新二维码$suffix';
  }
  return '登录状态异常：${code ?? '未知'}$suffix';
}

/// Douyin's 2046 gate is an official MFA/second-verification step. It is not a
/// fatal login error and must not be retried as a new login or bypassed.
bool douyinNeedsAppMfa(Object? code) => int.tryParse('${code ?? ''}') == 2046;
