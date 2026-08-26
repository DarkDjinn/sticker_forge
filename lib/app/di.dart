/// App-wide dependency wiring. All Riverpod providers for singletons live here.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../data/file_storage_service.dart';
import '../data/pack_dao.dart';
import '../domain/pack_validator.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase.open();
  ref.onDispose(database.close);
  return database;
});

final packDaoProvider = Provider<PackDao>(
  (ref) => PackDao(ref.watch(appDatabaseProvider)),
);

final fileStorageServiceProvider = Provider<FileStorageService>(
  (ref) => FileStorageService(rootProvider: getApplicationDocumentsDirectory),
);

final packValidatorProvider = Provider<PackValidator>(
  (ref) => const PackValidator(),
);

/// Follows the system setting by default; the dev gallery exposes a toggle so
/// both themes can be audited without leaving the app.
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.system;

  void set(ThemeMode mode) => state = mode;
}

final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);
