import Flutter
import UIKit

/// Registers and implements the `com.stickerforge/whatsapp` method channel
/// on iOS.
///
/// iOS has no ContentProvider mechanism (unlike Android), so a pack is
/// handed to WhatsApp by writing it to `UIPasteboard` (see
/// `StickerPasteboard`) and then opening `whatsapp://stickerPack`, which
/// WhatsApp reads on launch.
///
/// Contract is frozen in `lib/features/whatsapp/whatsapp_service.dart` — keep
/// method names, argument keys, and error codes in lockstep with that file.
enum WhatsAppBridge {
  /// Must match `WhatsAppService._channelName` in whatsapp_service.dart.
  static let channelName = "com.stickerforge/whatsapp"

  private static let whatsAppUrl = URL(string: "whatsapp://")
  private static let stickerPackUrl = URL(string: "whatsapp://stickerPack")

  /// Registers the channel on `messenger`. Call once at app launch.
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      handle(call, result: result)
    }
  }

  private static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isInstalled":
      isInstalled(call, result: result)
    case "isPackWhitelisted":
      // No supported whitelist-query API on iOS: always unknown.
      result(nil)
    case "addStickerPack":
      addStickerPack(call, result: result)
    case "notifyContentChanged":
      // No-op on iOS: there is no ContentProvider to notify.
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func isInstalled(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      let target = args["target"] as? String
    else {
      result(badArgs("'target' (String) is required."))
      return
    }

    guard target == "whatsapp" else {
      // 'whatsapp_business': no supported sticker handoff scheme on iOS.
      result(false)
      return
    }

    // `UIApplication.canOpenURL` must be called on the main thread.
    DispatchQueue.main.async {
      guard let url = whatsAppUrl else {
        result(false)
        return
      }
      result(UIApplication.shared.canOpenURL(url))
    }
  }

  private static func addStickerPack(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      args["identifier"] is String,
      args["name"] is String,
      let target = args["target"] as? String,
      let payload = args["payload"] as? [String: Any]
    else {
      result(
        badArgs(
          "'identifier', 'name', 'target' (String) and 'payload' (Map) are required."
        ))
      return
    }

    guard target == "whatsapp" else {
      result(
        FlutterError(
          code: "not_installed",
          message: "WhatsApp Business on iPhone can't add stickers from other apps",
          details: nil
        ))
      return
    }

    // `UIApplication.canOpenURL`/`open` must run on the main thread.
    DispatchQueue.main.async {
      guard let checkUrl = whatsAppUrl, UIApplication.shared.canOpenURL(checkUrl) else {
        result(
          FlutterError(
            code: "not_installed",
            message: "WhatsApp isn't installed on this phone",
            details: nil
          ))
        return
      }

      do {
        try StickerPasteboard.write(payload)
      } catch {
        result(bridgeError())
        return
      }

      guard let openUrl = stickerPackUrl else {
        result(bridgeError())
        return
      }

      UIApplication.shared.open(openUrl, options: [:]) { success in
        if success {
          result(["status": "added"])
        } else {
          result(bridgeError())
        }
      }
    }
  }

  private static func bridgeError() -> FlutterError {
    FlutterError(
      code: "bridge_error",
      message: "Couldn't open WhatsApp — try again",
      details: nil
    )
  }

  private static func badArgs(_ message: String) -> FlutterError {
    FlutterError(code: "bad_args", message: message, details: nil)
  }
}
