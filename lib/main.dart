import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/di.dart';
import 'app/router.dart';
import 'app/theme/app_theme.dart';

void main() {
  runApp(
    const ProviderScope(
      child: _PublisherBootstrap(child: StickerForgeApp()),
    ),
  );
}

class StickerForgeApp extends ConsumerWidget {
  const StickerForgeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'StickerForge',
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: appRouter,
      debugShowCheckedModeBanner: false,
    );
  }
}

/// Keeps the published sticker-pack snapshot (read by the Android
/// StickerContentProvider) in sync with the database: full publish on app
/// start, then republish on every pack change. Android-only — iOS hands packs
/// to WhatsApp via pasteboard built from primary storage.
class _PublisherBootstrap extends ConsumerStatefulWidget {
  const _PublisherBootstrap({required this.child});

  final Widget child;

  @override
  ConsumerState<_PublisherBootstrap> createState() =>
      _PublisherBootstrapState();
}

class _PublisherBootstrapState extends ConsumerState<_PublisherBootstrap> {
  StreamSubscription<Object?>? _subscription;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && Platform.isAndroid) {
      final publisher = ref.read(packPublisherProvider);
      unawaited(
        publisher.publishAll().catchError(
              (Object error) => debugPrint('Initial pack publish failed: $error'),
            ),
      );
      _subscription = publisher.startWatching();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
