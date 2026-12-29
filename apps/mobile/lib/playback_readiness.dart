/// Tracks entries whose player has finished prepare (preloaded pages) or has
/// produced its first visible frame (active page). Used only to avoid waiting
/// on the first screen when a nearby preloaded item is already playable.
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
}
