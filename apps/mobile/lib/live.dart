import 'dart:async';

import 'design_tokens.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archipelago/src/rust/api/simple.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import 'live_emoji.dart';
import 'live_emoji_cache.dart';
import 'feed.dart';
import 'glass.dart';
import 'huya_danmaku.dart';
import 'session.dart';
import 'settings.dart';
import 'video_view_type.dart';

final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();

const _biliLiveUA =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const _douyinLiveUA =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36';
const _douyuLiveUA =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const r5VkSalt = r"""r5*^5;}2#${XF[h+;'./.Q'1;,-]f'p[""";
const _huyaLiveUA =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

String _text(Object? value) => value == null ? '' : value.toString();

String _liveFilterFromSetting(String value) {
  if (value == 'bilibili') return 'bilibili';
  if (value == 'douyin') return 'douyin';
  if (value == 'douyu') return 'douyu';
  if (value == 'huya') return 'huya';
  return 'all';
}

Map<String, String> _liveCookieMap(String raw) {
  final out = <String, String>{};
  for (final part in raw.split(';')) {
    final item = part.trim();
    final split = item.indexOf('=');
    if (split <= 0) continue;
    out[item.substring(0, split).trim()] = item.substring(split + 1).trim();
  }
  return out;
}

String _douyuEscape(String value) =>
    value.replaceAll('@', '@A').replaceAll('/', '@S');

String _douyuStt(Map<String, String> fields) {
  final buffer = StringBuffer();
  for (final entry in fields.entries) {
    buffer
      ..write(_douyuEscape(entry.key))
      ..write('@=')
      ..write(_douyuEscape(entry.value))
      ..write('/');
  }
  return buffer.toString();
}

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

String _normalizeUrl(String raw) {
  if (raw.startsWith('//')) return 'https:$raw';
  if (raw.startsWith('http://')) return raw.replaceFirst('http://', 'https://');
  return raw;
}

String _short(Object? error) {
  final line = '$error'.split('\n').first;
  return line.length > 180 ? '${line.substring(0, 180)}…' : line;
}

String _formatLiveCount(int value) {
  if (value >= 100000000) return '${(value / 100000000).toStringAsFixed(1)}亿';
  if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)}万';
  return value.toString();
}

Map<String, String> _parseLiveQualityUrls(Object? raw) {
  if (raw is! Map) return const {};
  final urls = <String, String>{};
  for (final entry in raw.entries) {
    final key = entry.key.toString();
    final url = _normalizeUrl(_text(entry.value));
    if (key.isNotEmpty && url.isNotEmpty) urls[key] = url;
  }
  return urls;
}

const _liveQualityOrder = ['origin', 'high', 'standard', 'smooth'];

String _liveQualityLabel(String value) {
  switch (value) {
    case 'origin':
      return '原画';
    case 'high':
      return '高清';
    case 'standard':
      return '标清';
    case 'smooth':
      return '流畅';
  }
  return '高清';
}

String? _douyinQualityUrl(LiveRoom room, String quality) {
  final keys = switch (quality) {
    'origin' => const ['FULL_HD1', 'ORIGIN'],
    'high' => const ['HD1'],
    'standard' => const ['SD1'],
    'smooth' => const ['SD2', 'LD1'],
    _ => const <String>[],
  };
  for (final key in keys) {
    final url = room.qualityUrls[key];
    if (url != null && url.isNotEmpty) return url;
  }
  return null;
}

List<String> _availableLiveQualities(LiveRoom room) {
  if (room.platform != 'douyin') {
    return const ['origin', 'high', 'standard'];
  }
  final values = <String>[];
  for (final value in _liveQualityOrder) {
    if (_douyinQualityUrl(room, value) != null) values.add(value);
  }
  // Search-opened rooms do not carry the HLS map. Keep the current URL
  // usable and present it as one quality choice instead of an empty sheet.
  if (values.isEmpty) return const ['high'];
  return values;
}

String _defaultLiveQuality(LiveRoom room) {
  final desired = switch (AppSettings.quality.value) {
    '1080p' => 'origin',
    '480p' => 'standard',
    _ => 'high',
  };
  final available = _availableLiveQualities(room);
  if (available.contains(desired)) return desired;
  for (final value in const ['high', 'origin', 'standard', 'smooth']) {
    if (available.contains(value)) return value;
  }
  return available.first;
}

class LiveRoom {
  const LiveRoom({
    required this.platform,
    required this.roomId,
    required this.title,
    required this.anchor,
    required this.avatar,
    required this.cover,
    required this.online,
    required this.videoUrl,
    required this.orientation,
    this.startedAt = 0,
    this.webRid = '',
    this.qualityUrls = const {},
    this.hostUid = '',
  });

  final String platform;
  final String roomId;
  final String title;
  final String anchor;
  final String avatar;
  final String cover;
  final int online;
  final String videoUrl;
  final int orientation;
  final int startedAt;
  final String webRid;
  final Map<String, String> qualityUrls;

  /// Anchor UID for platforms whose chat needs it (Huya group subscription).
  final String hostUid;

  bool get isDouyin => platform == 'douyin';
  bool get isHuya => platform == 'huya';

  factory LiveRoom.fromMap(Map<String, dynamic> json) {
    return LiveRoom(
      platform: _text(json['platform']),
      roomId: _text(json['room_id']),
      title: _text(json['title']),
      anchor: _text(json['anchor']),
      avatar: _normalizeUrl(_text(json['avatar'])),
      cover: _normalizeUrl(_text(json['cover'])),
      online: _asInt(json['online']),
      videoUrl: _normalizeUrl(_text(json['video_url'])),
      qualityUrls: _parseLiveQualityUrls(json['video_urls']),
      orientation: _asInt(json['orientation']),
      startedAt: _asInt(json['started_at']),
      webRid: _text(json['web_rid']),
      hostUid: _text(json['host_uid'] ?? json['uid']),
    );
  }
}

Map<String, String> _liveImageHeaders(String platform) {
  if (platform == 'douyin') {
    return {'Referer': 'https://live.douyin.com/', 'User-Agent': _douyinLiveUA};
  }
  if (platform == 'douyu') {
    return {'Referer': 'https://www.douyu.com/', 'User-Agent': _douyuLiveUA};
  }
  if (platform == 'huya') {
    return {'Referer': 'https://www.huya.com/', 'User-Agent': _huyaLiveUA};
  }
  return {'Referer': 'https://live.bilibili.com/', 'User-Agent': _biliLiveUA};
}

class LivePage extends StatefulWidget {
  const LivePage({super.key, this.active = true});

  final bool active;

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> with WidgetsBindingObserver {
  final _biliRooms = <LiveRoom>[];
  final _douyinRooms = <LiveRoom>[];
  final _douyuRooms = <LiveRoom>[];
  final _huyaRooms = <LiveRoom>[];
  final _rooms = <LiveRoom>[];
  bool _loading = true;
  bool _loadingMore = false;
  bool _biliHasMore = true;
  bool _douyinHasMore = true;
  bool _douyuHasMore = true;
  bool _huyaHasMore = true;
  int _biliPage = 1;
  int _douyinNext = 0;
  int _douyuPage = 1;
  int _huyaPage = 1;
  String? _error;
  String _filter = _liveFilterFromSetting(AppSettings.source.value);
  bool _followSettings = true;
  int _version = 0;
  final _followRooms = <LiveRoom>[];
  bool _followLoading = false;
  bool _followLoaded = false;
  String? _followError;
  Timer? _followTimer;
  bool _foreground = true;
  bool _roomsRequested = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused;
    AppSettings.source.addListener(_handleSourceSettingChanged);
    if (widget.active) {
      _roomsRequested = true;
      _load(refresh: true);
      _loadFollows();
      _startFollowTimer();
    }
  }

  void _startFollowTimer() {
    if (!widget.active || !_foreground || _followTimer != null) return;
    _followTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _loadFollows(silent: true),
    );
    debugPrint(
      '[live] follow timer started active=${widget.active} foreground=$_foreground',
    );
  }

  void _stopFollowTimer() {
    _followTimer?.cancel();
    _followTimer = null;
    debugPrint(
      '[live] follow timer stopped active=${widget.active} foreground=$_foreground',
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground)
      _startFollowTimer();
    else
      _stopFollowTimer();
  }

  @override
  void didUpdateWidget(covariant LivePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      if (!_roomsRequested) {
        _roomsRequested = true;
        _load(refresh: true);
      }
      if (!_followLoaded) _loadFollows();
      _startFollowTimer();
    } else {
      _stopFollowTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopFollowTimer();
    AppSettings.source.removeListener(_handleSourceSettingChanged);
    super.dispose();
  }

  Future<void> _loadFollows({bool silent = false}) async {
    if (_followLoading) return;
    final biliLogged = BilibiliSession.isLoggedIn;
    final douyinLogged = DouyinSession.isLoggedIn;
    final douyuLogged = DouyuSession.isLoggedIn;
    if (!biliLogged && !douyinLogged && !douyuLogged) {
      if (mounted) {
        setState(() {
          _followRooms.clear();
          _followLoading = false;
          _followLoaded = true;
          _followError = null;
        });
      }
      return;
    }
    if (!silent && mounted) {
      setState(() {
        _followLoading = true;
        _followError = null;
      });
    } else {
      _followLoading = true;
    }
    final errors = <String>[];
    final rooms = <LiveRoom>[];
    if (biliLogged) {
      try {
        final raw = await bilibiliLiveFollowedJson(
          cookie: BilibiliSession.cookie ?? '',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final list = (decoded['items'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => LiveRoom.fromMap(item.cast<String, dynamic>()))
            .where((room) => room.roomId.isNotEmpty)
            .toList();
        rooms.addAll(list);
      } catch (e) {
        errors.add('B站：${_short(e)}');
      }
    }
    if (douyinLogged) {
      try {
        final raw = await douyinLiveFollowTopJson();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final list = (decoded['items'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => LiveRoom.fromMap(item.cast<String, dynamic>()))
            .where((room) => room.roomId.isNotEmpty)
            .toList();
        rooms.addAll(list);
      } catch (e) {
        errors.add('抖音：${_short(e)}');
      }
    }
    if (douyuLogged) {
      try {
        final raw = await douyuLiveFollowedJson(cookie: DouyuSession.cookie);
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final list = (decoded['items'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => LiveRoom.fromMap(item.cast<String, dynamic>()))
            .where((room) => room.roomId.isNotEmpty)
            .toList();
        rooms.addAll(list);
      } catch (e) {
        errors.add('斗鱼：${_short(e)}');
      }
    }
    final seen = <String>{};
    final unique = rooms
        .where((room) => seen.add('${room.platform}:${room.roomId}'))
        .toList();
    // The follow rail is mixed by platform instead of showing one platform to
    // the end. Douyin -> Bilibili is the baseline; any additional platform
    // (Douyu today) joins the same round-robin so future platforms inherit it.
    const platformOrder = ['douyin', 'bilibili', 'douyu'];
    final groups = <String, List<LiveRoom>>{};
    for (final platform in platformOrder) {
      final list = unique.where((room) => room.platform == platform).toList();
      list.sort((a, b) {
        final byStart = b.startedAt.compareTo(a.startedAt);
        if (byStart != 0) return byStart;
        return b.online.compareTo(a.online);
      });
      groups[platform] = list;
    }
    final interleaved = <LiveRoom>[];
    var index = 0;
    while (true) {
      var added = false;
      for (final platform in platformOrder) {
        final list = groups[platform]!;
        if (index < list.length) {
          interleaved.add(list[index]);
          added = true;
        }
      }
      if (!added) break;
      index++;
    }
    if (!mounted) return;
    setState(() {
      _followRooms
        ..clear()
        ..addAll(interleaved);
      _followLoading = false;
      _followLoaded = true;
      _followError = errors.isEmpty ? null : errors.join('；');
    });
  }

  void _handleSourceSettingChanged() {
    if (!_followSettings) return;
    final next = _liveFilterFromSetting(AppSettings.source.value);
    if (!mounted || next == _filter) return;
    setState(() => _filter = next);
  }

  void _selectFilter(String value) {
    if (value == 'settings') {
      setState(() {
        _followSettings = true;
        _filter = _liveFilterFromSetting(AppSettings.source.value);
      });
      return;
    }
    setState(() {
      _followSettings = false;
      _filter = value;
    });
  }

  Future<void> _load({bool refresh = false}) async {
    if (_loadingMore) return;
    final version = ++_version;
    if (refresh) {
      _biliRooms.clear();
      _douyinRooms.clear();
      _douyuRooms.clear();
      _huyaRooms.clear();
      _rooms.clear();
      _biliPage = 1;
      _douyinNext = 0;
      _douyuPage = 1;
      _huyaPage = 1;
      _biliHasMore = true;
      _douyinHasMore = true;
      _douyuHasMore = true;
      _huyaHasMore = true;
    }
    if (mounted) {
      setState(() {
        _loadingMore = true;
        _loading = refresh || _rooms.isEmpty;
        _error = null;
      });
    }
    final errors = <String>[];
    if (_biliHasMore) {
      try {
        final raw = await bilibiliLiveListJson(
          cookie: BilibiliSession.cookie ?? '',
          page: _biliPage,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final list = (decoded['items'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => LiveRoom.fromMap(item.cast<String, dynamic>()))
            .where((item) => item.roomId.isNotEmpty)
            .toList();
        final next = int.tryParse(_text(decoded['next']));
        if (next != null) _biliPage = next;
        _biliHasMore = decoded['has_more'] == true;
        _biliRooms.addAll(list);
      } catch (e) {
        errors.add('B站直播：${_short(e)}');
      }
    }
    if (DouyinSession.isLoggedIn && _douyinHasMore) {
      try {
        final raw = await douyinLiveListJson(maxtime: BigInt.from(_douyinNext));
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final list = (decoded['items'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => LiveRoom.fromMap(item.cast<String, dynamic>()))
            .where((item) => item.roomId.isNotEmpty)
            .toList();
        final next = int.tryParse(_text(decoded['next']));
        if (next != null) _douyinNext = next;
        _douyinHasMore = decoded['has_more'] == true;
        _douyinRooms.addAll(list);
      } catch (e) {
        errors.add('抖音直播：${_short(e)}');
      }
    }
    if (DouyinSession.isLoggedIn == false) {
      _douyinHasMore = false;
    }
    if (_douyuHasMore) {
      try {
        final raw = await douyuLiveListJson(page: _douyuPage);
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final data = (decoded['data'] as Map?)?.cast<String, dynamic>() ?? {};
        final rows = (data['rl'] as List? ?? const [])
            .whereType<Map>()
            .where((item) => _asInt(item['type']) == 1)
            .toList();
        final list = rows
            .map((row) {
              final item = row.cast<String, dynamic>();
              return LiveRoom(
                platform: 'douyu',
                roomId: _text(item['rid']),
                title: _text(item['rn']),
                anchor: _text(item['nn']),
                avatar: _normalizeUrl(_text(item['av'])),
                cover: _normalizeUrl(
                  _text(item['rs16'] ?? item['rs1'] ?? item['roomSrc']),
                ),
                online: _asInt(item['ol']),
                videoUrl: '',
                orientation: 1,
              );
            })
            .where((room) => room.roomId.isNotEmpty)
            .toList();
        _douyuRooms.addAll(list);
        _douyuPage++;
        _douyuHasMore = list.isNotEmpty;
      } catch (e) {
        errors.add('斗鱼直播：${_short(e)}');
      }
    }
    if (_huyaHasMore) {
      try {
        final raw = await huyaLiveListJson(page: _huyaPage);
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final list = (decoded['items'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => LiveRoom.fromMap(item.cast<String, dynamic>()))
            .where((item) => item.roomId.isNotEmpty)
            .toList();
        final next = int.tryParse(_text(decoded['next']));
        if (next != null) _huyaPage = next;
        _huyaHasMore = decoded['has_more'] == true;
        _huyaRooms.addAll(list);
      } catch (e) {
        errors.add('虎牙直播：${_short(e)}');
      }
    }
    if (!mounted || version != _version) return;
    final merged = _mergeRooms();
    setState(() {
      _rooms
        ..clear()
        ..addAll(merged);
      _loading = false;
      _loadingMore = false;
      _error = errors.isEmpty ? null : errors.join('\n');
    });
  }

  List<LiveRoom> _mergeRooms() {
    final seen = <String>{};
    final lists = [
      _biliRooms.where((room) => seen.add('bilibili:${room.roomId}')).toList(),
      _huyaRooms.where((room) => seen.add('huya:${room.roomId}')).toList(),
      _douyinRooms.where((room) => seen.add('douyin:${room.roomId}')).toList(),
      _douyuRooms.where((room) => seen.add('douyu:${room.roomId}')).toList(),
    ];
    final out = <LiveRoom>[];
    var index = 0;
    while (true) {
      var added = false;
      for (final list in lists) {
        if (index < list.length) {
          out.add(list[index]);
          added = true;
        }
      }
      if (!added) break;
      index++;
    }
    return out;
  }

  Future<void> _open(LiveRoom room) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => LiveRoomPage(room: room)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filtered = _rooms.where((room) {
      if (_filter == 'bilibili') return room.platform == 'bilibili';
      if (_filter == 'douyin') return room.platform == 'douyin';
      if (_filter == 'douyu') return room.platform == 'douyu';
      if (_filter == 'huya') return room.platform == 'huya';
      return true;
    }).toList();
    final hasMore = switch (_filter) {
      'douyin' => _douyinHasMore,
      'bilibili' => _biliHasMore,
      'douyu' => _douyuHasMore,
      'huya' => _huyaHasMore,
      _ => _biliHasMore || _douyinHasMore || _douyuHasMore || _huyaHasMore,
    };
    return ListView(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 96,
      ),
      children: [
        PageHeader(
          title: '直播',
          subtitle: 'B站 · 抖音 · 斗鱼 · 虎牙直播',
          trailing: IconButton(
            tooltip: '刷新直播',
            onPressed: _loadingMore ? null : () => _load(refresh: true),
            icon: _loadingMore
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ),
        _buildFollowsSection(theme),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xxs,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              _filterChip('跟随设置', 'settings'),
              _filterChip('全部', 'all'),
              _filterChip('B站', 'bilibili'),
              _filterChip('抖音', 'douyin'),
              _filterChip('斗鱼', 'douyu'),
              _filterChip('虎牙', 'huya'),
            ],
          ),
        ),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: AppInlineNotice(message: '直播加载失败：$_error'),
          ),
        if (!_loading && filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(child: Text(_error == null ? '暂时没有直播' : '暂无可显示的直播')),
          ),
        if (filtered.isNotEmpty)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 0.76,
            ),
            itemCount: filtered.length,
            itemBuilder: (context, index) => _LiveCard(
              room: filtered[index],
              onTap: () => _open(filtered[index]),
            ),
          ),
        if (filtered.isNotEmpty && hasMore)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Center(
              child: TextButton(
                onPressed: _loadingMore ? null : () => _load(),
                child: Text(_loadingMore ? '加载中…' : '加载更多直播'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFollowsSection(ThemeData theme) {
    final biliLogged = BilibiliSession.isLoggedIn;
    final douyinLogged = DouyinSession.isLoggedIn;
    final douyuLogged = DouyuSession.isLoggedIn;
    final noLogin = !biliLogged && !douyinLogged && !douyuLogged;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '我的关注',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (_followLoading)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  tooltip: '刷新我的关注',
                  onPressed: () => _loadFollows(),
                  icon: const Icon(Icons.refresh, size: AppIconSize.md),
                ),
            ],
          ),
          if (noLogin)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '登录 B站、抖音或斗鱼后，这里会显示正在直播的关注主播。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else if (_followError != null && _followRooms.isEmpty)
            AppInlineNotice(
              message: '我的关注加载失败：$_followError',
              compact: true,
              actionLabel: '重试',
              onAction: _followLoading ? null : () => _loadFollows(),
            )
          else if (_followLoading && !_followLoaded)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: LinearProgressIndicator(minHeight: 2),
            )
          else if (_followRooms.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '关注的主播暂未开播，或还没有关注主播。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            SizedBox(
              height: 220,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _followRooms.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final room = _followRooms[index];
                  return SizedBox(
                    width: 164,
                    child: _LiveCard(room: room, onTap: () => _open(room)),
                  );
                },
              ),
            ),
            if (_followError != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: AppInlineNotice(
                  message: '部分平台刷新失败：$_followError',
                  compact: true,
                  actionLabel: '重试',
                  onAction: _followLoading ? null : () => _loadFollows(),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _filterChip(String label, String value) {
    final selected = value == 'settings'
        ? _followSettings
        : (!_followSettings && _filter == value);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      labelStyle: TextStyle(
        fontSize: AppTextSize.label,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      ),
      labelPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      onSelected: (selected) {
        if (!selected) return;
        _selectFilter(value);
      },
    );
  }
}

class _LiveCard extends StatelessWidget {
  const _LiveCard({required this.room, required this.onTap});

  final LiveRoom room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  room.cover.isEmpty
                      ? const ColoredBox(color: AppColors.black26)
                      : Image.network(
                          room.cover,
                          fit: BoxFit.cover,
                          headers: _liveImageHeaders(room.platform),
                          errorBuilder: (_, _, _) =>
                              const ColoredBox(color: AppColors.black26),
                        ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          AppColors.black45,
                          AppColors.transparent,
                          AppColors.black87,
                        ],
                        stops: [0, 0.5, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: PlatformBadge(
                      platform: room.platform,
                      compact: true,
                    ),
                  ),
                  Positioned(
                    right: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: AppColors.liveBadgeRed,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            '直播',
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: AppTextSize.label,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 7,
                    child: Text(
                      '${_formatLiveCount(room.online)} 人看过',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.white,
                        fontSize: AppTextSize.label,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            room.title.isEmpty ? '直播间' : room.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              if (room.avatar.isNotEmpty)
                ClipOval(
                  child: Image.network(
                    room.avatar,
                    width: 18,
                    height: 18,
                    cacheWidth: 36,
                    fit: BoxFit.cover,
                    headers: _liveImageHeaders(room.platform),
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.person, size: AppIconSize.sm),
                  ),
                ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  room.anchor.isEmpty ? '主播' : room.anchor,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class LiveRoomPage extends StatefulWidget {
  const LiveRoomPage({super.key, required this.room});

  final LiveRoom room;

  @override
  State<LiveRoomPage> createState() => _LiveRoomPageState();
}

class _LiveRoomPageState extends State<LiveRoomPage>
    with RouteAware, WidgetsBindingObserver {
  final _danmakuKey = GlobalKey<DanmakuOverlayState>();
  final _input = TextEditingController();
  final _seen = <String>{};
  final _chat = <_LiveChatLine>[];
  final _chatRevision = ValueNotifier<int>(0);
  late final LiveEmojiRegistry _biliLiveEmojis = LiveEmojiRegistry.bilibili();
  late final LiveEmojiRegistry _douyinLiveEmojis = LiveEmojiRegistry.douyin();
  late final LiveEmojiRegistry _douyuLiveEmojis = LiveEmojiRegistry.douyuLive();
  VideoPlayerController? _controller;
  Timer? _timer;
  bool _loading = true;
  bool _sending = false;
  bool _polling = false;
  bool _fullscreen = false;
  late String _liveQuality;
  bool _qualitySheetOpen = false;
  bool _danmakuVisible = true;
  bool _fullscreenChrome = true;
  Timer? _fullscreenChromeTimer;
  String? _error;
  String? _notice;
  String? _lastSentText;
  String _biliRealRoomId = '';
  WebSocket? _douyuSocket;
  StreamSubscription<dynamic>? _douyuSubscription;
  Timer? _douyuHeartbeat;
  int _douyuGeneration = 0;
  WebSocket? _huyaSocket;
  StreamSubscription<dynamic>? _huyaSubscription;
  Timer? _huyaHeartbeat;
  int _huyaGeneration = 0;
  String _huyaHostUid = '';
  DateTime? _lastSentAt;
  String _douyinCursor = '';
  String _douyinInternalExt = '';
  int _liveGeneration = 0;
  int _huyaAutoRetries = 0;
  ModalRoute<void>? _liveRoute;
  bool _routeActive = true;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appActive =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused;
    _liveQuality = _defaultLiveQuality(widget.room);
    _huyaHostUid = widget.room.hostUid;
    _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (active == _appActive) return;
    _appActive = active;
    if (!_routeActive) return;
    if (active) {
      unawaited(_start());
    } else {
      _stopLive();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final typed = route is ModalRoute<void> ? route : null;
    if (identical(typed, _liveRoute)) return;
    if (_liveRoute != null) appRouteObserver.unsubscribe(this);
    _liveRoute = typed;
    if (typed != null) appRouteObserver.subscribe(this, typed);
  }

  @override
  void didPushNext() {
    _routeActive = false;
    // The live route is still in the stack (e.g. opened an author profile or
    // another overlay), but it is no longer visible. Stop the HLS player and
    // polling so leaving the visible room does not keep downloading.
    _stopLive();
  }

  @override
  void didPopNext() {
    _routeActive = true;
    if (mounted && _appActive) unawaited(_start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fullscreenChromeTimer?.cancel();
    _stopLive();
    if (_liveRoute != null) {
      appRouteObserver.unsubscribe(this);
      _liveRoute = null;
    }
    _input.dispose();
    _chatRevision.dispose();
    if (_fullscreen) {
      unawaited(
        SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  Future<void> _disposeLiveController(VideoPlayerController controller) async {
    try {
      await controller.pause();
    } catch (_) {}
    try {
      await controller.dispose();
    } catch (_) {}
  }

  void _stopLive() {
    _liveGeneration++;
    _timer?.cancel();
    _timer = null;
    _polling = false;
    _stopDouyuDanmaku();
    _stopHuyaDanmaku();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(_disposeLiveController(controller));
    }
    debugPrint(
      '[live] stop generation=$_liveGeneration disposed=${controller != null}',
    );
  }

  /// Live quality starts from the global default but can be overridden inside
  /// the room. Bilibili uses qn (250 = 720p), Douyu uses rate (3 = 720p/超清);
  /// Douyin switches between the HLS renditions returned with the room.
  String _liveRequestRoomId() {
    switch (widget.room.platform) {
      case 'bilibili':
        final qn = switch (_liveQuality) {
          'origin' => 400,
          'standard' => 150,
          _ => 250,
        };
        return '${widget.room.roomId}|$qn';
      case 'douyu':
        final rate = switch (_liveQuality) {
          'origin' => 4,
          'standard' => 2,
          _ => 3,
        };
        return '${widget.room.roomId}|$rate';
      default:
        return widget.room.roomId;
    }
  }

  Future<void> _start() async {
    final generation = ++_liveGeneration;
    _timer?.cancel();
    _timer = null;
    final previous = _controller;
    _controller = null;
    if (previous != null) await _disposeLiveController(previous);
    if (!mounted || generation != _liveGeneration) return;
    debugPrint('[live] start generation=$generation quality=$_liveQuality');
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _notice = null;
      });
    }
    try {
      var url = widget.room.videoUrl;
      if (widget.room.isDouyin) {
        final selected = _douyinQualityUrl(widget.room, _liveQuality);
        if (selected != null && selected.isNotEmpty) url = selected;
      } else if (widget.room.platform == 'bilibili') {
        final raw = await bilibiliLiveRoomJson(
          cookie: BilibiliSession.cookie ?? '',
          roomId: _liveRequestRoomId(),
        );
        if (!mounted || generation != _liveGeneration) return;
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _biliRealRoomId = _text(decoded['room_id']);
        url = _normalizeUrl(_text(decoded['video_url']));
      } else if (widget.room.platform == 'douyu') {
        final raw = await douyuLiveRoomJson(
          roomId: _liveRequestRoomId(),
          cookie: DouyuSession.cookie,
        );
        if (!mounted || generation != _liveGeneration) return;
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        url = _normalizeUrl(_text(decoded['video_url']));
      } else if (widget.room.platform == 'huya') {
        final raw = await huyaLiveRoomJson(roomId: widget.room.roomId);
        if (!mounted || generation != _liveGeneration) return;
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _huyaHostUid = _text(decoded['host_uid']);
        // Huya's HLS lines are HTTP-only for anonymous clients. Do not run
        // this URL through _normalizeUrl, which would upgrade it to HTTPS.
        url = _text(decoded['video_url']);
      }
      if (!mounted || generation != _liveGeneration) return;
      if (url.isEmpty) {
        throw StateError('直播间没有可用播放地址');
      }
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(url),
        viewType: liveVideoViewType,
        httpHeaders: {
          'Referer': widget.room.isDouyin
              ? 'https://live.douyin.com/'
              : (widget.room.platform == 'douyu'
                    ? 'https://www.douyu.com/'
                    : (widget.room.platform == 'huya'
                          ? 'https://www.huya.com/'
                          : 'https://live.bilibili.com/')),
          'User-Agent': widget.room.isDouyin
              ? _douyinLiveUA
              : (widget.room.platform == 'douyu'
                    ? _douyuLiveUA
                    : (widget.room.platform == 'huya'
                          ? _huyaLiveUA
                          : _biliLiveUA)),
        },
      );
      _controller = controller;
      await controller.initialize();
      if (!mounted ||
          generation != _liveGeneration ||
          !identical(_controller, controller)) {
        if (identical(_controller, controller)) _controller = null;
        await _disposeLiveController(controller);
        return;
      }
      await controller.play();
      if (widget.room.platform == 'huya') _huyaAutoRetries = 0;
      if (!mounted ||
          generation != _liveGeneration ||
          !identical(_controller, controller)) {
        if (identical(_controller, controller)) _controller = null;
        await _disposeLiveController(controller);
        return;
      }
      setState(() => _loading = false);
      if (widget.room.isDouyin) {
        unawaited(_pollDouyinDanmaku());
      } else if (widget.room.platform == 'bilibili') {
        if (_biliRealRoomId.isNotEmpty) {
          unawaited(_loadBilibiliEmoteCatalog(_biliRealRoomId));
        }
        unawaited(_pollDanmaku());
      }
      if (widget.room.isDouyin || widget.room.platform == 'bilibili') {
        _timer = Timer.periodic(const Duration(seconds: 4), (_) {
          if (!mounted || generation != _liveGeneration) return;
          // No visible chat surface while danmaku is switched off.
          if (!_danmakuVisible) return;
          if (widget.room.isDouyin) {
            unawaited(_pollDouyinDanmaku());
          } else {
            unawaited(_pollDanmaku());
          }
        });
      }
      if (widget.room.platform == 'douyu') {
        unawaited(_startDouyuDanmaku());
      }
      if (widget.room.platform == 'huya') {
        unawaited(_startHuyaDanmaku());
      }
    } catch (e) {
      if (!mounted || generation != _liveGeneration) return;
      if (widget.room.platform == 'huya' && _huyaAutoRetries < 1) {
        // Huya's CDN is occasionally slow to warm a freshly signed HLS line;
        // one silent re-resolve avoids showing a spurious 404 on first open.
        _huyaAutoRetries++;
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (!mounted || generation != _liveGeneration) return;
        unawaited(_start());
        return;
      }
      setState(() {
        _loading = false;
        _error = _short(e);
      });
    }
  }

  Future<void> _loadBilibiliEmoteCatalog(String roomId) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse(
        'https://api.live.bilibili.com/xlive/web-ucenter/v2/emoticon/GetEmoticons?platform=pc&room_id=$roomId',
      );
      final request = await client.getUrl(uri);
      request.headers.set('Cookie', BilibiliSession.cookie ?? '');
      request.headers.set('Referer', 'https://live.bilibili.com/');
      request.headers.set('User-Agent', _biliLiveUA);
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != 200) return;
      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      if (decoded['code'] != 0) return;
      final data = decoded['data'];
      final packages = data is Map ? data['data'] : null;
      if (packages is! List) return;
      for (final pkg in packages) {
        if (pkg is! Map) continue;
        final emotes = pkg['emoticons'];
        if (emotes is! List) continue;
        for (final emote in emotes) {
          if (emote is! Map) continue;
          final name = _text(emote['emoji']);
          final url = _text(emote['url']);
          if (name.isEmpty || url.isEmpty) continue;
          _biliLiveEmojis.addBilibiliRoomEmote(
            text: name,
            url: url,
            width: (emote['width'] as num?)?.toDouble() ?? 0,
            height: (emote['height'] as num?)?.toDouble() ?? 0,
            unique: _text(emote['emoticon_unique']),
          );
        }
      }
    } catch (_) {
      // Room emote catalog is an enhancement; normal text still works.
    } finally {
      client.close(force: true);
    }
  }

  void _stopDouyuDanmaku() {
    _douyuGeneration++;
    _douyuHeartbeat?.cancel();
    _douyuHeartbeat = null;
    final subscription = _douyuSubscription;
    _douyuSubscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
    final socket = _douyuSocket;
    _douyuSocket = null;
    if (socket != null) {
      unawaited(socket.close());
    }
  }

  Uint8List _douyuPacket(String body) {
    final payload = utf8.encode('$body\u0000');
    final length = payload.length + 8;
    final data = ByteData(12 + payload.length);
    data.setInt32(0, length, Endian.little);
    data.setInt32(4, length, Endian.little);
    data.setUint16(8, 689, Endian.little);
    data.setUint8(10, 0);
    data.setUint8(11, 0);
    for (var i = 0; i < payload.length; i++) {
      data.setUint8(12 + i, payload[i]);
    }
    return data.buffer.asUint8List();
  }

  String _douyuUnescape(String value) =>
      value.replaceAll('@S', '/').replaceAll('@A', '@');

  Map<String, String> _douyuFields(String raw) {
    final fields = <String, String>{};
    for (final part in raw.split('/')) {
      if (part.isEmpty) continue;
      final split = part.indexOf('@=');
      if (split <= 0) continue;
      fields[part.substring(0, split)] = _douyuUnescape(
        part.substring(split + 2),
      );
    }
    return fields;
  }

  Color _douyuColor(String col) {
    return switch (col) {
      '1' => AppColors.liveRed,
      '2' => AppColors.white,
      '3' => AppColors.liveGreen,
      '4' => AppColors.liveBlue,
      '5' => AppColors.livePurple,
      '6' => AppColors.liveOrange,
      _ => AppColors.white,
    };
  }

  List<Map<String, String>> _douyuFrameList(Uint8List bytes) {
    final out = <Map<String, String>>[];
    var offset = 0;
    while (offset + 4 <= bytes.length) {
      final view = ByteData.sublistView(bytes, offset);
      final length = view.getUint32(0, Endian.little);
      if (length < 9 || offset + 4 + length > bytes.length) break;
      final bodyStart = offset + 12;
      final bodyLength = length - 9;
      if (bodyStart + bodyLength <= bytes.length) {
        final raw = utf8.decode(
          bytes.sublist(bodyStart, bodyStart + bodyLength),
          allowMalformed: true,
        );
        final fields = _douyuFields(raw);
        if (fields.isNotEmpty) out.add(fields);
      }
      offset += 4 + length;
    }
    return out;
  }

  void _handleDouyuFrame(Uint8List bytes) {
    var offset = 0;
    while (offset + 4 <= bytes.length) {
      final view = ByteData.sublistView(bytes, offset);
      final length = view.getUint32(0, Endian.little);
      if (length < 9 || offset + 4 + length > bytes.length) break;
      final bodyStart = offset + 12;
      final bodyLength = length - 9;
      if (bodyStart + bodyLength <= bytes.length) {
        final raw = utf8.decode(
          bytes.sublist(bodyStart, bodyStart + bodyLength),
          allowMalformed: true,
        );
        final fields = _douyuFields(raw);
        final type = fields['type'] ?? '';
        if (type == 'pingreq') {
          try {
            _douyuSocket?.add(_douyuPacket('type@=mrkl/'));
          } catch (_) {}
        }
        if (type == 'chatmsg' || type == 'comm_chatmsg') {
          final text = (fields['txt'] ?? '').trim();
          final nickname = (fields['nn'] ?? '').trim();
          if (text.isNotEmpty) {
            if (_lastSentText == text &&
                _lastSentAt != null &&
                DateTime.now().difference(_lastSentAt!).inSeconds < 8) {
              _lastSentText = null;
              continue;
            }
            final cid = fields['cid'] ?? '';
            final id = cid.isEmpty
                ? 'douyu:${DateTime.now().microsecondsSinceEpoch}:$text'
                : 'douyu:$cid';
            if (_seen.add(id)) {
              final color = _douyuColor(fields['col'] ?? '');
              _addChatLine(
                id: id,
                platform: 'douyu',
                nickname: nickname.isEmpty ? '用户' : nickname,
                text: text,
                uid: fields['uid'] ?? '',
                secUid: '',
                avatar: '',
                color: color,
              );
              _danmakuKey.currentState?.add(
                text,
                color: color,
                platform: 'douyu',
              );
            }
          }
        }
      }
      offset += 4 + length;
    }
  }

  Future<void> _startDouyuDanmaku() async {
    if (widget.room.platform != 'douyu') return;
    final roomId = widget.room.roomId.trim();
    if (roomId.isEmpty) return;
    _stopDouyuDanmaku();
    final generation = ++_douyuGeneration;
    try {
      final socket = await WebSocket.connect('wss://danmuproxy.douyu.com:8506')
          .timeout(const Duration(seconds: 10));
      if (!mounted || generation != _douyuGeneration) {
        await socket.close();
        return;
      }
      _douyuSocket = socket;
      socket.add(_douyuPacket('type@=loginreq/roomid@=$roomId/'));
      socket.add(_douyuPacket('type@=joingroup/rid@=$roomId/gid@=-9999/'));
      _douyuHeartbeat = Timer.periodic(const Duration(seconds: 45), (_) {
        try {
          socket.add(_douyuPacket('type@=mrkl/'));
        } catch (_) {}
      });
      _douyuSubscription = socket.listen(
        (data) {
          if (!mounted || generation != _douyuGeneration) return;
          if (data is Uint8List) {
            _handleDouyuFrame(data);
          } else if (data is List<int>) {
            _handleDouyuFrame(Uint8List.fromList(data));
          }
        },
        onError: (_) {},
        onDone: () {
          if (generation == _douyuGeneration) {
            _douyuSocket = null;
          }
        },
        cancelOnError: false,
      );
    } catch (_) {
      // Douyu danmaku is an enhancement; keep the live video usable.
    }
  }

  void _stopHuyaDanmaku() {
    _huyaGeneration++;
    _huyaHeartbeat?.cancel();
    _huyaHeartbeat = null;
    final subscription = _huyaSubscription;
    _huyaSubscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
    final socket = _huyaSocket;
    _huyaSocket = null;
    if (socket != null) {
      unawaited(socket.close());
    }
  }

  void _handleHuyaFrame(Uint8List bytes) {
    final frame = HuyaDanmakuProtocol.decode(bytes);
    for (final message in frame.messages) {
      final id = message.id;
      if (id.isEmpty || !_seen.add(id)) continue;
      if (_lastSentText == message.text &&
          _lastSentAt != null &&
          DateTime.now().difference(_lastSentAt!).inSeconds < 8) {
        _lastSentText = null;
        continue;
      }
      final color = message.color <= 0
          ? AppColors.white
          : Color(0xFF000000 | (message.color & 0xFFFFFF));
      _addChatLine(
        id: id,
        platform: 'huya',
        nickname: message.nickname,
        text: message.text,
        uid: message.uid,
        secUid: '',
        avatar: message.avatar,
        color: color,
      );
      _danmakuKey.currentState?.add(
        message.text,
        color: color,
        platform: 'huya',
      );
    }
  }

  Future<void> _startHuyaDanmaku() async {
    if (widget.room.platform != 'huya') return;
    final uid = int.tryParse(_huyaHostUid);
    if (uid == null || uid <= 0) return;
    _stopHuyaDanmaku();
    final generation = ++_huyaGeneration;
    try {
      final socket = await WebSocket.connect(HuyaDanmakuProtocol.endpoint)
          .timeout(const Duration(seconds: 10));
      if (!mounted || generation != _huyaGeneration) {
        await socket.close();
        return;
      }
      _huyaSocket = socket;
      socket.add(HuyaDanmakuProtocol.registerFrame(uid));
      socket.add(HuyaDanmakuProtocol.heartbeatFrame());
      _huyaHeartbeat = Timer.periodic(const Duration(seconds: 60), (_) {
        try {
          socket.add(HuyaDanmakuProtocol.heartbeatFrame());
        } catch (_) {}
      });
      _huyaSubscription = socket.listen(
        (data) {
          if (!mounted || generation != _huyaGeneration) return;
          if (data is Uint8List) {
            _handleHuyaFrame(data);
          } else if (data is List<int>) {
            _handleHuyaFrame(Uint8List.fromList(data));
          }
        },
        onError: (_) {},
        onDone: () {
          if (generation == _huyaGeneration) {
            _huyaSocket = null;
          }
        },
        cancelOnError: false,
      );
    } catch (_) {
      // Huya chat is an enhancement; video remains usable if the WS fails.
    }
  }

  Future<void> _pollDanmaku() async {
    if (_polling || widget.room.platform != 'bilibili') return;
    _polling = true;
    final generation = _liveGeneration;
    try {
      final raw = await bilibiliLiveDanmakuJson(
        cookie: BilibiliSession.cookie ?? '',
        roomId: _biliRealRoomId.isNotEmpty
            ? _biliRealRoomId
            : widget.room.roomId,
      );
      if (!mounted || generation != _liveGeneration) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final items = decoded['items'] as List? ?? const [];
      final incoming = <Map<String, dynamic>>[];
      for (final item in items) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final id = _text(map['id']);
        if (id.isEmpty || !_seen.add('bilibili:$id')) continue;
        incoming.add(map);
      }
      if (_seen.length > 600) _seen.removeWhere((id) => id.isEmpty);
      if (!mounted) return;
      final now = DateTime.now();
      for (final item in incoming) {
        final text = _text(item['text']);
        if (text.isEmpty) continue;
        if (_lastSentText == text &&
            _lastSentAt != null &&
            now.difference(_lastSentAt!).inSeconds < 8) {
          _lastSentText = null;
          continue;
        }
        final admin = item['isadmin'] == true;
        final color = admin ? AppColors.liveAdminGold : AppColors.white;
        final emots = item['emots'];
        if (emots is Map) {
          for (final entry in emots.entries) {
            final value = entry.value;
            if (value is! Map) continue;
            final url = _text(value['url']);
            if (url.isEmpty) continue;
            _biliLiveEmojis.addBilibiliTokenEmoji(
              token: '${entry.key}',
              url: url,
              width: (value['width'] as num?)?.toDouble() ?? 0,
              height: (value['height'] as num?)?.toDouble() ?? 0,
            );
          }
        }
        final emoticon = item['emoticon'];
        if (emoticon is Map) {
          final emoteText = _text(emoticon['text']);
          final emoteUrl = _text(emoticon['url']);
          if (emoteUrl.isNotEmpty) {
            _biliLiveEmojis.addBilibiliRoomEmote(
              text: emoteText.isEmpty ? text : emoteText,
              url: emoteUrl,
              width: (emoticon['width'] as num?)?.toDouble() ?? 0,
              height: (emoticon['height'] as num?)?.toDouble() ?? 0,
              unique: _text(emoticon['emoticon_unique']),
            );
          }
        }
        _addChatLine(
          id: _text(item['id']),
          platform: 'bilibili',
          nickname: _text(item['nickname']),
          text: text,
          uid: _text(item['uid']),
          secUid: '',
          avatar: '',
          color: color,
        );
        _danmakuKey.currentState?.add(admin ? '【房管】$text' : text, color: color);
      }
    } catch (_) {
      // Keep the live stream usable when a poll is rate-limited.
    } finally {
      if (generation == _liveGeneration) _polling = false;
    }
  }

  Future<void> _pollDouyinDanmaku() async {
    if (_polling || !widget.room.isDouyin) return;
    _polling = true;
    final generation = _liveGeneration;
    try {
      final raw = await douyinLiveChatJson(
        roomId: widget.room.roomId,
        cursor: _douyinCursor,
        internalExt: _douyinInternalExt,
      );
      if (!mounted || generation != _liveGeneration) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _douyinCursor = _text(decoded['cursor']);
      _douyinInternalExt = _text(decoded['internalExt']);
      final items = decoded['items'] as List? ?? const [];
      if (!mounted) return;
      final now = DateTime.now();
      for (final item in items) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final id = _text(map['id']);
        if (id.isEmpty || !_seen.add('douyin:$id')) continue;
        final text = _text(map['text']);
        if (text.isEmpty) continue;
        if (_lastSentText == text &&
            _lastSentAt != null &&
            now.difference(_lastSentAt!).inSeconds < 8) {
          _lastSentText = null;
          continue;
        }
        _addChatLine(
          id: id,
          platform: 'douyin',
          nickname: _text(map['nickname']),
          text: text,
          uid: _text(map['uid']),
          secUid: _text(map['secUid']),
          avatar: _text(map['avatar']),
          color: AppColors.white,
        );
        _danmakuKey.currentState?.add(text, platform: 'douyin');
      }
    } catch (_) {
      // The fetch endpoint is long-polling and can return empty batches.
    } finally {
      if (generation == _liveGeneration) _polling = false;
    }
  }

  Future<void> _sendDouyuDanmaku(String text) async {
    // The one-time acf_stk can go stale while LTP0 is still valid.
    await DouyuSession.refresh();
    final cookies = _liveCookieMap(DouyuSession.cookie);
    final username = cookies['acf_username'] ?? '';
    final ltkid = cookies['acf_ltkid'] ?? '';
    final stk = cookies['acf_stk'] ?? '';
    if (username.isEmpty || ltkid.isEmpty || stk.isEmpty) {
      throw StateError('斗鱼登录态缺少发言凭据，请在「我的」重新登录斗鱼');
    }
    final devid =
        cookies['dy_did'] ??
        cookies['acf_did'] ??
        '10000000000000000000000000001501';
    final rid = widget.room.roomId.trim();
    if (rid.isEmpty) throw StateError('无效的斗鱼直播间');
    final rt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final vk = md5.convert(utf8.encode('$rt$r5VkSalt$devid')).toString();
    final login = _douyuStt({
      'type': 'loginreq',
      'roomid': rid,
      'username': username,
      'password': '',
      'ltkid': ltkid,
      'biz': cookies['acf_biz'] ?? '',
      'stk': stk,
      'devid': devid,
      'ct': cookies['acf_ct'] ?? '0',
      'pt': '2',
      'cvr': '0',
      'tvr': '7',
      'apd': '',
      'rt': '$rt',
      'vk': vk,
      'ver': '20220825',
      'aver': '218101901',
      'dmbt': 'chrome',
      'dmbv': '136',
    });
    final socket = await WebSocket.connect(
      'wss://wsproxy.douyu.com:6672/',
      headers: {
        'User-Agent': _douyuLiveUA,
        'Origin': 'https://www.douyu.com',
        'Cookie': DouyuSession.cookie,
      },
    ).timeout(const Duration(seconds: 10));
    final iterator = StreamIterator<dynamic>(socket);
    try {
      socket.add(_douyuPacket(login));
      var accepted = false;
      var uid = '';
      final deadline = DateTime.now().add(const Duration(seconds: 12));
      while (DateTime.now().isBefore(deadline)) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        final hasNext = await iterator.moveNext().timeout(remaining);
        if (!hasNext) break;
        final data = iterator.current;
        final bytes = data is Uint8List
            ? data
            : (data is List<int> ? Uint8List.fromList(data) : null);
        if (bytes == null) continue;
        for (final fields in _douyuFrameList(bytes)) {
          final type = fields['type'] ?? '';
          if (type == 'pingreq') {
            socket.add(_douyuPacket('type@=mrkl/'));
            continue;
          }
          if (type == 'error') {
            final code = fields['code'] ?? '';
            if (code == '401000206') {
              throw StateError('斗鱼登录态已失效，请在「我的」重新登录斗鱼');
            }
            throw StateError('斗鱼：${fields['msg'] ?? code}');
          }
          if (type == 'loginres' && !accepted) {
            uid = fields['userid'] ?? '';
            if (uid.isEmpty || uid == '0') {
              throw StateError('斗鱼登录态已失效，请在「我的」重新登录斗鱼');
            }
            final now = DateTime.now();
            final day =
                '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
            socket.add(
              _douyuPacket(
                _douyuStt({'type': 'h5ckreq', 'rid': rid, 'ti': '2501$day'}),
              ),
            );
            socket.add(
              _douyuPacket(
                _douyuStt({
                  'type': 'chatmessage',
                  'receiver': '0',
                  'content': text,
                  'scope': '',
                  'col': '0',
                  'pid': '',
                  'p2p': '0',
                  'nc': '0',
                  'rev': '0',
                  'hg': '0',
                  'ifs': '0',
                  'sid': '',
                  'lid': '0',
                  'cst': '${now.millisecondsSinceEpoch}',
                }),
              ),
            );
            accepted = true;
          } else if (type == 'chatres' && accepted) {
            final result = _asInt(fields['res']);
            if (result != 0) {
              throw StateError('斗鱼：${fields['msg'] ?? '发送被拒绝（$result）'}');
            }
            return;
          } else if (type == 'chatmsg' &&
              accepted &&
              uid.isNotEmpty &&
              fields['uid'] == uid) {
            return;
          }
        }
      }
      throw StateError('斗鱼弹幕发送超时，请稍后重试');
    } finally {
      await iterator.cancel();
      await socket.close();
    }
  }

  Future<void> _sendHuyaDanmaku(String text) async {
    final cookie = HuyaSession.cookie;
    final values = _liveCookieMap(cookie);
    final uid = int.tryParse(values['yyuid'] ?? values['udb_uid'] ?? '') ?? 0;
    final signed = [
      'udb_biztoken',
      'udb_passdata',
      'udb_l',
      'udb_n',
    ].any((name) => (values[name] ?? '').isNotEmpty);
    if (uid <= 0 || !signed) {
      throw StateError('虎牙登录态缺少发言凭据，请在「我的」重新登录虎牙');
    }
    var presenter = int.tryParse(_huyaHostUid) ?? 0;
    if (presenter <= 0) {
      final resolved = jsonDecode(
        await huyaLiveRoomJson(roomId: widget.room.roomId),
      ) as Map<String, dynamic>;
      presenter = int.tryParse(_text(resolved['host_uid'])) ?? 0;
      _huyaHostUid = presenter > 0 ? '$presenter' : _huyaHostUid;
    }
    if (presenter <= 0) throw StateError('虎牙直播间缺少主播信息');
    var guid = values['guid'] ?? '';
    final socket = await WebSocket.connect(
      'wss://cdnws.api.huya.com/',
      headers: {
        'User-Agent': _huyaLiveUA,
        'Origin': 'https://www.huya.com',
        'Cookie': cookie,
      },
    ).timeout(const Duration(seconds: 10));
    final iterator = StreamIterator<dynamic>(socket);
    try {
      if (guid.isEmpty) {
        socket.add(
          HuyaSendProtocol.launchFrame(
            uid: uid,
            guid: '',
            requestId: HuyaSendProtocol.nextRequestId(),
          ),
        );
      } else {
        socket.add(
          HuyaSendProtocol.verifyCookieFrame(
            uid: uid,
            cookie: cookie,
            guid: guid,
          ),
        );
      }
      var waitingLaunch = guid.isEmpty;
      var sent = false;
      final deadline = DateTime.now().add(const Duration(seconds: 12));
      while (DateTime.now().isBefore(deadline)) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        final hasNext = await iterator.moveNext().timeout(remaining);
        if (!hasNext) break;
        final data = iterator.current;
        final bytes = data is Uint8List
            ? data
            : (data is List<int> ? Uint8List.fromList(data) : null);
        if (bytes == null) continue;
        final event = HuyaSendProtocol.decodeEvent(bytes);
        if (event.launched && waitingLaunch) {
          waitingLaunch = false;
          if (event.launchedGuid.isNotEmpty) {
            guid = event.launchedGuid;
          } else {
            final random = math.Random.secure();
            guid = List.generate(
              32,
              (_) => random.nextInt(16).toRadixString(16),
            ).join();
          }
          socket.add(
            HuyaSendProtocol.verifyCookieFrame(
              uid: uid,
              cookie: cookie,
              guid: guid,
            ),
          );
          continue;
        }
        if (event.verified != null && !waitingLaunch && !sent) {
          if (event.verified != true) {
            throw StateError('虎牙登录态已失效，请在「我的」重新登录虎牙');
          }
          socket.add(
            HuyaSendProtocol.sendMessageFrame(
              uid: uid,
              cookie: cookie,
              guid: guid,
              presenterUid: presenter,
              text: text,
              requestId: HuyaSendProtocol.nextRequestId(),
            ),
          );
          sent = true;
          continue;
        }
        if (event.status != null && sent) {
          if (event.status == 905 && event.toast.isEmpty) {
            throw StateError('虎牙要求先绑定手机号，请在虎牙官网或 App 绑定后再发');
          }
          if (event.status != 0) {
            throw StateError(
              '虎牙：${event.toast.isEmpty ? '发送被拒绝（${event.status}）' : event.toast}',
            );
          }
          return;
        }
      }
      throw StateError('虎牙弹幕发送超时，请稍后重试');
    } finally {
      await iterator.cancel();
      await socket.close();
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    if (widget.room.platform == 'douyu' && !DouyuSession.isLoggedIn) {
      setState(() => _notice = '请先在「我的」登录斗鱼');
      return;
    }
    if (widget.room.platform == 'douyu' && !DouyuSession.canChat) {
      setState(() => _notice = '斗鱼登录态缺少发言凭据，请在「我的」重新登录斗鱼');
      return;
    }
    if (widget.room.platform == 'huya' && !HuyaSession.isLoggedIn) {
      setState(() => _notice = '请先在「我的」登录虎牙');
      return;
    }
    if (widget.room.platform == 'huya' && !HuyaSession.canChat) {
      setState(() => _notice = '虎牙登录态缺少发言凭据，请在「我的」重新登录虎牙');
      return;
    }
    if (widget.room.isDouyin && !DouyinSession.isLoggedIn) {
      setState(() => _notice = '请先在「我的」登录抖音');
      return;
    }
    if (widget.room.isDouyin && !DouyinSession.hasTicketGuard) {
      setState(() => _notice = DouyinSession.ticketGuardMissingMessage);
      return;
    }
    if (widget.room.platform == 'bilibili' && !BilibiliSession.isLoggedIn) {
      setState(() => _notice = '请先在「我的」登录 B站');
      return;
    }
    if (widget.room.platform == 'douyu' || widget.room.platform == 'huya') {
      _lastSentText = text;
      _lastSentAt = DateTime.now();
    }
    setState(() => _sending = true);
    try {
      if (widget.room.platform == 'douyu') {
        await _sendDouyuDanmaku(text);
      } else if (widget.room.platform == 'huya') {
        await _sendHuyaDanmaku(text);
      } else if (widget.room.isDouyin) {
        final raw = await douyinLiveSendChatJson(
          roomId: widget.room.roomId,
          text: text,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        if (decoded['ok'] != true) {
          throw StateError(_text(decoded['message'] ?? '发送失败'));
        }
      } else {
        final raw = await bilibiliLiveSendDanmakuJson(
          cookie: BilibiliSession.cookie ?? '',
          csrf: BilibiliSession.csrf ?? '',
          roomId: widget.room.roomId,
          text: text,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final code = _asInt(decoded['code']);
        if (code != 0) {
          throw StateError(_text(decoded['message'] ?? 'code=$code'));
        }
      }
      if (!mounted) return;
      _input.clear();
      FocusScope.of(context).unfocus();
      _lastSentText = text;
      if (!_danmakuVisible) {
        setState(() => _danmakuVisible = true);
      }
      _lastSentAt = DateTime.now();
      _addChatLine(
        id: 'local:${DateTime.now().microsecondsSinceEpoch}',
        platform: widget.room.platform,
        nickname: '我',
        text: text,
        uid: '',
        secUid: '',
        avatar: '',
        color: AppColors.success,
        isSelf: true,
      );
      _danmakuKey.currentState?.add(
        text,
        color: AppColors.success,
        platform: widget.room.platform,
      );
      setState(() => _notice = null);
    } catch (e) {
      if ((widget.room.platform == 'douyu' || widget.room.platform == 'huya') &&
          _lastSentText == text) {
        _lastSentText = null;
        _lastSentAt = null;
      }
      if (mounted) setState(() => _notice = '弹幕发送失败：${_short(e)}');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _showLiveMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  void _addChatLine({
    required String id,
    required String platform,
    required String nickname,
    required String text,
    required String uid,
    required String secUid,
    required String avatar,
    required Color color,
    bool isSelf = false,
  }) {
    if (text.trim().isEmpty) return;
    _chat.add(
      _LiveChatLine(
        id: id,
        platform: platform,
        nickname: nickname.trim().isEmpty ? '用户' : nickname.trim(),
        text: text,
        uid: uid,
        secUid: secUid,
        avatar: avatar,
        color: color,
        isSelf: isSelf,
      ),
    );
    if (_chat.length > 160) _chat.removeAt(0);
    _chatRevision.value++;
  }

  void _openLiveChatProfile(_LiveChatLine line) {
    if (line.isSelf) return;
    final isBili = line.platform == 'bilibili';
    final authorId = isBili ? line.uid : line.secUid;
    if (authorId.isEmpty || authorId == '0') {
      _showLiveMessage(isBili ? '该用户没有可用的 B站主页' : '该用户没有公开主页');
      return;
    }
    final seed = ReelEntry(
      platform: line.platform,
      id: '',
      aid: 0,
      title: '',
      authorName: line.nickname,
      authorAvatar: line.avatar,
      authorId: authorId,
      authorUid: line.uid,
      authorFollowed: false,
      cover: '',
      directVideoUrl: null,
      likeCount: 0,
      commentCount: 0,
      shareCount: 0,
      liked: false,
      likeStateKnown: true,
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => AuthorProfilePage(seed: seed)),
    );
  }

  Future<void> _toggleFullscreen() async {
    if (_fullscreen) {
      await _exitFullscreen();
    } else {
      await _enterFullscreen();
    }
  }

  Future<void> _enterFullscreen() async {
    if (_fullscreen) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _fullscreen = true;
      _fullscreenChrome = true;
    });
    _scheduleFullscreenChromeHide();
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    try {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } catch (_) {
      // Some HarmonyOS builds may ignore orientation requests.
    }
  }

  Future<void> _exitFullscreen() async {
    if (!_fullscreen) return;
    _fullscreenChromeTimer?.cancel();
    setState(() {
      _fullscreen = false;
      _fullscreenChrome = true;
    });
    try {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    } catch (_) {
      // Keep the current orientation if the platform rejects it.
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _scheduleFullscreenChromeHide() {
    _fullscreenChromeTimer?.cancel();
    if (!_fullscreen) return;
    _fullscreenChromeTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_fullscreen) return;
      if (MediaQuery.viewInsetsOf(context).bottom > 0) {
        _scheduleFullscreenChromeHide();
        return;
      }
      setState(() => _fullscreenChrome = false);
    });
  }

  void _showFullscreenChrome() {
    if (!_fullscreen) return;
    if (!_fullscreenChrome) {
      setState(() => _fullscreenChrome = true);
    }
    _scheduleFullscreenChromeHide();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final controller = _controller;
    final aspect = controller != null && controller.value.isInitialized
        ? controller.value.aspectRatio
        : 16 / 9;
    return PopScope(
      canPop: !_fullscreen && !_qualitySheetOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_qualitySheetOpen) {
          _closeQualitySheet();
          return;
        }
        if (_fullscreen) unawaited(_exitFullscreen());
      },
      child: Scaffold(
        backgroundColor: AppColors.black,
        resizeToAvoidBottomInset: true,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _fullscreen
                ? _buildFullscreen(room, aspect)
                : _buildPortrait(room, aspect),
            if (_qualitySheetOpen) _buildQualityOverlay(room),
          ],
        ),
      ),
    );
  }

  Widget _buildPortrait(LiveRoom room, double aspect) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        // The top bar now carries the anchor row plus a quality/viewer row.
        // Reserve that height so floating danmaku and the video start below
        // the chrome instead of colliding with the quality chip.
        final topGap = MediaQuery.paddingOf(context).top + 106;
        final videoHeight = width / (aspect > 0 ? aspect : 16 / 9);
        // Start the chat fade below the video instead of over its last fifth.
        // Keep a small gap for rounding differences between the texture and
        // the layout aspect ratio; at very tall videos leave some room for chat.
        final overlayTop = (topGap + videoHeight + 4)
            .clamp(height * 0.18, height * 0.72)
            .toDouble();
        final overlayHeight = height - overlayTop;
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              top: topGap,
              child: _buildVideoLayer(room, alignment: Alignment.topCenter),
            ),
            // Portrait shows the message list below the video; scrolling
            // danmaku is landscape/fullscreen only.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: overlayHeight,
              child: _buildChatOverlay(),
            ),
            _buildTopScrim(),
            if (_loading)
              const Center(
                child: CircularProgressIndicator(color: AppColors.white),
              ),
            if (_error != null) _buildError(),
            _buildTopBar(room, fullscreen: false),
          ],
        );
      },
    );
  }

  Widget _buildFullscreen(LiveRoom room, double aspect) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildVideoLayer(room),
        if (_danmakuVisible)
          Positioned.fill(
            top: 70,
            bottom: 90,
            child: IgnorePointer(
              child: DanmakuOverlay(
                key: _danmakuKey,
                registry: widget.room.platform == 'douyin'
                    ? _douyinLiveEmojis
                    : (widget.room.platform == 'bilibili'
                          ? _biliLiveEmojis
                          : (widget.room.platform == 'douyu'
                                ? _douyuLiveEmojis
                                : null)),
              ),
            ),
          ),
        // The scrim belongs to the chrome: in immersive fullscreen it must
        // disappear with the top bar/input instead of leaving a dark veil over
        // the video.
        if (!_fullscreen || _fullscreenChrome) _buildTopScrim(),
        if (_loading)
          const Center(
            child: CircularProgressIndicator(color: AppColors.white),
          ),
        if (_error != null) _buildError(),
        if (!_fullscreenChrome)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _showFullscreenChrome,
              child: const SizedBox.expand(),
            ),
          ),
        if (_fullscreenChrome) _buildTopBar(room, fullscreen: true),
        if (_fullscreenChrome)
          Positioned(left: 0, right: 0, bottom: 0, child: _buildInputBar()),
      ],
    );
  }

  Widget _buildVideoLayer(
    LiveRoom room, {
    Alignment alignment = Alignment.center,
  }) {
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      final aspect = controller.value.aspectRatio > 0
          ? controller.value.aspectRatio
          : 16 / 9;
      return Align(
        alignment: alignment,
        child: AspectRatio(
          aspectRatio: aspect,
          // OHOS live uses HCPP platform view and was verified with scrolling
          // danmaku, chat and fullscreen controls above it; Android uses the
          // native surface attachment on the texture controller.
          child: VideoPlayer(controller),
        ),
      );
    }
    if (room.cover.isEmpty) return const ColoredBox(color: AppColors.black);
    return Align(
      alignment: alignment,
      child: Image.network(
        room.cover,
        fit: BoxFit.contain,
        cacheWidth: 1080,
        headers: _liveImageHeaders(room.platform),
        errorBuilder: (_, _, _) => const ColoredBox(color: AppColors.black),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '直播播放失败：$_error',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.white70),
            ),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _start, child: const Text('重试')),
          ],
        ),
      ),
    );
  }

  Widget _buildTopScrim() {
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      height: 160,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColors.black.withValues(alpha: 0.68),
                AppColors.transparent,
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openQualitySheet() {
    if (_qualitySheetOpen) return;
    if (_fullscreen) _fullscreenChromeTimer?.cancel();
    setState(() => _qualitySheetOpen = true);
  }

  void _closeQualitySheet() {
    if (!_qualitySheetOpen) return;
    setState(() => _qualitySheetOpen = false);
    if (_fullscreen) _scheduleFullscreenChromeHide();
  }

  Widget _buildQualityOverlay(LiveRoom room) {
    final theme = Theme.of(context);
    final options = _availableLiveQualities(room);
    return Positioned.fill(
      child: Material(
        color: AppColors.black.withValues(alpha: 0.48),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _closeQualitySheet,
          child: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(AppRadius.sheet),
                      ),
                      child: GlassPanel(
                        margin: EdgeInsets.zero,
                        padding: const EdgeInsets.fromLTRB(16, 8, 12, 10),
                        borderRadius: BorderRadius.circular(AppRadius.sheet),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '画质',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const Spacer(),
                                IconButton(
                                  tooltip: '关闭',
                                  onPressed: _closeQualitySheet,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                            for (final value in options)
                              InkWell(
                                onTap: () {
                                  _closeQualitySheet();
                                  unawaited(_setLiveQuality(value));
                                },
                                borderRadius: BorderRadius.circular(
                                  AppRadius.sm,
                                ),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 44,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          _liveQualityLabel(value),
                                          style: theme.textTheme.bodyLarge
                                              ?.copyWith(
                                                fontWeight:
                                                    value == _liveQuality
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                                color: value == _liveQuality
                                                    ? AppColors.white
                                                    : AppColors.white70,
                                              ),
                                        ),
                                      ),
                                      if (value == _liveQuality)
                                        const Icon(
                                          Icons.check_rounded,
                                          color: AppColors.livePink,
                                          size: AppIconSize.sm,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _setLiveQuality(String value) async {
    if (value == _liveQuality) return;
    if (!_availableLiveQualities(widget.room).contains(value)) return;
    if (widget.room.isDouyin && _douyinQualityUrl(widget.room, value) == null) {
      _showLiveMessage('当前直播源没有这个清晰度');
      return;
    }
    setState(() => _liveQuality = value);
    await _start();
  }

  Widget _buildQualityChip(LiveRoom room) {
    final label = _liveQualityLabel(_liveQuality);
    return Semantics(
      button: true,
      label: '画质，当前$label',
      onTap: () => _openQualitySheet(),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => _openQualitySheet(),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: AppLayout.touchTarget,
            minHeight: AppLayout.touchTarget,
          ),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
              decoration: BoxDecoration(
                color: AppColors.black.withValues(alpha: 0.38),
                borderRadius: BorderRadius.circular(AppRadius.pill),
                border: Border.all(
                  color: AppColors.white.withValues(alpha: 0.16),
                  width: 0.7,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: AppTextSize.label,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: AppIconSize.caption,
                    color: AppColors.white70,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAnchorAvatar(LiveRoom room) {
    Widget fallback() => const ColoredBox(
      color: AppColors.white12,
      child: Icon(Icons.person_rounded, color: AppColors.white70, size: 22),
    );
    return Container(
      width: 40,
      height: 40,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.black.withValues(alpha: 0.25),
        border: Border.all(
          color: AppColors.livePink.withValues(alpha: 0.9),
          width: 1.4,
        ),
      ),
      child: ClipOval(
        child: room.avatar.isEmpty
            ? fallback()
            : Image.network(
                room.avatar,
                fit: BoxFit.cover,
                headers: _liveImageHeaders(room.platform),
                errorBuilder: (_, _, _) => fallback(),
              ),
      ),
    );
  }

  void _toggleDanmaku() {
    setState(() => _danmakuVisible = !_danmakuVisible);
    if (!_danmakuVisible || !mounted) return;
    if (widget.room.isDouyin) {
      unawaited(_pollDouyinDanmaku());
    } else if (widget.room.platform == 'bilibili') {
      unawaited(_pollDanmaku());
    } else if (widget.room.platform == 'huya' && _huyaSocket == null) {
      unawaited(_startHuyaDanmaku());
    }
  }

  Widget _buildTopBar(LiveRoom room, {required bool fullscreen}) {
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: fullscreen
                        ? () => unawaited(_exitFullscreen())
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.arrow_back,
                      color: AppColors.white,
                      shadows: [Shadow(blurRadius: 6)],
                    ),
                  ),
                  _buildAnchorAvatar(room),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                room.anchor.isEmpty ? '主播' : room.anchor,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.white,
                                  fontSize: AppTextSize.body,
                                  fontWeight: FontWeight.w700,
                                  shadows: [
                                    Shadow(
                                      blurRadius: 6,
                                      color: AppColors.black54,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            PlatformBadge(
                              platform: room.platform,
                              compact: true,
                            ),
                          ],
                        ),
                        const SizedBox(height: 1),
                        Text(
                          room.title.isEmpty ? '直播间' : room.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.white70,
                            fontSize: AppTextSize.caption,
                            shadows: [
                              Shadow(blurRadius: 5, color: AppColors.black54),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: fullscreen ? '退出全屏' : '全屏',
                    onPressed: () => unawaited(_toggleFullscreen()),
                    icon: Icon(
                      fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      color: AppColors.white,
                      shadows: const [Shadow(blurRadius: 6)],
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 2, right: 2),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.black.withValues(alpha: 0.38),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Text(
                        '${_formatLiveCount(room.online)} 人看过',
                        style: const TextStyle(
                          color: AppColors.white70,
                          fontSize: AppTextSize.label,
                        ),
                      ),
                    ),
                    const Spacer(),
                    _buildDanmakuSwitch(),
                    const SizedBox(width: 8),
                    _buildQualityChip(room),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDanmakuSwitch() {
    return Semantics(
      toggled: _danmakuVisible,
      label: '弹幕开关',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleDanmaku,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
          decoration: BoxDecoration(
            color: AppColors.black.withValues(alpha: 0.38),
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: _danmakuVisible
                  ? AppColors.livePink.withValues(alpha: 0.55)
                  : AppColors.white.withValues(alpha: 0.14),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _danmakuVisible
                    ? Icons.subtitles_rounded
                    : Icons.subtitles_off_rounded,
                size: 14,
                color: _danmakuVisible ? AppColors.white : AppColors.white54,
              ),
              const SizedBox(width: 4),
              Text(
                '弹幕',
                style: TextStyle(
                  color: _danmakuVisible ? AppColors.white : AppColors.white54,
                  fontSize: AppTextSize.label,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 26,
                height: 14,
                decoration: BoxDecoration(
                  color: _danmakuVisible
                      ? AppColors.liveBadgeRed
                      : AppColors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                alignment: _danmakuVisible
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                padding: const EdgeInsets.all(2),
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(
                    color: AppColors.white,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChatOverlay() {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.transparent,
            AppColors.black.withValues(alpha: 0.22),
            AppColors.black.withValues(alpha: 0.62),
          ],
          stops: const [0, 0.25, 1],
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 13,
                  decoration: BoxDecoration(
                    color: AppColors.livePink,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 7),
                const Text(
                  '直播弹幕',
                  style: TextStyle(
                    color: AppColors.white70,
                    fontSize: AppTextSize.label,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 7),
                ValueListenableBuilder<int>(
                  valueListenable: _chatRevision,
                  builder: (context, _, _) => Text(
                    _danmakuVisible ? '${_chat.length} 条' : '已关闭',
                    style: const TextStyle(
                      color: AppColors.white38,
                      fontSize: AppTextSize.caption,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _danmakuVisible
                ? ValueListenableBuilder<int>(
                    valueListenable: _chatRevision,
                    builder: (context, _, _) => _buildChatList(),
                  )
                : _buildDanmakuOff(),
          ),
          _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildDanmakuOff() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.subtitles_off_rounded,
            color: AppColors.white38,
            size: 30,
          ),
          const SizedBox(height: 8),
          const Text(
            '弹幕已关闭',
            style: TextStyle(
              color: AppColors.white70,
              fontSize: AppTextSize.label,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '点击顶部「弹幕」开关重新开启',
            style: TextStyle(
              color: AppColors.white.withValues(alpha: 0.38),
              fontSize: AppTextSize.caption,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatList() {
    if (_chat.isEmpty) {
      var hint = '还没有弹幕，发一条试试';
      if (widget.room.platform == 'bilibili' && !BilibiliSession.isLoggedIn) {
        hint = '登录 B 站后查看弹幕';
      } else if (widget.room.isDouyin && !DouyinSession.isLoggedIn) {
        hint = '登录抖音后查看弹幕';
      } else if (widget.room.platform == 'douyu' ||
          widget.room.platform == 'huya') {
        hint = '还没有弹幕';
      }
      return Center(
        child: Text(
          hint,
          style: const TextStyle(
            color: AppColors.white38,
            fontSize: AppTextSize.label,
          ),
        ),
      );
    }
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      itemCount: _chat.length,
      itemBuilder: (context, index) {
        final line = _chat[_chat.length - 1 - index];
        return _LiveChatRow(
          line: line,
          emojiRegistry: line.platform == 'douyin'
              ? _douyinLiveEmojis
              : (line.platform == 'bilibili'
                    ? _biliLiveEmojis
                    : (line.platform == 'douyu' ? _douyuLiveEmojis : null)),
          onNicknameTap:
              line.isSelf || line.platform == 'douyu' || line.platform == 'huya'
              ? null
              : () => _openLiveChatProfile(line),
        );
      },
    );
  }

  Widget _buildInputBar() {
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_notice != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.black.withValues(alpha: 0.58),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(
                  color: AppColors.white.withValues(alpha: 0.08),
                ),
              ),
              child: Text(
                _notice!,
                style: const TextStyle(
                  color: AppColors.white70,
                  fontSize: AppTextSize.label,
                ),
              ),
            ),
          Container(
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
            decoration: BoxDecoration(
              color: AppColors.black.withValues(alpha: 0.52),
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(
                color: AppColors.white.withValues(alpha: 0.13),
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.black.withValues(alpha: 0.28),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: AppTextSize.body,
                    ),
                    cursorColor: AppColors.livePink,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      hintText: '发一条友善的弹幕…',
                      hintStyle: TextStyle(
                        color: AppColors.white.withValues(alpha: 0.42),
                        fontSize: AppTextSize.body,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _input,
                  builder: (context, value, _) {
                    final canSend = !_sending && value.text.trim().isNotEmpty;
                    return Semantics(
                      button: true,
                      label: '发送弹幕',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: canSend ? _send : null,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: canSend
                                ? const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      AppColors.liveBadgeRed,
                                      AppColors.livePink,
                                    ],
                                  )
                                : null,
                            color: canSend
                                ? null
                                : AppColors.white.withValues(alpha: 0.12),
                          ),
                          alignment: Alignment.center,
                          child: _sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.white,
                                  ),
                                )
                              : Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 20,
                                  color: canSend
                                      ? AppColors.white
                                      : AppColors.white.withValues(alpha: 0.35),
                                ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveChatLine {
  const _LiveChatLine({
    required this.id,
    required this.platform,
    required this.nickname,
    required this.text,
    required this.uid,
    required this.secUid,
    required this.avatar,
    required this.color,
    this.isSelf = false,
  });

  final String id;
  final String platform;
  final String nickname;
  final String text;
  final String uid;
  final String secUid;
  final String avatar;
  final Color color;
  final bool isSelf;
}

class _LiveChatRow extends StatefulWidget {
  const _LiveChatRow({
    required this.line,
    this.emojiRegistry,
    this.onNicknameTap,
  });

  final _LiveChatLine line;
  final LiveEmojiRegistry? emojiRegistry;
  final VoidCallback? onNicknameTap;

  @override
  State<_LiveChatRow> createState() => _LiveChatRowState();
}

class _LiveChatRowState extends State<_LiveChatRow> {
  TapGestureRecognizer? _nicknameTap;

  @override
  void initState() {
    super.initState();
    _syncTap();
  }

  @override
  void didUpdateWidget(covariant _LiveChatRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onNicknameTap != widget.onNicknameTap) _syncTap();
  }

  void _syncTap() {
    _nicknameTap?.dispose();
    final onTap = widget.onNicknameTap;
    _nicknameTap = onTap == null
        ? null
        : (TapGestureRecognizer()..onTap = onTap);
  }

  @override
  void dispose() {
    _nicknameTap?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final nicknameColor = line.isSelf
        ? line.color
        : line.color == AppColors.white
        ? (line.platform == 'douyin'
              ? AppColors.livePink
              : AppColors.livePaleBlue)
        : line.color;
    final contentStyle = TextStyle(
      color: line.color,
      fontSize: AppTextSize.body,
      height: 1.35,
    );
    final nicknameStyle = TextStyle(
      color: nicknameColor,
      fontSize: AppTextSize.body,
      fontWeight: FontWeight.w700,
      height: 1.35,
    );
    final nickname = line.nickname.trim().isEmpty ? '用户' : line.nickname.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2.5, 12, 2.5),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.86,
          ),
          child: IntrinsicWidth(
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 5, 10, 5),
              decoration: BoxDecoration(
                color: AppColors.black.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(
                  color: AppColors.white.withValues(alpha: 0.06),
                  width: 0.6,
                ),
              ),
              child: LiveEmojiText(
                text: line.text,
                style: contentStyle,
                registry: widget.emojiRegistry,
                leading: [
                  TextSpan(
                    text: '$nickname：',
                    style: nicknameStyle,
                    recognizer: _nicknameTap,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final Map<String, ui.Image> _liveEmojiImageCache = {};
final Set<String> _liveEmojiImageLoading = {};

String _liveEmojiImageKey(LiveEmoji emoji) =>
    emoji.asset ?? emoji.url ?? emoji.key;

void _ensureLiveEmojiImage(LiveEmoji emoji, VoidCallback onLoaded) {
  final key = _liveEmojiImageKey(emoji);
  if (_liveEmojiImageCache.containsKey(key) ||
      _liveEmojiImageLoading.contains(key)) {
    return;
  }
  _liveEmojiImageLoading.add(key);
  unawaited(
    LiveEmojiCache.image(emoji).then((image) {
      _liveEmojiImageLoading.remove(key);
      if (image == null) return;
      _liveEmojiImageCache[key] = image;
      onLoaded();
    }),
  );
}

class _DanmakuRun {
  _DanmakuRun.text({
    required this.outline,
    required this.fill,
    required this.width,
    required this.height,
  }) : emoji = null,
       fallbackOutline = null,
       fallbackFill = null;

  _DanmakuRun.emoji({
    required this.emoji,
    required this.fallbackOutline,
    required this.fallbackFill,
    required this.width,
    required this.height,
  }) : outline = null,
       fill = null;

  final TextPainter? outline;
  final TextPainter? fill;
  final TextPainter? fallbackOutline;
  final TextPainter? fallbackFill;
  final LiveEmoji? emoji;
  final double width;
  final double height;

  void dispose() {
    outline?.dispose();
    fill?.dispose();
    fallbackOutline?.dispose();
    fallbackFill?.dispose();
  }
}

class _LiveDanmaku {
  _LiveDanmaku({
    required this.lane,
    required this.startMs,
    required this.endMs,
    required this.speed,
    required this.textWidth,
    required this.height,
    required this.runs,
  });

  final int lane;
  final double startMs;
  final double endMs;
  final double speed;
  final double textWidth;
  final double height;
  final List<_DanmakuRun> runs;

  void dispose() {
    for (final run in runs) {
      run.dispose();
    }
  }
}

class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter({
    required this.items,
    required this.clock,
    required this.width,
    required this.laneHeight,
    super.repaint,
  });

  final List<_LiveDanmaku> items;
  final Stopwatch clock;
  final double width;
  final double laneHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock.elapsedMilliseconds.toDouble();
    final clip = Offset.zero & size;
    canvas.save();
    canvas.clipRect(clip);
    for (final item in items) {
      final elapsed = (now - item.startMs) / 1000.0;
      if (elapsed < 0) continue;
      final x = width - item.speed * elapsed;
      if (x > size.width || x + item.textWidth < 0) continue;
      final top = item.lane * laneHeight + (laneHeight - item.height) / 2;
      var cursor = x;
      for (final run in item.runs) {
        final emoji = run.emoji;
        if (emoji != null) {
          final image = _liveEmojiImageCache[_liveEmojiImageKey(emoji)];
          if (image != null) {
            final paint = Paint()..filterQuality = FilterQuality.low;
            canvas.drawImageRect(
              image,
              Rect.fromLTWH(
                0,
                0,
                image.width.toDouble(),
                image.height.toDouble(),
              ),
              Rect.fromLTWH(cursor, top, run.width, run.height),
              paint,
            );
          } else {
            run.fallbackOutline?.paint(canvas, Offset(cursor, top));
            run.fallbackFill?.paint(canvas, Offset(cursor, top));
          }
        } else {
          run.outline?.paint(canvas, Offset(cursor, top));
          run.fill?.paint(canvas, Offset(cursor, top));
        }
        cursor += run.width;
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) => false;
}

class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({super.key, this.registry});

  final LiveEmojiRegistry? registry;

  @override
  State<DanmakuOverlay> createState() => DanmakuOverlayState();
}

/// Draws all live danmaku with one ticker + one CustomPainter.
///
/// Compared with one AnimationController per message this avoids dozens of
/// animated widgets/rebuilds, stops completely when there is nothing to draw,
/// measures each message once and schedules lanes without overlap.
class DanmakuOverlayState extends State<DanmakuOverlay>
    with SingleTickerProviderStateMixin {
  static const _maxActive = 16;
  // Re-reads the user setting each tick so changes apply without rebuilding
  // the live page. Default is 30fps.
  int get _frameIntervalMs =>
      (1000 / AppSettings.danmakuFps.value).round().clamp(16, 100);

  final _items = <_LiveDanmaku>[];
  final _repaint = ValueNotifier<int>(0);
  final _clock = Stopwatch();
  late final Ticker _ticker;
  double _width = 0;
  double _height = 0;
  double _laneHeight = 28;
  int _lanes = 1;
  List<double> _laneFreeAt = [0];
  int _lastPaintMs = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..stop();
  }

  void _reset({bool notify = true}) {
    _ticker.stop();
    _clock
      ..stop()
      ..reset();
    for (final item in _items) {
      item.dispose();
    }
    _items.clear();
    _laneFreeAt = List<double>.filled(_lanes, 0);
    _lastPaintMs = 0;
    if (notify) _repaint.value++;
  }

  void _onTick(Duration _) {
    if (_items.isEmpty) {
      _reset();
      return;
    }
    final now = _clock.elapsedMilliseconds;
    final expired = <_LiveDanmaku>[];
    _items.removeWhere((item) {
      if (now >= item.endMs) {
        expired.add(item);
        return true;
      }
      return false;
    });
    for (final item in expired) {
      item.dispose();
    }
    if (_items.isEmpty) {
      _reset();
      return;
    }
    if (now - _lastPaintMs >= _frameIntervalMs) {
      _lastPaintMs = now;
      _repaint.value++;
    }
  }

  void _updateSize(double width, double height) {
    if ((width - _width).abs() < 0.5 && (height - _height).abs() < 0.5) {
      return;
    }
    _width = width;
    _height = height;
    _laneHeight = width >= 600 ? 30 : 27;
    _lanes = math.max(1, math.min(6, (height / _laneHeight).floor()));
    _reset(notify: false);
  }

  void add(
    String text, {
    Color color = AppColors.white,
    String platform = 'bilibili',
  }) {
    if (!mounted || text.trim().isEmpty) return;
    if (_width <= 0 || _height <= 0) return;
    if (_items.length >= _maxActive) return;
    if (_items.isEmpty) {
      _clock
        ..reset()
        ..start();
      _laneFreeAt = List<double>.filled(_lanes, 0);
      _lastPaintMs = 0;
      if (!_ticker.isActive) _ticker.start();
    }
    final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final fontSize = _width >= 600 ? 16.0 : 14.0;
    final baseStyle = TextStyle(
      fontSize: fontSize,
      fontWeight: platform == 'douyin' ? FontWeight.w600 : FontWeight.w700,
      height: 1.15,
    );
    final maxWidth = _width * 0.82;
    TextPainter outlinePainter(String value) => TextPainter(
      text: TextSpan(
        text: value,
        style: baseStyle.copyWith(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..color = AppColors.black.withValues(alpha: 0.88),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    TextPainter fillPainter(String value) => TextPainter(
      text: TextSpan(
        text: value,
        style: baseStyle.copyWith(color: color),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    final registry = widget.registry;
    final spans = registry?.spans(normalized) ?? [LiveEmojiSpan(normalized)];
    final runs = <_DanmakuRun>[];
    var totalWidth = 0.0;
    var maxHeight = 0.0;
    for (final span in spans) {
      final emoji = span.emoji;
      if (emoji == null) {
        if (span.text.isEmpty) continue;
        final outline = outlinePainter(span.text);
        final fill = fillPainter(span.text);
        final width = math.max(outline.width, fill.width);
        final height = math.max(outline.height, fill.height);
        runs.add(
          _DanmakuRun.text(
            outline: outline,
            fill: fill,
            width: width,
            height: height,
          ),
        );
        totalWidth += width;
        maxHeight = math.max(maxHeight, height);
      } else {
        final fallback = span.text.isEmpty ? emoji.key : span.text;
        final fallbackOutline = TextPainter(
          text: TextSpan(
            text: fallback,
            style: baseStyle.copyWith(
              fontSize: AppTextSize.label,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.8
                ..color = AppColors.black.withValues(alpha: 0.88),
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: emoji.width);
        final fallbackFill = TextPainter(
          text: TextSpan(
            text: fallback,
            style: baseStyle.copyWith(
              fontSize: AppTextSize.label,
              color: color,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: emoji.width);
        _ensureLiveEmojiImage(emoji, () {
          if (mounted) _repaint.value++;
        });
        runs.add(
          _DanmakuRun.emoji(
            emoji: emoji,
            fallbackOutline: fallbackOutline,
            fallbackFill: fallbackFill,
            width: emoji.width,
            height: emoji.height,
          ),
        );
        totalWidth += emoji.width;
        maxHeight = math.max(maxHeight, emoji.height);
      }
    }
    if (totalWidth <= 0 || runs.isEmpty) {
      for (final run in runs) {
        run.dispose();
      }
      return;
    }
    final now = _clock.elapsedMilliseconds.toDouble();
    var lane = -1;
    for (var i = 0; i < _laneFreeAt.length; i++) {
      if (_laneFreeAt[i] <= now) {
        lane = i;
        break;
      }
    }
    if (lane < 0) {
      for (final run in runs) {
        run.dispose();
      }
      return;
    }
    final speed = math.max(60.0, _width / 9.0);
    final laneGap = 26.0;
    _laneFreeAt[lane] = now + ((totalWidth + laneGap) / speed) * 1000.0;
    _items.add(
      _LiveDanmaku(
        lane: lane,
        startMs: now,
        endMs: now + ((_width + totalWidth) / speed) * 1000.0,
        speed: speed,
        textWidth: totalWidth,
        height: maxHeight,
        runs: runs,
      ),
    );
    _repaint.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.stop();
    _repaint.dispose();
    for (final item in _items) {
      item.dispose();
    }
    _items.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _updateSize(constraints.maxWidth, constraints.maxHeight);
        return RepaintBoundary(
          child: CustomPaint(
            painter: _DanmakuPainter(
              items: _items,
              clock: _clock,
              width: _width,
              laneHeight: _laneHeight,
              repaint: _repaint,
            ),
            child: const SizedBox.expand(),
          ),
        );
      },
    );
  }
}
