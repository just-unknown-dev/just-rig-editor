import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart' as jge;
import 'package:just_game_engine/just_game_engine_3d.dart'
    show
        ChainIK3DComponent,
        ContextGraphics3DModels,
        EngineGraphics3D,
        LookAt3DComponent,
        ModelComponent,
        SkeletonTopology,
        TwoBoneIK3DComponent;

import '../editor/editor.dart';
import '../session/session.dart';

/// What opens a new bone mask: `new:` and the folder it is saved into.
const String newMaskPrefix = 'new:';

/// Puts Rig Studio in the game editor: the rig window for a 3-D model
/// (`<model>.rig.json`, from a model's "Set up rig…"), the bone mask window
/// (`.bonemask.json`, from a folder's "New bone mask", or an animator
/// layer's "Edit…"). When a rig, a mask or a model changes on disk, the
/// game's animators read them again.
class RigEditorModule extends EditorModule {
  /// Rig Studio.
  RigEditorModule();

  /// The rig window.
  static const String rigWorkspaceId = 'rig.model';

  /// The bone mask window: what the Animator opens a layer's mask in.
  static const String maskWorkspaceId = 'rig.mask';

  /// The retarget window: a model's clips played on another.
  static const String retargetWorkspaceId = 'rig.retarget';

  /// The 2-D skeleton window.
  static const String skeleton2DWorkspaceId = 'rig.skeleton2d';

  /// The windows' order.
  static const int workspaceOrder = 100;

  /// Where a new bone mask is saved when nothing says.
  static const String maskFolder = 'assets/masks';

  /// Where a new 2-D skeleton is saved when the toolbar makes one.
  static const String skeletonFolder = 'assets/skeletons';

  /// The toolbar button's order: right after the Animator's (103).
  static const int toolbarOrder = 104;

  /// The window and file Rig Studio last showed: what the toolbar opens
  /// when the selected entity names no model or skeleton.
  (String workspace, String path)? lastOpened;

  EditorScope? _scope;

  @override
  String get id => 'just.rig_editor';

  @override
  String get name => 'Rig Studio';

  @override
  IconData? get icon => Icons.accessibility_new_rounded;

  @override
  List<String> get dataFileSuffixes => const [
    '.${RigSession.extension}',
    '.${BoneMaskSession.extension}',
    '.${Skeleton2DSession.extension}',
  ];

  /// Rig files, in the Assets dock.
  static const AssetKind rigKind = AssetKind(
    'rig',
    'Rigs',
    icon: Icons.accessibility_new_rounded,
    endings: ['.${RigSession.extension}'],
  );

  /// Bone mask files, in the Assets dock.
  static const AssetKind maskKind = AssetKind(
    'boneMask',
    'Bone masks',
    icon: Icons.brush_outlined,
    endings: ['.${BoneMaskSession.extension}'],
    filterable: true,
  );

  /// 2-D skeleton files, in the Assets dock.
  static const AssetKind skeleton2DKind = AssetKind(
    'skeleton2d',
    '2-D skeletons',
    icon: Icons.accessibility_new_rounded,
    endings: ['.${Skeleton2DSession.extension}'],
    filterable: true,
  );

  @override
  List<AssetKind> get assetKinds => const [rigKind, maskKind, skeleton2DKind];

  @override
  void onRegister(EditorModuleContext context) => _scope = context.scope;

  @override
  void onAssetChanged(String path) {
    if (jge.Skeleton2DFile.isSkeleton(path) || jge.BoneMaskFile.isMask(path)) {
      // A 2-D skeleton, or a mask a 2-D animator reads: read again.
      final engine = _scope?.engine;
      if (engine != null && engine.isInitialized) {
        engine.context.skeletons2D.reload(path);
        if (jge.BoneMaskFile.isMask(path)) {
          engine.world.getSystem<jge.AnimatorSystem>()?.reload();
        }
      }
      if (jge.Skeleton2DFile.isSkeleton(path)) return;
    }
    if (!jge.RigFile.isRig(path) &&
        !jge.BoneMaskFile.isMask(path) &&
        !isModelPath(path)) {
      return;
    }
    final engine = _scope?.engine;
    if (engine == null || !engine.isInitialized) return;
    final graphics = engine.graphics3D;
    if (graphics == null || !graphics.isStarted) return;
    graphics.skeletons.reload(path);
    // Animators start over, reading the rig and their masks again.
    if (!isModelPath(path)) {
      engine.world.getSystem<jge.AnimatorSystem>()?.reload();
    }
  }

  @override
  List<SceneValidator> get validators => [ikBones];

  /// IK components naming bones their model has not — by node name, or a
  /// humanoid bone its rig (or its names) does not map.
  static List<SceneProblem> ikBones(ValidationContext context) {
    final out = <SceneProblem>[];
    final models = context.world.context.graphics3DModels;
    if (models == null) return out;
    for (final entity in context.world.entities) {
      final names = <String>[
        if (entity.getComponent<TwoBoneIK3DComponent>() case final c?) c.bone,
        if (entity.getComponent<ChainIK3DComponent>() case final c?) ...[
          c.rootBone,
          c.tipBone,
        ],
        if (entity.getComponent<LookAt3DComponent>() case final c?) ...c.bones,
      ];
      if (names.isEmpty) continue;
      // The model: the entity's own, or the nearest above it.
      jge.Entity? at = entity;
      String? path;
      for (var depth = 0; at != null && depth < 64; depth++) {
        final m = at.getComponent<ModelComponent>()?.model ?? '';
        if (m.isNotEmpty) {
          path = m;
          break;
        }
        final parent = at.getComponent<jge.ParentComponent>()?.parentId;
        at = parent == null ? null : context.world.getEntity(parent);
      }
      final data = path == null ? null : models.get(path)?.data;
      if (data == null) continue;
      final topology = SkeletonTopology.of(data);
      final who = entity.name ?? 'An entity';
      for (final name in names) {
        if (name.isEmpty) {
          out.add(
            SceneProblem(
              severity: ProblemSeverity.warning,
              entity: entity,
              message: '$who: its IK names no bone.',
              hint: 'Name a bone of ${path!.split('/').last}.',
            ),
          );
          continue;
        }
        if (jge.HumanoidBone.fromKey(name) != null) continue;
        if (topology.indexOf(name) >= 0) continue;
        out.add(
          SceneProblem(
            severity: ProblemSeverity.error,
            entity: entity,
            message:
                '$who: its IK names "$name", which '
                '${path!.split('/').last} has no bone called.',
            hint:
                'Name one of its bones, or a humanoid bone (leftHand) its '
                'rig maps.',
          ),
        );
      }
    }
    return out;
  }

  @override
  List<WorkspaceDefinition> get workspaces => [
    WorkspaceDefinition(
      id: rigWorkspaceId,
      label: 'Rig Studio',
      icon: Icons.accessibility_new_rounded,
      order: workspaceOrder,
      fileExtensions: const [RigSession.extension],
      build: (context, workspace) => _scoped(
        workspace,
        RigEditor(
          path: _shown(rigWorkspaceId, workspace.path) ?? '',
          root: workspace.scope.projectRoot,
          onClose: workspace.onClose,
          onSaved: (path) => workspace.reloadAssets?.call(path),
          fullScreen: workspace.fullScreen,
          onToggleFullScreen: workspace.onToggleFullScreen,
          setCloseGuard: workspace.setCloseGuard,
        ),
      ),
    ),
    WorkspaceDefinition(
      id: maskWorkspaceId,
      label: 'Rig Studio',
      icon: Icons.brush_outlined,
      order: workspaceOrder,
      fileExtensions: const [BoneMaskSession.extension],
      build: (context, workspace) {
        final path = workspace.path;
        final fresh = path == null || path.startsWith(newMaskPrefix);
        final folder = path != null && path.startsWith(newMaskPrefix)
            ? path.substring(newMaskPrefix.length)
            : '';
        if (!fresh) _shown(maskWorkspaceId, path);
        return _scoped(
          workspace,
          BoneMaskEditor(
            path: fresh ? null : path,
            folder: folder.isEmpty ? maskFolder : folder,
            root: workspace.scope.projectRoot,
            onClose: workspace.onClose,
            onSaved: (saved) => workspace.reloadAssets?.call(saved),
            fullScreen: workspace.fullScreen,
            onToggleFullScreen: workspace.onToggleFullScreen,
            setCloseGuard: workspace.setCloseGuard,
          ),
        );
      },
    ),
    WorkspaceDefinition(
      id: skeleton2DWorkspaceId,
      label: 'Rig Studio',
      icon: Icons.accessibility_new_rounded,
      order: workspaceOrder,
      fileExtensions: const [Skeleton2DSession.extension],
      build: (context, workspace) => _scoped(
        workspace,
        Skeleton2DEditor(
          path:
              _shown(skeleton2DWorkspaceId, workspace.path) ??
              '$skeletonFolder/skeleton.${Skeleton2DSession.extension}',
          root: workspace.scope.projectRoot,
          onClose: workspace.onClose,
          onSaved: (path) => workspace.reloadAssets?.call(path),
          fullScreen: workspace.fullScreen,
          onToggleFullScreen: workspace.onToggleFullScreen,
          setCloseGuard: workspace.setCloseGuard,
        ),
      ),
    ),
    WorkspaceDefinition(
      id: retargetWorkspaceId,
      label: 'Rig Studio',
      icon: Icons.swap_horiz_rounded,
      order: workspaceOrder,
      build: (context, workspace) => _scoped(
        workspace,
        RetargetEditor(
          sourcePath: _shown(retargetWorkspaceId, workspace.path) ?? '',
          root: workspace.scope.projectRoot,
          onClose: workspace.onClose,
          onSaved: (path) => workspace.reloadAssets?.call(path),
          fullScreen: workspace.fullScreen,
          onToggleFullScreen: workspace.onToggleFullScreen,
        ),
      ),
    ),
  ];

  /// [child] with the editor's preferences ([RigStudioScope]): the 3-D
  /// views' background and grid, the side panels' widths.
  static Widget _scoped(WorkspaceContext workspace, Widget child) =>
      RigStudioScope(prefs: workspace.scope.prefs, child: child);

  /// Rig Studio's page in the editor's settings.
  @override
  List<SettingsSection> get settingsSections => [
    SettingsSection(
      id: 'rig_editor',
      title: 'Rig Studio',
      build: (context, prefs) => RigSettingsPage(prefs: prefs),
    ),
  ];

  /// Notes [path] as what [workspace] shows, for the toolbar, and gives it
  /// back.
  String? _shown(String workspace, String? path) {
    if (path != null && path.isNotEmpty) lastOpened = (workspace, path);
    return path;
  }

  @override
  List<ToolbarButton> get toolbarButtons => [
    ToolbarButton(
      id: 'rig_editor.open',
      icon: Icons.accessibility_new_rounded,
      tooltip: 'Rig Studio: rigs, bone masks and 2-D skeletons',
      order: toolbarOrder,
      isActive: (scope) => const {
        rigWorkspaceId,
        maskWorkspaceId,
        retargetWorkspaceId,
        skeleton2DWorkspaceId,
      }.contains(scope.activeWorkspace.value?.definition.id),
      onPressed: (scope) => unawaited(openFromToolbar(scope)),
    ),
  ];

  /// What the toolbar's button opens:
  /// 1. The selected entity's 2-D skeleton, or its model's rig.
  /// 2. Otherwise, what Rig Studio last showed, while it is still there.
  /// 3. Otherwise, the project's first rig, then its first 2-D skeleton,
  ///    then its first model.
  /// 4. In a project with none of those, a new 2-D skeleton in
  ///    [skeletonFolder].
  Future<void> openFromToolbar(EditorScope scope) async {
    final selected = scope.sceneState.selectedEntity.value;
    final skeleton =
        selected?.getComponent<jge.Skeleton2DComponent>()?.skeleton.trim() ??
        '';
    if (skeleton.isNotEmpty) {
      scope.openWorkspace(skeleton2DWorkspaceId, path: skeleton);
      return;
    }
    final model = selected?.getComponent<ModelComponent>()?.model.trim() ?? '';
    if (isModelPath(model)) {
      scope.openWorkspace(rigWorkspaceId, path: model);
      return;
    }
    final root = scope.projectRoot.replaceAll(r'\', '/');
    final last = lastOpened;
    if (last != null && File('$root/${last.$2}').existsSync()) {
      scope.openWorkspace(last.$1, path: last.$2);
      return;
    }
    final rigs = await projectFilesEnding(root, ['.${RigSession.extension}']);
    if (rigs.isNotEmpty) {
      scope.openWorkspace(rigWorkspaceId, path: rigs.first);
      return;
    }
    final skeletons = await projectFilesEnding(root, [
      '.${Skeleton2DSession.extension}',
    ]);
    if (skeletons.isNotEmpty) {
      scope.openWorkspace(skeleton2DWorkspaceId, path: skeletons.first);
      return;
    }
    final models = await projectFilesEnding(root, const ['.glb', '.gltf']);
    if (models.isNotEmpty) {
      scope.openWorkspace(rigWorkspaceId, path: models.first);
      return;
    }
    scope.openWorkspace(
      skeleton2DWorkspaceId,
      path: _freeName(root, skeletonFolder),
    );
  }

  @override
  List<AssetAction> get assetActions => [
    AssetAction(
      id: 'rig.retarget',
      label: 'Retarget its clips…',
      icon: Icons.swap_horiz_rounded,
      appliesTo: (path, {required isDirectory}) =>
          !isDirectory && isModelPath(path),
      run: (scope, path) =>
          scope.openWorkspace(retargetWorkspaceId, path: path),
    ),
    AssetAction(
      id: 'rig.set_up',
      label: 'Set up rig…',
      icon: Icons.accessibility_new_rounded,
      appliesTo: (path, {required isDirectory}) =>
          !isDirectory && isModelPath(path),
      run: (scope, path) => scope.openWorkspace(rigWorkspaceId, path: path),
    ),
    AssetAction(
      id: 'rig.new_skeleton2d',
      label: 'New 2-D skeleton',
      icon: Icons.accessibility_new_rounded,
      appliesTo: (path, {required isDirectory}) => isDirectory,
      run: (scope, path) => scope.openWorkspace(
        skeleton2DWorkspaceId,
        path: _freeName(scope.projectRoot, path),
      ),
    ),
    AssetAction(
      id: 'rig.new_mask',
      label: 'New bone mask',
      icon: Icons.brush_outlined,
      appliesTo: (path, {required isDirectory}) => isDirectory,
      run: (scope, path) =>
          scope.openWorkspace(maskWorkspaceId, path: '$newMaskPrefix$path'),
    ),
  ];

  /// A new skeleton's path in [folder] that no file has yet.
  static String _freeName(String? root, String folder) {
    final base = (root ?? '.').replaceAll('\\', '/');
    var name = '$folder/skeleton.${Skeleton2DSession.extension}';
    for (var i = 2; File('$base/$name').existsSync(); i++) {
      name = '$folder/skeleton_$i.${Skeleton2DSession.extension}';
    }
    return name;
  }
}
