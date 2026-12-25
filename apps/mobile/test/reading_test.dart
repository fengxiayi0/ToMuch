import 'package:archipelago/reading.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses zhihu v2 hot list payload', () {
    final items = parseReadingPayload('zhihu', {
      'code': 200,
      'data': [
        {
          'title': '如何评价这个功能？',
          'detail': '详细描述',
          'hot_value_desc': '648 万热度',
          'link': 'https://www.zhihu.com/question/1',
          'cover': 'https://pic.example/1.png',
        },
      ],
    });
    expect(items, hasLength(1));
    expect(items.first.title, '如何评价这个功能？');
    expect(items.first.hot, '648 万热度');
    expect(items.first.platform, ReadingPlatform.zhihu);
  });

  test('parses weibo v2 payload and hot value', () {
    final items = parseReadingPayload('weibo', {
      'code': 200,
      'data': [
        {
          'title': '测试热搜',
          'hot_value': 12345,
          'link': 'https://s.weibo.com/weibo?q=test',
        },
      ],
    });
    expect(items.single.hot, '12345');
    expect(items.single.platform, ReadingPlatform.weibo);
  });

  test('throws when upstream reports an error', () {
    expect(
      () => parseReadingPayload('zhihu', {
        'code': 500,
        'message': 'server error',
      }),
      throwsFormatException,
    );
  });
}
