// Retargeting in Rig Studio: the mannequin's clips on a second, smaller
// mannequin of the same bones (moved over as they are), and onto a model
// with other bone names (through rigs found by name), and onto a snake
// through named chains; exported as a file of clips the target plays as
// its own.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_graphics_engine/testing.dart' show jointChainGlb;
import 'package:just_rig_editor/just_rig_editor.dart';

import '../support/temp_project.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempProject project;
  setUp(() async {
    project = await TempProject.create();
    await project
        .file('assets/models/twin.glb')
        .writeAsBytes(
          await project.file(TempProject.mannequinPath).readAsBytes(),
        );
  });
  tearDown(() => project.dispose());

  test('finds the models; picks another as the target', () async {
    final s = RetargetSession(
      sourcePath: TempProject.mannequinPath,
      root: project.root,
    );
    addTearDown(s.dispose);
    await s.findModels();
    expect(s.models.value, contains('assets/models/twin.glb'));
    expect(s.target.value, 'assets/models/twin.glb');
    expect(s.clips, ['walk', 'idle']);
    expect(s.clip.value, 'walk');
    expect(s.isReady, isTrue);
    expect(s.problems(), isEmpty);
  });

  test('the same bones: clips moved over as they are', () async {
    final s = RetargetSession(
      sourcePath: TempProject.mannequinPath,
      targetPath: 'assets/models/twin.glb',
      root: project.root,
    );
    addTearDown(s.dispose);
    await s.findModels();
    final walk = s.baked('walk')!;
    final made = s.sourceModel.value!.data.animations.first;
    expect(identical(walk.samplers, made.samplers), isTrue);
    expect(s.keyOf('walk'), '${TempProject.mannequinPath}#walk');
  });

  test('exported beside the target, read back with every clip', () async {
    final s = RetargetSession(
      sourcePath: TempProject.mannequinPath,
      targetPath: 'assets/models/twin.glb',
      root: project.root,
    );
    addTearDown(s.dispose);
    await s.findModels();
    expect(s.exportPath, 'assets/models/twin_from_mannequin.anims.glb');
    final (path, count) = await s.export();
    expect(count, 2);
    final back = await loadModelData(
      await File('${project.root}/$path').readAsBytes(),
      name: path,
    );
    expect(back.animations.map((a) => a.name), ['walk', 'idle']);
    expect(s.message.value, contains('Wrote 2 clips'));
  });

  test(
    'not both humanoid: chain to chain, paired by name or by hand',
    () async {
      const snake = 'assets/models/snake.glb';
      await project.file(snake).writeAsBytes(jointChainGlb(5));
      Future<void> rig(String model, RigChain chain) => project
          .file(RigFile.sidecarOf(model))
          .writeAsString(RigFile(chains: [chain]).encode());
      await rig(
        TempProject.mannequinPath,
        const RigChain(name: 'spine', start: 'hips', end: 'head'),
      );
      await rig(
        snake,
        const RigChain(name: 'body', start: 'joint 0', end: 'joint 4'),
      );
      final s = RetargetSession(
        sourcePath: TempProject.mannequinPath,
        targetPath: snake,
        root: project.root,
      );
      addTearDown(s.dispose);
      await s.findModels();
      expect(s.isReady, isFalse);
      expect(s.problems().single, contains('pair them under Chains'));
      expect(s.chainPairs.single.$2, isNull);
      expect(s.sourceChains, ['spine']);
      s.pairChain('body', 'spine');
      expect(s.chainPairs.single.$2, 'spine');
      expect(s.isReady, isTrue);
      expect(s.problems(), isEmpty);
      final walk = s.baked('walk')!;
      final joints = s.targetModel.value!.topology;
      expect(walk.channels.map((c) => c.node).toSet(), {
        for (var j = 0; j < 5; j++) joints.indexOf('joint $j'),
      });
      expect(walk.name, 'walk');
    },
  );
}
