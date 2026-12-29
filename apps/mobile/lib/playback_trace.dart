import 'package:flutter/foundation.dart';

/// Structured, sequence-numbered playback diagnostics. Kept in release so a
/// device capture can correlate feed navigation, player acquisition, surface
/// attachment, and actual play/pause state.
abstract final class PlaybackTrace {
  static final Stopwatch _clock = Stopwatch()..start();
  static int _seq = 0;

  static void log(String event, [Map<String, Object?> data = const {}]) {
    final buffer = StringBuffer(
      '[trace ${_clock.elapsedMilliseconds}ms #${_seq++}] $event',
    );
    data.forEach((key, value) {
      buffer.write(' $key=$value');
    });
    debugPrint(buffer.toString());
  }
}
