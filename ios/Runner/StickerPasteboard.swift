import Foundation
import UIKit

/// Hands a sticker pack to WhatsApp via `UIPasteboard`, mirroring WhatsApp's
/// own `Interoperability.swift` reference implementation for third-party
/// sticker apps (the `WAStickersThirdParty` pasteboard handoff:
/// https://github.com/WhatsApp/stickers).
///
/// IMPORTANT: our bundle identifier must never contain the substring
/// "WA.WAStickersThirdParty" — WhatsApp's own sticker-pack-creation flow
/// checks for that substring to recognize *itself*, and a colliding bundle ID
/// on a third-party app would break the handoff.
enum StickerPasteboard {
  /// Pasteboard item type WhatsApp reads the pack from
  /// (`whatsapp://stickerPack` looks for this key on the general pasteboard).
  private static let pasteboardType = "net.whatsapp.third-party.sticker-pack"

  /// How long the pasteboard item survives before iOS purges it — WhatsApp
  /// only needs to read it in the few seconds after we open the URL.
  private static let pasteboardTTLSeconds: TimeInterval = 60

  enum WriteError: Error {
    case serializationFailed
  }

  /// Serializes `payload` (identifier, name, publisher, tray_image, and
  /// stickers with their base64 image_data/emojis/accessibility_text — the Dart side has
  /// already base64-encoded the binary fields, so nothing is decoded here)
  /// to JSON and places it on the general pasteboard for WhatsApp to pick up
  /// once we open `whatsapp://stickerPack`.
  ///
  /// API reference: `UIPasteboard.setItems(_:options:)` —
  /// https://developer.apple.com/documentation/uikit/uipasteboard/setitems(_:options:)
  static func write(_ payload: [String: Any]) throws {
    guard JSONSerialization.isValidJSONObject(payload) else {
      throw WriteError.serializationFailed
    }

    let jsonData: Data
    do {
      jsonData = try JSONSerialization.data(withJSONObject: payload)
    } catch {
      throw WriteError.serializationFailed
    }

    UIPasteboard.general.setItems(
      [[pasteboardType: jsonData]],
      options: [
        .localOnly: true,
        .expirationDate: Date(timeIntervalSinceNow: pasteboardTTLSeconds),
      ])
  }
}
