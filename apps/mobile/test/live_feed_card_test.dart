import 'package:archipelago/feed.dart';
import 'package:archipelago/live.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('feed live card opens the live room callback', (tester) async {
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
    expect(find.text('直播中'), findsOneWidget);
    expect(find.textContaining('点击进入直播间'), findsOneWidget);
    expect(find.textContaining('Keanu'), findsOneWidget);
    await tester.tap(find.textContaining('点击进入直播间'));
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
