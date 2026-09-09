package com.stickerforge.sticker_forge

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.min

/**
 * Registers the platform channel that samples a local video file into JPEG
 * stills via [MediaMetadataRetriever.getFrameAtTime].
 *
 * Contract frozen in lib/features/export/video_frame_extractor.dart — keep
 * the channel name, method name, argument keys, and error codes below in
 * sync with that file:
 * - method 'extractFrames'
 * - args: path String, maxDurationMs Int, intervalMs Int, maxFrames Int
 * - success: frames List<ByteArray> (JPEG), durationsMs List<Int>,
 *   sourceFrameCount Int, wasTrimmed Boolean
 * - errors: 'unreadable_video', 'not_animated', 'unsupported'
 *
 * Sampling is t = 0, interval, 2*interval, … while
 * t < min(durationMs, maxDurationMs) and count < maxFrames. Extraction
 * must run off the platform thread; results post back on the main looper.
 */
object VideoFrameExtractorChannel {
    private const val CHANNEL_NAME = "com.stickerforge/video_frames"
    private const val METHOD_EXTRACT_FRAMES = "extractFrames"

    private const val ARG_PATH = "path"
    private const val ARG_MAX_DURATION_MS = "maxDurationMs"
    private const val ARG_INTERVAL_MS = "intervalMs"
    private const val ARG_MAX_FRAMES = "maxFrames"

    private const val RESULT_FRAMES = "frames"
    private const val RESULT_DURATIONS_MS = "durationsMs"
    private const val RESULT_SOURCE_FRAME_COUNT = "sourceFrameCount"
    private const val RESULT_WAS_TRIMMED = "wasTrimmed"

    private const val ERROR_UNREADABLE_VIDEO = "unreadable_video"
    private const val ERROR_NOT_ANIMATED = "not_animated"

    private const val JPEG_QUALITY = 85
    private const val MAX_STILL_SIDE_PX = 512
    private const val MS_TO_US = 1000L

    private val extractExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainThreadHandler = Handler(Looper.getMainLooper())

    /** Attaches the channel's method call handler to [messenger]. */
    fun registerWith(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                METHOD_EXTRACT_FRAMES -> handleExtractFrames(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun handleExtractFrames(call: MethodCall, result: MethodChannel.Result) {
        val request = try {
            decodeRequest(call)
        } catch (e: UnreadableException) {
            result.error(ERROR_UNREADABLE_VIDEO, e.message, null)
            return
        }

        extractExecutor.execute {
            try {
                val payload = extractFrames(request)
                mainThreadHandler.post { result.success(payload) }
            } catch (e: UnreadableException) {
                val message = e.message ?: "Couldn't read that video — try a different clip"
                mainThreadHandler.post { result.error(ERROR_UNREADABLE_VIDEO, message, null) }
            } catch (e: NotAnimatedException) {
                val message = e.message
                    ?: "That clip is too short — pick a video at least a fraction of a second long"
                mainThreadHandler.post { result.error(ERROR_NOT_ANIMATED, message, null) }
            } catch (e: Throwable) {
                val message = e.message ?: "Couldn't read that video — try a different clip"
                mainThreadHandler.post { result.error(ERROR_UNREADABLE_VIDEO, message, null) }
            }
        }
    }

    /**
     * Decodes and validates the call arguments on the calling (platform) thread
     * so malformed input never reaches the executor.
     *
     * @throws UnreadableException naming the offending argument.
     */
    private fun decodeRequest(call: MethodCall): ExtractRequest {
        val arguments = call.arguments
        if (arguments !is Map<*, *>) {
            throw UnreadableException(
                "Arguments must be a map of extract parameters, got ${describe(arguments)}"
            )
        }

        val path = arguments[ARG_PATH] as? String
        if (path.isNullOrEmpty()) {
            throw UnreadableException("'$ARG_PATH' must be a non-empty file path")
        }

        val maxDurationMs = intArgument(arguments[ARG_MAX_DURATION_MS], ARG_MAX_DURATION_MS)
        if (maxDurationMs <= 0) {
            throw UnreadableException("'$ARG_MAX_DURATION_MS' must be positive, got $maxDurationMs")
        }
        val intervalMs = intArgument(arguments[ARG_INTERVAL_MS], ARG_INTERVAL_MS)
        if (intervalMs <= 0) {
            throw UnreadableException("'$ARG_INTERVAL_MS' must be positive, got $intervalMs")
        }
        val maxFrames = intArgument(arguments[ARG_MAX_FRAMES], ARG_MAX_FRAMES)
        if (maxFrames <= 0) {
            throw UnreadableException("'$ARG_MAX_FRAMES' must be positive, got $maxFrames")
        }

        return ExtractRequest(
            path = path,
            maxDurationMs = maxDurationMs,
            intervalMs = intervalMs,
            maxFrames = maxFrames,
        )
    }

    private fun extractFrames(request: ExtractRequest): Map<String, Any> {
        val retriever = MediaMetadataRetriever()
        try {
            try {
                retriever.setDataSource(request.path)
            } catch (e: Exception) {
                throw UnreadableException(
                    e.message ?: "Couldn't read that video — try a different clip"
                )
            }

            val durationMs = parseDurationMs(retriever)
                ?: throw UnreadableException("Couldn't read that video — try a different clip")

            val windowMs = min(durationMs, request.maxDurationMs.toLong())
            val uncappedSampleCount = sampleCount(durationMs, request.intervalMs)
            val windowSampleCount = sampleCount(windowMs, request.intervalMs)
            val wasTrimmed =
                durationMs > request.maxDurationMs || windowSampleCount > request.maxFrames

            val frames = ArrayList<ByteArray>()
            val durationsMs = ArrayList<Int>()
            var tMs = 0
            while (tMs < windowMs && frames.size < request.maxFrames) {
                val bitmap = retriever.getFrameAtTime(
                    tMs * MS_TO_US,
                    MediaMetadataRetriever.OPTION_CLOSEST,
                )
                if (bitmap != null) {
                    val jpeg = encodeJpeg(downscale(bitmap))
                    if (jpeg != null) {
                        frames.add(jpeg)
                        durationsMs.add(request.intervalMs)
                    }
                }
                tMs += request.intervalMs
            }

            if (frames.size < 2) {
                throw NotAnimatedException(
                    "That clip is too short — pick a video at least a fraction of a second long"
                )
            }

            return hashMapOf(
                RESULT_FRAMES to frames,
                RESULT_DURATIONS_MS to durationsMs,
                RESULT_SOURCE_FRAME_COUNT to uncappedSampleCount,
                RESULT_WAS_TRIMMED to wasTrimmed,
            )
        } finally {
            retriever.release()
        }
    }

    private fun parseDurationMs(retriever: MediaMetadataRetriever): Long? {
        val raw = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            ?: return null
        val duration = raw.toLongOrNull() ?: return null
        if (duration <= 0L) return null
        return duration
    }

    /**
     * Number of sample timestamps at [intervalMs] in `[0, windowMs)`.
     * t = 0, interval, 2*interval, … while t < windowMs.
     */
    private fun sampleCount(windowMs: Long, intervalMs: Int): Int {
        if (windowMs <= 0L || intervalMs <= 0) return 0
        val count = ((windowMs - 1) / intervalMs) + 1
        return count.toInt().coerceAtLeast(0)
    }

    private fun downscale(bitmap: Bitmap): Bitmap {
        val longest = maxOf(bitmap.width, bitmap.height)
        if (longest <= MAX_STILL_SIDE_PX) return bitmap
        val scale = MAX_STILL_SIDE_PX.toFloat() / longest
        val width = (bitmap.width * scale).toInt().coerceAtLeast(1)
        val height = (bitmap.height * scale).toInt().coerceAtLeast(1)
        val scaled = Bitmap.createScaledBitmap(bitmap, width, height, true)
        if (scaled != bitmap) {
            bitmap.recycle()
        }
        return scaled
    }

    private fun encodeJpeg(bitmap: Bitmap): ByteArray? {
        val stream = ByteArrayOutputStream()
        val ok = try {
            bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, stream)
        } finally {
            bitmap.recycle()
        }
        if (!ok) return null
        return stream.toByteArray()
    }

    private fun intArgument(value: Any?, label: String): Int = when (value) {
        null -> throw UnreadableException("Missing required argument '$label'")
        is Int -> value
        is Long -> {
            val narrowed = value.toInt()
            if (narrowed.toLong() != value) {
                throw UnreadableException("'$label' is out of 32-bit range, got $value")
            }
            narrowed
        }
        else -> throw UnreadableException("'$label' must be an integer, got ${describe(value)}")
    }

    private fun describe(value: Any?): String = value?.javaClass?.simpleName ?: "null"

    private class UnreadableException(message: String) : Exception(message)

    private class NotAnimatedException(message: String) : Exception(message)

    private class ExtractRequest(
        val path: String,
        val maxDurationMs: Int,
        val intervalMs: Int,
        val maxFrames: Int,
    )
}
