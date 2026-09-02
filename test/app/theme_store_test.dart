// Unit tests for ThemeStore persistence and ThemeModeNotifier.set.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/app/theme_store.dart';

void main() {
  late Directory tempDir;
  late ThemeStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('theme_store_test_');
    store = ThemeStore(rootProvider: () async => tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('write then read round-trips all ThemeMode values', () async {
    for (final mode in ThemeMode.values) {
      await store.write(mode);
      expect(await store.read(), mode);
    }
  });

  test('missing file reads as ThemeMode.system', () async {
    expect(await File(p.join(tempDir.path, 'theme_mode.txt')).exists(), isFalse);
    expect(await store.read(), ThemeMode.system);
  });

  test('garbage contents read as ThemeMode.system', () async {
    await File(p.join(tempDir.path, 'theme_mode.txt')).writeAsString('nope');
    expect(await store.read(), ThemeMode.system);
  });

  test('ThemeModeNotifier.set updates state immediately', () {
    final container = ProviderContainer(
      overrides: [
        themeStoreProvider.overrideWithValue(
          ThemeStore(rootProvider: () => Completer<Directory>().future),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(themeModeProvider), ThemeMode.system);
    container.read(themeModeProvider.notifier).set(ThemeMode.dark);
    expect(container.read(themeModeProvider), ThemeMode.dark);
  });
}
