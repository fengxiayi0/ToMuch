import 'package:archipelago/app_page_route_tracker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('page route tracker follows pages pushed from a modal sheet', (
    tester,
  ) async {
    final tracker = AppPageRouteTracker();
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: [tracker],
        home: const Scaffold(body: Text('feed')),
      ),
    );
    await tester.pumpAndSettle();
    final feedRoute = tracker.top.value;
    expect(feedRoute, isNotNull);

    // Opening the quick panel (a modal) must not change the tracked page.
    navigatorKey.currentState!.push(
      ModalBottomSheetRoute<void>(
        isScrollControlled: true,
        builder: (_) => const SizedBox(height: 160, child: Text('quick panel')),
      ),
    );
    await tester.pumpAndSettle();
    expect(identical(tracker.top.value, feedRoute), isTrue);

    // Pushing Search from the modal must still be visible to the feed.
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('search')),
      ),
    );
    await tester.pumpAndSettle();
    final searchRoute = tracker.top.value;
    expect(searchRoute, isNotNull);
    expect(identical(searchRoute, feedRoute), isFalse);

    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(identical(tracker.top.value, feedRoute), isTrue);
  });
}
