import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Tracks the top full-screen [PageRoute] on the root navigator.
///
/// A plain [RouteObserver<PageRoute>] does not notify the feed when a search
/// page is pushed on top of a modal bottom sheet: the previous route at the
/// push point is the modal, not the feed page. Keeping the page-route stack
/// here lets the feed pause even when the page was opened from the quick
/// panel (a modal), while still ignoring ordinary bottom sheets and dialogs.
class AppPageRouteTracker extends NavigatorObserver {
  final List<PageRoute<dynamic>> _pages = <PageRoute<dynamic>>[];
  final ValueNotifier<PageRoute<dynamic>?> top = ValueNotifier(null);

  void _sync() {
    top.value = _pages.isEmpty ? null : _pages.last;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute<dynamic>) {
      _pages.add(route);
      _sync();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute<dynamic> && _pages.remove(route)) {
      _sync();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute<dynamic> && _pages.remove(route)) {
      _sync();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute is PageRoute<dynamic> ? _pages.indexOf(oldRoute) : -1;
    if (index >= 0) {
      if (newRoute is PageRoute<dynamic>) {
        _pages[index] = newRoute;
      } else {
        _pages.removeAt(index);
      }
      _sync();
    } else if (newRoute is PageRoute<dynamic>) {
      _pages.add(newRoute);
      _sync();
    }
  }
}

final AppPageRouteTracker appPageRouteTracker = AppPageRouteTracker();
