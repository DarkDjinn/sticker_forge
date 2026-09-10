/// Thin wrapper over image_picker / file_picker so screens depend on an
/// injectable service (overridable in widget tests) instead of a static
/// plugin call.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

/// Longest-side cap for STATIC image picks (editor sources, as-is imports,
/// tray images). Stickers export at 512 and trays at 96, so 2048 keeps 4x
/// headroom while keeping decode and segmentation memory bounded.
const double kStaticPickMaxDimension = 2048;

class ImagePickService {
  final ImagePicker _picker;

  ImagePickService({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  /// Opens the given [source]; returns the picked image bytes, or null when
  /// the user cancels.
  ///
  /// [maxDimension], when set, asks the platform to downscale the picked
  /// image so neither side exceeds it (aspect preserved). Camera photos can
  /// be 50MP+, which downstream decode/segmentation cannot afford to hold in
  /// memory. Leave null for animated picks: the plugin's scaling re-encodes
  /// a single frame, silently flattening GIFs.
  Future<Uint8List?> pickImageBytes({
    ImageSource source = ImageSource.gallery,
    double? maxDimension,
  }) async {
    final file = await _picker.pickImage(
      source: source,
      maxWidth: maxDimension,
      maxHeight: maxDimension,
    );
    if (file == null) return null;
    return file.readAsBytes();
  }

  /// Opens a video picker; returns the file path, or null when cancelled.
  /// Do not read the file as bytes — videos are decoded via
  /// [VideoFrameExtractor.extractFromPath].
  Future<String?> pickVideoPath({
    ImageSource source = ImageSource.gallery,
  }) async {
    final file = await _picker.pickVideo(source: source);
    return file?.path;
  }

  /// Document picker for GIF / WebP. Android's photo picker transcodes
  /// animated images to a single JPEG; Files / SAF returns the raw bytes.
  Future<Uint8List?> pickAnimatedFileBytes() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['gif', 'webp'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.single;
    if (file.bytes != null && file.bytes!.isNotEmpty) return file.bytes;
    final path = file.path;
    if (path == null || path.isEmpty) return null;
    return File(path).readAsBytes();
  }
}
