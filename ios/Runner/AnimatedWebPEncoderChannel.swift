import Flutter
import Foundation

// `import libwebp` exposes the pod's public headers (webp/encode.h and
// webp/mux.h, the `mux` subspec) as a Clang module — mirrors the import in
// WebPEncoderChannel.swift.
import libwebp

/// Registers and implements the `com.stickerforge/animated_webp_encoder`
/// method channel: encodes RGBA frames to an animated WebP via libwebp's
/// `WebPAnimEncoder` (`webp/mux.h`).
///
/// Contract is frozen in `lib/features/export/animated_webp_encoder.dart` —
/// keep the channel name, method name, argument keys, and error codes in
/// lockstep with that file.
enum AnimatedWebPEncoderChannel {
  static let channelName = "com.stickerforge/animated_webp_encoder"
  static let methodEncodeAnimated = "encodeAnimated"

  static let errorBadInput = "bad_input"
  static let errorEncodeFailed = "encode_failed"

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case methodEncodeAnimated:
        handleEncodeAnimated(call: call, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func handleEncodeAnimated(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any] else {
      result(badInput("Expected a map of arguments for '\(methodEncodeAnimated)'."))
      return
    }

    guard let framesArg = args["frames"] as? [FlutterStandardTypedData], !framesArg.isEmpty else {
      result(badInput("'frames' must be a non-empty list of byte arrays (Uint8List)."))
      return
    }

    guard let width = args["width"] as? Int, width > 0 else {
      result(badInput("'width' must be a positive integer."))
      return
    }

    guard let height = args["height"] as? Int, height > 0 else {
      result(badInput("'height' must be a positive integer."))
      return
    }

    guard let durationsArg = args["durationsMs"] as? [Int] else {
      result(badInput("'durationsMs' must be a list of integers."))
      return
    }
    guard durationsArg.count == framesArg.count else {
      result(
        badInput(
          "'durationsMs' length \(durationsArg.count) does not match frame count \(framesArg.count)."
        ))
      return
    }
    if let badIndex = durationsArg.firstIndex(where: { $0 <= 0 }) {
      result(badInput("'durationsMs'[\(badIndex)] must be greater than 0."))
      return
    }

    guard let qualityValue = args["quality"] as? Double, (0...100).contains(qualityValue) else {
      result(badInput("'quality' must be a number between 0 and 100."))
      return
    }

    let expectedFrameByteCount = width * height * 4
    if let badIndex = framesArg.firstIndex(where: { $0.data.count != expectedFrameByteCount }) {
      result(
        badInput(
          "'frames'[\(badIndex)] length \(framesArg[badIndex].data.count) does not match "
            + "width*height*4 (\(expectedFrameByteCount))."
        ))
      return
    }

    let frames = framesArg.map { $0.data }
    let durationsMs = durationsArg
    let quality = Float(qualityValue)

    DispatchQueue.global(qos: .userInitiated).async {
      let outcome = encodeAnimatedWebP(
        frames: frames, width: width, height: height, durationsMs: durationsMs, quality: quality)
      DispatchQueue.main.async {
        switch outcome {
        case .success(let encodedBytes):
          result(FlutterStandardTypedData(bytes: encodedBytes))
        case .failure(let message):
          result(FlutterError(code: errorEncodeFailed, message: message, details: nil))
        }
      }
    }
  }

  private static func badInput(_ message: String) -> FlutterError {
    FlutterError(code: errorBadInput, message: message, details: nil)
  }

  private enum EncodeOutcome {
    case success(Data)
    case failure(String)
  }

  /// Encodes a sequence of straight-alpha RGBA frames into a complete
  /// animated WebP via libwebp's `WebPAnimEncoder` (`webp/mux.h`).
  ///
  /// Call sequence mirrors the Android JNI reference implementation
  /// (`android/app/src/main/cpp/animated_webp_encoder.c`):
  /// `WebPAnimEncoderOptionsInit` -> `anim_params.loop_count = 0` ->
  /// `WebPAnimEncoderNew` -> per frame: `WebPConfigInit`, `config.quality`,
  /// `WebPValidateConfig`, `WebPPictureInit`, `use_argb = 1`,
  /// (frame 0: copy + pin transparent opposite corners to RGBA 0,0,0,1)
  /// `WebPPictureImportRGBA`, `WebPAnimEncoderAdd(enc, &pic, timestampMs,
  /// &config)`, `WebPPictureFree` -> flush with a trailing
  /// `WebPAnimEncoderAdd(enc, nil, endTimestampMs, nil)` -> `WebPDataInit`
  /// -> `WebPAnimEncoderAssemble` -> copy -> `WebPDataClear` ->
  /// `WebPAnimEncoderDelete`.
  ///
  /// API verified against libwebp 1.6.0's `webp/mux.h`, `webp/mux_types.h`
  /// and `webp/encode.h`.
  private static func encodeAnimatedWebP(
    frames: [Data], width: Int, height: Int, durationsMs: [Int], quality: Float
  ) -> EncodeOutcome {
    var encOptions = WebPAnimEncoderOptions()
    guard WebPAnimEncoderOptionsInit(&encOptions) != 0 else {
      return .failure("WebPAnimEncoderOptionsInit failed (version mismatch).")
    }
    encOptions.anim_params.loop_count = 0  // 0 = loop forever (spec).

    guard let enc = WebPAnimEncoderNew(Int32(width), Int32(height), &encOptions) else {
      return .failure("WebPAnimEncoderNew failed.")
    }
    defer { WebPAnimEncoderDelete(enc) }

    var timestampMs: Int32 = 0
    for (index, frameData) in frames.enumerated() {
      var config = WebPConfig()
      guard WebPConfigInit(&config) != 0 else {
        return .failure("WebPConfigInit failed (version mismatch).")
      }
      config.quality = quality
      guard WebPValidateConfig(&config) != 0 else {
        return .failure("invalid encoder config (quality out of range?).")
      }

      var pic = WebPPicture()
      guard WebPPictureInit(&pic) != 0 else {
        return .failure("WebPPictureInit failed (version mismatch).")
      }
      pic.width = Int32(width)
      pic.height = Int32(height)
      pic.use_argb = 1

      let imported: Int32
      if index == 0 {
        var pinned = Data(frameData)
        imported = pinned.withUnsafeMutableBytes { rawBuffer in
          guard let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
            return 0
          }
          // Pixel (0,0): pin fully transparent corner to RGBA (0,0,0,1).
          if bytes[3] == 0 {
            bytes[0] = 0
            bytes[1] = 0
            bytes[2] = 0
            bytes[3] = 1
          }
          // Pixel (width-1, height-1).
          let lastAlpha = ((width * height) - 1) * 4 + 3
          if bytes[lastAlpha] == 0 {
            bytes[lastAlpha - 3] = 0
            bytes[lastAlpha - 2] = 0
            bytes[lastAlpha - 1] = 0
            bytes[lastAlpha] = 1
          }
          return WebPPictureImportRGBA(&pic, bytes, Int32(width * 4))
        }
      } else {
        imported = frameData.withUnsafeBytes { rawBuffer in
          guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
            return 0
          }
          return WebPPictureImportRGBA(&pic, baseAddress, Int32(width * 4))
        }
      }
      guard imported != 0 else {
        WebPPictureFree(&pic)
        return .failure("WebPPictureImportRGBA failed for frame \(index) (out of memory?).")
      }

      let added = WebPAnimEncoderAdd(enc, &pic, timestampMs, &config)
      WebPPictureFree(&pic)
      guard added != 0 else {
        return .failure(animEncoderErrorMessage(enc))
      }
      timestampMs += Int32(durationsMs[index])
    }

    // Flush: the final nil frame supplies the end timestamp of the last
    // frame — WebPAnimEncoderAdd(enc, NULL, timestamp_ms, NULL) per
    // webp/mux.h's documented call sequence.
    guard WebPAnimEncoderAdd(enc, nil, timestampMs, nil) != 0 else {
      return .failure(animEncoderErrorMessage(enc))
    }

    var webpData = WebPData()
    WebPDataInit(&webpData)
    defer { WebPDataClear(&webpData) }

    guard WebPAnimEncoderAssemble(enc, &webpData) != 0 else {
      return .failure(animEncoderErrorMessage(enc))
    }

    guard let bytes = webpData.bytes else {
      return .failure("WebPAnimEncoderAssemble produced no data.")
    }
    return .success(Data(bytes: bytes, count: webpData.size))
  }

  /// Reads `WebPAnimEncoderGetError`, falling back to a generic message —
  /// the API can return an empty string ("last call was a success") or NULL
  /// ("'enc' is NULL", which cannot happen here since `enc` is always
  /// non-nil by the time this is called).
  private static func animEncoderErrorMessage(_ enc: OpaquePointer) -> String {
    guard let errorPointer = WebPAnimEncoderGetError(enc) else {
      return "libwebp WebPAnimEncoder failed with no error message."
    }
    let message = String(cString: errorPointer)
    return message.isEmpty ? "libwebp WebPAnimEncoder failed with no error message." : message
  }
}
