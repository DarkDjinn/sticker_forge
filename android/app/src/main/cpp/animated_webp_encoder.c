// JNI wrapper around libwebp's WebPAnimEncoder (Milestone 6).
//
// Contract (mirrored by AnimatedWebPEncoderNative.kt):
//   frames      — N byte[]s of STRAIGHT (unpremultiplied) RGBA, width*height*4
//                 each. Same alpha convention as the static encoder channel.
//   durationsMs — N per-frame durations in milliseconds.
//   quality     — libwebp lossy quality, 0..100.
// Returns the assembled animated WebP bytes (infinite loop). Throws
// IllegalArgumentException for malformed input and RuntimeException when
// libwebp reports an encode failure.

#include <jni.h>
#include <stdlib.h>
#include <string.h>

#include "webp/encode.h"
#include "webp/mux.h"

static void throw_java(JNIEnv* env, const char* class_name, const char* msg) {
  jclass cls = (*env)->FindClass(env, class_name);
  if (cls != NULL) {
    (*env)->ThrowNew(env, cls, msg);
  }
}

static void throw_illegal_arg(JNIEnv* env, const char* msg) {
  throw_java(env, "java/lang/IllegalArgumentException", msg);
}

static void throw_runtime(JNIEnv* env, const char* msg) {
  throw_java(env, "java/lang/RuntimeException", msg);
}

JNIEXPORT jbyteArray JNICALL
Java_com_stickerforge_sticker_1forge_AnimatedWebPEncoderNative_encode(
    JNIEnv* env, jobject thiz, jobjectArray frames, jint width, jint height,
    jintArray durations_ms, jfloat quality) {
  (void)thiz;

  if (width <= 0 || height <= 0) {
    throw_illegal_arg(env, "width and height must be positive");
    return NULL;
  }
  const jsize frame_count = (*env)->GetArrayLength(env, frames);
  if (frame_count <= 0) {
    throw_illegal_arg(env, "at least one frame is required");
    return NULL;
  }
  if ((*env)->GetArrayLength(env, durations_ms) != frame_count) {
    throw_illegal_arg(env, "durationsMs length must match frame count");
    return NULL;
  }
  const size_t expected_frame_bytes = (size_t)width * (size_t)height * 4u;

  WebPAnimEncoderOptions enc_options;
  if (!WebPAnimEncoderOptionsInit(&enc_options)) {
    throw_runtime(env, "WebPAnimEncoderOptionsInit failed (version mismatch)");
    return NULL;
  }
  enc_options.anim_params.loop_count = 0;  // 0 = loop forever (spec).

  WebPConfig config;
  if (!WebPConfigInit(&config)) {
    throw_runtime(env, "WebPConfigInit failed (version mismatch)");
    return NULL;
  }
  config.quality = (float)quality;
  if (!WebPValidateConfig(&config)) {
    throw_illegal_arg(env, "invalid encoder config (quality out of range?)");
    return NULL;
  }

  WebPAnimEncoder* enc = WebPAnimEncoderNew(width, height, &enc_options);
  if (enc == NULL) {
    throw_runtime(env, "WebPAnimEncoderNew failed");
    return NULL;
  }

  jint* durations = (*env)->GetIntArrayElements(env, durations_ms, NULL);
  if (durations == NULL) {
    // JNI has raised OutOfMemoryError; nothing was pinned, so nothing to
    // release. Stacking another throw on a pending exception is undefined.
    WebPAnimEncoderDelete(enc);
    return NULL;
  }
  int timestamp_ms = 0;
  jbyteArray result = NULL;

  for (jsize i = 0; i < frame_count; i++) {
    jbyteArray frame =
        (jbyteArray)(*env)->GetObjectArrayElement(env, frames, i);
    if (frame == NULL ||
        (size_t)(*env)->GetArrayLength(env, frame) != expected_frame_bytes) {
      if (frame != NULL) (*env)->DeleteLocalRef(env, frame);
      throw_illegal_arg(env, "frame byte length must be width*height*4");
      goto cleanup;
    }

    WebPPicture pic;
    if (!WebPPictureInit(&pic)) {
      (*env)->DeleteLocalRef(env, frame);
      throw_runtime(env, "WebPPictureInit failed (version mismatch)");
      goto cleanup;
    }
    pic.width = width;
    pic.height = height;
    pic.use_argb = 1;

    jbyte* rgba = (*env)->GetByteArrayElements(env, frame, NULL);
    if (rgba == NULL) {
      // As above: OutOfMemoryError is already pending on this thread.
      WebPPictureFree(&pic);
      (*env)->DeleteLocalRef(env, frame);
      goto cleanup;
    }

    int imported;
    if (i == 0) {
      // Pin opposite corners on a copy so libwebp's first ANMF spans the
      // canvas. Never write back into the caller-owned Java byte[].
      uint8_t* copy = (uint8_t*)malloc(expected_frame_bytes);
      if (copy == NULL) {
        (*env)->ReleaseByteArrayElements(env, frame, rgba, JNI_ABORT);
        (*env)->DeleteLocalRef(env, frame);
        WebPPictureFree(&pic);
        throw_runtime(env, "out of memory pinning first frame");
        goto cleanup;
      }
      memcpy(copy, rgba, expected_frame_bytes);
      (*env)->ReleaseByteArrayElements(env, frame, rgba, JNI_ABORT);
      (*env)->DeleteLocalRef(env, frame);

      if (copy[3] == 0) {
        copy[0] = 0;
        copy[1] = 0;
        copy[2] = 0;
        copy[3] = 1;
      }
      const size_t last = ((size_t)width * (size_t)height - 1u) * 4u;
      if (copy[last + 3] == 0) {
        copy[last] = 0;
        copy[last + 1] = 0;
        copy[last + 2] = 0;
        copy[last + 3] = 1;
      }

      imported = WebPPictureImportRGBA(&pic, copy, width * 4);
      free(copy);
    } else {
      imported = WebPPictureImportRGBA(
          &pic, (const uint8_t*)rgba, width * 4);
      (*env)->ReleaseByteArrayElements(env, frame, rgba, JNI_ABORT);
      (*env)->DeleteLocalRef(env, frame);
    }
    if (!imported) {
      WebPPictureFree(&pic);
      throw_runtime(env, "WebPPictureImportRGBA failed (out of memory?)");
      goto cleanup;
    }

    const int added = WebPAnimEncoderAdd(enc, &pic, timestamp_ms, &config);
    WebPPictureFree(&pic);
    if (!added) {
      throw_runtime(env, WebPAnimEncoderGetError(enc));
      goto cleanup;
    }
    timestamp_ms += durations[i];
  }

  // Flush: the final NULL frame supplies the end timestamp of the last frame.
  if (!WebPAnimEncoderAdd(enc, NULL, timestamp_ms, NULL)) {
    throw_runtime(env, WebPAnimEncoderGetError(enc));
    goto cleanup;
  }

  WebPData webp_data;
  WebPDataInit(&webp_data);
  if (!WebPAnimEncoderAssemble(enc, &webp_data)) {
    throw_runtime(env, WebPAnimEncoderGetError(enc));
    goto cleanup;
  }

  result = (*env)->NewByteArray(env, (jsize)webp_data.size);
  if (result != NULL) {
    (*env)->SetByteArrayRegion(env, result, 0, (jsize)webp_data.size,
                               (const jbyte*)webp_data.bytes);
  }
  WebPDataClear(&webp_data);

cleanup:
  (*env)->ReleaseIntArrayElements(env, durations_ms, durations, JNI_ABORT);
  WebPAnimEncoderDelete(enc);
  return result;
}
