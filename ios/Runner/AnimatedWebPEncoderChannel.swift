import Flutter
import Foundation

// FROZEN SHELL — implemented in M6 T2.
//
// The com.stickerforge/animated_webp_encoder channel: encodes RGBA frames
// to an animated WebP via libwebp's WebPAnimEncoder (libwebp pod, mux
// subspec — WebPAnimEncoderNew/Add/Assemble from webp/mux.h).
//
// Contract frozen in lib/features/export/animated_webp_encoder.dart — keep
// the channel name, method name, argument keys, and error codes in sync:
// - method "encodeAnimated"
// - args: frames [FlutterStandardTypedData] (STRAIGHT-alpha RGBA,
//   width*height*4 each), width Int, height Int, durationsMs [Int],
//   quality Double
// - success: FlutterStandardTypedData (complete animated WebP, loop
//   count 0 = infinite)
// - errors: "bad_input" (malformed args), "encode_failed" (libwebp
//   failure; message carries WebPAnimEncoderGetError when available)
// Encoding must run off the platform thread (DispatchQueue global,
// userInitiated — see WebPEncoderChannel); results hop back to main.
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
    result(FlutterError(code: errorEncodeFailed, message: "Not implemented (M6 T2)", details: nil))
  }
}
