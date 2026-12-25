import 'dart:io';

import 'package:video_player/video_player.dart';

/// Android can use its native ExoPlayer output through a platform view.
/// Pass --dart-define=ANDROID_PLATFORM_VIEW=false to return to the Flutter
/// external-texture path for diagnosis.
const bool _androidPlatformViewSetting = bool.fromEnvironment(
  'ANDROID_PLATFORM_VIEW',
  defaultValue: true,
);

/// HarmonyOS uses HCPP platform views for feed/live video. On the current
/// engine + HCPP configuration the native XComponent is composited below the
/// Flutter layer: feed/live overlays, comments, danmaku and fullscreen controls
/// were verified on XTS. Platform view removes the external-texture path that
/// repeatedly produced 40601000. Set OHOS_LIVE_NATIVE=false only for texture
/// diagnostics.
const bool _ohosLiveNativeSetting = bool.fromEnvironment(
  'OHOS_LIVE_NATIVE',
  defaultValue: true,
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

/// Android keeps the texture controller and swaps output to its native
/// surface. HarmonyOS feed uses HCPP platform view (verified with overlays and
/// zero 40601000 in feed/live stress tests), avoiding the external-texture
/// empty-buffer error.
final VideoViewType feedVideoViewType = Platform.operatingSystem == 'ohos'
    ? VideoViewType.platformView
    : VideoViewType.textureView;

final VideoViewType preferredVideoViewType = VideoViewType.textureView;
