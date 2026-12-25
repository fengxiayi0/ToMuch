import 'dart:io';

import 'package:video_player/video_player.dart';

/// Android can use its native ExoPlayer output through a platform view.
/// Pass --dart-define=ANDROID_PLATFORM_VIEW=false to return to the Flutter
/// external-texture path for diagnosis.
const bool _androidPlatformViewSetting = bool.fromEnvironment(
  'ANDROID_PLATFORM_VIEW',
  defaultValue: true,
);

/// HarmonyOS live uses HCPP platform views; live overlays, chat, danmaku and
/// fullscreen controls were verified on XTS and live has no long-press gesture.
/// HAP feed stays on texture: A/B testing showed platformView feed breaks the
/// 450ms long-press settings/2x gestures. Set OHOS_LIVE_NATIVE=false to fall
/// back to texture for live diagnostics.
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
/// surface. HarmonyOS feed intentionally stays on texture to preserve
/// long-press 2x / center long-press settings; platformView feed still blocks
/// those gestures on the current engine.
final VideoViewType feedVideoViewType = VideoViewType.textureView;

final VideoViewType preferredVideoViewType = VideoViewType.textureView;
