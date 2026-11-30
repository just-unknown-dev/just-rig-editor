// A bone mask in Rig Studio: seen on a model (its rig, or its bones found
// by name), body parts toggled, a bone's weight set, rules reordered, each
// bone's weight as the engine works it out, saved and opened again.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_rig_editor/just_rig_editor.dart';

import '../support/temp_project.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempProject project;
  setUp(() async => project = await TempProject.create());
  tearDown(() => project.dispose());

  Future<BoneMaskSession> seen(BoneMaskFile mask) async {
    final s = BoneMaskSession(mask, root: project.root);
    addTearDown(s.dispose);
    await s.setPreviewModel(TempProject.mannequinPath);
    return s;
  }

  test(
    'a new mask starts as the upper body; finds a model to see it on',
    () async {
      final s = BoneMaskSession.create(root: project.root);
      addTearDown(s.dispose);
      await s.findModels();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(s.models.value, [TempProject.mannequinPath]);
      expect(s.previewModel.value, TempProject.mannequinPath);
      expect(s.weightOf('chest'), 1);
      expect(s.weightOf('hips'), 0, reason: 'the hips stay the base');
      expect(s.weightOf('thigh.L'), 0);
      expect(s.weightOf('hand.R'), 1);
      expect(s.isDirty, isFalse, reason: 'a new mask as it started');
      expect(s.mask.value.rig, '${TempProject.mannequinPath}.rig.json');
      expect(s.canUndo, isFalse, reason: 'the rig hint is no edit');
    },
  );

  test('body parts toggle; a bone takes a weight; undo', () async {
    final s = await seen(const BoneMaskFile());
    expect(s.weightOfPart(HumanoidBodyPart.leftArm), 0);
    s.togglePart(HumanoidBodyPart.leftArm);
    expect(s.hasPart(HumanoidBodyPart.leftArm), isTrue);
    expect(s.weightOfPart(HumanoidBodyPart.leftArm), 1);
    expect(s.weightOf('upper_arm.L'), 1);
    expect(s.weightOf('hand.L'), 0, reason: 'the hand is its own part');
    s.setBone('forearm.L', 0.5);
    expect(s.weightOf('forearm.L'), 0.5);
    expect(s.weightOf('hand.L'), 0.5, reason: 'and what hangs below');
    s.setBone('forearm.L', 0.25, recursive: false);
    expect(s.mask.value.entries, hasLength(2), reason: 'its rule changed');
    expect(s.weightOf('hand.L'), 0);
    s.togglePart(HumanoidBodyPart.leftArm);
    expect(s.hasPart(HumanoidBodyPart.leftArm), isFalse);
    s.undo();
    expect(s.hasPart(HumanoidBodyPart.leftArm), isTrue);
  });

  test('later rules win; moving one changes what wins', () async {
    final s = await seen(
      const BoneMaskFile(
        entries: [
          BoneMaskEntry(group: 'leftLeg'),
          BoneMaskEntry(bone: 'shin.L', weight: 0),
        ],
      ),
    );
    expect(s.weightOf('shin.L'), 0);
    s.moveEntry(1, 0);
    expect(s.weightOf('shin.L'), 1);
    s.updateEntry(0, s.mask.value.entries[0].copyWith(weight: 0.5));
    expect(s.weightOf('shin.L'), 1, reason: 'the leg rule comes after');
    s.removeEntry(1);
    expect(s.weightOf('shin.L'), 0.5);
    s.setDefault(0.25);
    expect(s.weightOf('head'), 0.25);
    s.setSpace(BoneMaskSpace.mesh);
    expect(s.mask.value.space, BoneMaskSpace.mesh);
  });

  test('saved into its folder by name, and opened again', () async {
    final s = await seen(
      const BoneMaskFile(entries: [BoneMaskEntry(group: 'head')]),
    );
    final path = await s.save(to: 'assets/masks/head.bonemask.json');
    expect(s.isDirty, isFalse);
    final again = await BoneMaskSession.open(path, root: project.root);
    addTearDown(again.dispose);
    expect(again.mask.value, s.mask.value);
    expect(again.folder, 'assets/masks');
    expect(again.freePath('head'), 'assets/masks/head_2.bonemask.json');
  });
}
