import 'package:archipelago/bilibili_pgc.dart';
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

  test('parses Bilibili bangumi and film/TV search results', () {
    const bangumiRaw =
        '{"data":{"result":[{"season_id":43164,"media_id":28339735,"title":"<em>孤独摇滚</em>！","cover":"https://i0.hdslb.com/a.jpg","areas":"日本","styles":"漫画改/音乐/日常","season_type_name":"番剧","index_show":"全12话","ep_size":12,"media_score":{"score":9.9},"pubtime":1665158400}]}}';
    final bangumis = parseBilibiliBangumis(bangumiRaw, '孤独摇滚');
    expect(bangumis, hasLength(1));
    expect(bangumis.first.kind, 'bangumi');
    expect(bangumis.first.id, '43164');
    expect(bangumis.first.title, '孤独摇滚！');
    expect(bangumis.first.authorName, '日本 · 漫画改/音乐/日常');
    expect(bangumis.first.subtitle, '全12话 · 9.9分');
    expect(bangumis.first.publishTime, 1665158400);

    const mediaRaw =
        '{"data":{"result":[{"season_id":44847,"title":"<em>流浪地球</em>2","cover":"https://i0.hdslb.com/b.jpg","areas":"中国大陆","styles":"科幻","season_type_name":"电影","index_show":"","ep_size":0,"media_score":{"score":9.8}}]}}';
    final medias = parseBilibiliMedias(mediaRaw, '流浪地球');
    expect(medias, hasLength(1));
    expect(medias.first.kind, 'media');
    expect(medias.first.id, '44847');
    expect(medias.first.subtitle, '电影 · 9.8分');
  });

  test('parses PGC season episodes and extras', () {
    const raw =
        '{"code":0,"result":{"season_id":43164,"title":"孤独摇滚！","cover":"https://i0.hdslb.com/c.jpg","evaluate":"一个乐队的故事","areas":[{"name":"日本"}],"styles":["漫画改","音乐"],"rating":{"score":9.9,"count":1000},"total":2,"new_ep":{"desc":"已完结, 全2话"},"episodes":[{"ep_id":1,"bvid":"BV1","cid":11,"aid":21,"title":"1","long_title":"第一话","duration":1200000,"cover":"","badge":""},{"ep_id":2,"bvid":"BV2","cid":12,"aid":22,"title":"2","long_title":"第二话","duration":1200000,"cover":"","badge":"会员"}],"section":[{"title":"预告花絮","episodes":[{"ep_id":3,"bvid":"BV3","cid":13,"aid":23,"title":"PV1","long_title":"预告","duration":30000,"cover":"","badge":""}]}]}}';
    final season = parseBilibiliPgcSeason(raw);
    expect(season.title, '孤独摇滚！');
    expect(season.areas, '日本');
    expect(season.score, 9.9);
    expect(season.statusText, '已完结, 全2话');
    expect(season.episodes, hasLength(2));
    expect(season.episodes.first.selectorTitle, '第1话');
    expect(season.episodes.first.subtitle, '第一话');
    expect(season.episodes.last.badge, '会员');
    expect(season.sections, hasLength(1));
    expect(season.sections.first.title, '预告花絮');
    expect(season.allEpisodes, hasLength(3));
    expect(season.allEpisodes.last.choice.displayTitle, 'PV1 预告');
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

  test('parses Huya search lives and hosts', () {
    final items = parseHuyaSearch(
      '{"lives":[{"platform":"huya","kind":"live","id":"333003","room_id":"333003","host_uid":"2367547387","title":"大战开始咯","anchor":"Zz1tai姿态","avatar":"https://a","cover":"https://c","online":3816777,"category":"英雄联盟","live":true}],"users":[{"platform":"huya","kind":"user","id":"660000","room_id":"660000","author_uid":"1346609715","title":"虎牙英雄联盟赛事","anchor":"虎牙英雄联盟赛事","avatar":"https://b","cover":"https://b","live":true,"online":17942310,"category":"英雄联盟","subtitle":"英雄联盟官方赛事直播"}]}',
      '英雄联盟',
    );
    expect(items, hasLength(2));
    final live = items.firstWhere((item) => item.kind == 'live');
    expect(live.platform, 'huya');
    expect(live.roomId, '333003');
    expect(live.online, 3816777);
    expect(live.authorName, 'Zz1tai姿态');
    final user = items.firstWhere((item) => item.kind == 'user');
    expect(user.roomId, '660000');
    expect(user.live, isTrue);
    expect(user.authorAvatar, 'https://b');
  });

  test('Huya live list fallback filters by keyword', () {
    final items = parseHuyaLiveList(
      '{"items":[{"platform":"huya","room_id":"1","title":"LOL room","anchor":"a","online":10},{"platform":"huya","room_id":"2","title":"other","anchor":"b"}]}',
      'lol',
    );
    expect(items, hasLength(1));
    expect(items.first.platform, 'huya');
    expect(items.first.roomId, '1');
  });

  test('ranking prefers larger followings, then live accounts', () {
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
      const UnifiedSearchItem(
        kind: 'user',
        platform: 'bilibili',
        id: '4',
        title: 'lol live',
        live: true,
        followers: 500,
        relevance: 50,
      ),
    ];
    sortUnifiedPeople(items);
    expect(items[0].id, '1');
    expect(items[1].id, '4');
    expect(items[2].id, '3');
    expect(items[3].id, '2');
  });
}
