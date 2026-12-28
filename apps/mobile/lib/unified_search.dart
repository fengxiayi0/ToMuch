import 'dart:convert';

/// Normalized search result shared by the three platform adapters.
class UnifiedSearchItem {
  const UnifiedSearchItem({
    required this.kind,
    required this.platform,
    required this.id,
    required this.title,
    this.cover = '',
    this.authorName = '',
    this.authorAvatar = '',
    this.authorId = '',
    this.authorUid = '',
    this.live = false,
    this.roomId = '',
    this.webRid = '',
    this.followers = 0,
    this.online = 0,
    this.durationMs = 0,
    this.publishTime = 0,
    this.playCount = 0,
    this.likeCount = 0,
    this.commentCount = 0,
    this.videoUrl = '',
    this.subtitle = '',
    this.relevance = 0,
  });

  final String kind; // user / video / live / bangumi / media
  final String platform;
  final String id;
  final String title;
  final String cover;
  final String authorName;
  final String authorAvatar;
  final String authorId;
  final String authorUid;
  final bool live;
  final String roomId;
  final String webRid;
  final int followers;
  final int online;
  final int durationMs;
  final int publishTime;
  final int playCount;
  final int likeCount;
  final int commentCount;
  final String videoUrl;
  final String subtitle;
  final int relevance;
}

class SearchSectionState {
  bool loading = false;
  bool completed = false;
  String? error;
  final List<UnifiedSearchItem> users = [];
  final List<UnifiedSearchItem> videos = [];
  final List<UnifiedSearchItem> bangumis = [];
  final List<UnifiedSearchItem> medias = [];
  final List<UnifiedSearchItem> lives = [];

  bool get hasContent =>
      users.isNotEmpty ||
      videos.isNotEmpty ||
      bangumis.isNotEmpty ||
      medias.isNotEmpty ||
      lives.isNotEmpty;
}

String searchText(Object? value) => value == null ? '' : value.toString();

int searchInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  final text = searchText(value).trim();
  final match = RegExp(r'([0-9]+(?:\.[0-9]+)?)').firstMatch(text);
  if (match == null) return 0;
  final number = double.tryParse(match.group(1)!) ?? 0;
  if (text.contains('亿')) return (number * 100000000).round();
  if (text.contains('万') || text.contains('w') || text.contains('W')) {
    return (number * 10000).round();
  }
  return number.round();
}

String searchUrl(Object? value) {
  var raw = searchText(value).trim();
  if (raw.startsWith('//')) raw = 'https:$raw';
  if (raw.startsWith('http://')) raw = 'https://${raw.substring(7)}';
  return raw;
}

String searchTitle(String raw) {
  var text = raw.replaceAll(RegExp(r'<[^>]+>'), '');
  text = text
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ');
  return text.trim();
}

int searchDurationMs(Object? value) {
  if (value is num) return (value * 1000).round();
  final text = searchText(value).trim();
  if (text.isEmpty) return 0;
  final parts = text.split(':').map(int.tryParse).toList();
  if (parts.any((part) => part == null)) return searchInt(text) * 1000;
  if (parts.length == 2) {
    return ((parts[0]! * 60) + parts[1]!) * 1000;
  }
  if (parts.length == 3) {
    return ((parts[0]! * 3600) + (parts[1]! * 60) + parts[2]!) * 1000;
  }
  return 0;
}

int searchRelevance(String keyword, Iterable<String> fields) {
  final needle = keyword.trim().toLowerCase();
  if (needle.isEmpty) return 0;
  var best = 0;
  for (final raw in fields) {
    final value = raw.trim().toLowerCase();
    if (value.isEmpty) continue;
    if (value == needle) {
      best = best < 100 ? 100 : best;
    } else if (value.startsWith(needle)) {
      best = best < 80 ? 80 : best;
    } else if (value.contains(needle)) {
      best = best < 60 ? 60 : best;
    }
  }
  return best;
}

List<Map<String, dynamic>> asMapList(Object? value) {
  if (value is List) {
    return value
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
  }
  if (value is Map) return [value.cast<String, dynamic>()];
  return const [];
}

Map<String, dynamic> asMap(Object? value) {
  if (value is Map) return value.cast<String, dynamic>();
  return const {};
}

String firstUrlList(Object? value) {
  if (value is String) return searchUrl(value);
  final map = asMap(value);
  final list = map['url_list'];
  if (list is List && list.isNotEmpty) return searchUrl(list.first);
  // Some endpoints use a bare array under the field itself.
  if (value is List && value.isNotEmpty) return searchUrl(value.first);
  return '';
}

List<UnifiedSearchItem> parseBilibiliVideos(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final result = asMap(decoded['data'])['result'];
  final out = <UnifiedSearchItem>[];
  for (final item in asMapList(result)) {
    final bvid = searchText(item['bvid']);
    if (bvid.isEmpty) continue;
    final title = searchTitle(searchText(item['title']));
    out.add(
      UnifiedSearchItem(
        kind: 'video',
        platform: 'bilibili',
        id: bvid,
        title: title,
        cover: searchUrl(item['pic']),
        authorName: searchText(item['author']),
        authorAvatar: '',
        authorId: searchText(item['mid']),
        durationMs: searchDurationMs(item['duration'] ?? item['length']),
        publishTime: searchInt(item['pubdate']),
        playCount: searchInt(item['play']),
        likeCount: searchInt(item['like']),
        commentCount: searchInt(item['video_review'] ?? item['review']),
        subtitle: searchText(item['typename']),
        relevance: searchRelevance(keyword, [
          '$title ${item['author']}',
          '$bvid',
        ]),
      ),
    );
  }
  return out;
}

/// Bilibili PGC (bangumi / film / TV) search results. These entries carry a
/// season id instead of a bvid; the season detail is fetched when the user
/// opens the episode picker.
List<UnifiedSearchItem> parseBilibiliPgc(
  String raw,
  String keyword, {
  required String kind,
}) {
  final decoded = asMap(jsonDecode(raw));
  final result = asMap(decoded['data'])['result'];
  final out = <UnifiedSearchItem>[];
  for (final item in asMapList(result)) {
    final seasonId = searchText(
      item['season_id'] ?? item['pgc_season_id'] ?? item['media_id'],
    );
    if (seasonId.isEmpty) continue;
    final title = searchTitle(searchText(item['title']));
    final areas = searchText(item['areas']);
    final styles = searchText(item['styles']);
    final typeName = searchText(item['season_type_name']);
    final indexShow = searchText(item['index_show']);
    final epSize = searchInt(item['ep_size']);
    final score = searchText(asMap(item['media_score'])['score']);
    final scoreValue = double.tryParse(score) ?? 0;
    final meta = <String>[
      if (kind == 'media' && typeName.isNotEmpty) typeName,
      if (indexShow.isNotEmpty) indexShow else if (epSize > 0) '全$epSize话',
      if (scoreValue > 0) '$score分',
    ];
    out.add(
      UnifiedSearchItem(
        kind: kind,
        platform: 'bilibili',
        id: seasonId,
        title: title,
        cover: searchUrl(item['cover']),
        authorName: [areas, styles].where((e) => e.isNotEmpty).join(' · '),
        authorId: seasonId,
        publishTime: searchInt(item['pubtime']),
        subtitle: meta.join(' · '),
        relevance: searchRelevance(keyword, [
          '$title ${item['org_title'] ?? ''}',
          areas,
          seasonId,
        ]),
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> parseBilibiliBangumis(String raw, String keyword) =>
    parseBilibiliPgc(raw, keyword, kind: 'bangumi');

List<UnifiedSearchItem> parseBilibiliMedias(String raw, String keyword) =>
    parseBilibiliPgc(raw, keyword, kind: 'media');

List<UnifiedSearchItem> parseBilibiliUsers(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final result = asMap(decoded['data'])['result'];
  final out = <UnifiedSearchItem>[];
  for (final item in asMapList(result)) {
    final mid = searchText(item['mid']);
    if (mid.isEmpty) continue;
    final name = searchTitle(searchText(item['uname']));
    final room = searchText(item['room_id']);
    final isLive = searchInt(item['is_live']) == 1;
    out.add(
      UnifiedSearchItem(
        kind: 'user',
        platform: 'bilibili',
        id: mid,
        title: name,
        cover: searchUrl(item['upic']),
        authorName: name,
        authorAvatar: searchUrl(item['upic']),
        authorId: mid,
        live: isLive,
        roomId: room,
        followers: searchInt(item['fans']),
        relevance: searchRelevance(keyword, [name, mid]),
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> parseBilibiliLives(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final data = asMap(decoded['data']);
  final result = data['result'];
  final items = result is Map
      ? asMapList(result['live_room'])
      : asMapList(result);
  final out = <UnifiedSearchItem>[];
  for (final item in items) {
    final room = searchText(item['roomid']);
    if (room.isEmpty) continue;
    final title = searchTitle(searchText(item['title']));
    final name = searchTitle(searchText(item['uname']));
    out.add(
      UnifiedSearchItem(
        kind: 'live',
        platform: 'bilibili',
        id: room,
        title: title,
        cover: searchUrl(item['user_cover'] ?? item['cover']),
        authorName: name,
        authorAvatar: searchUrl(item['uface']),
        authorId: searchText(item['uid']),
        live: true,
        roomId: room,
        followers: searchInt(item['attentions']),
        online: searchInt(item['online']),
        publishTime: searchInt(item['live_time']),
        subtitle: searchText(item['cate_name']),
        relevance: searchRelevance(keyword, [title, name]),
      ),
    );
  }
  return out;
}

UnifiedSearchItem? _douyinLiveFromRaw(
  Map<String, dynamic> raw,
  String keyword,
) {
  final roomRaw = raw['lives'];
  final lives = asMap(roomRaw);
  final rawDataText = searchText(lives['rawdata']);
  Map<String, dynamic> rawData = const {};
  if (rawDataText.isNotEmpty) {
    try {
      rawData = asMap(jsonDecode(rawDataText));
    } catch (_) {}
  }
  final owner = asMap(raw['author']).isNotEmpty
      ? asMap(raw['author'])
      : asMap(rawData['owner']);
  final roomId = searchText(
    rawData['id_str'] ?? rawData['id'] ?? raw['aweme_id'] ?? raw['room_id'],
  );
  if (roomId.isEmpty) return null;
  final title = searchTitle(
    searchText(lives['title'] ?? rawData['title'] ?? raw['desc']),
  );
  final name = searchTitle(
    searchText(owner['nickname'] ?? asMap(rawData['owner'])['nickname']),
  );
  final coverRaw =
      lives['cover'] ?? rawData['cover'] ?? owner['cover'] ?? raw['cover'];
  final stream = asMap(rawData['stream_url']);
  final videoUrl = searchUrl(
    stream['hls_pull_url'] ??
        stream['flv_pull_url'] ??
        rawData['hls_pull_url'] ??
        '',
  );
  return UnifiedSearchItem(
    kind: 'live',
    platform: 'douyin',
    id: roomId,
    title: title.isEmpty ? name : title,
    cover: firstUrlList(coverRaw),
    authorName: name,
    authorAvatar: firstUrlList(owner['avatar_thumb']),
    authorId: searchText(owner['uid'] ?? rawData['owner_user_id']),
    live: true,
    roomId: roomId,
    webRid: searchText(owner['web_rid'] ?? raw['web_rid']),
    online: searchInt(
      rawData['room_view_stats']?['display_value'] ??
          rawData['user_count'] ??
          raw['user_count'],
    ),
    publishTime: searchInt(rawData['start_time'] ?? rawData['create_time']),
    videoUrl: videoUrl,
    relevance: searchRelevance(keyword, [title, name]),
  );
}

UnifiedSearchItem? _douyinVideoFromInfo(
  Map<String, dynamic> info,
  String keyword,
) {
  final id = searchText(info['aweme_id']);
  if (id.isEmpty) return null;
  final video = asMap(info['video']);
  final author = asMap(info['author']);
  final stats = asMap(info['statistics']);
  final title = searchTitle(
    searchText(info['desc'] ?? info['preview_title'] ?? info['title']),
  );
  final play = video['play_addr'] ?? video['download_addr'];
  return UnifiedSearchItem(
    kind: 'video',
    platform: 'douyin',
    id: id,
    title: title,
    cover: firstUrlList(video['cover'] ?? video['origin_cover']),
    authorName: searchTitle(searchText(author['nickname'])),
    authorAvatar: firstUrlList(author['avatar_thumb']),
    authorId: searchText(author['uid']),
    authorUid: searchText(author['uid']),
    durationMs: searchInt(video['duration']),
    publishTime: searchInt(info['create_time']),
    playCount: searchInt(stats['play_count']),
    likeCount: searchInt(stats['digg_count']),
    commentCount: searchInt(stats['comment_count']),
    videoUrl: firstUrlList(play),
    relevance: searchRelevance(keyword, [
      title,
      searchText(author['nickname']),
      id,
    ]),
  );
}

List<UnifiedSearchItem> parseDouyinGeneral(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final out = <UnifiedSearchItem>[];
  for (final entry in asMapList(decoded['data'])) {
    final info = asMap(entry['aweme_info']);
    if (info.isNotEmpty) {
      final item = _douyinVideoFromInfo(info, keyword);
      if (item != null) out.add(item);
    }
    if (entry['lives'] != null) {
      final live = _douyinLiveFromRaw(entry, keyword);
      if (live != null) out.add(live);
    }
  }
  return out;
}

List<UnifiedSearchItem> parseDouyinUsers(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final out = <UnifiedSearchItem>[];
  for (final entry in asMapList(decoded['user_list'])) {
    final info = asMap(entry['user_info']);
    final uid = searchText(info['uid']);
    if (uid.isEmpty) continue;
    final name = searchTitle(searchText(info['nickname']));
    final live = searchInt(info['live_status']) == 1;
    out.add(
      UnifiedSearchItem(
        kind: 'user',
        platform: 'douyin',
        id: uid,
        title: name,
        cover: firstUrlList(info['avatar_thumb']),
        authorName: name,
        authorAvatar: firstUrlList(info['avatar_thumb']),
        authorId: searchText(info['sec_uid']).isEmpty
            ? uid
            : searchText(info['sec_uid']),
        authorUid: uid,
        live: live,
        roomId: searchText(info['room_id']),
        followers: searchInt(info['follower_count']),
        relevance: searchRelevance(keyword, [
          name,
          searchText(info['unique_id']),
          uid,
        ]),
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> parseDouyinLives(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final out = <UnifiedSearchItem>[];
  for (final entry in asMapList(decoded['data'])) {
    final live = _douyinLiveFromRaw(entry, keyword);
    if (live != null) out.add(live);
  }
  return out;
}

int _douyuLiveHot(Object? value) => searchInt(value);

List<UnifiedSearchItem> parseDouyuShows(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final data = asMap(decoded['data']);
  final out = <UnifiedSearchItem>[];
  for (final item in asMapList(data['relateShow'])) {
    final id = searchText(item['rid']);
    if (id.isEmpty) continue;
    final title = searchTitle(
      searchText(item['roomName'] ?? item['room_name'] ?? item['title']),
    );
    final name = searchTitle(searchText(item['nickName'] ?? item['nickname']));
    final live =
        searchInt(item['isLive']) == 1 && searchInt(item['roomType']) == 0;
    out.add(
      UnifiedSearchItem(
        kind: 'live',
        platform: 'douyu',
        id: id,
        title: title.isEmpty ? name : title,
        cover: searchUrl(item['roomSrc'] ?? item['room_src']),
        authorName: name,
        authorAvatar: searchUrl(item['avatar']),
        authorId: id,
        live: live,
        roomId: id,
        online: _douyuLiveHot(item['hot']),
        subtitle: searchText(item['cateName'] ?? item['cid']),
        relevance: searchRelevance(keyword, [title, name]),
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> parseDouyuLiveList(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final data = asMap(decoded['data']);
  final out = <UnifiedSearchItem>[];
  for (final item in asMapList(data['rl'])) {
    if (searchInt(item['type']) != 1) continue;
    final id = searchText(item['rid']);
    if (id.isEmpty) continue;
    final title = searchTitle(searchText(item['rn']));
    final name = searchTitle(searchText(item['nn']));
    final relevance = searchRelevance(keyword, [title, name]);
    if (relevance == 0) continue;
    out.add(
      UnifiedSearchItem(
        kind: 'live',
        platform: 'douyu',
        id: id,
        title: title.isEmpty ? name : title,
        cover: searchUrl(item['rs16'] ?? item['rs1'] ?? item['roomSrc']),
        authorName: name,
        authorAvatar: searchUrl(item['av']),
        authorId: id,
        live: true,
        roomId: id,
        online: searchInt(item['ol']),
        relevance: relevance,
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> douyuUsersFromLiveItems(
  List<UnifiedSearchItem> lives,
  String keyword,
) {
  final out = <UnifiedSearchItem>[];
  final seen = <String>{};
  for (final live in lives) {
    if (!seen.add(live.authorId.isEmpty ? live.id : live.authorId)) continue;
    out.add(
      UnifiedSearchItem(
        kind: 'user',
        platform: 'douyu',
        id: live.authorId.isEmpty ? live.id : live.authorId,
        title: live.authorName.isEmpty ? live.title : live.authorName,
        cover: live.authorAvatar,
        authorName: live.authorName,
        authorAvatar: live.authorAvatar,
        authorId: live.authorId.isEmpty ? live.id : live.authorId,
        live: true,
        roomId: live.roomId,
        relevance: searchRelevance(keyword, [live.authorName, live.title]),
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> parseDouyuUsers(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final data = asMap(decoded['data']);
  final out = <UnifiedSearchItem>[];
  for (final entry in asMapList(data['relateUser'])) {
    final anchor = asMap(entry['anchorInfo']);
    final id = searchText(anchor['rid']);
    if (id.isEmpty) continue;
    final name = searchTitle(searchText(anchor['nickName']));
    out.add(
      UnifiedSearchItem(
        kind: 'user',
        platform: 'douyu',
        id: id,
        title: name,
        cover: searchUrl(anchor['avatar']),
        authorName: name,
        authorAvatar: searchUrl(anchor['avatar']),
        authorId: id,
        live: searchInt(anchor['isLive']) == 1,
        roomId: id,
        followers: searchInt(anchor['fansNum']),
        relevance: searchRelevance(keyword, [
          name,
          id,
          searchText(anchor['homeUrl']),
        ]),
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> parseDouyuVideos(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final data = asMap(decoded['data']);
  final out = <UnifiedSearchItem>[];
  for (final item in asMapList(data['relateVideo'])) {
    final id = searchText(item['vid'] ?? item['hashId']);
    if (id.isEmpty) continue;
    final title = searchTitle(searchText(item['title']));
    final owner = searchTitle(searchText(item['owner']));
    out.add(
      UnifiedSearchItem(
        kind: 'video',
        platform: 'douyu',
        id: id,
        title: title,
        cover: searchUrl(item['cover']),
        authorName: owner,
        authorAvatar: searchUrl(item['avatar']),
        authorId: searchText(item['upId'] ?? ''),
        durationMs: searchDurationMs(item['durationData'] ?? item['duration']),
        publishTime: searchInt(item['publishTimestamp']),
        playCount: searchInt(item['viewCount']),
        videoUrl: searchUrl(item['url']),
        subtitle: '斗鱼视频',
        relevance: searchRelevance(keyword, [title, owner]),
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> parseHuyaSearch(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final out = <UnifiedSearchItem>[];
  for (final item in asMapList(decoded['lives'])) {
    final id = searchText(item['room_id'] ?? item['id']);
    if (id.isEmpty) continue;
    final title = searchTitle(searchText(item['title']));
    final name = searchTitle(searchText(item['anchor'] ?? item['game_nick']));
    final category = searchTitle(
      searchText(item['category'] ?? item['gameName']),
    );
    out.add(
      UnifiedSearchItem(
        kind: 'live',
        platform: 'huya',
        id: id,
        title: title.isEmpty ? name : title,
        cover: searchUrl(item['cover']),
        authorName: name,
        authorAvatar: searchUrl(item['avatar']),
        authorId: id,
        authorUid: searchText(item['host_uid']),
        live: true,
        roomId: id,
        online: searchInt(item['online']),
        subtitle: category,
        relevance: searchRelevance(keyword, [title, name, category]),
      ),
    );
  }
  for (final item in asMapList(decoded['users'])) {
    final id = searchText(item['room_id'] ?? item['id']);
    if (id.isEmpty) continue;
    final name = searchTitle(searchText(item['title'] ?? item['anchor']));
    final category = searchTitle(searchText(item['category']));
    out.add(
      UnifiedSearchItem(
        kind: 'user',
        platform: 'huya',
        id: id,
        title: name,
        cover: searchUrl(item['cover']),
        authorName: name,
        authorAvatar: searchUrl(item['avatar']),
        authorId: id,
        authorUid: searchText(item['author_uid']),
        live: item['live'] == true,
        roomId: id,
        online: searchInt(item['online']),
        subtitle: searchText(item['subtitle']).isEmpty
            ? category
            : searchTitle(searchText(item['subtitle'])),
        relevance: searchRelevance(keyword, [
          name,
          category,
          searchText(item['subtitle']),
        ]),
      ),
    );
  }
  return out;
}

List<UnifiedSearchItem> parseHuyaLiveList(String raw, String keyword) {
  final decoded = asMap(jsonDecode(raw));
  final out = <UnifiedSearchItem>[];
  for (final item in asMapList(decoded['items'])) {
    final id = searchText(item['room_id']);
    if (id.isEmpty) continue;
    final title = searchTitle(searchText(item['title']));
    final name = searchTitle(searchText(item['anchor']));
    final relevance = searchRelevance(keyword, [title, name]);
    if (relevance == 0) continue;
    out.add(
      UnifiedSearchItem(
        kind: 'live',
        platform: 'huya',
        id: id,
        title: title.isEmpty ? name : title,
        cover: searchUrl(item['cover']),
        authorName: name,
        authorAvatar: searchUrl(item['avatar']),
        authorId: id,
        authorUid: searchText(item['host_uid']),
        live: true,
        roomId: id,
        online: searchInt(item['online']),
        relevance: relevance,
      ),
    );
  }
  return out;
}

void sortUnifiedPeople(List<UnifiedSearchItem> items) {
  items.sort((a, b) {
    // People results prioritize reachable accounts first: larger followings,
    // then accounts that are currently live, then search relevance.
    final byFollowers = b.followers.compareTo(a.followers);
    if (byFollowers != 0) return byFollowers;
    if (a.live != b.live) return a.live ? -1 : 1;
    final byRelevance = b.relevance.compareTo(a.relevance);
    if (byRelevance != 0) return byRelevance;
    return a.title.compareTo(b.title);
  });
}

void sortUnifiedContent(List<UnifiedSearchItem> items) {
  items.sort((a, b) {
    final byRelevance = b.relevance.compareTo(a.relevance);
    if (byRelevance != 0) return byRelevance;
    final byPublish = b.publishTime.compareTo(a.publishTime);
    if (byPublish != 0) return byPublish;
    return a.title.compareTo(b.title);
  });
}
