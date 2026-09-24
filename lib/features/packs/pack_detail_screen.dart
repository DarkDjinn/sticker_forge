/// One pack: sticker grid, add/remove/reorder, validation banner,
/// per-app add-to-WhatsApp buttons.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../app/di.dart';
import '../../app/theme/tokens.dart';
import '../../common/animated_image_bytes.dart';
import '../../common/image_pick.dart';
import '../../common/widgets/checkerboard.dart';
import '../../common/widgets/pack_strip_preview.dart';
import '../../common/widgets/stored_image.dart';
import '../../domain/models.dart';
import '../../domain/pack_validator.dart';
import '../../domain/sticker_specs.dart';
import '../export/animated_sticker_import_service.dart';
import '../export/sticker_import_service.dart';
import '../whatsapp/providers.dart';
import '../whatsapp/whatsapp_service.dart';
import 'providers.dart';
import 'widgets/sticker_grid.dart';

const packDetailDuplicatePack = Key('packDetailDuplicatePack');
const packDetailSharePack = Key('packDetailSharePack');
const stickerSheetCopyToPack = Key('stickerSheetCopyToPack');
const packAddAnimatedGifButton = Key('packAddAnimatedGifButton');
const packAddAnimatedVideoButton = Key('packAddAnimatedVideoButton');
const packAddAnimatedVideoCameraButton = Key(
  'packAddAnimatedVideoCameraButton',
);
const packStillPackAnimatedImageSheet = Key('packStillPackAnimatedImageSheet');

class PackDetailScreen extends ConsumerWidget {
  const PackDetailScreen({super.key, required this.packIdentifier});

  final String packIdentifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final packState = ref.watch(packDetailProvider(packIdentifier));

    return packState.when(
      loading: () => const _QuietScaffold(child: CircularProgressIndicator()),
      error: (error, stackTrace) =>
          const _GoneView(headline: 'This pack did not load'),
      data: (pack) => pack == null
          ? const _GoneView(headline: 'This pack is gone')
          : _PackDetailView(pack: pack),
    );
  }
}

class _PackDetailView extends ConsumerWidget {
  const _PackDetailView({required this.pack});

  final StickerPack pack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Validation reads files, so it lands a beat after the pack itself; until
    // then there is nothing to warn about and nothing to install.
    final report = ref.watch(packValidationProvider(pack.identifier)).value;

    return Scaffold(
      appBar: AppBar(
        title: Text(pack.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit pack details',
            onPressed: () => context.pushNamed(
              'packEdit',
              pathParameters: {'id': pack.identifier},
            ),
          ),
          PopupMenuButton<_PackMenuAction>(
            tooltip: 'More pack actions',
            onSelected: (action) => _handleMenuAction(context, ref, action),
            itemBuilder: (menuContext) => [
              const PopupMenuItem(
                key: packDetailDuplicatePack,
                value: _PackMenuAction.duplicate,
                child: Text('Duplicate pack'),
              ),
              const PopupMenuItem(
                key: packDetailSharePack,
                value: _PackMenuAction.share,
                child: Text('Share pack'),
              ),
              PopupMenuItem(
                value: _PackMenuAction.delete,
                child: Text(
                  'Delete pack',
                  style: TextStyle(color: menuContext.colors.danger),
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppLayout.contentWidth),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final collection = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: constraints.maxHeight * 0.4,
                      ),
                      child: SingleChildScrollView(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pack.publisher,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              Text(
                                '${pack.stickers.length} stickers · ${pack.isAnimated ? 'Animated' : 'Static'} pack',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: context.colors.inkMuted),
                              ),
                              const SizedBox(height: AppSpacing.x2),
                              Wrap(
                                spacing: AppSpacing.x4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    'Stickers',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _addSticker(context, ref),
                                    icon: const Icon(Icons.add),
                                    label: const Text('Add sticker'),
                                  ),
                                ],
                              ),
                              if (pack.stickers.isEmpty)
                                Text(
                                  pack.isAnimated
                                      ? 'Add your first animated sticker — choose a GIF or video'
                                      : 'Add your first sticker — pick a photo',
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: StickerGrid(
                        stickers: pack.stickers,
                        errorStickerIds: _stickerIdsWithErrors(report),
                        onStickerTap: (sticker) =>
                            _openSticker(context, ref, sticker, report),
                        onAddSticker: () => _addSticker(context, ref),
                        onReorder: (orderedIds) => _reorder(ref, orderedIds),
                      ),
                    ),
                  ],
                );
                final publication = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (pack.trayImagePath.isNotEmpty ||
                        pack.stickers.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        child: Text(
                          'WhatsApp preview',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                    if (pack.trayImagePath.isNotEmpty ||
                        pack.stickers.isNotEmpty)
                      PackStripPreview(
                        tray: pack.trayImagePath.isEmpty
                            ? null
                            : _packStripTile(
                                pack.trayImagePath,
                                pack.identifier,
                                version: pack.imageDataVersion,
                              ),
                        tiles: [
                          for (final sticker in pack.stickers)
                            _packStripTile(
                              sticker.filePath,
                              sticker.id,
                              version: sticker.updatedAt,
                            ),
                        ],
                      ),
                    if (report != null && report.issues.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.x4,
                          AppSpacing.x2,
                          AppSpacing.x4,
                          0,
                        ),
                        child: _ValidationBanner(
                          report: report,
                          onTap: () => _showIssues(context, report),
                        ),
                      ),

                    _AddToWhatsAppRow(
                      packIdentifier: pack.identifier,
                      report: report,
                    ),
                  ],
                );
                if (constraints.maxWidth >= AppLayout.editorBreakpoint) {
                  return Row(
                    key: const Key('packWorkspaceWide'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: collection),
                      SizedBox(
                        width: 300,
                        child: SingleChildScrollView(child: publication),
                      ),
                    ],
                  );
                }
                return Column(
                  key: const Key('packWorkspaceCompact'),
                  children: [
                    Expanded(child: collection),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: constraints.maxHeight * 0.45,
                      ),
                      child: SingleChildScrollView(child: publication),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Set<String> _stickerIdsWithErrors(ValidationReport? report) {
    if (report == null) return const <String>{};
    return {
      for (final issue in report.errors)
        if (issue.stickerId != null) issue.stickerId!,
    };
  }

  Future<void> _reorder(WidgetRef ref, List<String> orderedIds) {
    return ref
        .read(packDaoProvider)
        .reorderStickers(pack.identifier, orderedIds);
  }

  // --- Delete the whole pack ------------------------------------------------

  Future<void> _handleMenuAction(
    BuildContext context,
    WidgetRef ref,
    _PackMenuAction action,
  ) {
    switch (action) {
      case _PackMenuAction.duplicate:
        return _duplicatePack(context, ref);
      case _PackMenuAction.share:
        return _sharePack(context, ref);
      case _PackMenuAction.delete:
        return _deletePack(context, ref);
    }
  }

  Future<void> _duplicatePack(BuildContext context, WidgetRef ref) async {
    final newId = await ref
        .read(packDaoProvider)
        .duplicatePack(pack.identifier);
    if (!context.mounted) return;
    context.pushNamed('packDetail', pathParameters: {'id': newId});
  }

  Future<void> _sharePack(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(packShareServiceProvider).sharePack(pack.identifier);
    } catch (error) {
      if (error is StateError || error is Exception) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't share this pack — try again")),
        );
        return;
      }
      rethrow;
    }
  }

  /// Drops the pack row (its stickers cascade) and then its whole directory
  /// on disk. The Android snapshot the ContentProvider serves is rebuilt
  /// from the database by the publisher, so nothing to do for it here.
  Future<void> _deletePack(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _DeletePackConfirmDialog(packName: pack.name),
    );
    if (confirmed != true || !context.mounted) return;

    // All three captured before the first await: deleting the row makes the
    // pack stream emit null, which swaps this widget out for the "pack is
    // gone" view, so neither `context` nor `ref` can be trusted afterwards.
    final router = GoRouter.of(context);
    final dao = ref.read(packDaoProvider);
    final storage = ref.read(fileStorageServiceProvider);

    await dao.deletePack(pack.identifier);
    await _bestEffort(
      () => storage.deletePackDirectory(pack.identifier),
      'directory for pack ${pack.identifier}',
    );
    // A deep-linked detail screen has nothing beneath it to pop back to.
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/');
    }
  }

  // --- Add a sticker --------------------------------------------------------

  /// 'Add sticker' opens a source sheet first. Still packs offer photos,
  /// camera, and import-as-is. Animated packs offer photos (GIF/WebP),
  /// a gallery video, or a camera video.
  Future<void> _addSticker(BuildContext context, WidgetRef ref) async {
    if (pack.isAnimated) {
      await _addAnimatedSticker(context, ref);
      return;
    }

    final choice = await showModalBottomSheet<_AddStickerChoice>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => const _AddStickerSheet(),
    );
    if (choice == null || !context.mounted) return;

    switch (choice) {
      case _AddStickerChoice.photos:
        await _pickAndOpenEditor(context, ref, ImageSource.gallery);
      case _AddStickerChoice.camera:
        await _pickAndOpenEditor(context, ref, ImageSource.camera);
      case _AddStickerChoice.importAsIs:
        await _pickAndImport(context, ref);
    }
  }

  Future<void> _addAnimatedSticker(BuildContext context, WidgetRef ref) async {
    final choice = await showModalBottomSheet<_AddAnimatedStickerChoice>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => const _AddAnimatedStickerSheet(),
    );
    if (choice == null || !context.mounted) return;

    switch (choice) {
      case _AddAnimatedStickerChoice.gif:
        await _pickAndImportAnimated(context, ref);
      case _AddAnimatedStickerChoice.videoPhotos:
        await _pickAndImportVideo(context, ref, ImageSource.gallery);
      case _AddAnimatedStickerChoice.videoCamera:
        await _pickAndImportVideo(context, ref, ImageSource.camera);
    }
  }

  /// Picks from [source]; a cancelled pick (null bytes) closes back to the
  /// grid with nothing else happening. Picked bytes mint a draft sticker id
  /// and open the editor for it — see editor_screen.dart's navigation
  /// contract doc comment.
  Future<void> _pickAndOpenEditor(
    BuildContext context,
    WidgetRef ref,
    ImageSource source,
  ) async {
    final picked = source == ImageSource.camera
        ? await ref
              .read(imagePickServiceProvider)
              .pickImageBytes(
                source: source,
                maxDimension: kStaticPickMaxDimension,
              )
        : await ref
              .read(imagePickServiceProvider)
              .pickImageBytes(source: source);
    if (picked == null || !context.mounted) return;

    var bytes = picked;
    if (source != ImageSource.camera) {
      if (looksLikeAnimatedContainer(bytes)) {
        await _showStillPackAnimatedImageSheet(context);
        return;
      }
      bytes = await _downscaleStillForStaticPack(bytes);
      if (!context.mounted) return;
    }

    final draftId = const Uuid().v4();
    final saved = await context.pushNamed<bool>(
      'stickerEditor',
      pathParameters: {'id': pack.identifier, 'stickerId': draftId},
      extra: bytes,
    );
    // The drift stream already refreshes the grid on save; only the
    // validation report (a separate provider, not stream-driven) needs a
    // nudge so the banner reflects the newly added sticker.
    if (saved == true && context.mounted) {
      ref.invalidate(packValidationProvider(pack.identifier));
    }
  }

  Future<void> _pickAndImport(BuildContext context, WidgetRef ref) async {
    final picked = await ref.read(imagePickServiceProvider).pickImageBytes();
    if (picked == null || !context.mounted) return;
    if (looksLikeAnimatedContainer(picked)) {
      await _showStillPackAnimatedImageSheet(context);
      return;
    }
    final bytes = await _downscaleStillForStaticPack(picked);
    if (!context.mounted) return;
    await _import(context, ref, bytes);
  }

  /// In-app still cap now that gallery/import picks omit `maxDimension`
  /// (the plugin's resize flattens GIFs). Undecodable bytes keep the
  /// original payload so the existing still path still runs.
  Future<Uint8List> _downscaleStillForStaticPack(Uint8List bytes) async {
    try {
      return await downscaleStillIfNeeded(
        bytes,
        maxDimension: kStaticPickMaxDimension,
      );
    } catch (_) {
      return bytes;
    }
  }

  Future<void> _showStillPackAnimatedImageSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => _SheetShell(
        key: packStillPackAnimatedImageSheet,
        title: 'This is an animated image',
        children: [
          Text(
            'Still packs flatten GIFs to one frame. Create an animated pack '
            'to keep the motion.',
            style: Theme.of(sheetContext).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.x5),
          FilledButton(
            onPressed: () => Navigator.of(sheetContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _import(
    BuildContext context,
    WidgetRef ref,
    Uint8List bytes,
  ) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => const _ImportProgressDialog(),
      ),
    );

    StickerImportException? failure;
    try {
      await ref
          .read(stickerImportServiceProvider)
          .importImageAsSticker(
            packIdentifier: pack.identifier,
            imageBytes: bytes,
          );
    } on StickerImportException catch (error) {
      failure = error;
    } finally {
      if (navigator.mounted) navigator.pop();
    }

    // Success needs no toast: the new cell scaling into the grid is the
    // feedback.
    if (failure == null || !context.mounted) return;
    final retry = await _showImportFailure(context, failure);
    if (retry != true || !context.mounted) return;
    await _pickAndImport(context, ref);
  }

  Future<bool?> _showImportFailure(
    BuildContext context,
    StickerImportException failure,
  ) {
    return showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => _SheetShell(
        title: 'This photo did not become a sticker',
        children: [
          Text(
            failure.message,
            style: Theme.of(sheetContext).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.x5),
          FilledButton(
            onPressed: () => Navigator.of(sheetContext).pop(true),
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  // --- Add a sticker (animated packs) ---------------------------------------

  Future<void> _pickAndImportAnimated(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final bytes = await ref.read(imagePickServiceProvider).pickImageBytes();
    if (bytes == null || !context.mounted) return;
    await _importAnimated(context, ref, bytes);
  }

  Future<void> _importAnimated(
    BuildContext context,
    WidgetRef ref,
    Uint8List bytes,
  ) async {
    await _runAnimatedImport(
      context,
      ref,
      import: () => ref
          .read(animatedStickerImportServiceProvider)
          .importAnimatedImageAsSticker(
            packIdentifier: pack.identifier,
            imageBytes: bytes,
          ),
      onRetry: () => _pickAndImportAnimated(context, ref),
    );
  }

  Future<void> _pickAndImportVideo(
    BuildContext context,
    WidgetRef ref,
    ImageSource source,
  ) async {
    final path = await ref
        .read(imagePickServiceProvider)
        .pickVideoPath(source: source);
    if (path == null || !context.mounted) return;
    await _runAnimatedImport(
      context,
      ref,
      import: () => ref
          .read(animatedStickerImportServiceProvider)
          .importVideoAsSticker(
            packIdentifier: pack.identifier,
            videoPath: path,
          ),
      onRetry: () => _pickAndImportVideo(context, ref, source),
    );
  }

  Future<void> _runAnimatedImport(
    BuildContext context,
    WidgetRef ref, {
    required Future<Sticker> Function() import,
    required Future<void> Function() onRetry,
  }) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => const _ImportProgressDialog(),
      ),
    );

    AnimatedStickerImportException? failure;
    Sticker? sticker;
    try {
      sticker = await import();
    } on AnimatedStickerImportException catch (error) {
      failure = error;
    } finally {
      if (navigator.mounted) navigator.pop();
    }

    if (failure != null) {
      if (!context.mounted) return;
      final retry = await _showAnimatedImportFailure(context, failure);
      if (retry != true || !context.mounted) return;
      await onRetry();
      return;
    }

    // The sticker is already in the pack, so validation can refresh
    // before the frame editor returns.
    if (sticker == null || !context.mounted) return;
    ref.invalidate(packValidationProvider(pack.identifier));
    await context.pushNamed(
      'frameEditor',
      pathParameters: {'id': pack.identifier, 'stickerId': sticker.id},
    );
  }

  Future<bool?> _showAnimatedImportFailure(
    BuildContext context,
    AnimatedStickerImportException failure,
  ) {
    return showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => _SheetShell(
        title: 'This image did not become a sticker',
        children: [
          Text(
            failure.code == 'not_animated'
                ? 'That pick was a still image. Choose a GIF or animated '
                      'WebP from photos, or add a video.'
                : failure.message,
            style: Theme.of(sheetContext).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.x5),
          FilledButton(
            onPressed: () => Navigator.of(sheetContext).pop(true),
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  // --- Edit or remove a sticker ----------------------------------------------

  Future<void> _openSticker(
    BuildContext context,
    WidgetRef ref,
    Sticker sticker,
    ValidationReport? report,
  ) async {
    final action = await showModalBottomSheet<_StickerSheetAction>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => _StickerSheet(
        sticker: sticker,
        packIdentifier: pack.identifier,
        isAnimated: pack.isAnimated,
        issues: report?.issuesFor(sticker.id) ?? const <ValidationIssue>[],
      ),
    );
    if (!context.mounted) return;

    switch (action) {
      case _StickerSheetAction.edit:
        await _editSticker(context, ref, sticker);
      case _StickerSheetAction.remove:
        await _removeSticker(context, ref, sticker);
      case null:
        break;
    }
  }

  /// Static packs re-open [EditorScreen] with extra null (the controller
  /// loads `projectJson`). Animated packs open the frame editor instead.
  Future<void> _editSticker(
    BuildContext context,
    WidgetRef ref,
    Sticker sticker,
  ) async {
    final saved = pack.isAnimated
        ? await context.pushNamed<bool>(
            'frameEditor',
            pathParameters: {'id': pack.identifier, 'stickerId': sticker.id},
          )
        : await context.pushNamed<bool>(
            'stickerEditor',
            pathParameters: {'id': pack.identifier, 'stickerId': sticker.id},
          );
    if (saved == true && context.mounted) {
      ref.invalidate(packValidationProvider(pack.identifier));
    }
  }

  Future<void> _removeSticker(
    BuildContext context,
    WidgetRef ref,
    Sticker sticker,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => const _RemoveConfirmDialog(),
    );
    if (confirmed != true || !context.mounted) return;

    final dao = ref.read(packDaoProvider);
    final storage = ref.read(fileStorageServiceProvider);

    await dao.deleteSticker(pack.identifier, sticker.id);
    // The exported bytes and the editor working assets would otherwise sit
    // on disk forever once the row is gone.
    await _bestEffort(
      () => storage.deleteFile(sticker.filePath),
      'file ${sticker.filePath}',
    );
    await _bestEffort(
      () => storage.deleteEditorAssets(pack.identifier, sticker.id),
      'editor assets for sticker ${sticker.id}',
    );
  }

  // --- Validation details ---------------------------------------------------

  Future<void> _showIssues(BuildContext context, ValidationReport report) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => _IssuesSheet(pack: pack, report: report),
    );
  }
}

enum _PackMenuAction { duplicate, share, delete }

Widget _packStripTile(String path, String seed, {required Object? version}) {
  return Padding(
    padding: const EdgeInsets.only(right: AppSpacing.x2),
    child: SizedBox(
      width: AppSpacing.x12,
      height: AppSpacing.x12,
      child: StoredImage(
        path: path,
        version: version,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) =>
            ColoredBox(color: Color(0xFF000000 | (seed.hashCode & 0x00FFFFFF))),
      ),
    ),
  );
}

/// Runs a file-system cleanup whose failure must not reach the user: the
/// database row is the source of truth, so an undeletable file is a leak to
/// log, never a reason to abort the flow that already succeeded.
Future<void> _bestEffort(
  Future<void> Function() delete,
  String description,
) async {
  try {
    await delete();
  } catch (error) {
    debugPrint('StickerForge: could not delete $description — $error');
  }
}

/// The issue the banner and the install-blocked line lead with: pack-level
/// errors first, then sticker errors, then the same order for warnings.
ValidationIssue? _headlineIssue(ValidationReport report) {
  bool isError(ValidationIssue issue) =>
      issue.severity == ValidationSeverity.error;

  final ordered = [
    ...report.packIssues.where(isError),
    ...report.errors.where((issue) => issue.stickerId != null),
    ...report.packIssues.where((issue) => !isError(issue)),
    ...report.warnings.where((issue) => issue.stickerId != null),
  ];
  return ordered.isEmpty ? null : ordered.first;
}

class _ValidationBanner extends StatelessWidget {
  const _ValidationBanner({required this.report, required this.onTap});

  final ValidationReport report;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final headline = _headlineIssue(report);
    if (headline == null) return const SizedBox.shrink();

    final hasErrors = report.errors.isNotEmpty;
    final accent = hasErrors ? colors.danger : colors.inkMuted;
    final remaining = report.issues.length - 1;

    return MergeSemantics(
      child: Semantics(
        hint: 'Opens every problem in this pack',
        child: Material(
          color: colors.surfaceRaised,
          borderRadius: BorderRadius.circular(AppRadii.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(width: AppSpacing.x1, color: accent),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.x3),
                      child: Row(
                        children: [
                          Icon(
                            hasErrors
                                ? Icons.error_outline
                                : Icons.info_outline,
                            color: accent,
                          ),
                          const SizedBox(width: AppSpacing.x3),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  headline.message,
                                  style: textTheme.bodyMedium,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (remaining > 0)
                                  Text(
                                    'and $remaining more',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.inkMuted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: AppSpacing.x2),
                          Icon(Icons.chevron_right, color: colors.inkMuted),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IssuesSheet extends StatelessWidget {
  const _IssuesSheet({required this.pack, required this.report});

  final StickerPack pack;
  final ValidationReport report;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.colors;
    final packIssues = _orderedBySeverity(report.packIssues);

    return _SheetShell(
      title: report.errors.isEmpty ? 'Worth a look' : 'What needs fixing',
      children: [
        for (final issue in packIssues) _IssueRow(issue: issue),
        for (var index = 0; index < pack.stickers.length; index++)
          ..._stickerSection(context, index, textTheme, colors),
      ],
    );
  }

  List<Widget> _stickerSection(
    BuildContext context,
    int index,
    TextTheme textTheme,
    AppColors colors,
  ) {
    final sticker = pack.stickers[index];
    final issues = _orderedBySeverity(report.issuesFor(sticker.id));
    if (issues.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(
          top: AppSpacing.x4,
          bottom: AppSpacing.x1,
        ),
        child: Text(
          'Sticker ${index + 1}',
          style: textTheme.labelMedium?.copyWith(color: colors.inkMuted),
        ),
      ),
      for (final issue in issues) _IssueRow(issue: issue),
    ];
  }

  List<ValidationIssue> _orderedBySeverity(List<ValidationIssue> issues) => [
    ...issues.where((issue) => issue.severity == ValidationSeverity.error),
    ...issues.where((issue) => issue.severity == ValidationSeverity.warning),
  ];
}

class _IssueRow extends StatelessWidget {
  const _IssueRow({required this.issue});

  final ValidationIssue issue;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isError = issue.severity == ValidationSeverity.error;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.x2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.info_outline,
            size: AppSpacing.x5,
            color: isError ? colors.danger : colors.inkMuted,
          ),
          const SizedBox(width: AppSpacing.x3),
          Expanded(
            child: Text(
              issue.message,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

enum _StickerSheetAction { edit, remove }

const stickerSheetEmojisField = Key('stickerSheetEmojisField');
const stickerSheetAccessibilityField = Key('stickerSheetAccessibilityField');
const stickerSheetSaveMetadata = Key('stickerSheetSaveMetadata');
const stickerSheetTrimButton = Key('stickerSheetTrimButton');

class _StickerSheet extends ConsumerStatefulWidget {
  const _StickerSheet({
    required this.sticker,
    required this.packIdentifier,
    required this.isAnimated,
    required this.issues,
  });

  final Sticker sticker;
  final String packIdentifier;
  final bool isAnimated;
  final List<ValidationIssue> issues;

  @override
  ConsumerState<_StickerSheet> createState() => _StickerSheetState();
}

class _StickerSheetState extends ConsumerState<_StickerSheet> {
  static const double _previewMaxSide = AppSpacing.x12 * 3;

  /// Share of the screen width the preview may take on a phone too narrow
  /// for [_previewMaxSide] to leave room for the sheet's own padding.
  static const double _previewWidthFraction = 0.4;

  late final TextEditingController _emojisController;
  late final TextEditingController _accessibilityController;

  @override
  void initState() {
    super.initState();
    _emojisController = TextEditingController(
      text: widget.sticker.emojis.join(),
    );
    _accessibilityController = TextEditingController(
      text: widget.sticker.accessibilityText ?? '',
    );
  }

  @override
  void dispose() {
    _emojisController.dispose();
    _accessibilityController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const canEdit = true;
    final previewSide = min(
      _previewMaxSide,
      MediaQuery.sizeOf(context).width * _previewWidthFraction,
    );
    final accessibilityMaxLength = widget.isAnimated
        ? StickerSpecs.maxAccessibilityTextAnimated
        : StickerSpecs.maxAccessibilityTextStatic;
    final copyDestinations = _copyDestinations();

    return _SheetShell(
      title: 'This sticker',
      children: [
        Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.card),
            child: SizedBox(
              // Keyed so the narrow-phone layout test can measure it.
              key: const Key('stickerSheetPreview'),
              width: previewSide,
              height: previewSide,
              child: Checkerboard(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.x3),
                  child: StoredImage(
                    path: widget.sticker.filePath,
                    version: widget.sticker.updatedAt,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) => Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: colors.inkMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.x4),
        for (final issue in widget.issues) _IssueRow(issue: issue),
        const SizedBox(height: AppSpacing.x2),
        TextField(
          key: stickerSheetEmojisField,
          controller: _emojisController,
          decoration: InputDecoration(
            labelText: 'Emoji',
            hintText: 'Up to 3 emoji',
            fillColor: colors.surface,
            filled: true,
          ),
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: AppSpacing.x4),
        TextField(
          key: stickerSheetAccessibilityField,
          controller: _accessibilityController,
          decoration: InputDecoration(
            labelText: 'Accessibility text',
            fillColor: colors.surface,
            filled: true,
          ),
          maxLength: accessibilityMaxLength,
          textInputAction: TextInputAction.done,
        ),
        const SizedBox(height: AppSpacing.x2),
        Semantics(
          button: true,
          label: 'Save details',
          child: TextButton(
            key: stickerSheetSaveMetadata,
            onPressed: _saveMetadata,
            child: const Text('Save details'),
          ),
        ),
        if (copyDestinations.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.x2),
          Semantics(
            button: true,
            label: 'Copy to pack',
            child: TextButton(
              key: stickerSheetCopyToPack,
              onPressed: () => _copyToPack(copyDestinations),
              child: const Text('Copy to pack'),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.x2),
        if (canEdit) ...[
          Semantics(
            button: true,
            label: 'Edit sticker',
            child: TextButton.icon(
              onPressed: () =>
                  Navigator.of(context).pop(_StickerSheetAction.edit),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edit sticker'),
            ),
          ),
          const SizedBox(height: AppSpacing.x2),
        ],
        Semantics(
          button: true,
          label: 'Remove sticker',
          child: TextButton.icon(
            onPressed: () =>
                Navigator.of(context).pop(_StickerSheetAction.remove),
            style: TextButton.styleFrom(foregroundColor: colors.danger),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remove sticker'),
          ),
        ),
      ],
    );
  }

  Future<void> _saveMetadata() async {
    final trimmedA11y = _accessibilityController.text.trim();
    // copyWith cannot write a null accessibilityText (null means "keep"),
    // so a cleared field has to go through the constructor.
    final updated = Sticker(
      id: widget.sticker.id,
      filePath: widget.sticker.filePath,
      emojis: _emojisFromField(),
      accessibilityText: trimmedA11y.isEmpty ? null : trimmedA11y,
      sortOrder: widget.sticker.sortOrder,
      projectJson: widget.sticker.projectJson,
    );
    await ref
        .read(packDaoProvider)
        .upsertSticker(widget.packIdentifier, updated);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  List<StickerPack> _copyDestinations() {
    final packs = ref.watch(packListProvider).value;
    if (packs == null) return const [];
    return [
      for (final pack in packs)
        if (pack.identifier != widget.packIdentifier &&
            pack.isAnimated == widget.isAnimated)
          pack,
    ];
  }

  Future<void> _copyToPack(List<StickerPack> destinations) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return SimpleDialog(
          title: const Text('Copy to pack'),
          children: [
            for (final dest in destinations)
              SimpleDialogOption(
                onPressed: () =>
                    Navigator.of(dialogContext).pop(dest.identifier),
                child: Text(dest.name),
              ),
          ],
        );
      },
    );
    if (chosen == null || !mounted) return;
    await ref
        .read(packDaoProvider)
        .copyStickerToPack(
          fromPackId: widget.packIdentifier,
          stickerId: widget.sticker.id,
          toPackId: chosen,
        );
  }

  List<String> _emojisFromField() {
    final graphemes = _emojisController.text
        .trim()
        .characters
        .where((grapheme) => grapheme.trim().isNotEmpty)
        .take(StickerSpecs.maxEmojisPerSticker)
        .toList();
    return graphemes.isEmpty ? const ['🙂'] : graphemes;
  }
}

enum _AddStickerChoice { photos, camera, importAsIs }

enum _AddAnimatedStickerChoice { gif, videoPhotos, videoCamera }

/// The source sheet behind 'Add sticker': gallery/camera both open the
/// editor on the picked photo; 'Import as-is' keeps the pre-editor direct
/// path for ready-made sticker files.
class _AddStickerSheet extends StatelessWidget {
  const _AddStickerSheet();

  @override
  Widget build(BuildContext context) {
    return _SheetShell(
      title: 'Add a sticker',
      children: [
        _AddStickerOption(
          icon: Icons.photo_library_outlined,
          label: 'From photos',
          onTap: () => Navigator.of(context).pop(_AddStickerChoice.photos),
        ),
        const SizedBox(height: AppSpacing.x2),
        _AddStickerOption(
          icon: Icons.photo_camera_outlined,
          label: 'Take a photo',
          onTap: () => Navigator.of(context).pop(_AddStickerChoice.camera),
        ),
        const SizedBox(height: AppSpacing.x2),
        _AddStickerOption(
          icon: Icons.upload_file_outlined,
          label: 'Import as-is',
          onTap: () => Navigator.of(context).pop(_AddStickerChoice.importAsIs),
        ),
      ],
    );
  }
}

class _AddAnimatedStickerSheet extends StatelessWidget {
  const _AddAnimatedStickerSheet();

  @override
  Widget build(BuildContext context) {
    return _SheetShell(
      title: 'Add a sticker',
      children: [
        _AddStickerOption(
          key: packAddAnimatedGifButton,
          icon: Icons.photo_library_outlined,
          label: 'From photos',
          onTap: () => Navigator.of(context).pop(_AddAnimatedStickerChoice.gif),
        ),
        const SizedBox(height: AppSpacing.x2),
        _AddStickerOption(
          key: packAddAnimatedVideoButton,
          icon: Icons.video_library_outlined,
          label: 'Video from photos',
          onTap: () =>
              Navigator.of(context).pop(_AddAnimatedStickerChoice.videoPhotos),
        ),
        const SizedBox(height: AppSpacing.x2),
        _AddStickerOption(
          key: packAddAnimatedVideoCameraButton,
          icon: Icons.videocam_outlined,
          label: 'Record a video',
          onTap: () =>
              Navigator.of(context).pop(_AddAnimatedStickerChoice.videoCamera),
        ),
      ],
    );
  }
}

class _AddStickerOption extends StatelessWidget {
  const _AddStickerOption({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppRadii.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: AppSpacing.x3,
              horizontal: AppSpacing.x3,
            ),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.accent.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox(
                    width: AppSpacing.x10,
                    height: AppSpacing.x10,
                    child: Center(child: Icon(icon, color: colors.accent)),
                  ),
                ),
                const SizedBox(width: AppSpacing.x3),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RemoveConfirmDialog extends StatelessWidget {
  const _RemoveConfirmDialog();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return AlertDialog(
      title: const Text('Remove this sticker?'),
      content: const Text('It leaves this pack for good.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep it'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: TextButton.styleFrom(foregroundColor: colors.danger),
          child: const Text('Remove'),
        ),
      ],
    );
  }
}

class _DeletePackConfirmDialog extends StatelessWidget {
  const _DeletePackConfirmDialog({required this.packName});

  final String packName;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return AlertDialog(
      title: Text('Delete "$packName"?'),
      content: const Text(
        'Its stickers are deleted from this phone. WhatsApp keeps its copy '
        'until you remove the pack there.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: TextButton.styleFrom(foregroundColor: colors.danger),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}

class _AddToWhatsAppRow extends ConsumerWidget {
  const _AddToWhatsAppRow({required this.packIdentifier, required this.report});

  final String packIdentifier;
  final ValidationReport? report;

  PackInstallState? _stateFor(WidgetRef ref, WhatsAppTarget target) {
    return ref
        .watch(
          packInstallStateProvider((packId: packIdentifier, target: target)),
        )
        .value;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final whatsapp = _stateFor(ref, WhatsAppTarget.whatsapp);
    final business = _stateFor(ref, WhatsAppTarget.whatsappBusiness);

    // An app that cannot take stickers gets no button at all — no dead chrome.
    final showWhatsApp = _isUsable(whatsapp);
    final showBusiness = _isUsable(business);
    if (!showWhatsApp && !showBusiness) return const SizedBox.shrink();

    final currentReport = report;
    final installable = currentReport?.isInstallable ?? false;
    final blockedReason = currentReport == null || installable
        ? null
        : _headlineIssue(currentReport)?.message;
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (blockedReason != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.x2),
                child: Text(
                  blockedReason,
                  style: textTheme.bodySmall?.copyWith(color: colors.inkMuted),
                ),
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showWhatsApp)
                  SizedBox(
                    child: _TargetButton(
                      packIdentifier: packIdentifier,
                      target: WhatsAppTarget.whatsapp,
                      state: whatsapp!,
                      installable: installable,
                      addLabel: 'Add to WhatsApp',
                      updateLabel: 'Update in WhatsApp',
                    ),
                  ),
                if (showWhatsApp && showBusiness)
                  const SizedBox(height: AppSpacing.x2),
                if (showBusiness)
                  SizedBox(
                    child: _TargetButton(
                      packIdentifier: packIdentifier,
                      target: WhatsAppTarget.whatsappBusiness,
                      state: business!,
                      installable: installable,
                      addLabel: 'Add to WA Business',
                      updateLabel: 'Update in WA Business',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  bool _isUsable(PackInstallState? state) =>
      state != null && state != PackInstallState.whatsappUnavailable;
}

class _TargetButton extends ConsumerStatefulWidget {
  const _TargetButton({
    required this.packIdentifier,
    required this.target,
    required this.state,
    required this.installable,
    required this.addLabel,
    required this.updateLabel,
  });

  final String packIdentifier;
  final WhatsAppTarget target;
  final PackInstallState state;
  final bool installable;
  final String addLabel;

  /// Shown once the pack is already in the target app: re-sending the add
  /// intent is what makes it pick up edited stickers, so this stays live.
  final String updateLabel;

  @override
  ConsumerState<_TargetButton> createState() => _TargetButtonState();
}

class _TargetButtonState extends ConsumerState<_TargetButton> {
  /// Guards a handoff already in flight against a second tap landing before
  /// it resolves. Deliberately not surfaced through `setState` — the modal
  /// progress dialog already tells the user something is happening.
  bool _sending = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    if (widget.state == PackInstallState.installed) {
      return Semantics(
        button: true,
        label: widget.updateLabel,
        child: OutlinedButton(
          onPressed: widget.installable
              ? () => _handleTap(isUpdate: true)
              : null,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, AppSizes.minTouchTarget),
            foregroundColor: colors.success,
            disabledForegroundColor: colors.inkMuted,
            side: BorderSide(
              color: widget.installable ? colors.success : colors.inkMuted,
            ),
          ),
          child: Text(widget.updateLabel),
        ),
      );
    }

    return Semantics(
      button: true,
      label: widget.addLabel,
      child: FilledButton(
        onPressed: widget.installable ? () => _handleTap() : null,
        style: FilledButton.styleFrom(
          minimumSize: const Size(double.infinity, AppSizes.minTouchTarget),
          disabledBackgroundColor: colors.surfaceRaised,
          disabledForegroundColor: colors.inkMuted,
        ),
        child: Text(widget.addLabel),
      ),
    );
  }

  Future<void> _handleTap({bool isUpdate = false}) async {
    if (_sending) return;
    _sending = true;
    try {
      await _addToWhatsApp(isUpdate: isUpdate);
    } finally {
      _sending = false;
    }
  }

  /// One flow for both cases: an update is the same add intent re-sent,
  /// which is what makes the target app re-read the pack. [isUpdate] only
  /// decides whether the success snackbar explains the refresh.
  Future<void> _addToWhatsApp({required bool isUpdate}) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => const _WhatsAppProgressDialog(),
      ),
    );

    AddPackResult? result;
    WhatsAppException? failure;
    try {
      // Android only: publish current bytes first so the ContentProvider
      // WhatsApp queries mid-handoff serves up-to-date data.
      if (!kIsWeb && Platform.isAndroid) {
        await ref.read(packPublisherProvider).publishAll();
      }
      result = await ref
          .read(whatsAppServiceProvider)
          .addPack(widget.packIdentifier, widget.target);
    } on WhatsAppException catch (error) {
      failure = error;
    } finally {
      if (navigator.mounted) navigator.pop();
    }

    if (!mounted) return;

    if (failure != null) {
      final retry = await _showOutcomeSheet(
        message: failure.message,
        actionLabel: 'Try again',
      );
      if (retry == true && mounted) await _addToWhatsApp(isUpdate: isUpdate);
      return;
    }

    // Both targets may have changed regardless of outcome: added flips this
    // button, and even a user-initiated cancel can leave WhatsApp's
    // whitelist in a new state.
    _invalidateInstallStates();

    final outcome = result!;
    if (outcome.status != AddPackStatus.cancelled) {
      // Adding a pack for the first time needs no toast — the button
      // flipping is the feedback. An update looks like nothing happened
      // until WhatsApp is reopened, so it needs saying out loud.
      if (isUpdate) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Sent to WhatsApp — stickers refresh when it reopens.',
            ),
          ),
        );
      }
      return;
    }
    final message = outcome.message;
    if (message != null && mounted) {
      await _showOutcomeSheet(message: message, actionLabel: 'Close');
    }
  }

  void _invalidateInstallStates() {
    ref.invalidate(
      packInstallStateProvider((
        packId: widget.packIdentifier,
        target: WhatsAppTarget.whatsapp,
      )),
    );
    ref.invalidate(
      packInstallStateProvider((
        packId: widget.packIdentifier,
        target: WhatsAppTarget.whatsappBusiness,
      )),
    );
  }

  Future<bool?> _showOutcomeSheet({
    required String message,
    required String actionLabel,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => _SheetShell(
        title: 'WhatsApp said no',
        children: [
          Text(message, style: Theme.of(sheetContext).textTheme.bodyMedium),
          const SizedBox(height: AppSpacing.x5),
          FilledButton(
            onPressed: () => Navigator.of(sheetContext).pop(true),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

class _WhatsAppProgressDialog extends StatelessWidget {
  const _WhatsAppProgressDialog();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.x5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: AppSpacing.x6,
                height: AppSpacing.x6,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: AppSpacing.x4),
              Flexible(
                child: Text(
                  'Sending to WhatsApp',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared bottom-sheet frame: title, padded scrollable body, safe bottom.
class _SheetShell extends StatelessWidget {
  const _SheetShell({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.x5,
          AppSpacing.x5,
          AppSpacing.x5,
          AppSpacing.x5 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: AppSpacing.x2),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.x4),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _ImportProgressDialog extends StatelessWidget {
  const _ImportProgressDialog();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.x5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: AppSpacing.x6,
                height: AppSpacing.x6,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: AppSpacing.x4),
              Flexible(
                child: Text(
                  'Making your sticker',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuietScaffold extends StatelessWidget {
  const _QuietScaffold({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Center(child: child),
    );
  }
}

class _GoneView extends StatelessWidget {
  const _GoneView({required this.headline});

  final String headline;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return _QuietScaffold(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.x6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(headline, style: textTheme.headlineSmall),
            const SizedBox(height: AppSpacing.x5),
            FilledButton(
              onPressed: () => context.go('/'),
              child: const Text('Back to your stickers'),
            ),
          ],
        ),
      ),
    );
  }
}
