/// Shared recording fakes and tiny model builders for the packs screen tests.
///
/// [FakePackDao] extends the real [PackDao] but is built on an
/// [AppDatabase] backed by [NativeDatabase.memory] that is never queried —
/// every method below is overridden, so the underlying database is only
/// there to satisfy the constructor. See the HARD RULES in the T5 brief:
/// a real PackDao's `watch*` methods must never reach a testWidgets
/// teardown, so this fake's stream is always a value the test controls.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:image_picker/image_picker.dart';

import 'package:sticker_forge/common/image_pick.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/features/export/animated_frame_extractor.dart';
import 'package:sticker_forge/features/export/animated_sticker_import_service.dart';
import 'package:sticker_forge/features/export/animated_sticker_trim_service.dart';
import 'package:sticker_forge/features/export/animated_webp_encoder.dart';
import 'package:sticker_forge/features/export/pack_publisher.dart';
import 'package:sticker_forge/features/export/sticker_import_service.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';
import 'package:sticker_forge/features/whatsapp/providers.dart';
import 'package:sticker_forge/features/whatsapp/whatsapp_service.dart';

typedef UpsertStickerCall = ({String packId, Sticker sticker});
typedef DeleteStickerCall = ({String packId, String stickerId});
typedef ReorderStickersCall = ({String packId, List<String> orderedIds});
typedef UpdatePackMetadataCall = ({
  String packId,
  String? name,
  String? publisher,
  String? trayImagePath,
  String? publisherEmail,
  String? publisherWebsite,
  String? privacyPolicyWebsite,
  String? licenseAgreementWebsite,
  String? playStoreLink,
  String? iosAppStoreLink,
});
typedef CopyStickerToPackCall = ({
  String fromPackId,
  String stickerId,
  String toPackId,
});

/// Records every mutation instead of touching a database. [watchAllPacks]
/// returns whatever stream the test hands it (a static value by default),
/// never a live drift query.
class FakePackDao extends PackDao {
  factory FakePackDao({Stream<List<StickerPack>>? packsStream}) {
    final database = AppDatabase(NativeDatabase.memory());
    return FakePackDao._(
      database,
      packsStream ?? Stream.value(const <StickerPack>[]),
    );
  }

  FakePackDao._(this.database, this._packsStream) : super(database);

  /// Exposed so tests can `addTearDown(fakeDao.database.close)`; safe to
  /// close even though it is never opened.
  final AppDatabase database;

  final Stream<List<StickerPack>> _packsStream;

  final List<StickerPack> createPackCalls = [];
  final List<UpsertStickerCall> upsertStickerCalls = [];
  final List<DeleteStickerCall> deleteStickerCalls = [];
  final List<ReorderStickersCall> reorderStickersCalls = [];
  final List<UpdatePackMetadataCall> updatePackMetadataCalls = [];
  final List<String> deletePackCalls = [];
  final List<String> duplicatePackCalls = [];
  final List<CopyStickerToPackCall> copyStickerToPackCalls = [];

  @override
  Stream<List<StickerPack>> watchAllPacks() => _packsStream;

  @override
  Future<void> createPack(StickerPack pack) async {
    createPackCalls.add(pack);
  }

  @override
  Future<void> upsertSticker(String packIdentifier, Sticker sticker) async {
    upsertStickerCalls.add((packId: packIdentifier, sticker: sticker));
  }

  @override
  Future<void> deleteSticker(String packIdentifier, String stickerId) async {
    deleteStickerCalls.add((packId: packIdentifier, stickerId: stickerId));
  }

  @override
  Future<void> reorderStickers(
    String packIdentifier,
    List<String> orderedStickerIds,
  ) async {
    reorderStickersCalls.add((
      packId: packIdentifier,
      orderedIds: orderedStickerIds,
    ));
  }

  @override
  Future<void> updatePackMetadata(
    String identifier, {
    String? name,
    String? publisher,
    String? trayImagePath,
    String? publisherEmail,
    String? publisherWebsite,
    String? privacyPolicyWebsite,
    String? licenseAgreementWebsite,
    String? playStoreLink,
    String? iosAppStoreLink,
  }) async {
    updatePackMetadataCalls.add((
      packId: identifier,
      name: name,
      publisher: publisher,
      trayImagePath: trayImagePath,
      publisherEmail: publisherEmail,
      publisherWebsite: publisherWebsite,
      privacyPolicyWebsite: privacyPolicyWebsite,
      licenseAgreementWebsite: licenseAgreementWebsite,
      playStoreLink: playStoreLink,
      iosAppStoreLink: iosAppStoreLink,
    ));
  }

  @override
  Future<void> deletePack(String identifier) async {
    deletePackCalls.add(identifier);
  }

  @override
  Future<String> duplicatePack(String identifier) async {
    duplicatePackCalls.add(identifier);
    return 'copy-of-$identifier';
  }

  @override
  Future<String> copyStickerToPack({
    required String fromPackId,
    required String stickerId,
    required String toPackId,
  }) async {
    copyStickerToPackCalls.add((
      fromPackId: fromPackId,
      stickerId: stickerId,
      toPackId: toPackId,
    ));
    return 'copied-$stickerId';
  }
}

/// Never touches the platform image picker; hands back whatever bytes (or
/// null, for "user cancelled") the test configures.
class FakeImagePickService extends ImagePickService {
  FakeImagePickService({
    this.bytesToReturn,
    this.videoPathToReturn,
    this.fileBytesToReturn,
  });

  Uint8List? bytesToReturn;
  String? videoPathToReturn;
  Uint8List? fileBytesToReturn;
  int pickCount = 0;
  int videoPickCount = 0;
  int filePickCount = 0;

  @override
  Future<Uint8List?> pickImageBytes({
    ImageSource source = ImageSource.gallery,
    double? maxDimension,
  }) async {
    pickCount++;
    return bytesToReturn;
  }

  @override
  Future<String?> pickVideoPath({
    ImageSource source = ImageSource.gallery,
  }) async {
    videoPickCount++;
    return videoPathToReturn;
  }

  @override
  Future<Uint8List?> pickAnimatedFileBytes() async {
    filePickCount++;
    return fileBytesToReturn;
  }
}

/// Never decodes/encodes a real image; returns a configured [Sticker] or
/// throws a configured [StickerImportException], recording every call.
class FakeStickerImportService extends StickerImportService {
  FakeStickerImportService({
    this.importResult,
    this.importError,
    this.trayPathResult = '',
    this.importDelay = Duration.zero,
  }) : super(
         encoder: WebPEncoder(),
         storage: FileStorageService(
           rootProvider: () async => Directory.systemTemp,
         ),
         dao: PackDao(AppDatabase(NativeDatabase.memory())),
       );

  Sticker? importResult;
  StickerImportException? importError;
  String trayPathResult;

  /// A [Future.delayed] gap (a real Timer, safely advanced by
  /// `tester.pump(duration)`) so a test can pump once to observe the
  /// progress dialog before pumping past this delay to see it close.
  /// Zero by default: without it, every step here is microtask-only and
  /// resolves before the first post-tap pump, so the dialog would never be
  /// observed as shown.
  Duration importDelay;

  final List<Uint8List> importCalls = [];
  final List<Uint8List> trayCalls = [];

  @override
  Future<Sticker> importImageAsSticker({
    required String packIdentifier,
    required Uint8List imageBytes,
    List<String> emojis = const ['🙂'],
    bool autoGenerateTrayIfMissing = true,
  }) async {
    importCalls.add(imageBytes);
    if (importDelay > Duration.zero) await Future<void>.delayed(importDelay);
    final error = importError;
    if (error != null) throw error;
    final sticker = importResult;
    if (sticker == null) {
      throw StateError('FakeStickerImportService.importResult was not set');
    }
    return sticker;
  }

  @override
  Future<String> generateTrayFromImage({
    required String packIdentifier,
    required Uint8List imageBytes,
  }) async {
    trayCalls.add(imageBytes);
    return trayPathResult;
  }
}

/// Never decodes/encodes a real animation; returns a configured [Sticker]
/// or throws a configured [AnimatedStickerImportException], recording every
/// call. Mirrors [FakeStickerImportService]'s shape and [importDelay] intent.
class FakeAnimatedStickerImportService extends AnimatedStickerImportService {
  FakeAnimatedStickerImportService({
    this.importResult,
    this.importError,
    this.importDelay = Duration.zero,
  }) : super(
         extractor: const AnimatedFrameExtractor(),
         encoder: AnimatedWebPEncoder(),
         storage: FileStorageService(
           rootProvider: () async => Directory.systemTemp,
         ),
         dao: PackDao(AppDatabase(NativeDatabase.memory())),
         staticImport: StickerImportService(
           encoder: WebPEncoder(),
           storage: FileStorageService(
             rootProvider: () async => Directory.systemTemp,
           ),
           dao: PackDao(AppDatabase(NativeDatabase.memory())),
         ),
       );

  Sticker? importResult;
  AnimatedStickerImportException? importError;

  /// See [FakeStickerImportService.importDelay]'s doc comment for why this
  /// exists and defaults to zero.
  Duration importDelay;

  final List<Uint8List> importCalls = [];
  final List<String> videoImportCalls = [];

  @override
  Future<Sticker> importAnimatedImageAsSticker({
    required String packIdentifier,
    required Uint8List imageBytes,
    List<String> emojis = const ['🙂'],
    bool autoGenerateTrayIfMissing = true,
  }) async {
    importCalls.add(imageBytes);
    if (importDelay > Duration.zero) await Future<void>.delayed(importDelay);
    final error = importError;
    if (error != null) throw error;
    final sticker = importResult;
    if (sticker == null) {
      throw StateError(
        'FakeAnimatedStickerImportService.importResult was not set',
      );
    }
    return sticker;
  }

  @override
  Future<Sticker> importVideoAsSticker({
    required String packIdentifier,
    required String videoPath,
    List<String> emojis = const ['🙂'],
    bool autoGenerateTrayIfMissing = true,
  }) async {
    videoImportCalls.add(videoPath);
    if (importDelay > Duration.zero) await Future<void>.delayed(importDelay);
    final error = importError;
    if (error != null) throw error;
    final sticker = importResult;
    if (sticker == null) {
      throw StateError(
        'FakeAnimatedStickerImportService.importResult was not set',
      );
    }
    return sticker;
  }
}

/// Records every [retrimAnimatedSticker] call. Used by pack-detail tests
/// so a Trim tap never hits the real extract/encode path.
class FakeAnimatedStickerTrimService extends AnimatedStickerTrimService {
  FakeAnimatedStickerTrimService({
    this.retrimResult,
    this.retrimError,
    this.retrimDelay = Duration.zero,
  }) : super(
         extractor: const AnimatedFrameExtractor(),
         encoder: AnimatedWebPEncoder(),
         storage: FileStorageService(
           rootProvider: () async => Directory.systemTemp,
         ),
         dao: PackDao(AppDatabase(NativeDatabase.memory())),
       );

  Sticker? retrimResult;
  AnimatedStickerTrimException? retrimError;
  Duration retrimDelay;

  final List<
    ({String packIdentifier, String stickerId, int startMs, int? endMs})
  >
  retrimCalls = [];

  @override
  Future<Sticker> retrimAnimatedSticker({
    required String packIdentifier,
    required String stickerId,
    int startMs = 0,
    int? endMs,
  }) async {
    retrimCalls.add((
      packIdentifier: packIdentifier,
      stickerId: stickerId,
      startMs: startMs,
      endMs: endMs,
    ));
    if (retrimDelay > Duration.zero) await Future<void>.delayed(retrimDelay);
    final error = retrimError;
    if (error != null) throw error;
    final sticker = retrimResult;
    if (sticker == null) {
      throw StateError(
        'FakeAnimatedStickerTrimService.retrimResult was not set',
      );
    }
    return sticker;
  }
}

typedef AddPackCall = ({String identifier, WhatsAppTarget target});

/// Never touches the platform channel; hands back a configured
/// [AddPackResult] or throws a configured [WhatsAppException], recording
/// every call. [addPackDelay] mirrors [FakeStickerImportService.importDelay]:
/// a real (`tester.pump`-advanced) gap so a test can act while a handoff is
/// still in flight, e.g. to assert a second tap is ignored.
class FakeWhatsAppService extends WhatsAppService {
  FakeWhatsAppService({
    this.result,
    this.exception,
    this.addPackDelay = Duration.zero,
  }) : super(
         dao: PackDao(AppDatabase(NativeDatabase.memory())),
         storage: FileStorageService(
           rootProvider: () async => Directory.systemTemp,
         ),
       );

  AddPackResult? result;
  WhatsAppException? exception;
  Duration addPackDelay;

  final List<AddPackCall> addPackCalls = [];

  @override
  Future<AddPackResult> addPack(
    String identifier,
    WhatsAppTarget target,
  ) async {
    addPackCalls.add((identifier: identifier, target: target));
    if (addPackDelay > Duration.zero) await Future<void>.delayed(addPackDelay);
    final error = exception;
    if (error != null) throw error;
    final addResult = result;
    if (addResult == null) {
      throw StateError('FakeWhatsAppService.result was not set');
    }
    return addResult;
  }
}

/// Never touches disk; just records how many times [publishAll] was called.
class FakePackPublisher extends PackPublisher {
  FakePackPublisher()
    : super(
        dao: PackDao(AppDatabase(NativeDatabase.memory())),
        storage: FileStorageService(
          rootProvider: () async => Directory.systemTemp,
        ),
        publishRootProvider: () async => Directory.systemTemp,
      );

  int publishAllCalls = 0;

  @override
  Future<void> publishAll() async {
    publishAllCalls++;
  }
}

// --- Tiny domain builders, so every test doesn't hand-roll timestamps -----

Sticker buildSticker({
  required String id,
  int sortOrder = 0,
  List<String> emojis = const ['🙂'],
}) {
  return Sticker(
    id: id,
    // Never read by these tests (Image.file falls back to its errorBuilder
    // for a path that doesn't exist), but must be a plausible file path.
    filePath: '/tmp/sticker_forge_test/$id.webp',
    emojis: emojis,
    sortOrder: sortOrder,
  );
}

StickerPack buildPack({
  required String identifier,
  String name = 'Test pack',
  String publisher = 'Test publisher',
  String trayImagePath = '',
  bool isAnimated = false,
  int imageDataVersion = 1,
  List<Sticker>? stickers,
  int stickerCount = 0,
}) {
  final now = DateTime.utc(2026, 1, 1, 12);
  return StickerPack(
    identifier: identifier,
    name: name,
    publisher: publisher,
    trayImagePath: trayImagePath,
    isAnimated: isAnimated,
    imageDataVersion: imageDataVersion,
    createdAt: now,
    updatedAt: now,
    stickers:
        stickers ??
        List.generate(
          stickerCount,
          (index) =>
              buildSticker(id: '$identifier-sticker-$index', sortOrder: index),
        ),
  );
}
