import 'package:archipelago/bilibili_comment_emote.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses Bilibili comment emoji packages and normalizes urls', () {
    final packages = parseBilibiliCommentEmotes({
      'code': 0,
      'data': {
        'packages': [
          {
            'text': '小黄脸',
            'emote': [
              {'text': '[doge]', 'url': '//i0.hdslb.com/bfs/emote/doge.png'},
              {'text': '[doge]', 'url': '//i0.hdslb.com/bfs/emote/dupe.png'},
              {'text': '[bad]', 'url': ''},
            ],
          },
          {'text': '空包', 'emote': []},
        ],
      },
    });
    expect(packages, hasLength(1));
    expect(packages.first.name, '小黄脸');
    expect(packages.first.emotes, hasLength(1));
    expect(packages.first.emotes.first.url, startsWith('https://'));
  });
}
