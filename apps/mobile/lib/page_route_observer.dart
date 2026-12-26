import 'package:flutter/material.dart';

/// Notifies pages when another full-screen page route covers them.
///
/// Unlike [appRouteObserver] this observer intentionally ignores modal
/// bottom sheets and dialogs, so opening playback settings or share sheets
/// does not count as leaving the current video page.
final RouteObserver<PageRoute<dynamic>> pageRouteObserver =
    RouteObserver<PageRoute<dynamic>>();
