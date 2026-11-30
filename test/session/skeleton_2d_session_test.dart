// A 2-D skeleton in Rig Studio: a new one starts with a root; bones added
// at their parent's tip, renamed through everything that names them,
// taken away with what hangs below; IK reaching a target made for it;
// clips keyed — the K key one step to undo — and keys taken away; a drag
// one step; saved and opened again.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_rig_editor/just_rig_editor.dart';

import '../support/temp_project.dart';

const _path = 'assets/skeletons/goblin.skeleton2d.json';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempProject project;
  setUp(() async => project = await TempProject.create());
  tearDown(() => project.dispose());

  test(
    'bones: added at the tip, renamed through everything, removed',
    () async {
      final s = await Skeleton2DSession.open(_path, root: project.root);
      addTearDown(s.dispose);
      expect(s.file.value.bones.single.name, 'root');
      expect(s.isDirty, isFalse, reason: 'a new one is its starting point');
      s.addBone('root');
      s.setBone('bone', s.file.value.boneNamed('bone')!.copyWith(length: 50));
      s.addBone('bone');
      expect(
        s.file.value.boneNamed('bone 2')!.x,
        50,
        reason: "at its parent's tip",
      );
      s
        ..selected.value = 'bone 2'
        ..addIk();
      final ik = s.file.value.ik.single;
      expect(ik.bones, ['bone', 'bone 2']);
      expect(s.file.value.boneNamed(ik.target), isNotNull);
      s.addClip();
      s.key('bone 2', 'rotate', 30);
      s.setBone(
        'bone',
        s.file.value.boneNamed('bone')!.copyWith(name: 'thigh'),
      );
      final f = s.file.value;
      expect(f.boneNamed('bone 2')!.parent, 'thigh');
      expect(f.ik.single.bones.first, 'thigh');
      s.key('thigh', 'rotate', 10);
      expect(
        s.file.value.clips['clip']!.bones.keys,
        containsAll(['thigh', 'bone 2']),
      );
      s.removeBone('thigh');
      expect(s.file.value.bones.map((b) => b.name), ['root', ik.target]);
      expect(s.file.value.ik, isEmpty);
      expect(s.file.value.clips['clip']!.bones, isEmpty);
      s.undo();
      expect(s.file.value.boneNamed('thigh'), isNotNull);
    },
  );

  test(
    'the K key keys a pose in one step; a key taken away; a drag one step',
    () async {
      final s = await Skeleton2DSession.open(_path, root: project.root);
      addTearDown(s.dispose);
      s.addBone('root');
      s
        ..addClip()
        ..mode.value = Skeleton2DMode.animate
        ..time.value = 0.5;
      final steps = s.canUndo;
      s.beginGroup();
      s
        ..turnSelected(20)
        ..turnSelected(10);
      s.endGroup();
      final rotate = s.file.value.clips['clip']!.bones['bone']!['rotate']!;
      expect(rotate.single.value, closeTo(30, 1e-9));
      expect(rotate.single.time, 0.5);
      s.keyPose();
      final keyed = s.file.value.clips['clip']!.bones['bone']!;
      expect(keyed.keys, containsAll(['rotate', 'x', 'y', 'scaleX', 'scaleY']));
      s.undo();
      expect(s.file.value.clips['clip']!.bones['bone']!.keys, [
        'rotate',
      ], reason: 'the K key was one step');
      s.undo();
      expect(
        s.file.value.clips['clip']!.bones,
        isEmpty,
        reason: 'the drag too',
      );
      expect(steps, isTrue);
      s.redo();
      s.removeKey('bone', 'rotate', 0.5);
      expect(s.file.value.clips['clip']!.bones, isEmpty);
    },
  );

  test('saved, and opened again', () async {
    final s = await Skeleton2DSession.open(_path, root: project.root);
    addTearDown(s.dispose);
    s
      ..addBone('root')
      ..addClip();
    expect(await s.save(), _path);
    expect(s.isDirty, isFalse);
    final again = await Skeleton2DSession.open(_path, root: project.root);
    addTearDown(again.dispose);
    expect(again.file.value.bones, hasLength(2));
    expect(again.clip.value, 'clip');
    expect(again.file.value.validate(), isEmpty);

    // A new copy the same as what was opened is no change: closing asks
    // nothing. A real change is one, until it is put back.
    final opened = again.file.value;
    final root = opened.boneNamed('root')!;
    again.setBone('root', root.copyWith(length: root.length));
    expect(again.file.value, isNot(same(opened)), reason: 'another copy');
    expect(again.isDirty, isFalse, reason: 'the same, in another copy');
    again.setBone('root', root.copyWith(length: root.length + 10));
    expect(again.isDirty, isTrue);
    again.setBone('root', root.copyWith(length: root.length));
    expect(again.isDirty, isFalse, reason: 'put back by hand');
  });
}
