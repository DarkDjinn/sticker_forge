package com.stickerforge.sticker_forge

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * FROZEN SHELL — implemented in M6 T1.
 *
 * Registers the platform channel that encodes RGBA frames to an animated
 * WebP via AnimatedWebPEncoderNative (libwebp's WebPAnimEncoder).
 *
 * Contract frozen in lib/features/export/animated_webp_encoder.dart — keep
 * the channel name, method name, argument keys, and error codes below in
 * sync with that file:
 * - method 'encodeAnimated'
 * - args: frames List<ByteArray> (STRAIGHT-alpha RGBA, width*height*4 each),
 *   width Int, height Int, durationsMs List<Int>, quality Double
 * - success: ByteArray (complete animated WebP, infinite loop)
 * - errors: 'bad_input' (malformed args — validate BEFORE crossing JNI so
 *   messages stay actionable), 'encode_failed' (libwebp failure; message
 *   carries the libwebp error string)
 * Encoding must run off the platform thread (see WebPEncoderChannel's
 * executor pattern); results post back on the main looper.
 */
object AnimatedWebPEncoderChannel {
    private const val CHANNEL_NAME = "com.stickerforge/animated_webp_encoder"
    private const val METHOD_ENCODE_ANIMATED = "encodeAnimated"

    private const val ARG_FRAMES = "frames"
    private const val ARG_WIDTH = "width"
    private const val ARG_HEIGHT = "height"
    private const val ARG_DURATIONS_MS = "durationsMs"
    private const val ARG_QUALITY = "quality"

    private const val ERROR_BAD_INPUT = "bad_input"
    private const val ERROR_ENCODE_FAILED = "encode_failed"

    /** Attaches the channel's method call handler to [messenger]. */
    fun registerWith(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                METHOD_ENCODE_ANIMATED -> handleEncodeAnimated(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun handleEncodeAnimated(call: MethodCall, result: MethodChannel.Result) {
        result.error(ERROR_ENCODE_FAILED, "Not implemented (M6 T1)", null)
    }
}
