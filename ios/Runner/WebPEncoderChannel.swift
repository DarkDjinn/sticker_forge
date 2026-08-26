import Flutter
import Foundation

// `@import libwebp` / `import libwebp` exposes the pod's public headers
// (webp/encode.h, which itself includes webp/types.h) as a Clang module.
// See the `libwebp` CocoaPods pod (https://cocoapods.org/pods/libwebp) and
// https://developers.google.com/speed/webp/docs/api for usage of the module
// vs. a plain `#import "webp/encode.h"`.
import libwebp

/// Registers and implements the `com.stickerforge/webp_encoder` method
/// channel: the single native primitive that encodes RGBA pixels to WebP.
///
/// Contract is frozen in `lib/features/export/webp_encoder.dart` — keep the
/// constants below and the argument/error names in lockstep with that file.
enum WebPEncoderChannel {
  /// Must match `WebPEncoder.channelName` in webp_encoder.dart.
  static let channelName = "com.stickerforge/webp_encoder"

  /// Must match `WebPEncoder.encodeMethod` in webp_encoder.dart.
  static let encodeMethod = "encodeRgbaToWebp"

  /// Registers the channel on `messenger`. Call once at app launch.
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      handle(call, result: result)
    }
  }

  private static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == encodeMethod else {
      result(FlutterMethodNotImplemented)
      return
    }

    guard let args = call.arguments as? [String: Any] else {
      result(badArgs("Expected a map of arguments for '\(encodeMethod)'."))
      return
    }

    guard let rgbaTypedData = args["rgba"] as? FlutterStandardTypedData else {
      result(badArgs("'rgba' must be a byte array (Uint8List)."))
      return
    }

    guard let width = args["width"] as? Int, width > 0 else {
      result(badArgs("'width' must be a positive integer."))
      return
    }

    guard let height = args["height"] as? Int, height > 0 else {
      result(badArgs("'height' must be a positive integer."))
      return
    }

    guard let quality = args["quality"] as? Int, (0...100).contains(quality) else {
      result(badArgs("'quality' must be an integer between 0 and 100."))
      return
    }

    let rgba = rgbaTypedData.data
    let expectedByteCount = width * height * 4
    guard rgba.count == expectedByteCount else {
      result(
        badArgs(
          "'rgba' length \(rgba.count) does not match width*height*4 (\(expectedByteCount))."
        ))
      return
    }

    DispatchQueue.global(qos: .userInitiated).async {
      let outcome = encodeToWebp(rgba: rgba, width: width, height: height, quality: quality)
      DispatchQueue.main.async {
        switch outcome {
        case .success(let encodedBytes):
          result(FlutterStandardTypedData(bytes: encodedBytes))
        case .failure(let message):
          result(FlutterError(code: "encode_failed", message: message, details: nil))
        }
      }
    }
  }

  private static func badArgs(_ message: String) -> FlutterError {
    FlutterError(code: "bad_args", message: message, details: nil)
  }

  private enum EncodeOutcome {
    case success(Data)
    case failure(String)
  }

  /// Encodes tightly-packed RGBA pixels to lossy WebP via libwebp's
  /// one-stop-shop helper.
  ///
  /// API reference: `webp/encode.h` —
  /// `size_t WebPEncodeRGBA(const uint8_t* rgba, int width, int height,
  /// int stride, float quality_factor, uint8_t** output);`
  /// Returns the size of the compressed data placed in `*output`, or 0 on
  /// failure. The caller must release `*output` with `WebPFree()`.
  /// (https://developers.google.com/speed/webp/docs/api,
  /// https://chromium.googlesource.com/webm/libwebp/+/refs/heads/main/src/webp/encode.h)
  ///
  /// `WebPFree` is declared in `webp/types.h` (included transitively by
  /// `webp/encode.h`) and releases buffers allocated by libwebp's encode/
  /// decode helpers.
  private static func encodeToWebp(rgba: Data, width: Int, height: Int, quality: Int)
    -> EncodeOutcome
  {
    let stride = Int32(width * 4)
    var outputPointer: UnsafeMutablePointer<UInt8>?

    let encodedSize: Int = rgba.withUnsafeBytes { rawBuffer in
      guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
        return 0
      }
      return WebPEncodeRGBA(
        baseAddress, Int32(width), Int32(height), stride, Float(quality), &outputPointer)
    }

    guard encodedSize > 0, let output = outputPointer else {
      return .failure(
        "libwebp WebPEncodeRGBA failed for \(width)x\(height) at quality \(quality)."
      )
    }

    let encodedData = Data(bytes: output, count: encodedSize)
    WebPFree(output)
    return .success(encodedData)
  }
}
