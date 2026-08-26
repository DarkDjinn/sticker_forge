/// Dev-only component gallery: every design token rendered live so later
/// screens compose from a verified base. Not linked from any user-facing flow.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class GalleryScreen extends ConsumerWidget {
  const GalleryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // T5b fills this in.
    return const Scaffold(body: SizedBox.shrink());
  }
}
