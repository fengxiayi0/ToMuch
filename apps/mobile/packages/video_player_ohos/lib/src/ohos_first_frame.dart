import 'dart:async';

/// Broadcasts native first-frame render notifications keyed by playerId.
///
/// AVPlayer reports `initialized` before the first frame is decoded on the
/// HarmonyOS platform-view path. The native player emits `startRenderFrame`
/// once the first frame is actually sent to the display so the UI can replace
/// the cover without exposing a black frame.
class VideoPlayerOhosFirstFrame {
  static final StreamController<int> _controller =
      StreamController<int>.broadcast();

  static Stream<int> get stream => _controller.stream;

  static void notify(int playerId) {
    if (!_controller.isClosed) _controller.add(playerId);
  }
}
