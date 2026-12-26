import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:archipelago/huya_danmaku.dart';

void main() {
  test('register frame matches wsapi wire bytes', () {
    final frame = HuyaDanmakuProtocol.registerFrame(1199565822350);
    final expected = <int>[
      0x00, 0x10, // command 16
      0x1d, 0x00, 0x00, 0x2d, // tag 1 bytes, length 45
      0x09, 0x00, 0x02, // tag 0 list, 2 items
      0x06, 0x12, ...utf8.encode('live:1199565822350'),
      0x06, 0x12, ...utf8.encode('chat:1199565822350'),
      0x16, 0x00,
    ];
    expect(frame, expected);
  });

  test('heartbeat frame has command 20 and empty payload', () {
    final frame = HuyaDanmakuProtocol.heartbeatFrame();
    expect(frame.take(2).toList(), [0x00, 0x14]);
  });

  test('decodes a chat push body', () {
    // Build a wire frame with the same Tars shapes Huya sends.
    Uint8List u8(List<int> v) => Uint8List.fromList(v);
    List<int> field(int tag, int type, List<int> value) => [
      tag < 15 ? ((tag << 4) | type) : (0xf0 | type),
      if (tag >= 15) tag,
      ...value,
    ];
    List<int> str(int tag, String s) {
      final b = utf8.encode(s);
      return field(tag, 6, [b.length, ...b]);
    }

    List<int> intField(int tag, int v) {
      if (v == 0) return field(tag, 12, []);
      if (v >= -128 && v <= 127) return field(tag, 0, [v & 0xff]);
      if (v >= -32768 && v <= 32767) {
        return field(tag, 1, [(v >> 8) & 0xff, v & 0xff]);
      }
      return field(tag, 2, [
        (v >> 24) & 0xff,
        (v >> 16) & 0xff,
        (v >> 8) & 0xff,
        v & 0xff,
      ]);
    }

    List<int> bytesField(int tag, List<int> body) => [
      ...field(tag, 13, []),
      0x00,
      ...intField(0, body.length),
      ...body,
    ];

    List<int> structField(int tag, List<int> fields) => [
      ...field(tag, 10, []),
      ...fields,
      0x0b,
    ];

    final sender = [
      ...intField(0, 123),
      ...str(2, '白夜'),
      ...str(4, 'https://example/avatar.png'),
    ];
    final body = [
      ...structField(0, sender),
      ...str(3, '你好'),
      ...structField(6, intField(0, 0x33)),
    ];
    final push = [
      ...intField(1, 1400),
      ...bytesField(2, body),
      ...intField(5, 77),
    ];
    final outer = [...intField(0, 7), ...bytesField(1, push)];
    final frame = HuyaDanmakuProtocol.decode(u8(outer));
    expect(frame.messages, hasLength(1));
    expect(frame.messages.first.nickname, '白夜');
    expect(frame.messages.first.text, '你好');
    expect(frame.messages.first.id, 'huya:77');
  });
}
