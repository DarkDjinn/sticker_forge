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
/// 'bad_args', 'bridge_error'.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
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

  /// 'not_installed' | 'activity_not_found' | 'bad_args' | 'bridge_error'.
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

  /// Fallback when WhatsApp's response carries no explanatory message.
  static const _addPackFallbackMessage =
      "Couldn't hand the pack to WhatsApp — try again";

  /// PlatformException codes the bridge is documented to throw; anything
  /// else collapses to 'bridge_error' so callers only ever branch on this
  /// closed set.
  static const _knownAddPackErrorCodes = {
    'not_installed',
    'activity_not_found',
    'bad_args',
    'bridge_error',
  };

  final PackDao _dao;
  final FileStorageService _storage;
  final MethodChannel _channel;

  String _targetArg(WhatsAppTarget target) => switch (target) {
    WhatsAppTarget.whatsapp => 'whatsapp',
    WhatsAppTarget.whatsappBusiness => 'whatsapp_business',
  };

  /// Whether [target] is installed. False on channel absence (e.g. tests,
  /// desktop) rather than throwing.
  Future<bool> isInstalled(WhatsAppTarget target) async {
    try {
      final result = await _channel.invokeMethod<bool>('isInstalled', {
        'target': _targetArg(target),
      });
      return result ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Whether the pack is currently whitelisted (installed) in [target].
  /// Null = unknown (WhatsApp missing, too old, or the query failed —
  /// callers must not render an installed badge on null).
  Future<bool?> isPackWhitelisted(
    String identifier,
    WhatsAppTarget target,
  ) async {
    try {
      return await _channel.invokeMethod<bool?>('isPackWhitelisted', {
        'identifier': identifier,
        'target': _targetArg(target),
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Hands the pack to [target]. On Android launches the
  /// ENABLE_STICKER_PACK intent; on iOS builds the pasteboard payload from
  /// the pack's files (base64) and opens whatsapp://stickerPack.
  /// Throws [WhatsAppException] on failures; cancellation is a result, not
  /// an exception.
  Future<AddPackResult> addPack(
    String identifier,
    WhatsAppTarget target,
  ) async {
    final pack = await _dao.getPack(identifier);
    if (pack == null) {
      throw const WhatsAppException(
        'bridge_error',
        "That pack isn't there anymore — go back and pick another pack",
      );
    }

    final args = <String, Object?>{
      'identifier': identifier,
      'name': pack.name,
      'target': _targetArg(target),
    };
    // Keep this branch thin: the payload itself is built by buildIosPayload.
    if (Platform.isIOS) {
      args['payload'] = await buildIosPayload(pack);
    }

    try {
      final response = await _channel.invokeMethod<Map<Object?, Object?>>(
        'addStickerPack',
        args,
      );
      final status = response?['status'] as String?;
      final message = response?['message'] as String?;
      switch (status) {
        case 'added':
          return const AddPackResult(AddPackStatus.added);
        case 'cancelled':
          return AddPackResult(AddPackStatus.cancelled, message);
        default:
          throw WhatsAppException(
            'bridge_error',
            message ?? _addPackFallbackMessage,
          );
      }
    } on PlatformException catch (e) {
      final code = _knownAddPackErrorCodes.contains(e.code)
          ? e.code
          : 'bridge_error';
      throw WhatsAppException(code, e.message ?? _addPackFallbackMessage);
    } on MissingPluginException {
      throw const WhatsAppException(
        'not_installed',
        "WhatsApp isn't available on this device",
      );
    }
  }

  /// Tells the Android provider to notifyChange so WhatsApp re-reads packs.
  /// No-op on other platforms and on channel absence.
  Future<void> notifyContentChanged() async {
    try {
      await _channel.invokeMethod('notifyContentChanged');
    } on MissingPluginException {
      // Fire-and-forget: no channel (tests, desktop, iOS).
    } on PlatformException catch (e) {
      // Fire-and-forget: swallow native-side failures too.
      debugPrint(
        'StickerForge: notifyContentChanged failed — ${e.code}: ${e.message}',
      );
    }
  }

  /// Builds the WAStickersThirdParty pasteboard payload for [pack]: the
  /// tray image and every sticker's bytes, base64-encoded.
  Future<Map<String, Object?>> buildIosPayload(StickerPack pack) async {
    try {
      final trayBytes = await _storage.readBytes(pack.trayImagePath);
      final stickers = await Future.wait(
        pack.stickers.map((sticker) async {
          final bytes = await _storage.readBytes(sticker.filePath);
          return {
            'image_data': base64Encode(bytes),
            'emojis': sticker.emojis,
            'accessibility_text': sticker.accessibilityText ?? '',
          };
        }),
      );
      return {
        'identifier': pack.identifier,
        'name': pack.name,
        'publisher': pack.publisher,
        'tray_image': base64Encode(trayBytes),
        'animated_sticker_pack': pack.isAnimated,
        'stickers': stickers,
      };
    } on Exception {
      throw const WhatsAppException(
        'bridge_error',
        "Couldn't read this pack's images — re-add the stickers and try again",
      );
    }
  }

  /// True on platforms where the whitelist query exists (Android).
  static bool get supportsInstallStateQuery => Platform.isAndroid;
}
