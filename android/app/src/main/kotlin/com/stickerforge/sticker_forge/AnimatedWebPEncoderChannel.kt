package com.stickerforge.sticker_forge

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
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

    private const val MIN_QUALITY = 0.0
    private const val MAX_QUALITY = 100.0
    private const val BYTES_PER_PIXEL = 4L

    // A 100-frame 512x512 encode takes seconds; keeping it off the platform
    // thread is what stops the UI from freezing during an export.
    private val encodeExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainThreadHandler = Handler(Looper.getMainLooper())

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
        val request = try {
            decodeRequest(call)
        } catch (e: BadInputException) {
            result.error(ERROR_BAD_INPUT, e.message, null)
            return
        }

        encodeExecutor.execute {
            try {
                val bytes = AnimatedWebPEncoderNative.encode(
                    request.frames,
                    request.width,
                    request.height,
                    request.durationsMs,
                    request.quality,
                )
                mainThreadHandler.post { result.success(bytes) }
            } catch (e: IllegalArgumentException) {
                // The native side re-checks the contract; anything it rejects
                // is still malformed input, not an encoder failure.
                val message = e.message ?: "Malformed animated encode input"
                mainThreadHandler.post { result.error(ERROR_BAD_INPUT, message, null) }
            } catch (e: Throwable) {
                // Covers libwebp's RuntimeException, UnsatisfiedLinkError when the
                // native library is missing for this ABI, and OutOfMemoryError on
                // long animations — all better reported than fatal on a worker thread.
                val message = e.message ?: "Unknown animated WebP encoding failure"
                mainThreadHandler.post { result.error(ERROR_ENCODE_FAILED, message, null) }
            }
        }
    }

    /**
     * Decodes and validates the call arguments on the calling (platform) thread
     * so malformed input never reaches the executor or JNI.
     *
     * @throws BadInputException naming the offending argument.
     */
    private fun decodeRequest(call: MethodCall): EncodeRequest {
        val arguments = call.arguments
        if (arguments !is Map<*, *>) {
            throw BadInputException(
                "Arguments must be a map of encode parameters, got ${describe(arguments)}"
            )
        }

        val width = intArgument(arguments[ARG_WIDTH], ARG_WIDTH)
        if (width <= 0) throw BadInputException("'$ARG_WIDTH' must be positive, got $width")
        val height = intArgument(arguments[ARG_HEIGHT], ARG_HEIGHT)
        if (height <= 0) throw BadInputException("'$ARG_HEIGHT' must be positive, got $height")

        val quality = doubleArgument(arguments[ARG_QUALITY], ARG_QUALITY)
        if (quality.isNaN() || quality < MIN_QUALITY || quality > MAX_QUALITY) {
            throw BadInputException("'$ARG_QUALITY' must be within 0..100, got $quality")
        }

        val frames = decodeFrames(arguments[ARG_FRAMES], width, height)
        val durationsMs = decodeDurations(arguments[ARG_DURATIONS_MS], frames.size)

        return EncodeRequest(
            frames = frames,
            width = width,
            height = height,
            durationsMs = durationsMs,
            quality = quality.toFloat(),
        )
    }

    /**
     * StandardMethodCodec delivers 'frames' as an ArrayList of byte[]; every
     * element is type-checked here rather than through a blanket generic cast,
     * which erases to an unchecked (and crash-prone) element cast.
     */
    private fun decodeFrames(value: Any?, width: Int, height: Int): Array<ByteArray> {
        if (value == null) throw BadInputException("Missing required argument '$ARG_FRAMES'")
        if (value !is List<*>) {
            throw BadInputException(
                "'$ARG_FRAMES' must be a list of byte arrays, got ${describe(value)}"
            )
        }
        if (value.isEmpty()) {
            throw BadInputException("'$ARG_FRAMES' must contain at least one frame")
        }

        val expectedFrameBytes = width.toLong() * height.toLong() * BYTES_PER_PIXEL
        if (expectedFrameBytes > Int.MAX_VALUE) {
            throw BadInputException(
                "'$ARG_WIDTH'x'$ARG_HEIGHT' (${width}x$height) is too large to encode"
            )
        }

        return Array(value.size) { index ->
            val frame = value[index]
            if (frame !is ByteArray) {
                throw BadInputException(
                    "'$ARG_FRAMES'[$index] must be a byte array, got ${describe(frame)}"
                )
            }
            if (frame.size.toLong() != expectedFrameBytes) {
                throw BadInputException(
                    "'$ARG_FRAMES'[$index] size ${frame.size} does not match " +
                        "$ARG_WIDTH*$ARG_HEIGHT*4 ($expectedFrameBytes)"
                )
            }
            frame
        }
    }

    /** Counterpart of [decodeFrames] for the ArrayList of boxed Ints. */
    private fun decodeDurations(value: Any?, frameCount: Int): IntArray {
        if (value == null) {
            throw BadInputException("Missing required argument '$ARG_DURATIONS_MS'")
        }
        if (value !is List<*>) {
            throw BadInputException(
                "'$ARG_DURATIONS_MS' must be a list of integers, got ${describe(value)}"
            )
        }
        if (value.size != frameCount) {
            throw BadInputException(
                "'$ARG_DURATIONS_MS' has ${value.size} entries but there are " +
                    "$frameCount frames — one duration per frame is required"
            )
        }

        return IntArray(frameCount) { index ->
            val label = "$ARG_DURATIONS_MS[$index]"
            val duration = intArgument(value[index], label)
            if (duration <= 0) {
                throw BadInputException("'$label' must be positive, got $duration")
            }
            duration
        }
    }

    private fun intArgument(value: Any?, label: String): Int = when (value) {
        null -> throw BadInputException("Missing required argument '$label'")
        is Int -> value
        // The codec widens Dart ints past 2^31 to Long; those are out of range here.
        is Long -> {
            val narrowed = value.toInt()
            if (narrowed.toLong() != value) {
                throw BadInputException("'$label' is out of 32-bit range, got $value")
            }
            narrowed
        }
        else -> throw BadInputException(
            "'$label' must be an integer, got ${describe(value)}"
        )
    }

    private fun doubleArgument(value: Any?, label: String): Double = when (value) {
        null -> throw BadInputException("Missing required argument '$label'")
        is Double -> value
        is Int -> value.toDouble()
        is Long -> value.toDouble()
        else -> throw BadInputException("'$label' must be a number, got ${describe(value)}")
    }

    private fun describe(value: Any?): String = value?.javaClass?.simpleName ?: "null"

    private class BadInputException(message: String) : Exception(message)

    private class EncodeRequest(
        val frames: Array<ByteArray>,
        val width: Int,
        val height: Int,
        val durationsMs: IntArray,
        val quality: Float,
    )
}
