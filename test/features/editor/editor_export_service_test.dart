// Tests for EditorExportService: renderRgba pixel semantics (contain-fit,
// mask, outline, flip, text) and renderAndSave persistence (new vs existing
// row, encoder failure passthrough, imageDataVersion bump).
//
// The platform encoder is mocked (same pattern as
// test/features/webp_encoder_test.dart / sticker_import_service_test.dart):
// the handler echoes back a synthetic VP8X file at the requested dimensions
// so the encoder's own verification step passes.
//
// Plain test() bodies on purpose: these await real file, database, and
// dart:ui I/O, which hangs under the fake-async clock inside testWidgets.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/editor/editor_export_service.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

// --- Synthetic WebP builder (duplicated from asset_inspector_test.dart /
// webp_encoder_test.dart per the existing test convention) -----------------

List<int> _le24(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
];

List<int> _le32(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
];

Uint8List _riffFile(String tag, List<int> payload) {
  final paddedPayload = List<int>.from(payload);
  if (paddedPayload.length.isOdd) {
    paddedPayload.add(0);
  }
  final content = <int>[
    ...'WEBP'.codeUnits,
    ...tag.codeUnits,
    ..._le32(payload.length),
    ...paddedPayload,
  ];
  return Uint8List.fromList([
    ...'RIFF'.codeUnits,
    ..._le32(content.length),
    ...content,
  ]);
}

Uint8List _buildVp8x({
  required int width,
  required int height,
  bool alpha = true,
}) {
  final payload = <int>[
    alpha ? 0x10 : 0,
    0, 0, 0, // reserved
    ..._le24(width - 1),
    ..._le24(height - 1),
  ];
  return _riffFile('VP8X', payload);
}

// --- Synthetic source/mask PNG builders ------------------------------------

/// A [width]x[height] PNG, opaque, [left] painted on the left half and
/// [right] on the right half (vertical split at width/2). Useful for probing
/// flips and crops with a directional marker.
Future<Uint8List> _splitPng({
  required int width,
  required int height,
  required ui.Color left,
  required ui.Color right,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final half = width / 2;
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, half, height.toDouble()),
    ui.Paint()..color = left,
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(half, 0, width - half, height.toDouble()),
    ui.Paint()..color = right,
  );
  return _finishPng(recorder, width, height);
}

/// A [width]x[height] PNG, fully opaque with a single [color].
Future<Uint8List> _solidPng(
  int width,
  int height, {
  ui.Color color = const ui.Color(0xFF00FF00),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = color,
  );
  return _finishPng(recorder, width, height);
}

Future<Uint8List> _finishPng(
  ui.PictureRecorder recorder,
  int width,
  int height,
) async {
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}

/// A grayscale, fully-opaque mask PNG whose red channel carries [values]
/// (row-major, matching the mask_ops/segmentation "opaque -> red channel"
/// decode convention).
Future<Uint8List> _maskPng(Uint8List values, int width, int height) async {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < values.length; i++) {
    final base = i * 4;
    rgba[base] = values[i];
    rgba[base + 1] = values[i];
    rgba[base + 2] = values[i];
    rgba[base + 3] = 255;
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final frame = await codec.getNextFrame();
  final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
  frame.image.dispose();
  codec.dispose();
  buffer.dispose();
  return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}

Uint8List _fullMask(int width, int height) =>
    Uint8List(width * height)..fillRange(0, width * height, 255);

Uint8List _emptyMask(int width, int height) => Uint8List(width * height);

// --- Pixel probes ------------------------------------------------------

int _alphaAt(
  Uint8List rgba,
  int x,
  int y, {
  int side = StickerSpecs.stickerSidePx,
}) => rgba[(y * side + x) * 4 + 3];

int _redAt(
  Uint8List rgba,
  int x,
  int y, {
  int side = StickerSpecs.stickerSidePx,
}) => rgba[(y * side + x) * 4];

int _greenAt(
  Uint8List rgba,
  int x,
  int y, {
  int side = StickerSpecs.stickerSidePx,
}) => rgba[(y * side + x) * 4 + 1];

int _blueAt(
  Uint8List rgba,
  int x,
  int y, {
  int side = StickerSpecs.stickerSidePx,
}) => rgba[(y * side + x) * 4 + 2];

bool _anyOpaqueInBox(
  Uint8List rgba, {
  required int cx,
  required int cy,
  required int radius,
}) {
  for (var y = cy - radius; y <= cy + radius; y++) {
    for (var x = cx - radius; x <= cx + radius; x++) {
      if (x < 0 ||
          y < 0 ||
          x >= StickerSpecs.stickerSidePx ||
          y >= StickerSpecs.stickerSidePx) {
        continue;
      }
      if (_alphaAt(rgba, x, y) > 0) return true;
    }
  }
  return false;
}

bool _anyNearWhiteInBox(
  Uint8List rgba, {
  required int cx,
  required int cy,
  required int radius,
  int minChannel = 200,
}) {
  for (var y = cy - radius; y <= cy + radius; y++) {
    for (var x = cx - radius; x <= cx + radius; x++) {
      if (x < 0 ||
          y < 0 ||
          x >= StickerSpecs.stickerSidePx ||
          y >= StickerSpecs.stickerSidePx) {
        continue;
      }
      if (_alphaAt(rgba, x, y) > 0 &&
          _redAt(rgba, x, y) > minChannel &&
          _greenAt(rgba, x, y) > minChannel &&
          _blueAt(rgba, x, y) > minChannel) {
        return true;
      }
    }
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const channel = MethodChannel(WebPEncoder.channelName);
  const packId = 'pack-1';
  const stickerId = 'sticker-1';

  late AppDatabase db;
  late PackDao dao;
  late Directory tempDir;
  late FileStorageService storage;
  late EditorExportService service;
  late List<MethodCall> encodeCalls;
  late Uint8List Function(MethodCall call)? encoderOverride;

  void setEncoderResponse(Uint8List Function(MethodCall call) respond) {
    encoderOverride = respond;
  }

  void setValidEncoderResponse() {
    setEncoderResponse((call) {
      final args = call.arguments as Map;
      return _buildVp8x(
        width: args['width'] as int,
        height: args['height'] as int,
      );
    });
  }

  Future<void> saveAsset(String name, Uint8List bytes) =>
      storage.saveEditorAssetBytes(packId, stickerId, name, bytes);

  Future<void> expectReturnedStickerMatchesDaoRow(
    Sticker returned, {
    String packIdentifier = packId,
  }) async {
    final row = (await dao.getPack(packIdentifier))!.stickers
        .singleWhere((s) => s.id == returned.id);
    expect(returned.filePath, row.filePath);
    expect(returned.projectJson, row.projectJson);
    expect(returned.emojis, row.emojis);
    expect(returned.sortOrder, row.sortOrder);
    expect(returned.updatedAt, row.updatedAt);
  }

  Future<void> createPack({List<Sticker> stickers = const []}) {
    final now = DateTime.utc(2026, 1, 1, 12);
    return dao.createPack(
      StickerPack(
        identifier: packId,
        name: 'My Pack',
        publisher: 'Me',
        trayImagePath: '',
        isAnimated: false,
        imageDataVersion: 1,
        createdAt: now,
        updatedAt: now,
        stickers: stickers,
      ),
    );
  }

  setUp(() {
    encodeCalls = [];
    db = AppDatabase(NativeDatabase.memory());
    dao = PackDao(db);
    tempDir = Directory.systemTemp.createTempSync('editor_export_test_');
    storage = FileStorageService(rootProvider: () async => tempDir);
    service = EditorExportService(
      encoder: WebPEncoder(channel: channel),
      storage: storage,
      dao: dao,
    );
    setValidEncoderResponse();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          encodeCalls.add(call);
          return encoderOverride!(call);
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('renderRgba', () {
    test(
      'untransformed, no mask: source is contain-fit (letterboxed)',
      () async {
        // 16x8 opaque source into a 512x512 canvas: scale = 512/16 = 32, so the
        // drawn image is 512x256 centered vertically (rows 128..383 opaque).
        await saveAsset(
          'source.png',
          await _solidPng(16, 8, color: const ui.Color(0xFFFF0000)),
        );

        final rgba = await service.renderRgba(
          packId,
          stickerId,
          const EditorProject(sourceImageName: 'source.png'),
        );

        expect(
          rgba.length,
          StickerSpecs.stickerSidePx * StickerSpecs.stickerSidePx * 4,
        );
        // Corner: inside the top letterbox band -> transparent.
        expect(_alphaAt(rgba, 256, 4), 0);
        // Center: inside the drawn band -> opaque and red.
        expect(_alphaAt(rgba, 256, 256), 255);
        expect(_redAt(rgba, 256, 256), greaterThan(200));
      },
    );

    test('mask zeroes out the masked-off pixels', () async {
      const side = 16;
      await saveAsset(
        'source.png',
        await _solidPng(side, side, color: const ui.Color(0xFF0000FF)),
      );

      // Left half kept (255), right half fully erased (0).
      final maskValues = Uint8List(side * side);
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          maskValues[y * side + x] = x < side ~/ 2 ? 255 : 0;
        }
      }
      await saveAsset('mask.png', await _maskPng(maskValues, side, side));

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          maskImageName: 'mask.png',
          outline: OutlineSettings(enabled: false),
        ),
      );

      // Square source fills the 512x512 canvas edge to edge (s0 = 32).
      expect(_alphaAt(rgba, 64, 256), 255, reason: 'left half is kept');
      expect(_alphaAt(rgba, 448, 256), 0, reason: 'right half is masked off');
    });

    test('outline paints the outline color outside the silhouette, not inside', () async {
      const side = 8;
      await saveAsset(
        'source.png',
        await _solidPng(side, side, color: const ui.Color(0xFF00FF00)),
      );

      // Kept subject: centered 4x4 block (indices 2..5).
      final maskValues = Uint8List(side * side);
      for (var y = 2; y <= 5; y++) {
        for (var x = 2; x <= 5; x++) {
          maskValues[y * side + x] = 255;
        }
      }
      await saveAsset('mask.png', await _maskPng(maskValues, side, side));

      // s0 = 512/8 = 64; effectiveScale = 64 (scale 1); radius = width/64.
      // width = 64 -> radius = 1 source px, giving an exact 1px dilation ring.
      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          maskImageName: 'mask.png',
          outline: OutlineSettings(
            enabled: true,
            width: 64.0,
            colorArgb: 0xFF0000FF,
          ),
        ),
      );

      // Source pixel (3,1): one row above the kept block, within the ring.
      // Its export block spans x in [192,256), y in [64,128); sample the
      // middle to avoid most edge-interpolation blur (bilinear upscaling by
      // 64x still softens slightly, so allow some tolerance).
      expect(_alphaAt(rgba, 224, 96), greaterThan(200));
      expect(_blueAt(rgba, 224, 96), greaterThan(200));
      expect(_redAt(rgba, 224, 96), lessThan(50));

      // Source pixel (3,3): inside the kept subject -> drawn over the
      // outline with the subject's own green color, not blue.
      expect(_greenAt(rgba, 224, 224), greaterThan(200));
      expect(_blueAt(rgba, 224, 224), lessThan(50));

      // Source pixel (0,0): far outside the dilation radius -> transparent.
      expect(_alphaAt(rgba, 32, 32), 0);
    });

    test('flipH mirrors a probe pixel', () async {
      const side = 16;
      await saveAsset(
        'source.png',
        await _splitPng(
          width: side,
          height: side,
          left: const ui.Color(0xFFFF0000),
          right: const ui.Color(0xFF0000FF),
        ),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          subjectTransform: LayerTransform(flipH: true),
        ),
      );

      // Unflipped, x=64 (left quarter) would show the left-half color (red).
      // Flipped about the center, it now shows the right-half color (blue).
      expect(_blueAt(rgba, 64, 256), greaterThan(200));
      expect(_redAt(rgba, 64, 256), lessThan(50));
      expect(_redAt(rgba, 448, 256), greaterThan(200));
      expect(_blueAt(rgba, 448, 256), lessThan(50));
    });

    test(
      'a text layer renders non-transparent pixels near its offset',
      () async {
        // Fully transparent source, so any opaque pixels found are the glyph.
        await saveAsset(
          'source.png',
          await _solidPng(4, 4, color: const ui.Color(0x00000000)),
        );

        final rgba = await service.renderRgba(
          packId,
          stickerId,
          const EditorProject(
            sourceImageName: 'source.png',
            textLayers: [
              TextLayer(
                id: 't1',
                text: 'A',
                fontFamily: 'Inter',
                fontSize: 80,
                colorArgb: 0xFFFFFFFF,
                transform: LayerTransform(offset: ui.Offset(256, 256)),
              ),
            ],
          ),
        );

        expect(_anyOpaqueInBox(rgba, cx: 256, cy: 256, radius: 40), isTrue);
      },
    );

    test('a transparent primary plus an opaque extra is not empty', () async {
      await saveAsset(
        'source.png',
        await _solidPng(4, 4, color: const ui.Color(0x00000000)),
      );
      await saveAsset(
        'subject_extra.png',
        await _solidPng(8, 8, color: const ui.Color(0xFFFF00FF)),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          imageSubjects: [
            ImageSubject(id: 'extra', sourceImageName: 'subject_extra.png'),
          ],
        ),
      );

      expect(_alphaAt(rgba, 256, 256), 255);
      expect(_redAt(rgba, 256, 256), greaterThan(200));
      expect(_blueAt(rgba, 256, 256), greaterThan(200));
    });

    test('extras draw above the primary and below text', () async {
      await saveAsset(
        'source.png',
        await _solidPng(8, 8, color: const ui.Color(0xFF0000FF)),
      );
      await saveAsset(
        'subject_extra.png',
        await _solidPng(8, 8, color: const ui.Color(0xFFFF0000)),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          imageSubjects: [
            ImageSubject(id: 'extra', sourceImageName: 'subject_extra.png'),
          ],
          textLayers: [
            TextLayer(
              id: 't1',
              text: 'A',
              fontFamily: 'Inter',
              fontSize: 80,
              colorArgb: 0xFFFFFFFF,
              transform: LayerTransform(offset: ui.Offset(256, 256)),
            ),
          ],
        ),
      );

      // Away from the glyph, the extra (red) covers the primary (blue).
      expect(_redAt(rgba, 80, 80), greaterThan(200));
      expect(_blueAt(rgba, 80, 80), lessThan(50));
      expect(_anyOpaqueInBox(rgba, cx: 256, cy: 256, radius: 40), isTrue);
    });

    test('an extra with a mask gets its own outline', () async {
      const side = 8;
      final keep = _emptyMask(side, side);
      keep[3 * side + 3] = 255;
      keep[3 * side + 4] = 255;
      keep[4 * side + 3] = 255;
      keep[4 * side + 4] = 255;
      await saveAsset(
        'source.png',
        await _solidPng(side, side, color: const ui.Color(0x00000000)),
      );
      await saveAsset(
        'subject_extra.png',
        await _solidPng(side, side, color: const ui.Color(0xFF00FF00)),
      );
      await saveAsset(
        'subject_extra_mask.png',
        await _maskPng(keep, side, side),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          outline: OutlineSettings(enabled: false),
          imageSubjects: [
            ImageSubject(
              id: 'extra',
              sourceImageName: 'subject_extra.png',
              maskImageName: 'subject_extra_mask.png',
              outline: OutlineSettings(
                enabled: true,
                width: 64,
                colorArgb: 0xFFFFFFFF,
              ),
            ),
          ],
        ),
      );

      expect(_anyOpaqueInBox(rgba, cx: 256, cy: 256, radius: 80), isTrue);
    });

    test(
      'an extra with outline off is not ringed by the project outline',
      () async {
        const side = 8;
        final keep = _emptyMask(side, side);
        keep[3 * side + 3] = 255;
        keep[3 * side + 4] = 255;
        keep[4 * side + 3] = 255;
        keep[4 * side + 4] = 255;
        await saveAsset(
          'source.png',
          await _solidPng(side, side, color: const ui.Color(0x00000000)),
        );
        await saveAsset(
          'subject_extra.png',
          await _solidPng(side, side, color: const ui.Color(0xFF00FF00)),
        );
        await saveAsset(
          'subject_extra_mask.png',
          await _maskPng(keep, side, side),
        );

        final rgba = await service.renderRgba(
          packId,
          stickerId,
          const EditorProject(
            sourceImageName: 'source.png',
            outline: OutlineSettings(
              enabled: true,
              width: 64,
              colorArgb: 0xFFFFFFFF,
            ),
            imageSubjects: [
              ImageSubject(
                id: 'extra',
                sourceImageName: 'subject_extra.png',
                maskImageName: 'subject_extra_mask.png',
              ),
            ],
          ),
        );

        // Extra fill is a 2x2 block around the centre; a 64-unit ring would
        // light up pixels well outside that block.
        expect(_anyOpaqueInBox(rgba, cx: 256, cy: 256, radius: 20), isTrue);
        expect(_alphaAt(rgba, 80, 80), 0);
      },
    );

    test(
      'a horizontal red pen stroke paints opaque red on the stroke',
      () async {
        await saveAsset(
          'source.png',
          await _solidPng(4, 4, color: const ui.Color(0x00000000)),
        );

        final rgba = await service.renderRgba(
          packId,
          stickerId,
          const EditorProject(
            sourceImageName: 'source.png',
            drawStrokes: [
              DrawStroke(
                id: 'pen',
                kind: DrawBrushKind.pen,
                colorArgb: 0xFFFF0000,
                width: 24,
                points: [64, 256, 448, 256],
              ),
            ],
          ),
        );

        expect(_alphaAt(rgba, 256, 256), 255);
        expect(_redAt(rgba, 256, 256), greaterThan(200));
        expect(_greenAt(rgba, 256, 256), lessThan(50));
        expect(_blueAt(rgba, 256, 256), lessThan(50));
        expect(_alphaAt(rgba, 256, 32), 0);
      },
    );

    test('a white draw stroke paints above a red extra', () async {
      await saveAsset(
        'source.png',
        await _solidPng(4, 4, color: const ui.Color(0x00000000)),
      );
      await saveAsset(
        'subject_extra.png',
        await _solidPng(8, 8, color: const ui.Color(0xFFFF0000)),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          imageSubjects: [
            ImageSubject(id: 'extra', sourceImageName: 'subject_extra.png'),
          ],
          drawStrokes: [
            DrawStroke(
              id: 'pen',
              kind: DrawBrushKind.pen,
              colorArgb: 0xFFFFFFFF,
              width: 24,
              points: [64, 256, 448, 256],
            ),
          ],
        ),
      );

      expect(_alphaAt(rgba, 256, 256), 255);
      expect(_redAt(rgba, 256, 256), greaterThan(200));
      expect(_greenAt(rgba, 256, 256), greaterThan(200));
      expect(_blueAt(rgba, 256, 256), greaterThan(200));
    });

    test('a white text layer paints above a dark draw stroke', () async {
      await saveAsset(
        'source.png',
        await _solidPng(4, 4, color: const ui.Color(0x00000000)),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          drawStrokes: [
            DrawStroke(
              id: 'pen',
              kind: DrawBrushKind.pen,
              colorArgb: 0xFF161616,
              width: 32,
              points: [0, 256, 511, 256],
            ),
          ],
          textLayers: [
            TextLayer(
              id: 't1',
              text: 'A',
              fontFamily: 'Inter',
              fontSize: 80,
              colorArgb: 0xFFFFFFFF,
              transform: LayerTransform(offset: ui.Offset(256, 256)),
            ),
          ],
        ),
      );

      expect(_anyOpaqueInBox(rgba, cx: 256, cy: 256, radius: 40), isTrue);
      expect(_anyNearWhiteInBox(rgba, cx: 256, cy: 256, radius: 40), isTrue);
    });

    test(
      'an eraser punch clears the overlap and leaves the rest of the pen',
      () async {
        await saveAsset(
          'source.png',
          await _solidPng(4, 4, color: const ui.Color(0x00000000)),
        );

        final rgba = await service.renderRgba(
          packId,
          stickerId,
          const EditorProject(
            sourceImageName: 'source.png',
            drawStrokes: [
              DrawStroke(
                id: 'pen',
                kind: DrawBrushKind.pen,
                colorArgb: 0xFFFF0000,
                width: 20,
                points: [64, 256, 448, 256],
              ),
              DrawStroke(
                id: 'eraser',
                kind: DrawBrushKind.eraser,
                colorArgb: 0xFFFFFFFF,
                width: 32,
                points: [256, 240, 256, 272],
              ),
            ],
          ),
        );

        expect(_alphaAt(rgba, 256, 256), lessThan(40));
        expect(_alphaAt(rgba, 120, 256), greaterThan(200));
      },
    );

    test('a white text background fills a stretched box away from the natural glyph', () async {
      await saveAsset(
        'source.png',
        await _solidPng(4, 4, color: const ui.Color(0x00000000)),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          textLayers: [
            TextLayer(
              id: 't1',
              text: 'A',
              fontFamily: 'Inter',
              fontSize: 80,
              colorArgb: 0xFF000000,
              backgroundKind: TextBackgroundKind.white,
              boxWidth: 240,
              boxHeight: 160,
              transform: LayerTransform(offset: ui.Offset(256, 256)),
            ),
          ],
        ),
      );

      // Stretch puts glyph ink at +90 on the midline (natural 'A' is
      // far narrower). The white backdrop is the padded dest, sampled
      // on the bottom edge so it is not covered by the letter.
      expect(_alphaAt(rgba, 256 + 90, 256), 255);
      expect(_redAt(rgba, 256 + 90, 256), lessThan(50));
      expect(_greenAt(rgba, 256 + 90, 256), lessThan(50));
      expect(_blueAt(rgba, 256 + 90, 256), lessThan(50));
      expect(_alphaAt(rgba, 256, 256 + 80), 255);
      expect(_redAt(rgba, 256, 256 + 80), greaterThan(200));
      expect(_greenAt(rgba, 256, 256 + 80), greaterThan(200));
      expect(_blueAt(rgba, 256, 256 + 80), greaterThan(200));
    });

    test('brightness 1 adjust exports near-white subject interior', () async {
      await saveAsset(
        'source.png',
        await _solidPng(8, 8, color: const ui.Color(0xFF204080)),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          adjust: SubjectAdjust(brightness: 1),
        ),
      );

      expect(_alphaAt(rgba, 256, 256), 255);
      expect(_redAt(rgba, 256, 256), greaterThanOrEqualTo(240));
      expect(_greenAt(rgba, 256, 256), greaterThanOrEqualTo(240));
      expect(_blueAt(rgba, 256, 256), greaterThanOrEqualTo(240));
    });

    test('layerOrder paints primary above an extra', () async {
      await saveAsset(
        'source.png',
        await _solidPng(8, 8, color: const ui.Color(0xFF0000FF)),
      );
      await saveAsset(
        'subject_extra.png',
        await _solidPng(8, 8, color: const ui.Color(0xFFFF0000)),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          imageSubjects: [
            ImageSubject(id: 'extra', sourceImageName: 'subject_extra.png'),
          ],
          layerOrder: ['extra', 'primary'],
        ),
      );

      // Default order paints the extra (red) last; stored order puts
      // primary (blue) on top.
      expect(_blueAt(rgba, 256, 256), greaterThan(200));
      expect(_redAt(rgba, 256, 256), lessThan(50));
    });

    test('empty mask and no text throws empty_sticker', () async {
      const side = 8;
      await saveAsset('source.png', await _solidPng(side, side));
      await saveAsset(
        'mask.png',
        await _maskPng(_emptyMask(side, side), side, side),
      );

      await expectLater(
        service.renderRgba(
          packId,
          stickerId,
          const EditorProject(
            sourceImageName: 'source.png',
            maskImageName: 'mask.png',
            outline: OutlineSettings(enabled: false),
          ),
        ),
        throwsA(
          isA<EditorExportException>()
              .having((e) => e.code, 'code', 'empty_sticker')
              .having(
                (e) => e.message,
                'message',
                'This sticker is empty — restore some of the image first',
              ),
        ),
      );
    });

    test('a full mask does not throw empty_sticker', () async {
      const side = 8;
      await saveAsset('source.png', await _solidPng(side, side));
      await saveAsset(
        'mask.png',
        await _maskPng(_fullMask(side, side), side, side),
      );

      final rgba = await service.renderRgba(
        packId,
        stickerId,
        const EditorProject(
          sourceImageName: 'source.png',
          maskImageName: 'mask.png',
          outline: OutlineSettings(enabled: false),
        ),
      );

      expect(_alphaAt(rgba, 256, 256), 255);
    });

    group('premultiply regression (over-bright fringe fix)', () {
      // Regression coverage for a bug where straight-alpha buffers were
      // uploaded to dart:ui under PixelFormat.rgba8888 (documented as
      // premultiplied) without premultiplying first. Because dart:ui then
      // *un*-premultiplies on readback, an intermediate alpha would inflate
      // already-straight mid-tone RGB toward 255 — invisible when the color
      // is already saturated (which is why the earlier mask/outline tests
      // above didn't catch it), but very visible with a mid-gray probe:
      // buggy behavior reads back ~255 here; the fix reads back ~128,
      // matching the untouched straight source color.

      test(
        'an intermediate mask value does not inflate the subject RGB',
        () async {
          const side = 8;
          // Mid-gray so premultiply-then-unpremultiply round-trip errors are
          // visible in every channel (a saturated color would clip to 255
          // either way and hide the bug).
          await saveAsset(
            'source.png',
            await _solidPng(side, side, color: const ui.Color(0xFF808080)),
          );
          // Uniform half-coverage mask: applyMaskInPlace only touches alpha
          // (255 * 128 ~/ 255 == 128 exactly), leaving straight RGB at 128.
          final maskValues = Uint8List(side * side)
            ..fillRange(0, side * side, 128);
          await saveAsset('mask.png', await _maskPng(maskValues, side, side));

          final rgba = await service.renderRgba(
            packId,
            stickerId,
            const EditorProject(
              sourceImageName: 'source.png',
              maskImageName: 'mask.png',
              outline: OutlineSettings(enabled: false),
            ),
          );

          // Square source fills the 512x512 canvas edge to edge (s0 = 64); the
          // mask is uniform, so there's no interpolation blur to account for.
          expect(_alphaAt(rgba, 256, 256), closeTo(128, 8));
          expect(_redAt(rgba, 256, 256), closeTo(128, 12));
          expect(_greenAt(rgba, 256, 256), closeTo(128, 12));
          expect(_blueAt(rgba, 256, 256), closeTo(128, 12));
        },
      );

      test(
        'a semi-transparent outline color does not inflate its RGB',
        () async {
          const side = 8;
          await saveAsset(
            'source.png',
            await _solidPng(side, side, color: const ui.Color(0xFF00FF00)),
          );

          // Kept subject: centered 4x4 block (indices 2..5), same layout as
          // the outline-silhouette test above.
          final maskValues = Uint8List(side * side);
          for (var y = 2; y <= 5; y++) {
            for (var x = 2; x <= 5; x++) {
              maskValues[y * side + x] = 255;
            }
          }
          await saveAsset('mask.png', await _maskPng(maskValues, side, side));

          // Mid-gray at half alpha (0x80808080): straight RGB stays 128 after
          // the fix; the premultiply bug would read this back near 255.
          final rgba = await service.renderRgba(
            packId,
            stickerId,
            const EditorProject(
              sourceImageName: 'source.png',
              maskImageName: 'mask.png',
              outline: OutlineSettings(
                enabled: true,
                width: 64.0,
                colorArgb: 0x80808080,
              ),
            ),
          );

          // Source pixel (3,1): in the outline ring (see the outline test
          // above for why 224,96 lands in the middle of that source pixel's
          // scaled block).
          expect(_alphaAt(rgba, 224, 96), closeTo(128, 12));
          expect(_redAt(rgba, 224, 96), closeTo(128, 16));
          expect(_greenAt(rgba, 224, 96), closeTo(128, 16));
          expect(_blueAt(rgba, 224, 96), closeTo(128, 16));
        },
      );
    });
  });

  group('renderAndSave', () {
    EditorProject buildProject() => const EditorProject(
      sourceImageName: 'source.png',
      maskImageName: 'mask.png',
      outline: OutlineSettings(enabled: false),
    );

    Future<void> saveDefaultAssets() async {
      const side = 8;
      await saveAsset('source.png', await _solidPng(side, side));
      await saveAsset(
        'mask.png',
        await _maskPng(_fullMask(side, side), side, side),
      );
    }

    test(
      'creates a new row with sortOrder = max + 1 and the encoded projectJson',
      () async {
        await createPack(
          stickers: [
            const Sticker(
              id: 'existing',
              filePath: '/tmp/existing.webp',
              emojis: ['🙂'],
              sortOrder: 0,
            ),
          ],
        );
        await saveDefaultAssets();
        final project = buildProject();

        final sticker = await service.renderAndSave(
          packIdentifier: packId,
          stickerId: stickerId,
          project: project,
        );

        expect(sticker.id, stickerId);
        expect(sticker.sortOrder, 1);
        expect(sticker.emojis, const ['🙂']);
        expect(sticker.accessibilityText, '');
        expect(sticker.projectJson, project.encode());
        expect(File(sticker.filePath).existsSync(), isTrue);
        await expectReturnedStickerMatchesDaoRow(sticker);

        final pack = await dao.getPack(packId);
        expect(pack!.stickers, hasLength(2));
      },
    );

    test('new row uses sortOrder 0 when the pack has no stickers', () async {
      await createPack();
      await saveDefaultAssets();

      final sticker = await service.renderAndSave(
        packIdentifier: packId,
        stickerId: stickerId,
        project: buildProject(),
      );

      expect(sticker.sortOrder, 0);
      await expectReturnedStickerMatchesDaoRow(sticker);
    });

    test(
      'replacing an existing row keeps emojis/sortOrder/accessibilityText',
      () async {
        await createPack(
          stickers: [
            const Sticker(
              id: stickerId,
              filePath: '/tmp/old.webp',
              emojis: ['😀', '🎉'],
              accessibilityText: 'A cool sticker',
              sortOrder: 5,
              projectJson: null,
            ),
          ],
        );
        await saveDefaultAssets();
        final project = buildProject();

        final sticker = await service.renderAndSave(
          packIdentifier: packId,
          stickerId: stickerId,
          project: project,
        );

        expect(sticker.emojis, ['😀', '🎉']);
        expect(sticker.accessibilityText, 'A cool sticker');
        expect(sticker.sortOrder, 5);
        expect(sticker.projectJson, project.encode());
        expect(sticker.filePath, isNot('/tmp/old.webp'));

        await expectReturnedStickerMatchesDaoRow(sticker);

        final pack = await dao.getPack(packId);
        expect(pack!.stickers, hasLength(1));
        expect(pack.stickers.single.emojis, ['😀', '🎉']);
      },
    );

    test('bumps imageDataVersion by exactly 1', () async {
      await createPack();
      await saveDefaultAssets();
      final before = (await dao.getPack(packId))!.imageDataVersion;

      await service.renderAndSave(
        packIdentifier: packId,
        stickerId: stickerId,
        project: buildProject(),
      );

      final after = (await dao.getPack(packId))!.imageDataVersion;
      expect(after, before + 1);
    });

    test(
      "encoder 'too_large' failure surfaces through EditorExportException",
      () async {
        await createPack();
        await saveDefaultAssets();
        final oversized = Uint8List(StickerSpecs.maxStaticStickerBytes + 1);
        setEncoderResponse((call) => oversized);

        await expectLater(
          service.renderAndSave(
            packIdentifier: packId,
            stickerId: stickerId,
            project: buildProject(),
          ),
          throwsA(
            isA<EditorExportException>().having(
              (e) => e.code,
              'code',
              'too_large',
            ),
          ),
        );

        final pack = await dao.getPack(packId);
        expect(pack!.stickers, isEmpty);
      },
    );

    test(
      "encoder 'encode_failed' failure surfaces through EditorExportException",
      () async {
        await createPack();
        await saveDefaultAssets();
        setEncoderResponse(
          (call) => throw PlatformException(
            code: 'encode_failed',
            message: 'native crash',
          ),
        );

        await expectLater(
          service.renderAndSave(
            packIdentifier: packId,
            stickerId: stickerId,
            project: buildProject(),
          ),
          throwsA(
            isA<EditorExportException>()
                .having((e) => e.code, 'code', 'encode_failed')
                .having((e) => e.message, 'message', contains('native crash')),
          ),
        );
      },
    );
  });
}
