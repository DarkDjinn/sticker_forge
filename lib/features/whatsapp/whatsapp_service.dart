/// FROZEN INTERFACE — Dart wrapper around the 'com.stickerforge/whatsapp'
/// platform channel. Kotlin side: WhatsAppBridge.kt; iOS side:
/// WhatsAppBridge.swift + StickerPasteboard.swift.
///
/// Channel contract:
/// - isInstalled {target} -> bool
/// - isPackWhitelisted {identifier, target} -> bool? (null = unknown:
///   WhatsApp missing / too old / query failed; always null on iOS)
/// - addStickerPack {identifier, name, target, payload?} ->
///   {status: 'added'|'cancelled'|'error', message: String?}
///   payload is only present on iOS: the WAStickersThirdParty pasteboard map.
/// - notifyContentChanged {} -> null (no-op on iOS)
/// target strings: 'whatsapp' | 'whatsapp_business'.
/// PlatformException codes: 'not_installed', 'activity_not_found',
/// 'bridge_error'.
library;

import 'dart:io';

import 'package:flutter/services.dart';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import 'providers.dart' show WhatsAppTarget;

/// Outcome of an add-to-WhatsApp attempt.
enum AddPackStatus {
  /// WhatsApp confirmed the pack was added.
  added,

  /// The user cancelled, or WhatsApp rejected the pack; [AddPackResult.message]
  /// carries WhatsApp's validation_error text when it provided one.
  cancelled,
}

class AddPackResult {
  const AddPackResult(this.status, [this.message]);

  final AddPackStatus status;
  final String? message;
}

/// Failure talking to WhatsApp; [message] is user-facing.
class WhatsAppException implements Exception {
  const WhatsAppException(this.code, this.message);

  /// 'not_installed' | 'activity_not_found' | 'bridge_error'.
  final String code;
  final String message;

  @override
  String toString() => 'WhatsAppException($code): $message';
}

/// Wraps the platform channel; all UI goes through this, never the channel.
class WhatsAppService {
  WhatsAppService({
    required this._dao,
    required this._storage,
    this._channel = const MethodChannel(_channelName),
  });

  static const _channelName = 'com.stickerforge/whatsapp';

  // ignore: unused_field
  final PackDao _dao;
  // ignore: unused_field
  final FileStorageService _storage;
  // ignore: unused_field
  final MethodChannel _channel;

  /// Whether [target] is installed. False on channel absence (e.g. tests,
  /// desktop) rather than throwing.
  Future<bool> isInstalled(WhatsAppTarget target) {
    throw UnimplementedError('T4');
  }

  /// Whether the pack is currently whitelisted (installed) in [target].
  /// Null = unknown (WhatsApp missing, too old, or the query failed —
  /// callers must not render an installed badge on null).
  Future<bool?> isPackWhitelisted(String identifier, WhatsAppTarget target) {
    throw UnimplementedError('T4');
  }

  /// Hands the pack to [target]. On Android launches the
  /// ENABLE_STICKER_PACK intent; on iOS builds the pasteboard payload from
  /// the pack's files (base64) and opens whatsapp://stickerPack.
  /// Throws [WhatsAppException] on failures; cancellation is a result, not
  /// an exception.
  Future<AddPackResult> addPack(String identifier, WhatsAppTarget target) {
    throw UnimplementedError('T4');
  }

  /// Tells the Android provider to notifyChange so WhatsApp re-reads packs.
  /// No-op on other platforms and on channel absence.
  Future<void> notifyContentChanged() {
    throw UnimplementedError('T4');
  }

  /// True on platforms where the whitelist query exists (Android).
  static bool get supportsInstallStateQuery => Platform.isAndroid;
}
