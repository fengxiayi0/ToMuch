import 'dart:convert';
import 'dart:typed_data';

/// Minimal Tars wire codec and Huya's current wsapi danmaku protocol.
///
/// Protocol reference: Huya webh5 `wsapi.huya.com` group subscription
/// (command 16), heartbeat (command 20), single push (command 7) and group
/// batch (command 22). Chat is uri 1400. The anonymous endpoint does not need
/// cookies; it does need a WebSocket client that does not negotiate
/// permessage-deflate (dart:io's WebSocket does not).
class HuyaChatMessage {
  const HuyaChatMessage({
    required this.id,
    required this.uid,
    required this.nickname,
    required this.avatar,
    required this.text,
    required this.color,
  });

  final String id;
  final String uid;
  final String nickname;
  final String avatar;
  final String text;

  /// ARGB font color; 0 means the platform default white.
  final int color;
}

class HuyaDanmakuFrame {
  const HuyaDanmakuFrame({
    this.messages = const [],
    this.registerError,
    this.registerGroups = const [],
    this.online,
  });

  final List<HuyaChatMessage> messages;
  final int? registerError;
  final List<String> registerGroups;
  final int? online;
}

class HuyaDanmakuProtocol {
  static const String endpoint = 'wss://wsapi.huya.com';
  static const int registerCommand = 16;
  static const int heartbeatCommand = 20;
  static const int pushCommand = 7;
  static const int batchCommand = 22;
  static const int chatUri = 1400;
  static const int onlineUri = 8006;

  static Uint8List registerFrame(int uid) {
    final payload = _TarsWriter()
      ..stringListField(0, ['live:$uid', 'chat:$uid'])
      ..stringField(1, '');
    return (_TarsWriter()
          ..intField(0, registerCommand)
          ..bytesField(1, payload.build()))
        .build();
  }

  static Uint8List heartbeatFrame() {
    return (_TarsWriter()
          ..intField(0, heartbeatCommand)
          ..bytesField(1, const []))
        .build();
  }

  static HuyaDanmakuFrame decode(List<int> bytes) {
    try {
      final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      final outer = _TarsReader(data).readStruct();
      final command = _asInt(outer[0]);
      final payload = _asBytes(outer[1]);
      if (command == 17) {
        final response = _TarsReader(payload ?? Uint8List(0)).readStruct();
        final groups = <String>[];
        final rawGroups = response[1];
        if (rawGroups is List) {
          for (final group in rawGroups) {
            if (group is String) groups.add(group);
          }
        }
        return HuyaDanmakuFrame(
          registerError: _asInt(response[0]),
          registerGroups: groups,
        );
      }
      if (command != pushCommand && command != batchCommand) {
        return const HuyaDanmakuFrame();
      }
      final messages = <HuyaChatMessage>[];
      int? online;
      void item(int uri, Uint8List? body, int eventId) {
        if (uri == onlineUri) {
          if (body != null) {
            try {
              final notice = _TarsReader(body).readStruct();
              final value = _asInt(notice[0]);
              if (value > 0) online = value;
            } catch (_) {}
          }
          return;
        }
        if (uri != chatUri || body == null) return;
        try {
          final notice = _TarsReader(body).readStruct();
          final sender = notice[0];
          final senderMap = sender is Map<int, Object?> ? sender : null;
          final text = _asString(notice[3]).trim();
          if (text.isEmpty) return;
          final colorMap = notice[6];
          var color = 0;
          if (colorMap is Map<int, Object?>) color = _asInt(colorMap[0]);
          messages.add(
            HuyaChatMessage(
              id: eventId > 0
                  ? 'huya:$eventId'
                  : 'huya:${DateTime.now().microsecondsSinceEpoch}:$text',
              uid: senderMap == null ? '' : '${_asInt(senderMap[0])}',
              nickname: senderMap == null ? '' : _asString(senderMap[2]),
              avatar: senderMap == null ? '' : _asString(senderMap[4]),
              text: text,
              color: color,
            ),
          );
        } catch (_) {
          // Drop malformed subitems without losing the rest of the frame.
        }
      }

      if (command == pushCommand) {
        final push = _TarsReader(payload ?? Uint8List(0)).readStruct();
        item(_asInt(push[1]), _asBytes(push[2]), _asInt(push[5]));
      } else {
        final batch = _TarsReader(payload ?? Uint8List(0)).readStruct();
        final entries = batch[1];
        if (entries is List) {
          for (final entry in entries) {
            if (entry is! Map<int, Object?>) continue;
            item(_asInt(entry[0]), _asBytes(entry[1]), _asInt(entry[2]));
          }
        }
      }
      return HuyaDanmakuFrame(messages: messages, online: online);
    } catch (_) {
      return const HuyaDanmakuFrame();
    }
  }
}

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is double) return value.toInt();
  return 0;
}

String _asString(Object? value) {
  if (value is String) return value;
  if (value is List<int>) return utf8.decode(value, allowMalformed: true);
  return '';
}

Uint8List? _asBytes(Object? value) {
  if (value is Uint8List) return value;
  if (value is List) {
    final out = Uint8List(value.length);
    for (var i = 0; i < value.length; i++) {
      out[i] = (value[i] as int) & 0xff;
    }
    return out;
  }
  return null;
}

class _TarsWriter {
  final BytesBuilder _out = BytesBuilder(copy: false);

  // Tars wire types.
  static const int _int8 = 0;
  static const int _int16 = 1;
  static const int _int32 = 2;
  static const int _int64 = 3;
  static const int _string1 = 6;
  static const int _string4 = 7;
  static const int _list = 9;
  static const int _zero = 12;
  static const int _simpleList = 13;

  void _head(int type, int tag) {
    if (tag < 15) {
      _out.addByte((tag << 4) | type);
    } else {
      _out
        ..addByte(0xf0 | type)
        ..addByte(tag);
    }
  }

  void intField(int tag, int value) {
    if (value == 0) {
      _head(_zero, tag);
    } else if (value >= -128 && value <= 127) {
      _head(_int8, tag);
      _out.addByte(value & 0xff);
    } else if (value >= -32768 && value <= 32767) {
      _head(_int16, tag);
      _out.add(_be(2, (view) => view.setInt16(0, value)));
    } else if (value >= -2147483648 && value <= 2147483647) {
      _head(_int32, tag);
      _out.add(_be(4, (view) => view.setInt32(0, value)));
    } else {
      _head(_int64, tag);
      _out.add(_be(8, (view) => view.setInt64(0, value)));
    }
  }

  void stringField(int tag, String value) {
    final bytes = utf8.encode(value);
    if (bytes.length <= 255) {
      _head(_string1, tag);
      _out.addByte(bytes.length);
    } else {
      _head(_string4, tag);
      _out.add(_be(4, (view) => view.setUint32(0, bytes.length)));
    }
    _out.add(bytes);
  }

  void bytesField(int tag, List<int> value) {
    _head(_simpleList, tag);
    _head(_int8, 0);
    intField(0, value.length);
    _out.add(value);
  }

  void stringListField(int tag, List<String> values) {
    _head(_list, tag);
    intField(0, values.length);
    for (final value in values) {
      stringField(0, value);
    }
  }

  Uint8List build() => _out.toBytes();
}

Uint8List _be(int length, void Function(ByteData view) write) {
  final data = ByteData(length);
  write(data);
  return data.buffer.asUint8List();
}

class _TarsReader {
  _TarsReader(this._data);

  final Uint8List _data;
  int _position = 0;

  Map<int, Object?> readStruct() {
    final fields = <int, Object?>{};
    while (_position < _data.length) {
      final field = _readField();
      if (field.type == 11) break; // struct end
      fields[field.tag] = field.value;
    }
    return fields;
  }

  _TarsField _readField() {
    final first = _byte();
    final type = first & 0x0f;
    var tag = first >> 4;
    if (tag == 15) {
      tag = _byte();
    }
    final value = _readValue(type);
    return _TarsField(type, tag, value);
  }

  int _byte() {
    if (_position >= _data.length) {
      throw const FormatException('Tars: unexpected end');
    }
    return _data[_position++];
  }

  Object? _readValue(int type) {
    switch (type) {
      case 0: // int8
        final value = _data[_position++].toSigned(8);
        return value;
      case 1: // int16
        _ensure(2);
        final value = ByteData.sublistView(
          _data,
          _position,
          _position + 2,
        ).getInt16(0);
        _position += 2;
        return value;
      case 2: // int32
        _ensure(4);
        final value = ByteData.sublistView(
          _data,
          _position,
          _position + 4,
        ).getInt32(0);
        _position += 4;
        return value;
      case 3: // int64
        _ensure(8);
        final value = ByteData.sublistView(
          _data,
          _position,
          _position + 8,
        ).getInt64(0);
        _position += 8;
        return value;
      case 4: // float32
        _ensure(4);
        final value = ByteData.sublistView(
          _data,
          _position,
          _position + 4,
        ).getFloat32(0);
        _position += 4;
        return value;
      case 5: // float64
        _ensure(8);
        final value = ByteData.sublistView(
          _data,
          _position,
          _position + 8,
        ).getFloat64(0);
        _position += 8;
        return value;
      case 6: // string1
        final length = _byte();
        _ensure(length);
        final value = utf8.decode(
          _data.sublist(_position, _position + length),
          allowMalformed: true,
        );
        _position += length;
        return value;
      case 7: // string4
        _ensure(4);
        final length = ByteData.sublistView(
          _data,
          _position,
          _position + 4,
        ).getUint32(0);
        _position += 4;
        _ensure(length);
        final value = utf8.decode(
          _data.sublist(_position, _position + length),
          allowMalformed: true,
        );
        _position += length;
        return value;
      case 8: // map
        final countField = _readField();
        final count = countField.value;
        final map = <Object?, Object?>{};
        final length = count is int ? count : 0;
        for (var i = 0; i < length; i++) {
          final key = _readField().value;
          final value = _readField().value;
          map[key] = value;
        }
        return map;
      case 9: // list
        final countField = _readField();
        final count = countField.value is int ? countField.value as int : 0;
        final values = <Object?>[];
        for (var i = 0; i < count; i++) {
          values.add(_readField().value);
        }
        return values;
      case 10: // struct begin
        return readStruct();
      case 11: // struct end
        return null;
      case 12: // zero
        return 0;
      case 13: // simple list
        // After the simple-list header there is the element type byte and
        // then the count encoded as a normal field.
        final innerType = _byte();
        final countField = _readField();
        final length = countField.value is int ? countField.value as int : 0;
        if (innerType != 0) {
          throw FormatException(
            'Tars: unsupported simple-list type $innerType',
          );
        }
        _ensure(length);
        final bytes = Uint8List.fromList(
          _data.sublist(_position, _position + length),
        );
        _position += length;
        return bytes;
      default:
        throw FormatException('Tars: unknown type $type');
    }
  }

  void _ensure(int count) {
    if (count < 0 || _position + count > _data.length) {
      throw const FormatException('Tars: unexpected end');
    }
  }
}

class _TarsField {
  const _TarsField(this.type, this.tag, this.value);
  final int type;
  final int tag;
  final Object? value;
}
