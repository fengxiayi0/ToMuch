import 'dart:async';

import 'package:flutter/foundation.dart';

/// Douyin-style short-video network gate.
///
/// Only the active video gets the network during startup and playback. Low
/// priority work (preloading, byte prefetch, feed/comments refresh) waits
/// until the active player has rendered its first frame AND has enough buffer
/// ahead, or the active page has been playing long enough to fall back.
abstract final class PlaybackGate {
  static const Duration bufferTarget = Duration(seconds: 15);
  static const Duration firstFrameFallback = Duration(seconds: 15);

  static int generation = 0;
  static bool _healthy = false;
  static bool _fallback = false;
  static bool _firstFrame = false;
  static Timer? _fallbackTimer;
  static final List<Completer<bool>> _waiters = <Completer<bool>>[];

  static bool get allowed => _healthy || _fallback;

  static void onNavigation() {
    generation++;
    _healthy = false;
    _fallback = false;
    _firstFrame = false;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    final pending = List<Completer<bool>>.of(_waiters);
    _waiters.clear();
    for (final waiter in pending) {
      if (!waiter.isCompleted) waiter.complete(false);
    }
  }

  static void markFirstFrame() {
    if (_firstFrame) return;
    _firstFrame = true;
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer(firstFrameFallback, () {
      _fallback = true;
      _notifyWaiters();
    });
  }

  /// Called by the active ReelView. [bufferAhead] is the current media buffer
  /// ahead of the playhead; [fullyBuffered] means the remaining media is
  /// already buffered.
  static void reportBuffer({
    required Duration bufferAhead,
    required Duration position,
    required Duration duration,
    required bool fullyBuffered,
  }) {
    if (!_firstFrame) return;
    final next = fullyBuffered || bufferAhead >= bufferTarget;
    if (next != _healthy) {
      _healthy = next;
      debugPrint(
        '[gate] ${next ? 'open' : 'pause'} generation=$generation '
        'buffer=${bufferAhead.inMilliseconds}ms pos=${position.inMilliseconds}ms '
        'dur=${duration.inMilliseconds}ms full=$fullyBuffered',
      );
      if (next) _notifyWaiters();
    }
  }

  static Future<bool> waitForAllowed(int token) async {
    if (token != generation) return false;
    if (allowed) return true;
    final completer = Completer<bool>();
    _waiters.add(completer);
    // The active page always either reports buffer or hits the first-frame
    // fallback; this timeout only protects against a page that never loads.
    Timer(const Duration(seconds: 25), () {
      _waiters.remove(completer);
      if (!completer.isCompleted) completer.complete(false);
    });
    return completer.future;
  }

  static void _notifyWaiters() {
    final pending = List<Completer<bool>>.of(_waiters);
    _waiters.clear();
    for (final waiter in pending) {
      if (!waiter.isCompleted) waiter.complete(true);
    }
  }
}
