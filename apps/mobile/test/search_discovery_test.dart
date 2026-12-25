import 'package:archipelago/search_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses Bilibili hot words', () {
    expect(
      parseBilibiliHotWords({
        'code': 0,
        'list': [
          {'keyword': '测试热搜', 'show_name': '测试热搜'},
          {'keyword': '第二词', 'show_name': '第二词'},
        ],
      }),
      ['测试热搜', '第二词'],
    );
  });

  test('parses Douyin hot words', () {
    expect(
      parseDouyinHotWords({
        'code': 200,
        'data': [
          {'title': '抖音热榜一'},
          {'title': '抖音热榜二'},
        ],
      }),
      ['抖音热榜一', '抖音热榜二'],
    );
  });

  test('parses Douyu search hot words', () {
    expect(
      parseDouyuHotWords({
        'error': 0,
        'data': {
          'list': [
            {'kw': '斗鱼热词一'},
            {'kw': '斗鱼热词二'},
          ],
        },
      }),
      ['斗鱼热词一', '斗鱼热词二'],
    );
  });

  test('related terms come from current video tags and hashtags', () {
    CurrentDouyinVideo.update(title: '这部片子讲什么 #流感 深度解析', tags: ['电影解说']);
    expect(CurrentDouyinVideo.relatedTerms, contains('电影解说'));
    expect(CurrentDouyinVideo.relatedTerms, contains('流感'));
    CurrentDouyinVideo.clear();
  });
}
