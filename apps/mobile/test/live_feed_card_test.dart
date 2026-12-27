import 'dart:async';

import 'package:archipelago/feed.dart';
import 'package:archipelago/live.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  final List<String> calls = <String>[];
  final Map<int, StreamController<VideoEvent>> _streams = {};
  int _nextId = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    calls.add('createWithOptions');
    final id = _nextId++;
    final stream = StreamController<VideoEvent>();
    _streams[id] = stream;
    stream.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: const Size(100, 100),
        duration: const Duration(seconds: 1),
      ),
    );
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _streams[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    calls.add('dispose');
    await _streams.remove(playerId)?.close();
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async {
    calls.add('play');
  }

  @override
  Future<void> pause(int playerId) async {
    calls.add('pause');
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) async {}

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool preventsDisplaySleepDuringVideoPlayback,
  ) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) {
    return const ColoredBox(color: Colors.black);
  }
}

void main() {
  testWidgets('feed live card opens the live room callback', (tester) async {
    final fakeVideo = _FakeVideoPlayerPlatform();
    VideoPlayerPlatform.instance = fakeVideo;
    final speed = PlaybackSpeedController();
    addTearDown(speed.dispose);
    final commentsSignal = ValueNotifier<int>(0);
    addTearDown(commentsSignal.dispose);
    Map<String, dynamic>? opened;
    final entry = ReelEntry(
      platform: 'douyin',
      id: '7723831390829234984',
      aid: 0,
      title: '提前提前',
      authorName: 'Keanu',
      authorAvatar: '',
      authorId: 'sec',
      authorFollowed: true,
      cover: '',
      directVideoUrl: 'https://pull.example/live.m3u8',
      likeCount: 0,
      commentCount: 0,
      shareCount: 0,
      liked: false,
      likeStateKnown: true,
      contentType: 'live',
      liveData: const {
        'platform': 'douyin',
        'room_id': '7723831390829234984',
        'web_rid': '365651615797',
        'title': '提前提前',
        'anchor': 'Keanu',
        'online': 459,
        'video_url': 'https://pull.example/live.m3u8',
        'video_urls': {'HD1': 'https://pull.example/live.m3u8'},
        'orientation': 2,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: ReelView(
            entry: entry,
            active: true,
            speedController: speed,
            commentsCloseSignal: commentsSignal,
            onOpenLive: (data) => opened = data,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(fakeVideo.calls, contains('createWithOptions'));
    expect(fakeVideo.calls, contains('play'));
    expect(find.text('直播中'), findsOneWidget);
    expect(find.textContaining('进入直播间'), findsOneWidget);
    expect(find.textContaining('Keanu'), findsOneWidget);
    await tester.tap(find.textContaining('进入直播间'));
    await tester.pump();
    expect(opened?['room_id'], '7723831390829234984');
    expect(opened?['web_rid'], '365651615797');
    final room = LiveRoom.fromMap(opened!);
    expect(room.platform, 'douyin');
    expect(room.roomId, '7723831390829234984');
    expect(room.webRid, '365651615797');
    expect(room.videoUrl, 'https://pull.example/live.m3u8');
    expect(room.qualityUrls['HD1'], 'https://pull.example/live.m3u8');
  });
}
