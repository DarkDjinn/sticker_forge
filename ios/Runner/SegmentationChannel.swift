import Flutter
import UIKit
import Vision

/// Registers and implements the `com.stickerforge/segmentation` method
/// channel: on-device subject segmentation via Vision's foreground instance
/// mask request.
///
/// `VNGenerateForegroundInstanceMaskRequest` only exists from iOS 17, so
/// every entry point that touches it is guarded with `#available` — below
/// iOS 17 this channel simply reports itself unavailable and the Dart side
/// falls back to manual cutout.
///
/// Contract is frozen in `lib/features/editor/segmentation_service.dart` —
/// keep the channel name, method names, argument keys, and error codes in
/// lockstep with that file.
enum SegmentationChannel {
  /// Must match `SegmentationService`'s `MethodChannel` name in
  /// segmentation_service.dart.
  static let channelName = "com.stickerforge/segmentation"

  private static let engineFailedMessage =
    "Auto cutout failed — you can still cut out manually."

  /// Registers the channel on `messenger`. Call once at app launch.
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      handle(call, result: result)
    }
  }

  private static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isAvailable":
      result(isSegmentationAvailable)
    case "segmentSubject":
      segmentSubject(call, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// True iff the Vision APIs this channel depends on exist on this OS.
  /// Never throws — an unsupported OS is a normal, expected outcome.
  private static var isSegmentationAvailable: Bool {
    if #available(iOS 17.0, *) {
      return true
    }
    return false
  }

  private static func segmentSubject(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(iOS 17.0, *) else {
      result(engineFailed())
      return
    }

    guard let args = call.arguments as? [String: Any],
      let pngTypedData = args["pngBytes"] as? FlutterStandardTypedData,
      let image = UIImage(data: pngTypedData.data),
      let cgImage = image.cgImage
    else {
      result(engineFailed())
      return
    }

    // Vision requests are synchronous and can take real time, so they must
    // never run on the platform thread — mirror WebPEncoderChannel's
    // dispatch-off/reply-on-main pattern.
    DispatchQueue.global(qos: .userInitiated).async {
      let outcome = runForegroundInstanceMask(on: cgImage)
      DispatchQueue.main.async {
        switch outcome {
        case .subjectFound(let maskPng):
          result(maskPng)
        case .noSubject:
          result(nil)
        case .failed:
          result(engineFailed())
        }
      }
    }
  }

  @available(iOS 17.0, *)
  private enum MaskOutcome {
    case subjectFound(FlutterStandardTypedData)
    case noSubject
    case failed
  }

  /// Runs `VNGenerateForegroundInstanceMaskRequest` and renders the result
  /// for every detected instance into a single grayscale mask.
  @available(iOS 17.0, *)
  private static func runForegroundInstanceMask(on cgImage: CGImage) -> MaskOutcome {
    let request = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

    do {
      try handler.perform([request])
    } catch {
      return .failed
    }

    guard let observation = request.results?.first else {
      return .noSubject
    }

    let instances = observation.allInstances
    if instances.isEmpty {
      return .noSubject
    }

    do {
      // "Scaled" here means scaled back up to the original image's
      // resolution (as opposed to the network's internal working
      // resolution), which is what keeps the mask pixel-aligned with
      // [cgImage] for the Dart side's per-pixel compositing.
      let maskBuffer = try observation.generateScaledMaskForImage(
        forInstances: instances, from: handler)
      guard let maskPngData = grayscalePng(from: maskBuffer) else {
        return .failed
      }
      return .subjectFound(FlutterStandardTypedData(bytes: maskPngData))
    } catch {
      return .failed
    }
  }

  /// Renders a single-channel mask pixel buffer (0-255 confidence per
  /// pixel) to an 8-bit grayscale PNG. The Dart side reads alpha-else-red,
  /// so a plain opaque grayscale PNG (red == green == blue == gray) is the
  /// correct wire format.
  @available(iOS 17.0, *)
  private static func grayscalePng(from pixelBuffer: CVPixelBuffer) -> Data? {
    let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
    let context = CIContext(options: [.workingColorSpace: NSNull()])
    guard
      let cgImage = context.createCGImage(
        ciImage, from: ciImage.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    else {
      return nil
    }
    return UIImage(cgImage: cgImage).pngData()
  }

  private static func engineFailed() -> FlutterError {
    FlutterError(code: "engine_failed", message: engineFailedMessage, details: nil)
  }
}
