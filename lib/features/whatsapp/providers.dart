/// WhatsApp install-state providers, backed by the platform-channel
/// whitelist check (see whatsapp_service.dart for the frozen contract).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/di.dart';

enum WhatsAppTarget { whatsapp, whatsappBusiness }

enum PackInstallState {
  /// The target app is not installed (or too old for stickers).
  whatsappUnavailable,
  notInstalled,
  installed,
}

/// Install state of one pack in one target app.
///
/// Resolution: target not installed → whatsappUnavailable; whitelist query
/// true → installed; false → notInstalled; null (unknown) →
/// whatsappUnavailable, because rendering an enabled add button against an
/// unqueryable WhatsApp invites a confusing failure. Any service error also
/// resolves to whatsappUnavailable — this provider never throws.
/// Refresh after an add attempt with ref.invalidate.
final packInstallStateProvider = FutureProvider.autoDispose
    .family<PackInstallState, ({String packId, WhatsAppTarget target})>(
  (ref, arg) async {
    final service = ref.watch(whatsAppServiceProvider);
    try {
      if (!await service.isInstalled(arg.target)) {
        return PackInstallState.whatsappUnavailable;
      }
      final whitelisted = await service.isPackWhitelisted(
        arg.packId,
        arg.target,
      );
      return switch (whitelisted) {
        true => PackInstallState.installed,
        false => PackInstallState.notInstalled,
        null => PackInstallState.whatsappUnavailable,
      };
    } on Exception {
      return PackInstallState.whatsappUnavailable;
    }
  },
);
