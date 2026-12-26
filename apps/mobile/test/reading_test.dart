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
          'answer_cnt': 121,
          'follower_cnt': 520,
          'comment_cnt': 3,
          'created': '2026/12/26 08:37:48',
        },
      ],
    });
    expect(items, hasLength(1));
    expect(items.first.title, '如何评价这个功能？');
    expect(items.first.hot, '648 万热度');
    expect(items.first.platform, ReadingPlatform.zhihu);
    expect(items.first.cover, 'https://pic.example/1.png');
    expect(items.first.meta, '121 回答 · 520 关注 · 3 评论');
    expect(items.first.publishedAt, '2026/12/26 08:37');
    expect(items.first.metaLine, '121 回答 · 520 关注 · 3 评论 · 2026/12/26 08:37');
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

  test('parses Xiaohongshu score and type metadata', () {
    final items = parseReadingPayload('xiaohongshu', {
      'code': 200,
      'data': [
        {
          'title': '测试小红书热搜',
          'score': '947.5w',
          'word_type': '热',
          'link': 'https://www.xiaohongshu.com/search_result?keyword=test',
        },
      ],
    });
    expect(items, hasLength(1));
    expect(items.single.hot, '947.5w');
    expect(items.single.meta, '热');
    expect(items.single.platform, ReadingPlatform.xiaohongshu);
  });

  test('parses Zhihu direct hot-list fallback', () {
    final items = parseZhihuHotPayload({
      'data': [
        {
          'detail_text': '557 万热度',
          'target': {
            'id': 2119751514507964566,
            'title': '如何看待这个问题？',
            'url': 'https://api.zhihu.com/questions/2119751514507964566',
            'excerpt': '问题描述',
          },
        },
      ],
    });
    expect(items, hasLength(1));
    expect(items.first.title, '如何看待这个问题？');
    expect(items.first.url, contains('zhihu.com/question/'));
    expect(items.first.hot, '557 万热度');
  });

  test('parses Weibo direct hot-search fallback', () {
    final items = parseWeiboHotPayload({
      'data': {
        'realtime': [
          {
            'word': '测试热搜',
            'note': '测试热搜',
            'num': 2182942,
            'word_scheme': '#测试热搜#',
          },
        ],
      },
    });
    expect(items, hasLength(1));
    expect(items.first.title, '测试热搜');
    expect(items.first.hot, '2182942');
    expect(items.first.url, contains('s.weibo.com'));
  });

  test('round-trips reading item json for disk cache', () {
    const item = ReadingItem(
      platform: ReadingPlatform.zhihu,
      title: '缓存标题',
      url: 'https://www.zhihu.com/question/2',
      rank: 2,
      summary: '缓存摘要',
      hot: '123 万热度',
      cover: 'https://pic.example/2.png',
      author: '作者',
      publishedAt: '2026/12/26 08:37',
      meta: '12 回答 · 3 关注',
    );
    final restored = ReadingItem.fromJson(item.toJson());
    expect(restored.platform, ReadingPlatform.zhihu);
    expect(restored.title, '缓存标题');
    expect(restored.url, item.url);
    expect(restored.rank, 2);
    expect(restored.summary, '缓存摘要');
    expect(restored.cover, item.cover);
    expect(restored.author, '作者');
    expect(restored.publishedAt, '2026/12/26 08:37');
    expect(restored.meta, '12 回答 · 3 关注');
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
