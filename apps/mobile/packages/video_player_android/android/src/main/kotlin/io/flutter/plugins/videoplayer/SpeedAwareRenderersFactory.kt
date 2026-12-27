package io.flutter.plugins.videoplayer

import android.content.Context
import android.os.Handler
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener

/** Default ExoPlayer renderers, with the video renderer honoring [SpeedHold]. */
@OptIn(UnstableApi::class)
internal class SpeedAwareRenderersFactory(context: Context) : DefaultRenderersFactory(context) {
  override fun buildVideoRenderers(
      context: Context,
      extensionRendererMode: Int,
      mediaCodecSelector: MediaCodecSelector,
      enableDecoderFallback: Boolean,
      eventHandler: Handler,
      eventListener: VideoRendererEventListener,
      allowedVideoJoiningTimeMs: Long,
      out: ArrayList<Renderer>,
  ) {
    val builder =
        MediaCodecVideoRenderer.Builder(context)
            .setCodecAdapterFactory(codecAdapterFactory)
            .setMediaCodecSelector(mediaCodecSelector)
            .setAllowedJoiningTimeMs(allowedVideoJoiningTimeMs)
            .setEnableDecoderFallback(enableDecoderFallback)
            .setEventHandler(eventHandler)
            .setEventListener(eventListener)
            .setMaxDroppedFramesToNotify(MAX_DROPPED_VIDEO_FRAME_COUNT_TO_NOTIFY)
    out.add(SpeedAwareVideoRenderer(builder))
  }
}

@OptIn(UnstableApi::class)
internal class SpeedAwareVideoRenderer(
    builder: Builder,
) : MediaCodecVideoRenderer(builder) {
  override fun getCodecOperatingRateV23(
      targetPlaybackSpeed: Float,
      format: Format,
      streamFormats: Array<Format>,
  ): Float =
      super.getCodecOperatingRateV23(
          SpeedHold.rateSpeed(targetPlaybackSpeed), format, streamFormats)
}
