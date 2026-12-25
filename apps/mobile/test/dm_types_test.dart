import 'package:archipelago/dm_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Bilibili previews use explicit fallbacks for unsupported types', () {
    expect(
      biliDmPreview({'msg_type': 99, 'content': '{"raw":true}'}),
      '该消息暂不支持',
    );
    expect(
      biliDmPreview({
        'msg_type': 14,
        'content': '{"source":"直播","title":"直播标题"}',
      }),
      '[直播] 直播标题',
    );
    expect(
      biliDmPreview({
        'msg_type': 18,
        'content': '{"content":"[{\\"text\\":\\"系统提示\\"}]"}',
      }),
      '系统提示',
    );
    expect(
      biliDmPreview({'msg_type': 7, 'msg_status': 1, 'content': '{}'}),
      '[消息已撤回]',
    );
  });

  testWidgets('Unsupported Bilibili/Douyin messages show a placeholder', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                buildBiliDmMessage(
                  context: context,
                  message: {'msg_type': 99, 'content': '{"x":1}'},
                  mine: false,
                  emojis: const {},
                ),
                buildDouyinDmMessage(
                  context: context,
                  message: {'type': 1001, 'content': null, 'contentRaw': ''},
                  mine: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('该消息暂不支持'), findsNWidgets(1));
    expect(find.text('系统消息'), findsOneWidget);
  });

  testWidgets('Douyin article and voice cards render readable content', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                buildDouyinDmMessage(
                  context: context,
                  message: {
                    'type': 168,
                    'content': {
                      'content_title': '文章标题',
                      'content_name': '作者',
                      'cover_url': '',
                    },
                  },
                  mine: false,
                ),
                buildDouyinDmMessage(
                  context: context,
                  message: {
                    'type': 17,
                    'content': {'duration': 7970},
                  },
                  mine: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('文章标题'), findsOneWidget);
    expect(find.text('语音 8″'), findsOneWidget);
  });

  testWidgets('Douyin system and recalled messages are readable', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                buildDouyinDmMessage(
                  context: context,
                  message: {
                    'type': 1001,
                    'content': {
                      'active_users': [
                        {'nickname': '群主'},
                      ],
                      'passive_users': [
                        {'nickname': '新成员'},
                      ],
                      'locale_resources': [
                        {'lang': 'zh-Hans', 'text': '{1}通过{0}的个人主页加入了群聊'},
                      ],
                    },
                  },
                  mine: false,
                ),
                buildDouyinDmMessage(
                  context: context,
                  message: {
                    'type': 7,
                    'content': {'text': 'Recall Content Hided'},
                    'displayText': 'Recall Content Hided',
                  },
                  mine: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('新成员通过群主的个人主页加入了群聊'), findsOneWidget);
    expect(find.text('消息已撤回'), findsOneWidget);
  });
}
