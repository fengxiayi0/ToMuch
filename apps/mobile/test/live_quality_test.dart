import 'package:archipelago/live.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LiveRoom parses Douyin HLS quality URLs', () {
    final room = LiveRoom.fromMap({
      'platform': 'douyin',
      'room_id': '1',
      'title': 'live',
      'anchor': 'anchor',
      'avatar': '//img.example/avatar.jpg',
      'cover': 'http://img.example/cover.jpg',
      'online': 12,
      'video_url': 'http://pull.example/hd.m3u8',
      'video_urls': {
        'FULL_HD1': 'http://pull.example/full.m3u8',
        'HD1': 'http://pull.example/hd.m3u8',
        'SD1': 'http://pull.example/sd.m3u8',
      },
    });
    expect(room.qualityUrls['FULL_HD1'], 'https://pull.example/full.m3u8');
    expect(room.qualityUrls['HD1'], 'https://pull.example/hd.m3u8');
    expect(room.qualityUrls['SD1'], 'https://pull.example/sd.m3u8');
  });

  test('LiveRoom quality map defaults to empty', () {
    final room = LiveRoom.fromMap({
      'platform': 'bilibili',
      'room_id': '1',
      'title': 'live',
      'anchor': 'anchor',
      'video_url': 'https://pull.example/live.m3u8',
    });
    expect(room.qualityUrls, isEmpty);
  });
}
