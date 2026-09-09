/// App-wide dependency wiring. All Riverpod providers for singletons live here.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'theme_store.dart';
import '../common/image_pick.dart';
import '../data/database.dart';
import '../data/file_storage_service.dart';
import '../data/pack_dao.dart';
import '../domain/asset_inspector.dart';
import '../domain/pack_validator.dart';
import '../features/editor/animated_editor_bootstrap.dart';
import '../features/editor/animated_editor_export_service.dart';
import '../features/editor/editor_export_service.dart';
import '../features/editor/segmentation_service.dart';
import '../features/export/animated_frame_extractor.dart';
import '../features/export/animated_sticker_import_service.dart';
import '../features/export/animated_sticker_trim_service.dart';
import '../features/export/animated_webp_encoder.dart';
import '../features/export/pack_publisher.dart';
import '../features/export/pack_report_service.dart';
import '../features/export/pack_share_service.dart';
import '../features/export/sticker_import_service.dart';
import '../features/export/video_frame_extractor.dart';
import '../features/export/webp_encoder.dart';
import '../features/whatsapp/whatsapp_service.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase.open();
  ref.onDispose(database.close);
  return database;
});

final packDaoProvider = Provider<PackDao>(
  (ref) => PackDao(
    ref.watch(appDatabaseProvider),
    storage: ref.watch(fileStorageServiceProvider),
  ),
);

final fileStorageServiceProvider = Provider<FileStorageService>(
  (ref) => FileStorageService(rootProvider: getApplicationDocumentsDirectory),
);

final packValidatorProvider = Provider<PackValidator>(
  (ref) => const PackValidator(),
);

final assetInspectorProvider = Provider<AssetInspector>(
  (ref) => const AssetInspector(),
);

final webPEncoderProvider = Provider<WebPEncoder>((ref) => WebPEncoder());

final stickerImportServiceProvider = Provider<StickerImportService>(
  (ref) => StickerImportService(
    encoder: ref.watch(webPEncoderProvider),
    storage: ref.watch(fileStorageServiceProvider),
    dao: ref.watch(packDaoProvider),
  ),
);

final animatedWebPEncoderProvider = Provider<AnimatedWebPEncoder>(
  (ref) => AnimatedWebPEncoder(),
);

final animatedFrameExtractorProvider = Provider<AnimatedFrameExtractor>(
  (ref) => const AnimatedFrameExtractor(),
);

final videoFrameExtractorProvider = Provider<VideoFrameExtractor>(
  (ref) => VideoFrameExtractor(),
);

final animatedStickerImportServiceProvider =
    Provider<AnimatedStickerImportService>(
  (ref) => AnimatedStickerImportService(
    extractor: ref.watch(animatedFrameExtractorProvider),
    encoder: ref.watch(animatedWebPEncoderProvider),
    storage: ref.watch(fileStorageServiceProvider),
    dao: ref.watch(packDaoProvider),
    staticImport: ref.watch(stickerImportServiceProvider),
    videoExtractor: ref.watch(videoFrameExtractorProvider),
  ),
);

final animatedStickerTrimServiceProvider = Provider<AnimatedStickerTrimService>(
  (ref) => AnimatedStickerTrimService(
    extractor: ref.watch(animatedFrameExtractorProvider),
    encoder: ref.watch(animatedWebPEncoderProvider),
    storage: ref.watch(fileStorageServiceProvider),
    dao: ref.watch(packDaoProvider),
  ),
);

final packReportServiceProvider = Provider<PackReportService>(
  (ref) => PackReportService(
    storage: ref.watch(fileStorageServiceProvider),
    inspector: ref.watch(assetInspectorProvider),
    validator: ref.watch(packValidatorProvider),
  ),
);

final imagePickServiceProvider = Provider<ImagePickService>(
  (ref) => ImagePickService(),
);

final segmentationServiceProvider = Provider<SegmentationService>(
  (ref) => SegmentationService(),
);

final editorExportServiceProvider = Provider<EditorExportService>(
  (ref) => EditorExportService(
    encoder: ref.watch(webPEncoderProvider),
    storage: ref.watch(fileStorageServiceProvider),
    dao: ref.watch(packDaoProvider),
  ),
);

final animatedEditorBootstrapProvider = Provider<AnimatedEditorBootstrap>(
  (ref) => AnimatedEditorBootstrap(
    extractor: ref.watch(animatedFrameExtractorProvider),
    storage: ref.watch(fileStorageServiceProvider),
    dao: ref.watch(packDaoProvider),
  ),
);

final animatedEditorExportServiceProvider =
    Provider<AnimatedEditorExportService>(
  (ref) => AnimatedEditorExportService(
    staticExport: ref.watch(editorExportServiceProvider),
    encoder: ref.watch(animatedWebPEncoderProvider),
    storage: ref.watch(fileStorageServiceProvider),
    dao: ref.watch(packDaoProvider),
  ),
);

final whatsAppServiceProvider = Provider<WhatsAppService>(
  (ref) => WhatsAppService(
    dao: ref.watch(packDaoProvider),
    storage: ref.watch(fileStorageServiceProvider),
  ),
);

final packPublisherProvider = Provider<PackPublisher>(
  (ref) => PackPublisher(
    dao: ref.watch(packDaoProvider),
    storage: ref.watch(fileStorageServiceProvider),
    publishRootProvider: getApplicationDocumentsDirectory,
    onPublished: () => ref.read(whatsAppServiceProvider).notifyContentChanged(),
  ),
);

final packShareServiceProvider = Provider<PackShareService>(
  (ref) => PackShareService(
    dao: ref.watch(packDaoProvider),
    storage: ref.watch(fileStorageServiceProvider),
  ),
);

final themeStoreProvider = Provider<ThemeStore>(
  (ref) => ThemeStore(rootProvider: getApplicationDocumentsDirectory),
);

/// Starts as system, then hydrates from [themeStoreProvider]. [set] writes
/// through so the next launch can restore the last choice.
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final store = ref.watch(themeStoreProvider);
    unawaited(
      store.read().then((mode) {
        if (ref.mounted) {
          state = mode;
        }
      }),
    );
    return ThemeMode.system;
  }

  void set(ThemeMode mode) {
    state = mode;
    unawaited(ref.read(themeStoreProvider).write(mode));
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);
