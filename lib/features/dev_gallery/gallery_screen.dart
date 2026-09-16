/// Dev-only component gallery: every design token rendered live so later
/// screens compose from a verified base. Not linked from any user-facing flow.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/di.dart';
import '../../app/theme/tokens.dart';
import '../../common/widgets/die_cut_thumbnail.dart';

class GalleryScreen extends ConsumerWidget {
  const GalleryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Components')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppLayout.formWidth),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.x4),
            children: [
              _SectionTitle('Theme mode'),
              const SizedBox(height: AppSpacing.x3),
              _ThemeModeToggle(
                themeMode: themeMode,
                onChanged: (mode) =>
                    ref.read(themeModeProvider.notifier).set(mode),
              ),
              const SizedBox(height: AppSpacing.x8),

              _SectionTitle('Colors'),
              const SizedBox(height: AppSpacing.x3),
              _ColorSwatchGrid(colors: colors),
              const SizedBox(height: AppSpacing.x8),

              _SectionTitle('Typography'),
              const SizedBox(height: AppSpacing.x3),
              _TypographySamples(textTheme: textTheme),
              const SizedBox(height: AppSpacing.x8),

              _SectionTitle('Spacing & radii'),
              const SizedBox(height: AppSpacing.x3),
              _SpacingBars(colors: colors),
              const SizedBox(height: AppSpacing.x4),
              _RadiiSamples(colors: colors),
              const SizedBox(height: AppSpacing.x8),

              _SectionTitle('Buttons'),
              const SizedBox(height: AppSpacing.x3),
              const _ButtonShowcase(),
              const SizedBox(height: AppSpacing.x8),

              _SectionTitle('Input'),
              const SizedBox(height: AppSpacing.x3),
              const _InputSample(),
              const SizedBox(height: AppSpacing.x8),

              _SectionTitle('Artwork previews'),
              const SizedBox(height: AppSpacing.x3),
              const _StickerSheetGrid(),
              const SizedBox(height: AppSpacing.x8),

              _SectionTitle('Feedback'),
              const SizedBox(height: AppSpacing.x3),
              const _FeedbackSample(),
              const SizedBox(height: AppSpacing.x8),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(label, style: Theme.of(context).textTheme.titleMedium);
  }
}

class _ThemeModeToggle extends StatelessWidget {
  const _ThemeModeToggle({required this.themeMode, required this.onChanged});

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<ThemeMode>(
      segments: const [
        ButtonSegment(
          value: ThemeMode.system,
          label: Text('System'),
          icon: Icon(Icons.brightness_auto),
        ),
        ButtonSegment(
          value: ThemeMode.light,
          label: Text('Light'),
          icon: Icon(Icons.light_mode),
        ),
        ButtonSegment(
          value: ThemeMode.dark,
          label: Text('Dark'),
          icon: Icon(Icons.dark_mode),
        ),
      ],
      selected: {themeMode},
      onSelectionChanged: (selection) => onChanged(selection.first),
    );
  }
}

class _ColorSwatchGrid extends StatelessWidget {
  const _ColorSwatchGrid({required this.colors});

  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final swatches = <(String, Color)>[
      ('Surface', colors.surface),
      ('Surface raised', colors.surfaceRaised),
      ('Ink', colors.ink),
      ('Ink muted', colors.inkMuted),
      ('Accent', colors.accent),
      ('Pop', colors.pop),
      ('Success', colors.success),
      ('Danger', colors.danger),
      ('Checkerboard A', colors.checkerboardA),
      ('Checkerboard B', colors.checkerboardB),
    ];

    return Wrap(
      spacing: AppSpacing.x3,
      runSpacing: AppSpacing.x3,
      children: [
        for (final (name, color) in swatches)
          _ColorSwatch(name: name, color: color),
      ],
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({required this.name, required this.color});

  final String name;
  final Color color;

  static String _hexOf(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  @override
  Widget build(BuildContext context) {
    // Theme-independent contrast: a light swatch always gets dark text, even
    // when the current theme's own ink is near-white (dark mode "Ink" swatch).
    final textColor = color.computeLuminance() > 0.5
        ? AppColors.light.ink
        : Colors.white;
    final hex = _hexOf(color);
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      label: '$name swatch, $hex',
      child: Container(
        width: AppSpacing.x12 * 2,
        padding: const EdgeInsets.all(AppSpacing.x2),
        alignment: Alignment.bottomLeft,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(AppRadii.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: AppSpacing.x10),
            Text(
              name,
              style: textTheme.labelMedium?.copyWith(color: textColor),
            ),
            Text(hex, style: textTheme.labelSmall?.copyWith(color: textColor)),
          ],
        ),
      ),
    );
  }
}

class _TypographySamples extends StatelessWidget {
  const _TypographySamples({required this.textTheme});

  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, TextStyle?, String)>[
      ('32', textTheme.headlineLarge, 'System sans'),
      ('24', textTheme.headlineMedium, 'System sans'),
      ('18', textTheme.titleLarge, 'System sans'),
      ('14', textTheme.bodyMedium, 'System sans'),
      ('12', textTheme.bodySmall, 'System sans'),
    ];
    final captionStyle = textTheme.labelSmall?.copyWith(
      color: context.colors.inkMuted,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (size, style, face) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.x3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(child: Text('The quick sticker pack', style: style)),
                const SizedBox(width: AppSpacing.x3),
                Text('$size · $face', style: captionStyle),
              ],
            ),
          ),
      ],
    );
  }
}

class _SpacingBars extends StatelessWidget {
  const _SpacingBars({required this.colors});

  final AppColors colors;

  static const _steps = <(String, double)>[
    ('x1', AppSpacing.x1),
    ('x2', AppSpacing.x2),
    ('x3', AppSpacing.x3),
    ('x4', AppSpacing.x4),
    ('x5', AppSpacing.x5),
    ('x6', AppSpacing.x6),
    ('x8', AppSpacing.x8),
    ('x10', AppSpacing.x10),
    ('x12', AppSpacing.x12),
  ];

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, size) in _steps)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.x2),
            child: Row(
              children: [
                SizedBox(
                  width: AppSpacing.x8,
                  child: Text(label, style: textTheme.labelSmall),
                ),
                Container(
                  width: size,
                  height: AppSpacing.x3,
                  decoration: BoxDecoration(
                    color: colors.accent,
                    borderRadius: BorderRadius.circular(AppSpacing.x1),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _RadiiSamples extends StatelessWidget {
  const _RadiiSamples({required this.colors});

  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Wrap(
      spacing: AppSpacing.x4,
      runSpacing: AppSpacing.x4,
      children: [
        _RadiusBox(
          label: 'Card · ${AppRadii.card.toInt()}',
          radius: AppRadii.card,
          color: colors.pop,
          textTheme: textTheme,
        ),
        _RadiusBox(
          label: 'FAB · ${AppRadii.fab.toInt()}',
          radius: AppRadii.fab,
          color: colors.success,
          textTheme: textTheme,
        ),
        _RadiusBox(
          label: 'Sheet · ${AppRadii.sheet.toInt()}',
          radius: AppRadii.sheet,
          color: colors.accent,
          textTheme: textTheme,
        ),
        _RadiusBox(
          label: 'Chip · ${AppRadii.chip.toInt()}',
          radius: AppRadii.chip,
          color: colors.pop,
          textTheme: textTheme,
          width: AppSpacing.x10,
          height: AppSpacing.x6,
        ),
        _RadiusBox(
          label: 'Pill · stadium',
          radius: AppRadii.pill,
          color: colors.accent,
          textTheme: textTheme,
          width: AppSpacing.x12 * 1.5,
          height: AppSpacing.x6,
        ),
      ],
    );
  }
}

class _RadiusBox extends StatelessWidget {
  const _RadiusBox({
    required this.label,
    required this.radius,
    required this.color,
    required this.textTheme,
    this.width = AppSpacing.x12,
    this.height = AppSpacing.x12,
  });

  final String label;
  final double radius;
  final Color color;
  final TextTheme textTheme;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
        const SizedBox(height: AppSpacing.x1),
        Text(label, style: textTheme.labelSmall),
      ],
    );
  }
}

class _ButtonShowcase extends StatelessWidget {
  const _ButtonShowcase();

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.x3,
      runSpacing: AppSpacing.x3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton(onPressed: () {}, child: const Text('Create pack')),
        OutlinedButton(onPressed: () {}, child: const Text('Export pack')),
        TextButton(onPressed: () {}, child: const Text('Learn more')),
        FloatingActionButton(
          onPressed: () {},
          tooltip: 'Add sticker',
          child: const Icon(Icons.add),
        ),
      ],
    );
  }
}

class _InputSample extends StatelessWidget {
  const _InputSample();

  @override
  Widget build(BuildContext context) {
    return const TextField(
      decoration: InputDecoration(
        labelText: 'Pack name',
        hintText: 'e.g. Weekend vibes',
      ),
    );
  }
}

class _StickerSheetGrid extends StatelessWidget {
  const _StickerSheetGrid();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final demos = <(String, Widget)>[
      (
        'sticker-a',
        Icon(Icons.emoji_emotions, size: AppSpacing.x10, color: colors.accent),
      ),
      (
        'sticker-b',
        Icon(Icons.favorite, size: AppSpacing.x10, color: colors.pop),
      ),
      (
        'sticker-c',
        Icon(Icons.star, size: AppSpacing.x10, color: colors.success),
      ),
      (
        'sticker-d',
        Container(
          width: AppSpacing.x10,
          height: AppSpacing.x10,
          decoration: BoxDecoration(
            color: colors.accent,
            shape: BoxShape.circle,
          ),
        ),
      ),
      (
        'sticker-e',
        Container(
          width: AppSpacing.x10,
          height: AppSpacing.x10,
          decoration: BoxDecoration(
            color: colors.pop,
            borderRadius: BorderRadius.circular(AppSpacing.x2),
          ),
        ),
      ),
      (
        'sticker-f',
        Icon(Icons.pets, size: AppSpacing.x10, color: colors.success),
      ),
    ];

    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: AppSpacing.x3,
      crossAxisSpacing: AppSpacing.x3,
      children: [
        for (final (seedId, art) in demos)
          Semantics(
            label: 'Sticker sheet demo $seedId',
            child: DieCutThumbnail(
              seedId: seedId,
              child: Center(child: art),
            ),
          ),
      ],
    );
  }
}

class _FeedbackSample extends StatelessWidget {
  const _FeedbackSample();

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: () {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Saved to pack')));
      },
      child: const Text('Save sticker'),
    );
  }
}
