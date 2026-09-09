import AVFoundation
import Flutter
import Foundation
import UIKit

/// Registers and implements the `com.stickerforge/video_frames`
/// method channel: samples a local video file into JPEG stills via
/// `AVAssetImageGenerator.copyCGImage(at:)`.
///
/// Contract is frozen in `lib/features/export/video_frame_extractor.dart` —
/// keep the channel name, method name, argument keys, and error codes in
/// lockstep with that file.
///
/// Sampling is t = 0, interval, 2*interval, … while
/// t < min(durationMs, maxDurationMs) and count < maxFrames. Extraction
/// runs off the platform thread; results post back on the main queue.
enum VideoFrameExtractorChannel {
  static let channelName = "com.stickerforge/video_frames"
  static let methodExtractFrames = "extractFrames"

  static let errorUnreadableVideo = "unreadable_video"
  static let errorNotAnimated = "not_animated"

  private static let jpegQuality: CGFloat = 0.85
  private static let maxStillSidePx: CGFloat = 512

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case methodExtractFrames:
        handleExtractFrames(call: call, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func handleExtractFrames(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any] else {
      result(unreadable("Expected a map of arguments for '\(methodExtractFrames)'."))
      return
    }

    guard let path = args["path"] as? String, !path.isEmpty else {
      result(unreadable("'path' must be a non-empty file path."))
      return
    }

    guard let maxDurationMs = intArgument(args["maxDurationMs"]), maxDurationMs > 0 else {
      result(unreadable("'maxDurationMs' must be a positive integer."))
      return
    }

    guard let intervalMs = intArgument(args["intervalMs"]), intervalMs > 0 else {
      result(unreadable("'intervalMs' must be a positive integer."))
      return
    }

    guard let maxFrames = intArgument(args["maxFrames"]), maxFrames > 0 else {
      result(unreadable("'maxFrames' must be a positive integer."))
      return
    }

    DispatchQueue.global(qos: .userInitiated).async {
      let outcome = extractFrames(
        path: path,
        maxDurationMs: maxDurationMs,
        intervalMs: intervalMs,
        maxFrames: maxFrames
      )
      DispatchQueue.main.async {
        switch outcome {
        case .success(let payload):
          result(payload)
        case .unreadable(let message):
          result(unreadable(message))
        case .notAnimated(let message):
          result(FlutterError(code: errorNotAnimated, message: message, details: nil))
        }
      }
    }
  }

  private static func extractFrames(
    path: String,
    maxDurationMs: Int,
    intervalMs: Int,
    maxFrames: Int
  ) -> ExtractOutcome {
    let url = URL(fileURLWithPath: path)
    let asset = AVURLAsset(
      url: url,
      options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]
    )

    if asset.tracks(withMediaType: .video).isEmpty {
      return .unreadable("Couldn't read that video — try a different clip")
    }

    let durationSeconds = CMTimeGetSeconds(asset.duration)
    guard durationSeconds.isFinite, durationSeconds > 0 else {
      return .unreadable("Couldn't read that video — try a different clip")
    }

    let durationMs = Int((durationSeconds * 1000.0).rounded(.down))
    guard durationMs > 0 else {
      return .unreadable("Couldn't read that video — try a different clip")
    }

    let windowMs = min(durationMs, maxDurationMs)
    let uncappedSampleCount = sampleCount(windowMs: durationMs, intervalMs: intervalMs)
    let windowSampleCount = sampleCount(windowMs: windowMs, intervalMs: intervalMs)
    let wasTrimmed = durationMs > maxDurationMs || windowSampleCount > maxFrames

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxStillSidePx, height: maxStillSidePx)
    let halfInterval = CMTime(value: Int64(intervalMs), timescale: 2000)
    generator.requestedTimeToleranceBefore = halfInterval
    generator.requestedTimeToleranceAfter = halfInterval

    var frames: [FlutterStandardTypedData] = []
    var durationsMs: [Int] = []
    var tMs = 0
    while tMs < windowMs && frames.count < maxFrames {
      let time = CMTime(value: Int64(tMs), timescale: 1000)
      do {
        let cgImage = try generator.copyCGImage(at: time, actualTime: nil)
        let image = UIImage(cgImage: cgImage)
        if let jpeg = image.jpegData(compressionQuality: jpegQuality) {
          frames.append(FlutterStandardTypedData(bytes: jpeg))
          durationsMs.append(intervalMs)
        }
      } catch {
        // Skip timestamps the generator cannot materialize.
      }
      tMs += intervalMs
    }

    if frames.count < 2 {
      return .notAnimated(
        "That clip is too short — pick a video at least a fraction of a second long"
      )
    }

    return .success([
      "frames": frames,
      "durationsMs": durationsMs,
      "sourceFrameCount": uncappedSampleCount,
      "wasTrimmed": wasTrimmed,
    ])
  }

  /// Number of sample timestamps at `intervalMs` in `[0, windowMs)`.
  /// t = 0, interval, 2*interval, … while t < windowMs.
  private static func sampleCount(windowMs: Int, intervalMs: Int) -> Int {
    if windowMs <= 0 || intervalMs <= 0 { return 0 }
    return ((windowMs - 1) / intervalMs) + 1
  }

  private static func intArgument(_ value: Any?) -> Int? {
    switch value {
    case let number as Int:
      return number
    case let number as Int64:
      let narrowed = Int(number)
      return Int64(narrowed) == number ? narrowed : nil
    case let number as NSNumber:
      return number.intValue
    default:
      return nil
    }
  }

  private static func unreadable(_ message: String) -> FlutterError {
    FlutterError(code: errorUnreadableVideo, message: message, details: nil)
  }

  private enum ExtractOutcome {
    case success([String: Any])
    case unreadable(String)
    case notAnimated(String)
  }
}
