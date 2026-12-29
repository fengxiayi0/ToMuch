import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

/// A borrowed player from [VideoPlayerPool].
class PooledVideo {
  const PooledVideo({required this.controller, required this.needsInitialize});

  final VideoPlayerController controller;

  /// True for a newly created AVPlayer. A retargeted controller is already
  /// initialized and must not call initialize() again.
  final bool needsInitialize;
}

class _PoolSlot {
  VideoPlayerController? controller;
  String? key;
  bool initialized = false;
  bool inUse = false;
  int lastUsed = 0;
}

/// Global, bounded pool of AVPlayer-backed controllers for vertical feeds.
///
/// The pool keeps a small number of native players/textures alive. When a page
/// needs another source, an idle slot is rebound with replaceDataSource instead
/// of destroying and recreating the decoder. That makes both adjacent swipes
/// and long jumps reuse the same prepared native containers.
class VideoPlayerPool {
  VideoPlayerPool._();

  static final VideoPlayerPool instance = VideoPlayerPool._();

  /// Decode window is at most three pages. A nested feed route (favorites or
  /// search) can keep the underlying route's three paused containers leased,
  /// so keep bounded headroom for both routes and a jump without growing
  /// without limit.
  static const int maxControllers = 8;

  final List<_PoolSlot> _slots = <_PoolSlot>[];
  int _clock = 0;
  int get controllerCount =>
      _slots.where((slot) => slot.controller != null).length;

  Future<PooledVideo> acquire({
    required String key,
    required String url,
    required Map<String, String> headers,
    required VideoViewType viewType,
  }) async {
    _PoolSlot? slot = _slots
        .where((s) => !s.inUse && s.key == key && s.controller != null)
        .firstOrNull;
    if (slot != null && slot.initialized) {
      slot
        ..inUse = true
        ..lastUsed = ++_clock;
      debugPrint('[player-pool] reuse $key');
      return PooledVideo(controller: slot.controller!, needsInitialize: false);
    }

    final free = _slots.where((s) => !s.inUse).toList()
      ..sort((a, b) => a.lastUsed.compareTo(b.lastUsed));
    slot = free.firstOrNull;
    if (slot == null) {
      if (_slots.length >= maxControllers) {
        // All slots are leased. This is rare (a long jump while the old page's
        // children are still disposing); fail clearly rather than growing the
        // decoder count without bound. The caller retries after teardown.
        throw StateError('video player pool exhausted');
      }
      slot = _PoolSlot();
      _slots.add(slot);
    }
    slot
      ..inUse = true
      ..key = key
      ..lastUsed = ++_clock;

    final controller = slot.controller;
    if (controller == null) {
      final created = VideoPlayerController.networkUrl(
        Uri.parse(url),
        httpHeaders: headers,
        viewType: viewType,
      );
      slot
        ..controller = created
        ..initialized = false;
      debugPrint('[player-pool] create $key');
      return PooledVideo(controller: created, needsInitialize: true);
    }

    // Texture players cannot safely replaceDataSource: resetting AVPlayer can
    // drop the external texture surface (INITIALIZED surface=0), and a
    // preloaded Bilibili page then becomes controller_ready but can never
    // render. Recreate the texture player instead; platform-view players keep
    // the faster retarget path.
    if (viewType == VideoViewType.textureView) {
      slot
        ..initialized = false
        ..controller = null;
      unawaited(controller.dispose().catchError((_) {}));
      final created = VideoPlayerController.networkUrl(
        Uri.parse(url),
        httpHeaders: headers,
        viewType: viewType,
      );
      slot
        ..controller = created
        ..key = key
        ..inUse = true;
      debugPrint('[player-pool] recreate-texture $key');
      return PooledVideo(controller: created, needsInitialize: true);
    }

    // Idle native player from another page: keep its AVPlayer/texture and just
    // swap the media source.
    slot.initialized = false;
    try {
      await controller.replaceNetworkDataSource(uri: url, httpHeaders: headers);
      slot.initialized = true;
      debugPrint('[player-pool] retarget $key');
      return PooledVideo(controller: controller, needsInitialize: false);
    } catch (_) {
      // A failed rebind leaves the native player in an unknown state. Do not
      // hand it to another page; discard the slot so the retry creates a
      // fresh player instead of hitting NO_PLAYER/old media.
      _slots.remove(slot);
      slot.inUse = false;
      unawaited(controller.dispose().catchError((_) {}));
      rethrow;
    }
  }

  void markInitialized(VideoPlayerController controller) {
    final slot = _slotFor(controller);
    if (slot != null) slot.initialized = true;
  }

  void release(VideoPlayerController controller) {
    final slot = _slotFor(controller);
    if (slot == null) return;
    if (!slot.initialized || controller.value.hasError) {
      // The page failed while initializing, or the native player entered an
      // error state. Keeping it for retargeting leaves an active page with a
      // dead player; dispose it and let the next acquire create a clean one.
      _slots.remove(slot);
      unawaited(controller.dispose().catchError((_) {}));
      return;
    }
    slot
      ..inUse = false
      ..lastUsed = ++_clock;
    unawaited(controller.pause().catchError((_) {}));
  }

  /// Dispose a controller that can never be reused (for example after a native
  /// fatal error), freeing its slot.
  void discard(VideoPlayerController controller) {
    final slot = _slotFor(controller);
    if (slot == null) return;
    _slots.remove(slot);
    unawaited(controller.dispose().catchError((_) {}));
  }

  _PoolSlot? _slotFor(VideoPlayerController controller) {
    for (final slot in _slots) {
      if (identical(slot.controller, controller)) return slot;
    }
    return null;
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    if (!iterator.moveNext()) return null;
    return iterator.current;
  }
}
