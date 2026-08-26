/// Shared pack state for the packs feature screens.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/di.dart';
import '../../domain/models.dart';
import '../../domain/pack_validator.dart';

/// All packs, stickers ordered, live from the database.
final packListProvider = StreamProvider<List<StickerPack>>(
  (ref) => ref.watch(packDaoProvider).watchAllPacks(),
);

/// One pack by identifier; null when it does not exist (e.g. just deleted).
final packDetailProvider =
    StreamProvider.autoDispose.family<StickerPack?, String>((ref, identifier) {
  return ref.watch(packDaoProvider).watchAllPacks().map((packs) {
    for (final pack in packs) {
      if (pack.identifier == identifier) return pack;
    }
    return null;
  });
});

/// Full spec validation of a pack, delegated to PackReportService (reads files,
/// inspects headers, runs PackValidator). Re-evaluates whenever the pack
/// changes (watches packDetailProvider).
final packValidationProvider = FutureProvider.autoDispose
    .family<ValidationReport, String>((ref, identifier) async {
  final pack = await ref.watch(packDetailProvider(identifier).future);
  if (pack == null) {
    return const ValidationReport([
      ValidationIssue(
        code: ValidationCode.stickerFileMissing,
        severity: ValidationSeverity.error,
        message: 'This pack no longer exists',
      ),
    ]);
  }
  return ref.watch(packReportServiceProvider).audit(pack);
});
