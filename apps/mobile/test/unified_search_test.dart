import 'package:archipelago/unified_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses Bilibili video and user search results', () {
    final videos = parseBilibiliVideos(
      '{"data":{"result":[{"bvid":"BV1x","title":"<em>lol</em> test","pic":"//i0.hdslb.com/a.jpg","author":"a","mid":1,"duration":"03:12","play":"1.2万","pubdate":10}]}}',
      'lol',
    );
    expect(videos, hasLength(1));
    expect(videos.first.title, 'lol test');
    expect(videos.first.durationMs, 192000);
    expect(videos.first.playCount, 12000);

    final users = parseBilibiliUsers(
      '{"data":{"result":[{"mid":1,"uname":"lol","upic":"//i0.hdslb.com/u.jpg","fans":100,"is_live":1,"room_id":9}]}}',
      'lol',
    );
    expect(users, hasLength(1));
    expect(users.first.live, isTrue);
    expect(users.first.roomId, '9');
  });

  test('parses Douyin video and live search entries', () {
    final items = parseDouyinGeneral(
      '{"data":[{"aweme_info":{"aweme_id":"123","desc":"hello","create_time":1,"author":{"uid":"u","nickname":"n"},"video":{"cover":{"url_list":["https://a"]},"play_addr":{"url_list":["https://v"]},"duration":5000},"statistics":{"digg_count":2,"comment_count":3}}}]}',
      'hello',
    );
    expect(items, hasLength(1));
    expect(items.first.id, '123');
    expect(items.first.durationMs, 5000);
    expect(items.first.commentCount, 3);

    final live = parseDouyinLives(
      '{"data":[{"lives":{"rawdata":"{\\"id_str\\":\\"55\\",\\"title\\":\\"live\\",\\"owner\\":{\\"nickname\\":\\"anchor\\"},\\"user_count\\":7}"}}]}',
      'live',
    );
    expect(live, hasLength(1));
    expect(live.first.kind, 'live');
    expect(live.first.roomId, '55');
    expect(live.first.online, 7);
  });

  test('Douyu live list fallback filters by keyword', () {
    final items = parseDouyuLiveList(
      '{"data":{"rl":[{"type":1,"rid":1,"rn":"LOL room","nn":"a","ol":10},{"type":1,"rid":2,"rn":"other","nn":"b"}]}}',
      'lol',
    );
    expect(items, hasLength(1));
    expect(items.first.platform, 'douyu');
    expect(items.first.roomId, '1');
  });

  test('ranking prefers exact match and live on ties', () {
    final items = [
      const UnifiedSearchItem(
        kind: 'user',
        platform: 'bilibili',
        id: '1',
        title: 'LOL陪玩',
        live: false,
        followers: 99999,
        relevance: 60,
      ),
      const UnifiedSearchItem(
        kind: 'user',
        platform: 'douyin',
        id: '2',
        title: 'LOL',
        live: true,
        followers: 10,
        relevance: 100,
      ),
      const UnifiedSearchItem(
        kind: 'user',
        platform: 'douyu',
        id: '3',
        title: 'lol',
        live: false,
        followers: 500,
        relevance: 100,
      ),
    ];
    sortUnifiedPeople(items);
    expect(items.first.id, '2');
    expect(items[1].id, '3');
  });
}
