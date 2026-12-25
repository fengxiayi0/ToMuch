import 'package:archipelago/live.dart';
import 'package:archipelago/live_emoji.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('LiveEmojiText renders an image for a known token', (tester) async {
    final registry = LiveEmojiRegistry.douyin();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveEmojiText(text: '来了 [微笑]', registry: registry),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('DanmakuOverlay paints an emoji run', (tester) async {
    final registry = LiveEmojiRegistry.douyin();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 160,
            child: DanmakuOverlay(registry: registry),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = tester.state<DanmakuOverlayState>(find.byType(DanmakuOverlay));
    state.add('hello [微笑]', platform: 'douyin');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });
}
