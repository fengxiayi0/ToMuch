import 'package:archipelago/live_emoji.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Bilibili default live emoji renders token and direct name', () {
    final registry = LiveEmojiRegistry.bilibili();
    final tokenSpans = registry.spans('hello [啊] world');
    expect(tokenSpans.length, 3);
    expect(tokenSpans[1].emoji, isNotNull);
    expect(tokenSpans[1].emoji!.url, contains('hdslb.com'));

    final direct = registry.spans('啊');
    expect(direct.length, 1);
    expect(direct.first.emoji, isNotNull);
  });

  test('Douyin bundled emoji survives the shared parser', () {
    final registry = LiveEmojiRegistry.douyin();
    final spans = registry.spans('来了 [微笑] 好');
    expect(spans.length, 3);
    expect(spans[1].emoji, isNotNull);
    expect(spans[1].emoji!.asset, contains('assets/douyin_emoji/'));
  });

  extraEmojiTests();

  test('Douyu public emoji token resolves to image', () {
    final registry = LiveEmojiRegistry.douyuLive();
    final spans = registry.spans('哈哈 [呲牙]');
    expect(spans.length, 2);
    expect(spans[1].emoji, isNotNull);
    expect(spans[1].emoji!.url, contains('douyucdn.cn'));
  });

  test('Unknown token stays readable text and room emote becomes exact emoji', () {
    final registry = LiveEmojiRegistry.bilibili();
    final unknown = registry.spans('[不存在的表情]');
    expect(unknown.length, 1);
    expect(unknown.first.emoji, isNull);
    expect(unknown.first.text, '[不存在的表情]');

    registry.addBilibiliRoomEmote(
      text: '看拳',
      url: 'http://i0.hdslb.com/bfs/garb/example.png',
      width: 162,
      height: 162,
      unique: 'room_1_2',
    );
    final direct = registry.spans('看拳');
    expect(direct.length, 1);
    expect(direct.first.emoji, isNotNull);
    expect(direct.first.emoji!.url, startsWith('https://'));
  });
}

void extraEmojiTests() {
  test('Bilibili gethistory emots map registers dynamic token', () {
    final registry = LiveEmojiRegistry.bilibili();
    registry.addBilibiliTokenEmoji(
      token: '[dog]',
      url: 'http://i0.hdslb.com/bfs/live/dog.png',
      width: 20,
      height: 20,
    );
    final spans = registry.spans('又逗小孩儿。[dog]');
    expect(spans.length, 2);
    expect(spans[1].emoji, isNotNull);
    expect(spans[1].emoji!.url, startsWith('https://'));
  });
}
