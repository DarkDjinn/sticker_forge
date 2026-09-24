/// Home screen: the user's packs as a grid of sticker-sheet cards.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/di.dart';
import '../../app/theme/tokens.dart';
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
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final fadeDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 200);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Sticker Forge',
          style: Theme.of(context).textTheme.titleLarge,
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

class _PackGrid extends StatefulWidget {
  const _PackGrid({required this.packs, super.key});
  final List<StickerPack> packs;
  @override
  State<_PackGrid> createState() => _PackGridState();
}

class _PackGridState extends State<_PackGrid> {
  final _search = TextEditingController();
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final packs = widget.packs
        .where(
          (pack) =>
              pack.name.toLowerCase().contains(query) ||
              pack.publisher.toLowerCase().contains(query),
        )
        .toList();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppLayout.contentWidth),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final columns = (constraints.maxWidth / 280).floor().clamp(1, 4);
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(AppSpacing.x5),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Library',
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: AppSpacing.x2),
                        Text(
                          '${widget.packs.length} packs · Made by you, ready to share.',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: context.colors.inkMuted),
                        ),
                        const SizedBox(height: AppSpacing.x5),
                        TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Search packs',
                            hintText: 'Name or publisher',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(Icons.close),
                                    onPressed: () => setState(_search.clear),
                                  ),
                          ),
                        ),
                        if (widget.packs.length >=
                            StickerSpecs.softMaxPacksPerApp)
                          Padding(
                            key: packListPackLimitBanner,
                            padding: const EdgeInsets.only(top: AppSpacing.x4),
                            child: Text(
                              'WhatsApp suggests at most 10 packs in one app — you can still add more.',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (packs.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(AppSpacing.x6),
                      child: Text(
                        'No packs found. Try another name or publisher.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.x5,
                      0,
                      AppSpacing.x5,
                      100,
                    ),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: AppSpacing.x4,
                        crossAxisSpacing: AppSpacing.x4,
                        mainAxisExtent: 290 + (scale - 1) * 160,
                      ),
                      itemCount: packs.length,
                      itemBuilder: (context, index) => PackCard(
                        key: ValueKey(packs[index].identifier),
                        pack: packs[index],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _NewPackFab extends StatelessWidget {
  const _NewPackFab();

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton.extended(
      onPressed: () => context.pushNamed('packCreate'),
      tooltip: 'New pack',
      icon: const Icon(Icons.add),
      label: const Text('New pack'),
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
            Icon(
              Icons.error_outline,
              size: AppSpacing.x10,
              color: colors.danger,
            ),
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
