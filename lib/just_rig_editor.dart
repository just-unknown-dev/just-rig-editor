/// Rig Studio for just_game_engine: a 3-D model's rig (`<model>.rig.json`)
/// with its humanoid bones found by name, bone masks (`.bonemask.json`)
/// that animator layers and actions play through, and 2-D skeletons
/// (`.skeleton2d.json`) with parts that bend — and [RigEditorModule],
/// which puts it in just_game_engine_editor.
///
/// Every library here is the editor's only: the store adds the package to
/// a game as a dev dependency, and none of it reaches a release build.
library;

export 'src/editor/editor.dart';
export 'src/mesh/mesh.dart';
export 'src/module/module.dart';
export 'src/preview/preview.dart';
export 'src/session/session.dart';
