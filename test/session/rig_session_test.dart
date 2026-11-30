// A model's rig in Rig Studio: opened from the model (its humanoid bones
// found by name) or from its rig file; a bone given to one humanoid bone at
// a time; undo; problems against the model; saved beside the model.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_graphics_engine/testing.dart' show morphFaceGlb;
import 'package:just_rig_editor/just_rig_editor.dart';

import '../support/temp_project.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempProject project;
  setUp(() async => project = await TempProject.create());
  tearDown(() => project.dispose());

  test('a model with no rig opens with its humanoid bones found', () async {
    final s = await RigSession.open(
      TempProject.mannequinPath,
      root: project.root,
    );
    addTearDown(s.dispose);
    await s.load(findBones: true);
    expect(s.isNew, isTrue);
    expect(s.skeleton.value!.boneNames, contains('upper_arm.L'));
    expect(s.rig.value.boneOf(HumanoidBone.leftLowerArm), 'forearm.L');
    expect(s.rig.value.missingRequired, isEmpty);
    expect(
      s.isDirty,
      isFalse,
      reason: 'what opening found is the starting point: closing asks nothing',
    );
    expect(s.canUndo, isFalse, reason: 'what opening found is no edit');
    s.setRoot('spine');
    expect(s.isDirty, isTrue, reason: 'an edit is');
    s.undo();
    expect(s.isDirty, isFalse, reason: 'and undone, is not');
    expect(s.problems(), isEmpty);
  });

  test('a bone is one humanoid bone at a time; undo and redo', () async {
    final s = RigSession(
      const RigFile(humanoid: {HumanoidBone.hips: 'hips'}),
      modelPath: TempProject.mannequinPath,
      root: project.root,
    );
    addTearDown(s.dispose);
    s.setBone(HumanoidBone.spine, 'hips');
    expect(s.rig.value.boneOf(HumanoidBone.spine), 'hips');
    expect(s.rig.value.boneOf(HumanoidBone.hips), isNull);
    s.undo();
    expect(s.rig.value.boneOf(HumanoidBone.hips), 'hips');
    s.redo();
    expect(s.humanoidOf('hips'), HumanoidBone.spine);
    s.setForward(RigAxis.negativeZ);
    s.setRoot('hips');
    expect(
      (s.rig.value.forward, s.rig.value.root),
      (RigAxis.negativeZ, 'hips'),
    );
  });

  test('says what the model lacks', () async {
    final s = RigSession(
      const RigFile(humanoid: {HumanoidBone.hips: 'pelvis'}, root: 'root'),
      modelPath: TempProject.mannequinPath,
      root: project.root,
    );
    addTearDown(s.dispose);
    await s.load();
    final problems = s.problems();
    expect(problems, contains(contains('"pelvis", which the model has not')));
    expect(problems, contains(contains('The root "root"')));
    expect(problems, contains(contains('leaves out')));
  });

  test('saved beside its model, and opened again from either', () async {
    final s = await RigSession.open(
      TempProject.mannequinPath,
      root: project.root,
    );
    await s.load(findBones: true);
    final path = await s.save();
    s.dispose();
    expect(path, '${TempProject.mannequinPath}.rig.json');
    expect(project.file(path).existsSync(), isTrue);
    final saved = RigFile.parse(project.file(path).readAsStringSync());
    expect(saved.boneOf(HumanoidBone.head), 'head');

    final again = await RigSession.open(path, root: project.root);
    addTearDown(again.dispose);
    expect(again.isNew, isFalse);
    expect(again.modelPath, TempProject.mannequinPath);
    expect(again.rig.value, saved);
    expect(again.isDirty, isFalse);
  });

  test('finding bones again keeps or replaces what was picked', () async {
    final s = RigSession(
      const RigFile(humanoid: {HumanoidBone.head: 'chest'}),
      modelPath: TempProject.mannequinPath,
      root: project.root,
    );
    addTearDown(s.dispose);
    await s.load();
    s.autoMap(keep: true);
    expect(s.rig.value.boneOf(HumanoidBone.head), 'chest');
    s.autoMap();
    expect(s.rig.value.boneOf(HumanoidBone.head), 'head');
    expect(s.message.value, contains('Found'));
  });

  test('chains: from the picked bone to its tip, checked, undone', () async {
    final s = RigSession(
      const RigFile(),
      modelPath: TempProject.mannequinPath,
      root: project.root,
    );
    addTearDown(s.dispose);
    await s.load();
    s
      ..select('upper_arm.L')
      ..addChain();
    expect(
      s.rig.value.chains.single,
      const RigChain(name: 'upper_arm.L', start: 'upper_arm.L', end: 'hand.L'),
    );
    expect(s.chainOfBones()['forearm.L'], 'upper_arm.L');
    expect(s.endsOf('forearm.L'), ['forearm.L', 'hand.L']);
    // A first bone the last is not below moves the last to its tip.
    s.setChain(
      0,
      s.rig.value.chains.single.copyWith(name: 'leg', start: 'thigh.L'),
    );
    expect(
      s.rig.value.chains.single,
      const RigChain(name: 'leg', start: 'thigh.L', end: 'foot.L'),
    );
    s.setChain(0, s.rig.value.chains.single.copyWith(end: 'hand.R'));
    expect(s.problems(), contains('Chain "leg": hand.R is not below thigh.L.'));
    // Nothing picked: from the top bone.
    s
      ..select(null)
      ..addChain();
    expect(s.rig.value.chains.last.start, 'hips');
    s.removeChain(0);
    expect(s.rig.value.chains.map((c) => c.name), ['hips']);
    s.undo();
    expect(s.rig.value.chains, hasLength(2));
  });

  test(
    'expressions: added, renamed, shapes weighed, checked, undone',
    () async {
      const face = 'assets/models/face.glb';
      await project.file(face).writeAsBytes(morphFaceGlb());
      final s = RigSession(
        const RigFile(),
        modelPath: face,
        root: project.root,
      );
      addTearDown(s.dispose);
      await s.load();
      expect(s.faceShapes, ['smile', 'open', 'blinkL', 'blinkR']);
      s.addExpression();
      expect(s.expression.value, 'expression');
      s.renameExpression('expression', ' happy ');
      expect(s.expression.value, 'happy');
      s
        ..setExpressionWeight('happy', 'smile', 1)
        ..setExpressionWeight('happy', 'blinkL', 0.4);
      expect(s.expressionShown, {'smile': 1.0, 'blinkL': 0.4});
      s.setExpressionWeight('happy', 'blinkL', 0);
      expect(s.expressionShown, {'smile': 1.0}, reason: '0 takes it out');
      s.addExpression();
      s.renameExpression('expression', 'happy');
      expect(s.expression.value, 'expression', reason: 'the name is taken');
      s.setExpressionWeight('expression', 'frown', 1);
      expect(
        s.problems(),
        contains(
          'Expression "expression": the model has no face shape "frown".',
        ),
      );
      s.removeExpression('expression');
      expect(s.expression.value, isNull);
      expect(s.rig.value.expressions.map((e) => e.name), ['happy']);
      s.undo();
      expect(s.rig.value.expressions, hasLength(2));
    },
  );

  test('springs and colliders: from the picked bone, tuned, checked', () async {
    final s = RigSession(
      const RigFile(),
      modelPath: TempProject.mannequinPath,
      root: project.root,
    );
    addTearDown(s.dispose);
    await s.load();
    s
      ..select('upper_arm.L')
      ..addSpring()
      ..addCollider();
    expect(
      s.rig.value.springs.single,
      const RigSpring(name: 'upper_arm.L', start: 'upper_arm.L', end: 'hand.L'),
    );
    expect(
      s.rig.value.colliders.single,
      const RigCollider(bone: 'upper_arm.L'),
    );
    s.setSpring(
      0,
      s.rig.value.springs.single.copyWith(stiffness: 2, start: 'thigh.L'),
    );
    expect(s.rig.value.springs.single.end, 'foot.L', reason: 'its new line');
    expect(s.rig.value.springs.single.stiffness, 2);
    s.setCollider(0, const RigCollider(bone: 'tail', radius: 0.3));
    expect(
      s.problems(),
      contains('A collider is on "tail", which the model has not.'),
    );
    s
      ..removeCollider(0)
      ..removeSpring(0);
    expect(s.rig.value.springs, isEmpty);
    s.undo();
    expect(s.rig.value.springs, hasLength(1));
  });
}
