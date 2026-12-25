import 'dart:io';

import 'package:video_player/video_player.dart';

/// Android can use its native ExoPlayer output through a platform view.
/// Pass --dart-define=ANDROID_PLATFORM_VIEW=false to return to the Flutter
/// external-texture path for diagnosis.
const bool _androidPlatformViewSetting = bool.fromEnvironment(
  'ANDROID_PLATFORM_VIEW',
  defaultValue: true,
);

/// HAP live/feed stay on Flutter texture. PlatformView live sends its
/// `initialized` event before prepare (size 0), so Flutter falls back to
/// aspectRatio=1.0 and live video is stretched; this previously regressed
/// BUG-015. PlatformView feed additionally breaks long-press 2x / settings.
/// Set OHOS_LIVE_NATIVE=true only for live platformView diagnostics.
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

  /// A native surface can take the PageView drag; use raw pointers + animate.
  final bool needsRawPageSwipes;
}

final VideoRenderPolicy videoRenderPolicy = VideoRenderPolicy(
  useNativeSurface: _androidNativeSurface,
  needsRawPageSwipes: _androidNativeSurface,
);

/// Live controller view type. Android attaches the texture controller to
/// PlayerView separately. HAP defaults to texture; platformView is experimental
/// and currently reports size 0 before prepare, which stretches the live layout.
final VideoViewType liveVideoViewType =
    Platform.operatingSystem == 'ohos' && _ohosLiveNativeSetting
    ? VideoViewType.platformView
    : VideoViewType.textureView;

/// Android keeps the texture controller and swaps output to its native
/// surface. HarmonyOS feed/live intentionally stay on texture: platformView
/// feed blocks long-press 2x / center long-press settings, and platformView
/// live reports size 0 before prepare, stretching the aspect ratio.
final VideoViewType feedVideoViewType = VideoViewType.textureView;

final VideoViewType preferredVideoViewType = VideoViewType.textureView;
