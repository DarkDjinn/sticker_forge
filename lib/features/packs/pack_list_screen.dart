/// Home screen: the user's packs as a grid of sticker-sheet cards.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/di.dart';
import '../../app/theme/tokens.dart';
import '../../common/widgets/die_cut_thumbnail.dart';
import '../../domain/models.dart';
import '../../domain/sticker_specs.dart';
import 'providers.dart';
import 'widgets/pack_card.dart';

const packListThemeToggle = Key('packListThemeToggle');
const packListPackLimitBanner = Key('packListPackLimitBanner');

class PackListScreen extends ConsumerWidget {
  const PackListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final packsAsync = ref.watch(packListProvider);
    final themeMode = ref.watch(themeModeProvider);
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final fadeDuration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 200);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Stickers',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        actions: [
          IconButton(
            key: packListThemeToggle,
            icon: Icon(_themeModeIcon(themeMode)),
            tooltip: _themeModeTooltip(themeMode),
            onPressed: () => ref
                .read(themeModeProvider.notifier)
                .set(_nextThemeMode(themeMode)),
          ),
        ],
      ),
      // One call to action at a time: the empty state carries its own
      // primary button, so the FAB is hidden while there are no packs.
      floatingActionButton: packsAsync.maybeWhen(
        data: (packs) => packs.isEmpty ? null : const _NewPackFab(),
        orElse: () => null,
      ),
      body: AnimatedSwitcher(
        duration: fadeDuration,
        child: packsAsync.when(
          data: (packs) => packs.isEmpty
              ? const _EmptyState(key: ValueKey('packs-empty'))
              : _PackGrid(packs: packs, key: const ValueKey('packs-grid')),
          loading: () => const _LoadingState(key: ValueKey('packs-loading')),
          error: (error, stackTrace) => _ErrorState(
            key: const ValueKey('packs-error'),
            onRetry: () => ref.invalidate(packListProvider),
          ),
        ),
      ),
    );
  }
}

IconData _themeModeIcon(ThemeMode mode) => switch (mode) {
  ThemeMode.system => Icons.brightness_auto,
  ThemeMode.light => Icons.light_mode,
  ThemeMode.dark => Icons.dark_mode,
};

String _themeModeTooltip(ThemeMode mode) => switch (mode) {
  ThemeMode.system => 'Theme: system',
  ThemeMode.light => 'Theme: light',
  ThemeMode.dark => 'Theme: dark',
};

ThemeMode _nextThemeMode(ThemeMode mode) => switch (mode) {
  ThemeMode.system => ThemeMode.light,
  ThemeMode.light => ThemeMode.dark,
  ThemeMode.dark => ThemeMode.system,
};

class _PackGrid extends StatelessWidget {
  const _PackGrid({required this.packs, super.key});

  final List<StickerPack> packs;

  @override
  Widget build(BuildContext context) {
    final showLimitBanner = packs.length >= StickerSpecs.softMaxPacksPerApp;
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showLimitBanner)
          Padding(
            key: packListPackLimitBanner,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.x5,
              AppSpacing.x5,
              AppSpacing.x5,
              0,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceRaised,
                borderRadius: BorderRadius.circular(AppRadii.card),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppRadii.card),
                child: Text(
                  'WhatsApp suggests at most 10 packs in one app — you can still add more.',
                  style: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
                ),
              ),
            ),
          ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(AppSpacing.x5),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisSpacing: AppSpacing.x4,
              crossAxisSpacing: AppSpacing.x4,
              childAspectRatio: 0.78,
            ),
            itemCount: packs.length,
            itemBuilder: (context, index) => PackCard(pack: packs[index]),
          ),
        ),
      ],
    );
  }
}

class _NewPackFab extends StatelessWidget {
  const _NewPackFab();

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton(
      onPressed: () => context.pushNamed('packCreate'),
      tooltip: 'New pack',
      child: const Icon(Icons.add),
    );
  }
}

/// An invitation to act, not a dead end: a die-cut illustration built purely
/// from theme tokens (no assets) plus a single primary button.
class _EmptyState extends StatelessWidget {
  const _EmptyState({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.x6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: AppSpacing.x12 * 3,
              height: AppSpacing.x12 * 3,
              child: DieCutThumbnail(
                seedId: 'empty-state-illustration',
                child: Center(
                  child: Icon(
                    Icons.auto_awesome,
                    size: AppSpacing.x12,
                    color: colors.accent,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.x6),
            Text(
              'Make your first sticker',
              style: textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.x3),
            Text(
              'Cut from photos. Send the pack to WhatsApp.',
              style: textTheme.bodyLarge?.copyWith(color: colors.inkMuted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.x6),
            FilledButton(
              onPressed: () => context.pushNamed('packCreate'),
              child: const Text('Make your first sticker'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(child: CircularProgressIndicator());
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry, super.key});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.x6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: AppSpacing.x10, color: colors.danger),
            const SizedBox(height: AppSpacing.x4),
            Text(
              'Something broke loading your packs',
              style: textTheme.bodyLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.x4),
            FilledButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
