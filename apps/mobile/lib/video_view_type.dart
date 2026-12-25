import 'dart:io';

import 'package:video_player/video_player.dart';

/// Android can use its native ExoPlayer output through a platform view.
/// Pass --dart-define=ANDROID_PLATFORM_VIEW=false to return to the Flutter
/// external-texture path for diagnosis.
const bool _androidPlatformViewSetting = bool.fromEnvironment(
  'ANDROID_PLATFORM_VIEW',
  defaultValue: true,
);

/// HarmonyOS live rooms use the Flutter texture path by default so that
/// Flutter danmaku and fullscreen controls stay above the video. HCPP's
/// native XComponent currently sits above Flutter widgets, which hides those
/// overlays. Set OHOS_LIVE_NATIVE=true only for native-render experiments.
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

/// Live controller view type. The controller stays in texture mode on Android
/// and its output is attached to PlayerView separately.
final VideoViewType liveVideoViewType =
    Platform.operatingSystem == 'ohos' && _ohosLiveNativeSetting
    ? VideoViewType.platformView
    : VideoViewType.textureView;

/// Feed playback controllers always use the texture-capable controller;
/// Android swaps the output to its native surface.
final VideoViewType feedVideoViewType = VideoViewType.textureView;

final VideoViewType preferredVideoViewType = VideoViewType.textureView;
