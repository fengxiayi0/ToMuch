/// Tracks which feed entries already have a prepared player. The feed uses it
/// to jump over an item whose media is still resolving instead of waiting on a
/// spinner; a skipped item can still be played later when its player is ready.
abstract final class PlaybackReadiness {
  static final Set<String> _ready = <String>{};

  static String _key(String platform, String id) => '$platform:$id';

  static bool isReady(String platform, String id) =>
      _ready.contains(_key(platform, id));

  static void markReady(String platform, String id) {
    _ready.add(_key(platform, id));
  }

  static void markNotReady(String platform, String id) {
    _ready.remove(_key(platform, id));
  }

  static void clear() => _ready.clear();
}
