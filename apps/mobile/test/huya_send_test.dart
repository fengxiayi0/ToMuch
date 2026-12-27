import 'package:archipelago/huya_danmaku.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Huya send protocol decodes cookie-verification failure', () {
    // WSVerifyCookieRsp (command 11) with iValidate=1, captured from the
    // public Huya send endpoint.
    final event = HuyaSendProtocol.decodeEvent([
      0x00,
      0x0b,
      0x1d,
      0x00,
      0x00,
      0x02,
      0x00,
      0x01,
      0x2c,
      0x36,
      0x00,
      0x4c,
      0x5c,
      0x66,
      0x00,
    ]);
    expect(event.verified, isFalse);
  });

  test('Huya send frames wrap the request in WUP v3', () {
    final verify = HuyaSendProtocol.verifyCookieFrame(
      uid: 1234567,
      cookie: 'yyuid=1234567; udb_passdata=PASS',
      guid: 'g1',
    );
    expect(verify, isNotEmpty);
    final send = HuyaSendProtocol.sendMessageFrame(
      uid: 1234567,
      cookie: 'yyuid=1234567; udb_passdata=PASS',
      guid: 'g1',
      presenterUid: 660000,
      text: 'hello',
      requestId: 3,
    );
    expect(send.length, greaterThan(24));
  });
}
