/// A single pack's tile in the home grid: tray icon, name, sticker count,
/// and per-target install badges.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/di.dart';
import '../../../app/theme/tokens.dart';
import '../../../common/widgets/die_cut_thumbnail.dart';
import '../../../common/widgets/stored_image.dart';
import '../../../domain/models.dart';
import '../../whatsapp/providers.dart';

class PackCard extends ConsumerWidget {
  const PackCard({super.key, required this.pack});

  final StickerPack pack;

  static String _stickerCountLabel(int count) {
    if (count == 0) return 'Empty';
    if (count == 1) return '1 sticker';
    return '$count stickers';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final countLabel = _stickerCountLabel(pack.stickers.length);

    return Material(
      color: colors.surfaceRaised,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
        side: BorderSide(color: colors.ink.withValues(alpha: 0.08), width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.pushNamed(
          'packDetail',
          pathParameters: {'id': pack.identifier},
        ),
        onLongPress: () => _onLongPress(context, ref),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSizes.minTouchTarget),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.x3),
                  child: _PackPreview(pack: pack),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.x3,
                  0,
                  AppSpacing.x3,
                  AppSpacing.x3,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            pack.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: 'More options for ${pack.name}',
                          icon: const Icon(Icons.more_horiz),
                          onPressed: () => _onLongPress(context, ref),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.x1),
                    Text(
                      countLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.inkMuted,
                      ),
                    ),
                    _InstallBadgeRow(packId: pack.identifier),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onLongPress(BuildContext context, WidgetRef ref) async {
    final action = await showModalBottomSheet<_PackCardAction>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => const _PackCardSheet(),
    );
    if (action != _PackCardAction.delete || !context.mounted) return;
    await _deletePack(context, ref);
  }

  /// Same confirm + dao/storage path as pack detail. Stays on the list:
  /// `watchAllPacks` drops the card once the row is gone.
  Future<void> _deletePack(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _DeletePackConfirmDialog(packName: pack.name),
    );
    if (confirmed != true || !context.mounted) return;

    final dao = ref.read(packDaoProvider);
    final storage = ref.read(fileStorageServiceProvider);

    await dao.deletePack(pack.identifier);
    await _bestEffort(
      () => storage.deletePackDirectory(pack.identifier),
      'directory for pack ${pack.identifier}',
    );
  }
}

enum _PackCardAction { delete }

class _PackCardSheet extends StatelessWidget {
  const _PackCardSheet();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.x3,
          AppSpacing.x2,
          AppSpacing.x3,
          AppSpacing.x3,
        ),
        child: ListTile(
          leading: Icon(Icons.delete_outline, color: colors.danger),
          title: Text('Delete pack', style: TextStyle(color: colors.danger)),
          onTap: () => Navigator.of(context).pop(_PackCardAction.delete),
        ),
      ),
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

class _PackPreview extends StatelessWidget {
  const _PackPreview({required this.pack});
  final StickerPack pack;
  @override
  Widget build(BuildContext context) {
    if (pack.stickers.isEmpty) return _PackTray(pack: pack);
    return Row(
      children: [
        for (final sticker in pack.stickers.take(3))
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.x2),
              child: StoredImage(
                path: sticker.filePath,
                version: sticker.updatedAt,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
                errorBuilder: (context, error, stackTrace) =>
                    _PackTray(pack: pack),
              ),
            ),
          ),
      ],
    );
  }
}

/// Tray thumbnail on the sticker sheet: the pack's tray image, or a quiet
/// placeholder when there is none (or the file has gone missing).
class _PackTray extends StatelessWidget {
  const _PackTray({required this.pack});

  final StickerPack pack;

  @override
  Widget build(BuildContext context) {
    final hasTrayImage = pack.trayImagePath.isNotEmpty;

    return DieCutThumbnail(
      seedId: pack.identifier,
      child: hasTrayImage
          ? StoredImage(
              path: pack.trayImagePath,
              version: pack.imageDataVersion,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) =>
                  const _TrayPlaceholder(),
            )
          : const _TrayPlaceholder(),
    );
  }
}

class _TrayPlaceholder extends StatelessWidget {
  const _TrayPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: context.colors.surfaceRaised,
      alignment: Alignment.center,
      child: Icon(Icons.photo_outlined, color: context.colors.inkMuted),
    );
  }
}

/// Renders one quiet pill per WhatsApp target the pack is currently
/// installed into. Absence of a pill is the signal that it is not installed
/// there — no "not installed" state is ever shown.
class _InstallBadgeRow extends ConsumerWidget {
  const _InstallBadgeRow({required this.packId});

  final String packId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final whatsapp = ref.watch(
      packInstallStateProvider((
        packId: packId,
        target: WhatsAppTarget.whatsapp,
      )),
    );
    final whatsappBusiness = ref.watch(
      packInstallStateProvider((
        packId: packId,
        target: WhatsAppTarget.whatsappBusiness,
      )),
    );

    final colors = context.colors;
    final badges = <Widget>[
      if (whatsapp.value == PackInstallState.installed)
        _InstallBadge(label: 'In WhatsApp', tint: colors.pop),
      if (whatsappBusiness.value == PackInstallState.installed)
        _InstallBadge(label: 'In WA Business', tint: colors.accent),
    ];

    if (badges.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.x2),
      child: Wrap(
        spacing: AppSpacing.x1,
        runSpacing: AppSpacing.x1,
        children: badges,
      ),
    );
  }
}

class _InstallBadge extends StatelessWidget {
  const _InstallBadge({required this.label, required this.tint});

  final String label;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.x2,
        vertical: AppSpacing.x1,
      ),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: context.colors.ink),
      ),
    );
  }
}
