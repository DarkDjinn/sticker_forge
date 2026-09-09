import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';

const chatStickerPreview = Key('chatStickerPreview');
const chatStickerPreviewToggle = Key('chatStickerPreviewToggle');

const _lightWallpaper = Color(0xFFEFE7DE);
const _darkWallpaper = Color(0xFF0B141A);
const _lightBubble = Color(0xFFFFFFFF);
const _darkBubble = Color(0xFF1F2C34);

/// WhatsApp-like incoming chat bubble on a light or dark wallpaper.
///
/// The sticker [child] is left-aligned inside the bubble. When
/// [onDarkChanged] is non-null, a light/dark toggle is shown; tapping it
/// reports `!dark`.
class ChatStickerPreview extends StatelessWidget {
  const ChatStickerPreview({
    super.key,
    required this.child,
    this.dark = false,
    this.onDarkChanged,
  });

  final Widget child;
  final bool dark;
  final ValueChanged<bool>? onDarkChanged;

  @override
  Widget build(BuildContext context) {
    final wallpaper = dark ? _darkWallpaper : _lightWallpaper;
    final bubble = dark ? _darkBubble : _lightBubble;

    return Container(
      key: chatStickerPreview,
      color: wallpaper,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.fromLTRB(
                AppSpacing.x3,
                AppSpacing.x4,
                AppSpacing.x12,
                AppSpacing.x4,
              ),
              padding: const EdgeInsets.all(AppSpacing.x2),
              decoration: BoxDecoration(
                color: bubble,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(AppSpacing.x4),
                  topRight: Radius.circular(AppSpacing.x4),
                  bottomLeft: Radius.circular(AppSpacing.x1),
                  bottomRight: Radius.circular(AppSpacing.x4),
                ),
              ),
              child: child,
            ),
          ),
          if (onDarkChanged != null)
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                key: chatStickerPreviewToggle,
                tooltip: dark ? 'Use light wallpaper' : 'Use dark wallpaper',
                icon: Icon(dark ? Icons.light_mode : Icons.dark_mode),
                color: dark ? const Color(0xFFE9EDEF) : const Color(0xFF54656F),
                onPressed: () => onDarkChanged!(!dark),
              ),
            ),
        ],
      ),
    );
  }
}
