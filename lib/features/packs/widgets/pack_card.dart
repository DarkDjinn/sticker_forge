/// A single pack's tile in the home grid: tray icon, name, sticker count,
/// and per-target install badges.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/tokens.dart';
import '../../../common/widgets/die_cut_thumbnail.dart';
import '../../../domain/models.dart';
import '../../whatsapp/providers.dart';

class PackCard extends StatelessWidget {
  const PackCard({super.key, required this.pack});

  final StickerPack pack;

  static String _stickerCountLabel(int count) {
    if (count == 0) return 'Empty';
    if (count == 1) return '1 sticker';
    return '$count stickers';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final countLabel = _stickerCountLabel(pack.stickers.length);

    return Semantics(
      label: '${pack.name}, $countLabel',
      button: true,
      // excludeSemantics drops the InkWell's internal tap action node, so the
      // activation must be re-exposed here or screen readers can't open packs.
      onTap: () => context.pushNamed(
        'packDetail',
        pathParameters: {'id': pack.identifier},
      ),
      excludeSemantics: true,
      child: Material(
        color: colors.surfaceRaised,
        borderRadius: BorderRadius.circular(AppRadii.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.pushNamed(
            'packDetail',
            pathParameters: {'id': pack.identifier},
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppSizes.minTouchTarget,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.x3),
                    child: _PackTray(pack: pack),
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
                      Text(
                        pack.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall,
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
      ),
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
          ? Image.file(
              File(pack.trayImagePath),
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
      packInstallStateProvider(
        (packId: packId, target: WhatsAppTarget.whatsapp),
      ),
    );
    final whatsappBusiness = ref.watch(
      packInstallStateProvider(
        (packId: packId, target: WhatsAppTarget.whatsappBusiness),
      ),
    );

    final badges = <Widget>[
      if (whatsapp.value == PackInstallState.installed)
        const _InstallBadge(label: 'In WhatsApp'),
      if (whatsappBusiness.value == PackInstallState.installed)
        const _InstallBadge(label: 'In WA Business'),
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
  const _InstallBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.x2,
        vertical: AppSpacing.x1,
      ),
      decoration: BoxDecoration(
        color: colors.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: colors.success),
      ),
    );
  }
}
