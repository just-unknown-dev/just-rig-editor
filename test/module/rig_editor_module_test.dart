// Rig Studio's module: its windows and the files they open, its asset
// actions, the JSON files it owns, and its asset kinds.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart' show ModelComponent;
import 'package:just_rig_editor/just_rig_editor.dart';

void main() {
  final module = RigEditorModule();

  test('a rig window for rigs, a mask window for masks, a 2-D skeleton '
      'window', () {
    final ids = {for (final w in module.workspaces) w.id: w};
    expect(ids.keys, {
      'rig.model',
      'rig.mask',
      'rig.retarget',
      'rig.skeleton2d',
    });
    expect(
      ids['rig.skeleton2d']!.matchOf('assets/skeletons/goblin.skeleton2d.json'),
      greaterThan(0),
    );
    expect(
      ids['rig.model']!.matchOf('assets/models/hero.glb.rig.json'),
      greaterThan(0),
    );
    expect(ids['rig.mask']!.matchOf('assets/masks/up.bonemask.json'), 13);
    expect(ids['rig.model']!.matchOf('assets/models/hero.glb'), 0);
  });

  test('a model sets up its rig; a folder makes a mask', () {
    final actions = {for (final a in module.assetActions) a.id: a};
    expect(
      actions['rig.set_up']!.appliesTo('assets/hero.glb', isDirectory: false),
      isTrue,
    );
    expect(
      actions['rig.set_up']!.appliesTo('assets/a.png', isDirectory: false),
      isFalse,
    );
    expect(
      actions['rig.new_mask']!.appliesTo('assets/masks', isDirectory: true),
      isTrue,
    );
    expect(
      actions['rig.new_skeleton2d']!.appliesTo('assets', isDirectory: true),
      isTrue,
    );
  });

  test('owns its JSON files; lists them as kinds', () {
    expect(module.dataFileSuffixes, [
      '.rig.json',
      '.bonemask.json',
      '.skeleton2d.json',
    ]);
    expect(
      module.assetKinds.map((k) => k.id),
      containsAll(['rig', 'boneMask', 'skeleton2d']),
    );
    expect(RigEditorModule.maskKind.matches('A/B.BONEMASK.JSON'), isTrue);
    expect(module.id, 'just.rig_editor');
  });

  test('a page in the editor\'s settings', () {
    final page = module.settingsSections.single;
    expect(page.id, 'rig_editor');
    expect(page.title, 'Rig Studio');
  });

  group('the toolbar button', () {
    late String root;
    late RigEditorModule module;
    late EditorScope scope;
    setUp(() {
      final dir = Directory.systemTemp.createTempSync('rig_toolbar');
      root = dir.path.replaceAll(r'\', '/');
      addTearDown(() => dir.deleteSync(recursive: true));
      module = RigEditorModule();
      scope = EditorScope(
        world: World()..initialize(),
        modules: [module],
        projectRoot: root,
      );
      addTearDown(scope.dispose);
    });

    void file(String path) => File('$root/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{}');

    String? window() => scope.activeWorkspace.value?.definition.id;
    String? opened() => scope.activeWorkspace.value?.path;

    test('sits right after the Animator\'s, lit by its windows', () {
      final button = module.toolbarButtons.single;
      expect(button.order, 104);
      expect(button.slot, ToolbarSlot.playToolbar);
      expect(button.isActive!(scope), isFalse);
      scope.openWorkspace(RigEditorModule.maskWorkspaceId);
      expect(button.isActive!(scope), isTrue);
    });

    test(
      'opens the selected entity\'s 2-D skeleton, or its model\'s rig',
      () async {
        final goblin = scope.world.createEntity(name: 'Goblin')
          ..addComponent(
            Skeleton2DComponent(
              skeleton: 'assets/skeletons/goblin.skeleton2d.json',
            ),
          );
        scope.sceneState.selectedEntity.value = goblin;
        await module.openFromToolbar(scope);
        expect(window(), RigEditorModule.skeleton2DWorkspaceId);
        expect(opened(), 'assets/skeletons/goblin.skeleton2d.json');

        final hero = scope.world.createEntity(name: 'Hero')
          ..addComponent(ModelComponent(model: 'assets/models/hero.glb'));
        scope.sceneState.selectedEntity.value = hero;
        await module.openFromToolbar(scope);
        expect(window(), RigEditorModule.rigWorkspaceId);
        expect(opened(), 'assets/models/hero.glb');
      },
    );

    test('with nothing selected: what it showed last, then the first rig, '
        '2-D skeleton or model', () async {
      file('assets/models/b.glb');
      await module.openFromToolbar(scope);
      expect(opened(), 'assets/models/b.glb');
      file('assets/skeletons/goblin.skeleton2d.json');
      await module.openFromToolbar(scope);
      expect(opened(), 'assets/skeletons/goblin.skeleton2d.json');
      file('assets/models/b.glb.rig.json');
      await module.openFromToolbar(scope);
      expect(opened(), 'assets/models/b.glb.rig.json');
      module.lastOpened = (
        RigEditorModule.skeleton2DWorkspaceId,
        'assets/skeletons/goblin.skeleton2d.json',
      );
      await module.openFromToolbar(scope);
      expect(window(), RigEditorModule.skeleton2DWorkspaceId);
      module.lastOpened = (RigEditorModule.rigWorkspaceId, 'assets/gone.glb');
      await module.openFromToolbar(scope);
      expect(opened(), 'assets/models/b.glb.rig.json', reason: 'gone: skipped');
    });

    test('in a project with nothing to rig, a new 2-D skeleton', () async {
      await module.openFromToolbar(scope);
      expect(window(), RigEditorModule.skeleton2DWorkspaceId);
      expect(opened(), 'assets/skeletons/skeleton.skeleton2d.json');
    });
  });
}
