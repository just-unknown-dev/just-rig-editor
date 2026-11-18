// Rig Studio's check on IK components: a bone the model has not is an
// error; a node's name it has, or a humanoid bone, is fine; an IK component
// below the model is checked against the model.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart'
    show NullGpuDevice, rendererNullShaders;
import 'package:just_graphics_engine/testing.dart';
import 'package:just_rig_editor/just_rig_editor.dart';

const _path = 'assets/models/mannequin.glb';

final class _Bundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    if (key != _path) throw StateError('No asset $key');
    return ByteData.sublistView(mannequinGlb());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('IK bones are checked against the model', () async {
    final graphics = Graphics3D(
      device: NullGpuDevice(shaders: rendererNullShaders),
    );
    final engine = Engine(
      config: EngineConfig(services: [graphics]),
      context: EngineContext(bundle: _Bundle()),
    );
    addTearDown(engine.dispose);
    await engine.initialize();
    await graphics.models.load(_path);
    final scope = EditorScope(engine: engine, modules: [RigEditorModule()]);
    addTearDown(scope.dispose);
    final figure = engine.world.createEntityWithComponents([
      TransformComponent(),
      ModelComponent(model: _path),
      AnimationPlayerComponent(),
      TwoBoneIK3DComponent(bone: 'hand.L'),
      LookAt3DComponent(bones: const ['spine', 'head']),
    ], name: 'Figure');
    engine.world.createEntityWithComponents([
      TransformComponent(),
      ParentComponent(parentId: figure.id),
      TwoBoneIK3DComponent(bone: 'leftFoot'),
    ], name: 'Foot goal');
    final other = engine.world.createEntityWithComponents([
      TransformComponent(),
      ParentComponent(parentId: figure.id),
      ChainIK3DComponent(rootBone: 'tail_01', tipBone: 'tail_05'),
    ], name: 'Tail goal');

    final problems = RigEditorModule.ikBones(ValidationContext(scope: scope));
    expect(problems, hasLength(2));
    expect(problems.every((p) => identical(p.entity, other)), isTrue);
    expect(problems.first.message, contains('"tail_01"'));
    expect(problems.first.severity, ProblemSeverity.error);
  });
}
