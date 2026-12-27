package io.flutter.plugins.videoplayer

/**
 * The speed a held 2x boost started from. While the hold is active the video
 * renderer keeps the decoder operating rate at that base speed, so some
 * hardware decoders do not hold their output when the boost starts or ends.
 */
internal object SpeedHold {
  @Volatile private var baseSpeed: Float? = null

  fun begin(speed: Float) {
    baseSpeed = speed
  }

  fun end() {
    baseSpeed = null
  }

  fun rateSpeed(targetSpeed: Float): Float = baseSpeed ?: targetSpeed
}
