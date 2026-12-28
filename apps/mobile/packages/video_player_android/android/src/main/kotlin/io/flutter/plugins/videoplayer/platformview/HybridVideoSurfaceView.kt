package io.flutter.plugins.videoplayer.platformview

import android.content.Context
import android.graphics.Color
import android.view.View
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import io.flutter.plugin.platform.PlatformView

/**
 * Renders an existing video_player ExoPlayer through Media3 PlayerView's
 * SurfaceView output. PlayerView handles cover scaling without a Flutter
 * texture upload.
 */
internal class HybridVideoSurfaceView
@OptIn(UnstableApi::class)
constructor(context: Context, private val exoPlayer: ExoPlayer) : PlatformView {
  private val playerView =
      PlayerView(context).apply {
        useController = false
        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
        setShutterBackgroundColor(Color.TRANSPARENT)
        player = exoPlayer
      }

  override fun getView(): View = playerView

  override fun dispose() {
    playerView.player = null
  }
}
