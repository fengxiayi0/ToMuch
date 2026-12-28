import 'package:archipelago/login_errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Douyin risk control 2046 has actionable retry guidance', () {
    final text = douyinQrErrorText(2046, 'risk control');
    expect(text, contains('风控'));
    expect(text, contains('2046'));
    expect(text, contains('刷新二维码'));
    expect(text, contains('切换网络'));
  });

  test('Douyin QR rate limit 7 keeps its concise message', () {
    expect(douyinQrErrorText(7, ''), '请求过于频繁，请稍后刷新二维码');
  });

  test('Unknown Douyin QR error includes raw code and detail', () {
    final text = douyinQrErrorText(9999, '平台繁忙');
    expect(text, contains('9999'));
    expect(text, contains('平台繁忙'));
  });

  test('Douyin 2046 is an official MFA gate, not a fatal QR error', () {
    expect(douyinNeedsAppMfa(2046), isTrue);
    expect(douyinNeedsAppMfa('2046'), isTrue);
    expect(douyinNeedsAppMfa(7), isFalse);
    expect(douyinNeedsAppMfa(null), isFalse);
  });
}
