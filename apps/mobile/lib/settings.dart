import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// App-wide preferences. Kept in a tiny JSON file so source/quality survive a
/// relaunch and do not depend on any platform settings plugin.
class AppSettings {
  static const _fileName = 'archipelago_settings.json';
  static const defaultSource = 'mix';
  static const defaultQuality = '720p';
  static const defaultPreloadCount = 3;
  static const maxPreloadCount = 6;
  static const defaultPlaybackSpeed = 1.0;
  static const defaultDanmakuFps = 30;
  static const defaultAutoplayNext = true;
  static const defaultMixBiliRatio = 0.5;
  static const defaultGuestMode = false;
  static const defaultLastTab = 0;
  static const maxTabIndex = 4;
  static const defaultHomeFollowing = false;
  static const defaultFollowingMutualOnly = false;
  static const defaultDouyinOrientation = 'portrait';
  static const sourceValues = {'mix', 'douyin', 'bilibili'};
  static const qualityValues = {'auto', '480p', '720p', '1080p'};
  static const douyinOrientationValues = {'portrait', 'all', 'landscape'};
  static const speedValues = [0.75, 1.0, 1.25, 1.5, 2.0];
  static const danmakuFpsValues = [20, 30, 60];

  static final ValueNotifier<String> source = ValueNotifier(defaultSource);
  static final ValueNotifier<String> quality = ValueNotifier(defaultQuality);
  static final ValueNotifier<int> preloadCount = ValueNotifier(
    defaultPreloadCount,
  );
  static final ValueNotifier<double> playbackSpeed = ValueNotifier(
    defaultPlaybackSpeed,
  );
  static final ValueNotifier<int> danmakuFps = ValueNotifier(defaultDanmakuFps);
  static final ValueNotifier<bool> autoplayNext = ValueNotifier(
    defaultAutoplayNext,
  );
  static final ValueNotifier<double> mixBiliRatio = ValueNotifier(
    defaultMixBiliRatio,
  );
  static final ValueNotifier<bool> guestMode = ValueNotifier(defaultGuestMode);
  static final ValueNotifier<int> lastTab = ValueNotifier(defaultLastTab);
  static final ValueNotifier<bool> homeFollowing = ValueNotifier(
    defaultHomeFollowing,
  );
  static final ValueNotifier<bool> followingMutualOnly = ValueNotifier(
    defaultFollowingMutualOnly,
  );
  static final ValueNotifier<String> douyinOrientation = ValueNotifier(
    defaultDouyinOrientation,
  );
  static final ValueNotifier<List<String>> searchHistory = ValueNotifier(
    const <String>[],
  );
  static const int maxSearchHistory = 10;

  static Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      final savedSource = decoded['source']?.toString() ?? '';
      final savedQuality = decoded['quality']?.toString() ?? '';
      if (sourceValues.contains(savedSource)) source.value = savedSource;
      if (qualityValues.contains(savedQuality)) quality.value = savedQuality;
      final savedSpeed = decoded['playbackSpeed'];
      final parsedSpeed = savedSpeed is num
          ? savedSpeed.toDouble()
          : double.tryParse('${savedSpeed ?? ''}');
      if (parsedSpeed != null &&
          speedValues.any((value) => (value - parsedSpeed).abs() < 0.001)) {
        playbackSpeed.value = parsedSpeed;
      }
      final savedDanmakuFps = decoded['danmakuFps'];
      final parsedDanmakuFps = savedDanmakuFps is num
          ? savedDanmakuFps.toInt()
          : int.tryParse('${savedDanmakuFps ?? ''}');
      if (parsedDanmakuFps != null &&
          danmakuFpsValues.contains(parsedDanmakuFps)) {
        danmakuFps.value = parsedDanmakuFps;
      }
      final savedAutoplay = decoded['autoplayNext'];
      if (savedAutoplay is bool) autoplayNext.value = savedAutoplay;
      final savedRatio = decoded['mixBiliRatio'];
      if (savedRatio is num) {
        mixBiliRatio.value = savedRatio.toDouble().clamp(0.0, 1.0);
      }
      final savedGuestMode = decoded['guestMode'];
      if (savedGuestMode is bool) guestMode.value = savedGuestMode;
      final savedLastTab = decoded['lastTab'];
      final parsedLastTab = savedLastTab is num
          ? savedLastTab.toInt()
          : int.tryParse('${savedLastTab ?? ''}');
      if (parsedLastTab != null &&
          parsedLastTab >= 0 &&
          parsedLastTab <= maxTabIndex) {
        lastTab.value = parsedLastTab;
      }
      final savedHomeFollowing = decoded['homeFollowing'];
      if (savedHomeFollowing is bool) homeFollowing.value = savedHomeFollowing;
      final savedFollowingMutualOnly = decoded['followingMutualOnly'];
      if (savedFollowingMutualOnly is bool) {
        followingMutualOnly.value = savedFollowingMutualOnly;
      }
      final savedDouyinOrientation =
          decoded['douyinOrientation']?.toString() ?? '';
      if (douyinOrientationValues.contains(savedDouyinOrientation)) {
        douyinOrientation.value = savedDouyinOrientation;
      }
      final savedSearches = decoded['searchHistory'];
      if (savedSearches is List) {
        searchHistory.value = savedSearches
            .map((value) => '$value'.trim())
            .where((value) => value.isNotEmpty)
            .take(maxSearchHistory)
            .toList(growable: false);
      }
      final savedPreload = decoded['preloadCount'];
      if (savedPreload is num) {
        preloadCount.value = savedPreload
            .toInt()
            .clamp(0, maxPreloadCount)
            .toInt();
      } else if (savedPreload is String) {
        final parsed = int.tryParse(savedPreload);
        if (parsed != null) {
          preloadCount.value = parsed.clamp(0, maxPreloadCount).toInt();
        }
      }
    } catch (_) {
      // Fall back to the documented defaults.
    }
  }

  static Future<void> _save() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      await file.writeAsString(
        jsonEncode({
          'source': source.value,
          'quality': quality.value,
          'preloadCount': preloadCount.value,
          'playbackSpeed': playbackSpeed.value,
          'danmakuFps': danmakuFps.value,
          'autoplayNext': autoplayNext.value,
          'mixBiliRatio': mixBiliRatio.value,
          'guestMode': guestMode.value,
          'lastTab': lastTab.value,
          'homeFollowing': homeFollowing.value,
          'followingMutualOnly': followingMutualOnly.value,
          'douyinOrientation': douyinOrientation.value,
          'searchHistory': searchHistory.value,
        }),
      );
    } catch (_) {
      // Preferences are best-effort; the defaults still work.
    }
  }

  static void setLastTab(int index) {
    if (index < 0 || index > maxTabIndex || lastTab.value == index) return;
    lastTab.value = index;
    unawaited(_save());
  }

  static void setHomeFollowing(bool value) {
    if (homeFollowing.value == value) return;
    homeFollowing.value = value;
    unawaited(_save());
  }

  static void setFollowingMutualOnly(bool value) {
    if (followingMutualOnly.value == value) return;
    followingMutualOnly.value = value;
    unawaited(_save());
  }

  static void setDouyinOrientation(String value) {
    if (!douyinOrientationValues.contains(value) ||
        douyinOrientation.value == value) {
      return;
    }
    douyinOrientation.value = value;
    unawaited(_save());
  }

  static void setSource(String value) {
    if (!sourceValues.contains(value) || source.value == value) return;
    source.value = value;
    unawaited(_save());
  }

  static void setQuality(String value) {
    if (!qualityValues.contains(value) || quality.value == value) return;
    quality.value = value;
    unawaited(_save());
  }

  static void setPreloadCount(int value) {
    final next = value.clamp(0, maxPreloadCount).toInt();
    if (preloadCount.value == next) return;
    preloadCount.value = next;
    unawaited(_save());
  }

  static void setPlaybackSpeed(double value) {
    var next = value;
    if (!speedValues.any((item) => (item - value).abs() < 0.001)) {
      next = defaultPlaybackSpeed;
    }
    if ((playbackSpeed.value - next).abs() < 0.001) return;
    playbackSpeed.value = next;
    unawaited(_save());
  }

  static void setDanmakuFps(int value) {
    if (!danmakuFpsValues.contains(value) || danmakuFps.value == value) return;
    danmakuFps.value = value;
    unawaited(_save());
  }

  static void setAutoplayNext(bool value) {
    if (autoplayNext.value == value) return;
    autoplayNext.value = value;
    unawaited(_save());
  }

  /// Target share of Bilibili items in the mixed home feed. 0.0 is all Douyin,
  /// 1.0 is all Bilibili. Stored as a 0..1 double.
  static void setMixBiliRatio(double value) {
    final next = value.clamp(0.0, 1.0).toDouble();
    if ((mixBiliRatio.value - next).abs() < 0.0005) return;
    mixBiliRatio.value = next;
    unawaited(_save());
  }

  /// When on, home recommendations are requested with a guest cookie while
  /// interactions (comments, likes, follows) keep the logged-in session.
  static void setGuestMode(bool value) {
    if (guestMode.value == value) return;
    guestMode.value = value;
    unawaited(_save());
  }

  static void rememberSearch(String keyword) {
    final value = keyword.trim();
    if (value.isEmpty) return;
    final next = <String>[
      value,
      ...searchHistory.value.where((item) => item != value),
    ].take(maxSearchHistory).toList(growable: false);
    searchHistory.value = next;
    unawaited(_save());
  }

  static void clearSearchHistory() {
    if (searchHistory.value.isEmpty) return;
    searchHistory.value = const <String>[];
    unawaited(_save());
  }

  /// Bilibili qn value used by the 720p-default player path.
  static int get qualityQn {
    switch (quality.value) {
      case '480p':
        return 32;
      case '1080p':
        return 80;
      default:
        return 64;
    }
  }
}
