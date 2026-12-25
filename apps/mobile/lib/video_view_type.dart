import 'dart:io';

import 'package:video_player/video_player.dart';

/// Native XComponent platform views on HarmonyOS: live rooms and the
/// full-screen feed use the same AVPlayer but render through HCPP instead of
/// the per-frame Flutter external texture. DM/other small videos stay on the
/// texture path.
final VideoViewType nativeVideoViewType = Platform.operatingSystem == 'ohos'
    ? VideoViewType.platformView
    : VideoViewType.textureView;

/// Small secondary video surfaces keep the standard texture path.
final VideoViewType preferredVideoViewType = VideoViewType.textureView;
