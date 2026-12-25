import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Native Android renderer that attaches the existing video_player ExoPlayer
/// to a TextureView platform view while the Flutter controller keeps handling
/// playback state and controls.
class AndroidVideoSurface extends StatelessWidget {
  const AndroidVideoSurface({super.key, required this.playerId});

  final int playerId;

  @override
  Widget build(BuildContext context) {
    return AndroidView(
      key: ValueKey<int>(playerId),
      viewType: 'tomuch/video_surface',
      creationParams: <String, Object?>{'playerId': playerId},
      creationParamsCodec: const StandardMessageCodec(),
    );
  }
}
