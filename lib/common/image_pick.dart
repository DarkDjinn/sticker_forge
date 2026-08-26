/// Thin wrapper over image_picker so screens depend on an injectable service
/// (overridable in widget tests) instead of a static plugin call.
library;

import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

class ImagePickService {
  final ImagePicker _picker;

  ImagePickService({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  /// Opens the given [source]; returns the picked image bytes, or null when
  /// the user cancels.
  Future<Uint8List?> pickImageBytes(
      {ImageSource source = ImageSource.gallery}) async {
    final file = await _picker.pickImage(source: source);
    if (file == null) return null;
    return file.readAsBytes();
  }
}
