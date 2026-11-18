// A 2-D skeleton's parts in Rig Studio: a hitbox along the picked bone; a
// skin showing another picture in a slot, and back to the default's; a
// clip's draw order keyed by moving a slot, kept through a rename, taken
// away; a slot removed with what clips key of it; a clip copied mirrored.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_rig_editor/just_rig_editor.dart';

const _file = Skeleton2DFile(
  bones: [
    Bone2D(name: 'root'),
    Bone2D(name: 'arm', parent: 'root', length: 30),
  ],
  slots: [
    Slot2D(name: 'body', bone: 'root', attachment: 'body'),
    Slot2D(name: 'arm', bone: 'arm', attachment: 'arm'),
  ],
  skins: [
    Skin2D(
      name: 'default',
      attachments: {
        'body': {'body': Attachment2D(image: 'body', x: 3)},
        'arm': {'arm': Attachment2D(image: 'arm')},
      },
    ),
  ],
);

void main() {
  Skeleton2DSession open() {
    final s = Skeleton2DSession(_file, path: 'a.skeleton2d.json', root: '.');
    addTearDown(s.dispose);
    return s;
  }

  test('a hitbox along the picked bone', () {
    final s = open();
    s.addHitbox();
    expect(s.file.value.slots, hasLength(2), reason: 'no bone picked');
    s
      ..selected.value = 'arm'
      ..addHitbox();
    final f = s.file.value;
    expect(f.slots.last.name, 'arm hitbox');
    final box = f.skins.first.attachments['arm hitbox']!['hitbox']!;
    expect(box.kind, Attachment2DKind.box);
    expect(box.vertices, [0, -5, 30, -5, 30, 5, 0, 5]);
    expect(f.validate(), isEmpty);
  });

  test('a skin shows another picture in a slot, then the default again', () {
    final s = open();
    s.addSkin();
    expect(s.skin.value, 'skin');
    expect(s.otherSkins, ['skin']);
    s.setSkinPart(0, 'goblin body');
    expect(s.skinPart(0), 'goblin body');
    final part = s.file.value.skins[1].attachments['body']!['body']!;
    expect(part.x, 3, reason: "placed as the default's");
    expect(s.skinPart(1), isNull);
    s.setSkinPart(0, null);
    expect(s.skinPart(0), isNull);
    expect(s.file.value.skins[1].attachments, isEmpty);
    s.undo();
    expect(s.skinPart(0), 'goblin body');
    s.removeSkin('skin');
    expect(s.otherSkins, isEmpty);
    expect(s.skin.value, '');
    s.removeSkin('default');
    expect(s.file.value.skins, hasLength(1), reason: 'never the default');
  });

  test('a draw order keyed, kept through a rename, taken away; a slot '
      'removed with its keys', () {
    final s = open();
    s
      ..addClip()
      ..mode.value = Skeleton2DMode.animate
      ..time.value = 0.5;
    expect(s.drawOrderNow(), ['body', 'arm']);
    s.moveInDrawOrder('arm', -1);
    expect(s.drawOrderNow(), ['arm', 'body'], reason: 'the arm behind');
    s.time.value = 0.25;
    expect(s.drawOrderNow(), ['body', 'arm'], reason: 'before the key');
    s
      ..time.value = 0.5
      ..setClip(rename: 'reach');
    expect(s.file.value.clips['reach']!.drawOrder.single.$1, 0.5);
    expect(s.file.value.validate(), isEmpty);
    s.removeSlot(1);
    expect(s.file.value.clips['reach']!.drawOrder.single.$2, ['body']);
    expect(s.file.value.validate(), isEmpty);
    s.undo();
    s.removeDrawOrderKey();
    expect(s.file.value.clips['reach']!.drawOrder, isEmpty);
  });

  test('a clip copied mirrored, onto the twin bones', () {
    final s = Skeleton2DSession(
      _file.copyWith(
        bones: [
          ..._file.bones,
          const Bone2D(name: 'leg.L', parent: 'root', length: 10),
          const Bone2D(name: 'leg.R', parent: 'root', length: 10),
        ],
      ),
      path: 'a.skeleton2d.json',
      root: '.',
    );
    addTearDown(s.dispose);
    s
      ..addClip()
      ..key('leg.L', 'rotate', 30)
      ..mirrorCopy();
    expect(s.clip.value, 'clip mirrored');
    final keys = s.file.value.clips['clip mirrored']!.bones;
    expect(keys.keys, ['leg.R']);
    expect(keys['leg.R']!['rotate']!.single.value, 30);
    s.undo();
    expect(s.file.value.clips.keys, ['clip']);
  });
}
