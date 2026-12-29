import 'dart:io';

import 'package:video_player/video_player.dart';

/// Android can use its native ExoPlayer output through a platform view.
/// Pass --dart-define=ANDROID_PLATFORM_VIEW=false to return to the Flutter
/// external-texture path for diagnosis.
const bool _androidPlatformViewSetting = bool.fromEnvironment(
  'ANDROID_PLATFORM_VIEW',
  defaultValue: true,
);

/// HAP feed uses HCPP platform view with the wrapper touch-block patch
/// (see scripts/ohos_hcpp_touch_block.patch), which keeps tap/double/long-press
/// gestures in Flutter while removing external-texture buffer polling. Live
/// stays on texture until aspect metadata is available before prepare.
const bool _ohosLiveNativeSetting = bool.fromEnvironment(
  'OHOS_LIVE_NATIVE',
  defaultValue: false,
);

final bool _androidNativeSurface =
    Platform.isAndroid && _androidPlatformViewSetting;

/// Capabilities shared by feed and live pages. Pages should branch on these
/// policy fields instead of checking Platform.isAndroid directly.
class VideoRenderPolicy {
  const VideoRenderPolicy({
    required this.useNativeSurface,
    required this.needsRawPageSwipes,
  });

  /// Android attaches the existing ExoPlayer to a native PlayerView.
  final bool useNativeSurface;

  /// Legacy escape hatch for native surfaces that consume PageView drags.
  /// AndroidVideoSurface now wraps PlayerView in IgnorePointer, so the normal
  /// PageView gesture owns vertical drags and follows the finger.
  final bool needsRawPageSwipes;
}

final VideoRenderPolicy videoRenderPolicy = VideoRenderPolicy(
  useNativeSurface: _androidNativeSurface,
  needsRawPageSwipes: false,
);

/// Live controller view type. Android attaches the texture controller to
/// PlayerView separately. HAP defaults to texture; platformView is experimental
/// and currently reports size 0 before prepare, which stretches the live layout.
final VideoViewType liveVideoViewType =
    Platform.operatingSystem == 'ohos' && _ohosLiveNativeSetting
    ? VideoViewType.platformView
    : VideoViewType.textureView;

/// Android keeps the texture controller and swaps output to its native
/// surface. HarmonyOS feed uses HCPP now that the wrapper touch-block patch
/// restores Flutter long-press/double-tap gestures (see
/// scripts/ohos_hcpp_touch_block.patch) and removes feed external textures.
/// Live stays on texture because its platformView still reports 0x0 size and
/// the controller falls back to 1:1 before AVPlayer is prepared.
const bool _ohosFeedTextureSetting = bool.fromEnvironment(
  'OHOS_FEED_TEXTURE',
  defaultValue: true,
);

/// HAP feed now uses the same texture path as live. The platform-view +
/// preloaded dummy-surface path was dropping first frames when a prepared
/// player was switched to the real XComponent. A single surface type avoids
/// that cross-surface switch entirely. Android keeps its native PlayerView.
final VideoViewType feedVideoViewType =
    Platform.operatingSystem == 'ohos' && _ohosFeedTextureSetting
    ? VideoViewType.textureView
    : VideoViewType.platformView;

final VideoViewType preferredVideoViewType = VideoViewType.textureView;
