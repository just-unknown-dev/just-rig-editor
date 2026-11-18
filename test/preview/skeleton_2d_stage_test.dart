// The 2-D stage painting weights: a drag over a bendable arm gives the
// picked bone more of the points under it — one stroke, one step to undo —
// and a tap with nothing being painted picks a bone.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_rig_editor/just_rig_editor.dart';

const _arm = Attachment2D(
  kind: Attachment2DKind.mesh,
  image: 'arm',
  hull: 6,
  weights: [
    [VertexWeight2D(bone: 'upper', x: 0, y: -4, weight: 1)],
    [
      VertexWeight2D(bone: 'upper', x: 30, y: -4, weight: 0.5),
      VertexWeight2D(bone: 'fore', x: 0, y: -4, weight: 0.5),
    ],
    [VertexWeight2D(bone: 'fore', x: 30, y: -4, weight: 1)],
    [VertexWeight2D(bone: 'fore', x: 30, y: 4, weight: 1)],
    [
      VertexWeight2D(bone: 'upper', x: 30, y: 4, weight: 0.5),
      VertexWeight2D(bone: 'fore', x: 0, y: 4, weight: 0.5),
    ],
    [VertexWeight2D(bone: 'upper', x: 0, y: 4, weight: 1)],
  ],
  uvs: [0, 0, 0.5, 0, 1, 0, 1, 1, 0.5, 1, 0, 1],
  triangles: [0, 1, 4, 0, 4, 5, 1, 2, 3, 1, 3, 4],
);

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
        'arm': {'arm': _arm},
      },
    ),
  ],
);

void main() {
  testWidgets('a drag paints the picked bone onto the points under it', (
    tester,
  ) async {
    final s = Skeleton2DSession(_file, path: 'a.skeleton2d.json', root: '.');
    addTearDown(s.dispose);
    s.atlas.value = await tester.runAsync(
      () => SpriteAtlas.fromJson(
        {
          'frames': {
            'arm': {
              'frame': {'x': 0, 'y': 0, 'w': 8, 'h': 4},
              'sourceSize': {'w': 8, 'h': 4},
              'spriteSourceSize': {'x': 0, 'y': 0, 'w': 8, 'h': 4},
            },
          },
          'meta': {
            'image': 'arm.png',
            'size': {'w': 8, 'h': 4},
          },
        },
        loadImage: (_) async {
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawPaint(Paint());
          return recorder.endRecording().toImageSync(8, 4);
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: 300,
            child: Skeleton2DStage(session: s),
          ),
        ),
      ),
    );
    final centre = tester.getCenter(find.byType(Skeleton2DStage));

    // Nothing painted: a tap on the forearm (zoomed 2×) picks it.
    await tester.tapAt(centre + const Offset(45 * 2, 0));
    await tester.pump();
    expect(s.selected.value, 'fore');

    double fore(int point) => s
        .shownPart(0)!
        .$2
        .weights[point]
        .where((w) => w.bone == 'fore')
        .fold(0.0, (sum, w) => sum + w.weight);
    expect(fore(0), 0);
    s
      ..painting.value = 'arm'
      ..brushStrength.value = 1
      ..brushRadius.value = 20;
    await tester.pump();
    await tester.dragFrom(
      centre + const Offset(2 * 2, 0),
      const Offset(10 * 2, 0),
    );
    await tester.pump();
    expect(fore(0), greaterThan(0.05), reason: 'painted near the shoulder');
    expect(fore(2), 1, reason: 'the hand end, still the forearm\'s');
    expect(s.selected.value, 'fore', reason: 'painting picks no bone');
    s.undo();
    expect(fore(0), 0, reason: 'one stroke, one step');
  });
}
