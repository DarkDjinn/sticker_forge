package com.stickerforge.sticker_forge

/**
 * JNI binding to libanimated_webp_encoder.so (libwebp's WebPAnimEncoder,
 * built from source — see src/main/cpp/). The JNI symbol name in
 * animated_webp_encoder.c is derived from this object's fully-qualified
 * name: renaming or moving either side breaks the other.
 *
 * COMPLETE — do not modify. The channel (AnimatedWebPEncoderChannel) wraps
 * this with argument decoding and error mapping.
 */
object AnimatedWebPEncoderNative {
    init {
        System.loadLibrary("animated_webp_encoder")
    }

    /**
     * Encodes [frames] (each width*height*4 bytes of STRAIGHT-alpha RGBA)
     * with per-frame [durationsMs] into a complete animated WebP
     * (infinite loop) at lossy [quality] 0..100.
     *
     * @throws IllegalArgumentException for malformed input.
     * @throws RuntimeException when libwebp reports an encode failure.
     */
    external fun encode(
        frames: Array<ByteArray>,
        width: Int,
        height: Int,
        durationsMs: IntArray,
        quality: Float,
    ): ByteArray
}
