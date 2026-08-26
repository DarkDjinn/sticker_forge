/// FROZEN SHELL — the sticker editor screen. Filled in M5 round 3 (T8; the
/// canvas widget itself is T7's lib/features/editor/widgets/editor_canvas.dart).
///
/// Navigation contract (see router.dart):
/// - New sticker: pack detail picks image bytes, mints a draft sticker uuid,
///   then pushNamed('stickerEditor', pathParameters: {'id': packId,
///   'stickerId': draftId}, extra: pickedBytes).
/// - Re-edit: same route with the existing sticker id and extra == null
///   (the controller loads projectJson).
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class EditorScreen extends ConsumerWidget {
  const EditorScreen({
    super.key,
    required this.packIdentifier,
    required this.stickerId,
    this.initialImageBytes,
  });

  final String packIdentifier;
  final String stickerId;
  final Uint8List? initialImageBytes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const SizedBox.shrink();
  }
}
