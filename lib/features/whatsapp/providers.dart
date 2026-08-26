/// WhatsApp install-state providers.
///
/// Milestone 3 stub: always reports [PackInstallState.whatsappUnavailable] so
/// screens can render the full button/badge states now. Milestone 4 replaces
/// the provider body with the real platform-channel whitelist check.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

enum WhatsAppTarget { whatsapp, whatsappBusiness }

enum PackInstallState {
  /// The target app is not installed (or too old for stickers).
  whatsappUnavailable,
  notInstalled,
  installed,
}

/// Install state of one pack in one target app.
final packInstallStateProvider = FutureProvider.autoDispose
    .family<PackInstallState, ({String packId, WhatsAppTarget target})>(
  (ref, arg) async => PackInstallState.whatsappUnavailable,
);
