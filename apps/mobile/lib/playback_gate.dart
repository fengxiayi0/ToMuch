import 'dart:async';

import 'package:flutter/foundation.dart';

/// Douyin/TikTok fast-swipe network gate.
///
/// The first frame of the active page always wins. After that, URL warm-up,
/// short-video byte prefetches and a three-page pre-render window are allowed.
/// The current buffer gate is intentionally off for the fast-swipe profile.
/// Navigation bumps the generation so queued low-priority work from the old
/// page is cancelled.
abstract final class PlaybackGate {
  static const Duration bufferTarget = Duration.zero;
  static const Duration firstFrameFallback = Duration(seconds: 15);

  static int generation = 0;
  static bool _healthy = false;
  static bool _fallback = false;
  static bool _firstFrame = false;
  static bool _lane1Ready = false;
  static bool _lane2Ready = false;
  static Timer? _fallbackTimer;
  static final List<Completer<bool>> _waiters = <Completer<bool>>[];

  static bool get allowed => _healthy || _fallback;

  static void onNavigation() {
    generation++;
    _healthy = false;
    _fallback = false;
    _firstFrame = false;
    _lane1Ready = false;
    _lane2Ready = false;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    final pending = List<Completer<bool>>.of(_waiters);
    _waiters.clear();
    for (final waiter in pending) {
      if (!waiter.isCompleted) waiter.complete(false);
    }
  }

  /// PreloadRank: 1 = immediate next, 2 = second next, >=3 = byte-only
  /// prefetch. A nearer page always gets the bandwidth first; a slow page has
  /// a bounded head start so the pipeline cannot deadlock.
  static void notePrepared(int rank) {
    if (rank <= 1) _lane1Ready = true;
    if (rank <= 2) _lane2Ready = true;
  }

  static Future<bool> waitForRank(int rank, int token) async {
    if (token != generation) return false;
    if (rank <= 1) return true;
    final targetLane2 = rank >= 3;
    final timeout = targetLane2
        ? const Duration(milliseconds: 6000)
        : const Duration(milliseconds: 5000);
    final watch = Stopwatch()..start();
    while (token == generation) {
      if (targetLane2 ? _lane2Ready : _lane1Ready) return true;
      if (watch.elapsed >= timeout) return true;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return false;
  }

  static void markFirstFrame() {
    if (_firstFrame) return;
    _firstFrame = true;
    _healthy = true;
    _notifyWaiters();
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
