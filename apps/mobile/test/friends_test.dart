import 'package:archipelago/friends.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses Bilibili mutual friends and normalizes avatar urls', () {
    final friends = parseBilibiliFriendsPayload({
      'code': 0,
      'data': {
        'list': [
          {
            'mid': 123,
            'uname': '朋友一',
            'face': '//i0.hdslb.com/bfs/face/a.jpg',
            'sign': '签名',
          },
          {'mid': '', 'uname': 'invalid', 'face': ''},
        ],
      },
    });
    expect(friends, hasLength(1));
    expect(friends.first.name, '朋友一');
    expect(friends.first.face, startsWith('https://'));
  });
}
