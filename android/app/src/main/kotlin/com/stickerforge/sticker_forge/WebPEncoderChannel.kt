package com.stickerforge.sticker_forge

import android.graphics.Bitmap
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Registers the platform channel that encodes RGBA pixels to WebP bytes via
 * Bitmap.compress.
 *
 * Contract frozen in lib/features/export/webp_encoder.dart — keep the channel
 * name, method name, argument keys, and error codes below in sync with that file.
 */
object WebPEncoderChannel {
    private const val CHANNEL_NAME = "com.stickerforge/webp_encoder"
    private const val METHOD_ENCODE = "encodeRgbaToWebp"

    private const val ARG_RGBA = "rgba"
    private const val ARG_WIDTH = "width"
    private const val ARG_HEIGHT = "height"
    private const val ARG_QUALITY = "quality"

    private const val ERROR_BAD_ARGS = "bad_args"
    private const val ERROR_ENCODE_FAILED = "encode_failed"

    private val encodeExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainThreadHandler = Handler(Looper.getMainLooper())

    /** Attaches the channel's method call handler to [messenger]. */
    fun registerWith(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                METHOD_ENCODE -> handleEncode(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun handleEncode(call: MethodCall, result: MethodChannel.Result) {
        val rgba = call.argument<ByteArray>(ARG_RGBA)
        val width = call.argument<Int>(ARG_WIDTH)
        val height = call.argument<Int>(ARG_HEIGHT)
        val quality = call.argument<Int>(ARG_QUALITY)

        val validationError = validationErrorFor(rgba, width, height, quality)
        if (validationError != null) {
            result.error(ERROR_BAD_ARGS, validationError, null)
            return
        }

        // Validated above: rgba/width/height/quality are all non-null past this point.
        encodeExecutor.execute {
            try {
                val bytes = encodeToWebp(rgba!!, width!!, height!!, quality!!)
                mainThreadHandler.post { result.success(bytes) }
            } catch (e: Exception) {
                val message = e.message ?: "Unknown WebP encoding failure"
                mainThreadHandler.post { result.error(ERROR_ENCODE_FAILED, message, null) }
            }
        }
    }

    private fun validationErrorFor(
        rgba: ByteArray?,
        width: Int?,
        height: Int?,
        quality: Int?,
    ): String? {
        if (rgba == null) return "Missing required argument '$ARG_RGBA'"
        if (width == null) return "Missing required argument '$ARG_WIDTH'"
        if (height == null) return "Missing required argument '$ARG_HEIGHT'"
        if (quality == null) return "Missing required argument '$ARG_QUALITY'"
        if (width <= 0) return "'$ARG_WIDTH' must be positive, got $width"
        if (height <= 0) return "'$ARG_HEIGHT' must be positive, got $height"
        if (quality < 0 || quality > 100) {
            return "'$ARG_QUALITY' must be within 0..100, got $quality"
        }
        val expectedSize = width * height * 4
        if (rgba.size != expectedSize) {
            return "'$ARG_RGBA' size ${rgba.size} does not match " +
                "$ARG_WIDTH*$ARG_HEIGHT*4 ($expectedSize)"
        }
        return null
    }

    /** Runs off the calling thread; callers are responsible for that dispatch. */
    private fun encodeToWebp(rgba: ByteArray, width: Int, height: Int, quality: Int): ByteArray {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            // The channel contract (webp_encoder.dart) sends STRAIGHT alpha.
            // ARGB_8888 bitmaps default to premultiplied, which would make
            // compress() mis-encode every semi-transparent pixel — mark the
            // bitmap unpremultiplied before the copy.
            bitmap.setPremultiplied(false)
            // ARGB_8888's in-memory byte layout is RGBA, so the buffer copies directly.
            bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))

            // WEBP_LOSSY (alpha-capable) landed in API 30. The app's floor is API 26,
            // so API 26..29 falls back to the deprecated WEBP format, which still
            // preserves alpha on those releases.
            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }

            val outputStream = ByteArrayOutputStream()
            val compressed = bitmap.compress(format, quality, outputStream)
            if (!compressed) {
                throw IllegalStateException(
                    "Bitmap.compress returned false for ${width}x${height} at quality $quality"
                )
            }
            return outputStream.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }
}
