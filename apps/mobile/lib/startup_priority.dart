import 'dart:async';

/// Gives the active cold-start video the network/CPU budget before background
/// byte prefetching starts. Without this, the first screen often competes with
/// several 3 MiB range downloads and its spinner lasts noticeably longer.
abstract final class StartupPriority {
  static final Completer<void> _firstFrame = Completer<void>();

  static Future<void> waitForFirstFrame() {
    return _firstFrame.future.timeout(
      const Duration(milliseconds: 6000),
      onTimeout: () {},
    );
  }

  static void markFirstFrameReady() {
    if (!_firstFrame.isCompleted) _firstFrame.complete();
  }
}
