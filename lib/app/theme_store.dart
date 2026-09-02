/// Persists the user's [ThemeMode] as a single text file under the app
/// documents directory (`theme_mode.txt`, contents `system|light|dark`).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

class ThemeStore {
  ThemeStore({required Future<Directory> Function() rootProvider})
    // ignore: prefer_initializing_formals
    : _rootProvider = rootProvider;

  final Future<Directory> Function() _rootProvider;

  static const _fileName = 'theme_mode.txt';

  Future<File> _file() async {
    final root = await _rootProvider();
    return File(p.join(root.path, _fileName));
  }

  /// Missing file, unreadable file, or contents that are not
  /// `system|light|dark` all resolve to [ThemeMode.system].
  Future<ThemeMode> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) {
        return ThemeMode.system;
      }
      final contents = (await file.readAsString()).trim();
      return switch (contents) {
        'system' => ThemeMode.system,
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } on Object {
      return ThemeMode.system;
    }
  }

  Future<void> write(ThemeMode mode) async {
    final file = await _file();
    final contents = switch (mode) {
      ThemeMode.system => 'system',
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
    };
    await file.writeAsString(contents, flush: true);
  }
}
