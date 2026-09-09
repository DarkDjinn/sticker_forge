// Tests for AnimatedEditorBootstrap: existing project short-circuit,
// extract → per-frame PNG write, persist into PackDao, and extract errors.
//
// AnimatedFrameExtractor is a handwritten fake (same shape as
// animated_sticker_import_service_test.dart) except the real-extractor
// happy path, which synthesizes a 2-frame GIF like
// animated_frame_extractor_test.dart.
//
// FileStorageService and PackDao are the real concrete classes, backed by
// a temp directory and an in-memory Drift database.
//
// Plain test() bodies on purpose: real dart:ui / file / database I/O hangs
// under the fake-async clock inside testWidgets.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/editor/animated_editor_bootstrap.dart';
import 'package:sticker_forge/features/editor/animated_editor_project.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/export/animated_frame_extractor.dart';

// --- Fakes -------------------------------------------------------------

/// Records every [extract] call and returns a canned [result] or throws a
/// canned [error]; the real decode/render pipeline never runs.
class FakeAnimatedFrameExtractor extends AnimatedFrameExtractor {
  final List<Uint8List> calls = [];
  ExtractedAnimation? result;
  AnimatedExtractException? error;

  @override
  Future<ExtractedAnimation> extract(
    Uint8List bytes, {
    int side = StickerSpecs.stickerSidePx,
    int maxFrames = AnimatedFrameExtractor.defaultMaxFrames,
  }) async {
    calls.add(bytes);
    final failure = error;
    if (failure != null) throw failure;
    return result!;
  }
}

// --- Fixtures ----------------------------------------------------------

Uint8List _solidRgba({
  required int side,
  required int r,
  required int g,
  required int b,
}) {
  final bytes = Uint8List(side * side * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = r;
    bytes[i + 1] = g;
    bytes[i + 2] = b;
    bytes[i + 3] = 255;
  }
  return bytes;
}

ExtractedAnimation _twoFrame8x8() {
  return ExtractedAnimation(
    frames: [
      _solidRgba(side: 8, r: 255, g: 0, b: 0),
      _solidRgba(side: 8, r: 0, g: 255, b: 0),
    ],
    durationsMs: const [80, 120],
    sourceFrameCount: 2,
    wasTrimmed: false,
  );
}

AnimatedEditorProject _sampleExistingProject() {
  return AnimatedEditorProject(
    durationsMs: const [80, 120],
    frames: [
      FrameEditState(
        sourceImageName: animatedFrameAssetName(0),
        maskImageName: animatedFrameMaskAssetName(0),
      ),
      FrameEditState(sourceImageName: animatedFrameAssetName(1)),
    ],
    outline: const OutlineSettings(enabled: true, width: 4),
  );
}

/// Builds a GIF with one solid-color frame per entry in [colors], each shown
/// for the matching [delaysCentiseconds] (GIF delays are natively 1/100 sec).
Uint8List _buildGif({
  required List<img.ColorRgba8> colors,
  required List<int> delaysCentiseconds,
  int width = 60,
  int height = 40,
}) {
  assert(colors.length == delaysCentiseconds.length);
  final encoder = img.GifEncoder();
  for (var i = 0; i < colors.length; i++) {
    final frame = img.Image(width: width, height: height, numChannels: 4);
    img.fill(frame, color: colors[i]);
    encoder.addFrame(frame, duration: delaysCentiseconds[i]);
  }
  return encoder.finish()!;
}

Future<(int, int)> _pngSize(Uint8List pngBytes) async {
  final codec = await ui.instantiateImageCodec(pngBytes);
  try {
    final frame = await codec.getNextFrame();
    try {
      return (frame.image.width, frame.image.height);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const packId = 'pack-1';
  const stickerId = 'sticker-1';

  late AppDatabase db;
  late PackDao dao;
  late Directory tempDir;
  late FileStorageService storage;
  late FakeAnimatedFrameExtractor extractor;
  late AnimatedEditorBootstrap bootstrap;

  Future<void> createPack({
    String identifier = packId,
    List<Sticker> stickers = const [],
  }) {
    final now = DateTime.utc(2026, 1, 1, 12);
    return dao.createPack(
      StickerPack(
        identifier: identifier,
        name: 'My Pack',
        publisher: 'Me',
        trayImagePath: '',
        isAnimated: true,
        imageDataVersion: 1,
        createdAt: now,
        updatedAt: now,
        stickers: stickers,
      ),
    );
  }

  List<String> editorFileNames() {
    final dir = Directory(
      p.join(tempDir.path, 'packs', packId, 'editor', stickerId),
    );
    if (!dir.existsSync()) return const [];
    return dir.listSync().map((e) => p.basename(e.path)).toList()..sort();
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dao = PackDao(db);
    tempDir = Directory.systemTemp.createTempSync(
      'animated_editor_bootstrap_test_',
    );
    storage = FileStorageService(rootProvider: () async => tempDir);
    extractor = FakeAnimatedFrameExtractor();
    bootstrap = AnimatedEditorBootstrap(
      extractor: extractor,
      storage: storage,
      dao: dao,
    );
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('existing animated JSON', () {
    test('returns the decoded project without extracting or writing', () async {
      final existing = _sampleExistingProject();
      final json = existing.encode();
      extractor.result = _twoFrame8x8();

      final project = await bootstrap.loadOrCreate(
        packIdentifier: packId,
        stickerId: stickerId,
        imageBytes: Uint8List.fromList([1, 2, 3]),
        existingProjectJson: json,
      );

      expect(project.encode(), json);
      expect(extractor.calls, isEmpty);
      expect(editorFileNames(), isEmpty);
    });
  });

  group('extract and write frames', () {
    Future<AnimatedEditorProject> extractWith(String? existingProjectJson) {
      extractor.result = _twoFrame8x8();
      return bootstrap.loadOrCreate(
        packIdentifier: packId,
        stickerId: stickerId,
        imageBytes: Uint8List.fromList([9, 8, 7]),
        existingProjectJson: existingProjectJson,
      );
    }

    Future<void> expectExtractedProject(AnimatedEditorProject project) async {
      expect(project.durationsMs, extractor.result!.durationsMs);
      expect(project.frames, hasLength(2));
      expect(project.frames[0].sourceImageName, animatedFrameAssetName(0));
      expect(project.frames[1].sourceImageName, animatedFrameAssetName(1));
      expect(project.frames[0].maskImageName, isNull);
      expect(project.frames[1].maskImageName, isNull);
      expect(project.outline.enabled, isFalse);
      expect(editorFileNames(), ['frame_000.png', 'frame_001.png']);

      final frame0 = File(
        await storage.editorAssetPath(
          packId,
          stickerId,
          animatedFrameAssetName(0),
        ),
      );
      final frame1 = File(
        await storage.editorAssetPath(
          packId,
          stickerId,
          animatedFrameAssetName(1),
        ),
      );
      expect(await _pngSize(await frame0.readAsBytes()), (8, 8));
      expect(await _pngSize(await frame1.readAsBytes()), (8, 8));
    }

    test('null projectJson extracts and writes two PNGs', () async {
      final project = await extractWith(null);
      expect(extractor.calls, hasLength(1));
      await expectExtractedProject(project);
    });

    test('empty projectJson extracts and writes two PNGs', () async {
      final project = await extractWith('');
      await expectExtractedProject(project);
    });

    test('static editor JSON extracts and writes two PNGs', () async {
      final project = await extractWith(
        '{"schema_version":1,"source_image_name":"source.png"}',
      );
      await expectExtractedProject(project);
    });
  });

  group('persistProjectJson', () {
    test('upserts encoded JSON that looks like an animated project', () async {
      await createPack(
        stickers: const [
          Sticker(
            id: stickerId,
            filePath: '/tmp/sticker-1.webp',
            emojis: ['🙂'],
            accessibilityText: 'a dancing cat',
            sortOrder: 3,
          ),
        ],
      );
      extractor.result = _twoFrame8x8();

      final project = await bootstrap.loadOrCreate(
        packIdentifier: packId,
        stickerId: stickerId,
        imageBytes: Uint8List.fromList([1]),
        persistProjectJson: true,
      );

      final pack = await dao.getPack(packId);
      final stored = pack!.stickers.single;
      expect(looksLikeAnimatedEditorProject(stored.projectJson), isTrue);
      expect(stored.projectJson, project.encode());
      expect(stored.emojis, ['🙂']);
      expect(stored.accessibilityText, 'a dancing cat');
      expect(stored.sortOrder, 3);
      expect(stored.filePath, '/tmp/sticker-1.webp');
    });
  });

  group('loadOrCreateFromSticker', () {
    test('reads sticker bytes and extracts when projectJson is empty', () async {
      extractor.result = _twoFrame8x8();
      final sourcePath = p.join(tempDir.path, 'source.webp');
      final sourceBytes = Uint8List.fromList([4, 5, 6, 7]);
      await File(sourcePath).writeAsBytes(sourceBytes);

      final sticker = Sticker(
        id: stickerId,
        filePath: sourcePath,
        emojis: const ['🙂'],
        sortOrder: 0,
      );

      final project = await bootstrap.loadOrCreateFromSticker(
        packIdentifier: packId,
        sticker: sticker,
      );

      expect(extractor.calls, [sourceBytes]);
      expect(project.durationsMs, [80, 120]);
      expect(editorFileNames(), ['frame_000.png', 'frame_001.png']);
    });

    test('decodes existing animated projectJson without extracting', () async {
      final existing = _sampleExistingProject();
      extractor.result = _twoFrame8x8();
      final sourcePath = p.join(tempDir.path, 'source.webp');
      await File(sourcePath).writeAsBytes(Uint8List.fromList([1]));

      final sticker = Sticker(
        id: stickerId,
        filePath: sourcePath,
        emojis: const ['🙂'],
        sortOrder: 0,
        projectJson: existing.encode(),
      );

      final project = await bootstrap.loadOrCreateFromSticker(
        packIdentifier: packId,
        sticker: sticker,
      );

      expect(project.encode(), existing.encode());
      expect(extractor.calls, isEmpty);
      expect(editorFileNames(), isEmpty);
    });
  });

  group('extract errors', () {
    test('rethrows AnimatedExtractException', () async {
      const failure = AnimatedExtractException(
        'not_animated',
        "That image isn't animated — import it as a regular sticker",
      );
      extractor.error = failure;

      expect(
        () => bootstrap.loadOrCreate(
          packIdentifier: packId,
          stickerId: stickerId,
          imageBytes: Uint8List.fromList([1, 2]),
        ),
        throwsA(
          isA<AnimatedExtractException>()
              .having((e) => e.code, 'code', failure.code)
              .having((e) => e.message, 'message', failure.message),
        ),
      );
      expect(editorFileNames(), isEmpty);
    });
  });

  group('real extractor', () {
    test('2-frame GIF writes 512×512 PNGs', () async {
      final realBootstrap = AnimatedEditorBootstrap(
        extractor: const AnimatedFrameExtractor(),
        storage: storage,
        dao: dao,
      );
      final gif = _buildGif(
        colors: [
          img.ColorRgba8(255, 0, 0, 255),
          img.ColorRgba8(0, 255, 0, 255),
        ],
        delaysCentiseconds: [10, 10],
      );

      final project = await realBootstrap.loadOrCreate(
        packIdentifier: packId,
        stickerId: stickerId,
        imageBytes: gif,
      );

      expect(project.durationsMs, [100, 100]);
      expect(project.frames, hasLength(2));
      expect(project.frames[0].sourceImageName, animatedFrameAssetName(0));
      expect(project.frames[1].sourceImageName, animatedFrameAssetName(1));
      expect(project.outline.enabled, isFalse);
      expect(editorFileNames(), ['frame_000.png', 'frame_001.png']);

      final frame0 = await File(
        await storage.editorAssetPath(
          packId,
          stickerId,
          animatedFrameAssetName(0),
        ),
      ).readAsBytes();
      expect(await _pngSize(frame0), (512, 512));
    });
  });
}
