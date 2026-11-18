// Bendable parts in Rig Studio: an arm made bendable round its picture's
// outline, looking just as it did, held by the bones along it — one step
// to undo; weights painted without moving a point; a bone renamed through
// its weights, and taken away with its points kept where they were; made
// stiff again; a rotated region's picture read upright.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_rig_editor/just_rig_editor.dart';

const _file = Skeleton2DFile(
  bones: [
    Bone2D(name: 'root'),
    Bone2D(name: 'upper', parent: 'root', length: 30),
    Bone2D(name: 'fore', parent: 'upper', x: 30, length: 30),
  ],
  slots: [Slot2D(name: 'arm', bone: 'upper', attachment: 'arm')],
  skins: [
    Skin2D(
      name: 'default',
      attachments: {
        'arm': {'arm': Attachment2D(image: 'arm', x: 30)},
      },
    ),
  ],
);

/// A 64 × 16 page: an opaque bar inset 4 pixels left and right, 3 top and
/// bottom.
Future<SpriteAtlas> _atlas() => SpriteAtlas.fromJson(
  {
    'frames': {
      'arm': {
        'frame': {'x': 0, 'y': 0, 'w': 64, 'h': 16},
        'sourceSize': {'w': 64, 'h': 16},
        'spriteSourceSize': {'x': 0, 'y': 0, 'w': 64, 'h': 16},
      },
    },
    'meta': {
      'image': 'arm.png',
      'size': {'w': 64, 'h': 16},
    },
  },
  loadImage: (_) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(4, 3, 56, 10),
      Paint()..color = const Color(0xFF808080),
    );
    return recorder.endRecording().toImageSync(64, 16);
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an arm made bendable, painted, renamed through, bones taken '
      'away, made stiff', () async {
    final s = Skeleton2DSession(_file, path: 'a.skeleton2d.json', root: '.');
    addTearDown(s.dispose);
    s.atlas.value = await _atlas();
    expect(await s.makeBendable(0, spacing: 8), isTrue);
    var part = s.shownPart(0)!.$2;
    expect(part.isMesh && part.isWeighted, isTrue);
    expect(s.file.value.validate(), isEmpty);
    expect(part.hull, greaterThanOrEqualTo(4));
    final held = {for (final p in part.weights) ...p.map((w) => w.bone)};
    expect(held, containsAll(['upper', 'fore']));
    expect(held, isNot(contains('root')), reason: 'a bone of no length');

    // Each point where its place on the picture puts it: the part is 64
    // wide, centred 30 along the upper arm — within the bar, grown a pixel.
    final world = setupWorldOf2D(s.file.value);
    final bones = boneIndices2D(s.file.value);
    var points = meshPoints2D(part, world, bones);
    for (var i = 0; i < part.pointCount; i++) {
      final x = points[i * 2], y = points[i * 2 + 1];
      expect(x, closeTo(-2 + part.uvs[i * 2] * 64, 1e-6));
      expect(y, closeTo(-8 + part.uvs[i * 2 + 1] * 16, 1e-6));
      expect(x, inInclusiveRange(-2 + 4 - 2.1, -2 + 60 + 2.1));
      expect(y, inInclusiveRange(-8 + 3 - 2.1, -8 + 13 + 2.1));
    }
    s.undo();
    expect(s.shownPart(0)!.$2.kind, Attachment2DKind.region);
    s.redo();

    // Painting the forearm's weight over the upper arm: no point moves.
    s
      ..painting.value = 'arm'
      ..selected.value = 'fore'
      ..brushStrength.value = 1
      ..brushRadius.value = 10;
    double foreNear(Attachment2D p, List<double> at) {
      var sum = 0.0;
      for (var i = 0; i < p.pointCount; i++) {
        if ((at[i * 2] - 10).abs() > 6) continue;
        for (final w in p.weights[i]) {
          if (w.bone == 'fore') sum += w.weight;
        }
      }
      return sum;
    }

    final before = foreNear(part, points);
    s.paintAt(10, 0);
    part = s.shownPart(0)!.$2;
    expect(foreNear(part, points), greaterThan(before));
    final after = meshPoints2D(part, world, bones);
    for (var i = 0; i < after.length; i++) {
      expect(after[i], closeTo(points[i], 1e-6));
    }
    points = after;

    // Renamed through its weights; taken away, its points kept.
    s.setBone('fore', s.file.value.boneNamed('fore')!.copyWith(name: 'hand'));
    part = s.shownPart(0)!.$2;
    expect(part.weights.expand((p) => p).any((w) => w.bone == 'fore'), isFalse);
    expect(part.weights.expand((p) => p).any((w) => w.bone == 'hand'), isTrue);
    s.removeBone('hand');
    part = s.shownPart(0)!.$2;
    expect(s.file.value.validate(), isEmpty);
    expect(
      part.weights.every((p) => p.every((w) => w.bone == 'upper')),
      isTrue,
    );
    final kept = meshPoints2D(
      part,
      setupWorldOf2D(s.file.value),
      boneIndices2D(s.file.value),
    );
    for (var i = 0; i < kept.length; i++) {
      expect(kept[i], closeTo(points[i], 1e-6));
    }

    s.makeStiff(0);
    expect(s.shownPart(0)!.$2.kind, Attachment2DKind.region);
    expect(s.painting.value, isNull);
    expect(await s.makeBendable(5), isFalse);
  });

  test('a rotated region read upright', () async {
    // A 2 × 3 page; the region stored a quarter turn clockwise, upright
    // 3 wide and 2 tall.
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()..color = const Color(0xFFFFFFFF);
    canvas
      ..drawRect(const Rect.fromLTWH(1, 0, 1, 1), paint)
      ..drawRect(const Rect.fromLTWH(0, 2, 1, 1), paint);
    final page = recorder.endRecording().toImageSync(2, 3);
    addTearDown(page.dispose);
    final alpha = await regionAlpha2D(
      page,
      const SpriteRegion(
        name: 'r',
        pageIndex: 0,
        frame: Rect.fromLTWH(0, 0, 2, 3),
        rotated: true,
        sourceSize: Size(3, 2),
      ),
    );
    expect(alpha, Uint8List.fromList([255, 0, 0, 0, 0, 255]));
  });
}
