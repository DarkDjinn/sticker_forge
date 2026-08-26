/// Create a pack or edit its metadata: name, publisher, tray icon.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// When [packIdentifier] is null the screen creates a new pack; otherwise it
/// edits the existing one.
class PackMetadataScreen extends ConsumerWidget {
  const PackMetadataScreen({super.key, this.packIdentifier});

  final String? packIdentifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // T4 fills this in.
    return const Scaffold(body: SizedBox.shrink());
  }
}
