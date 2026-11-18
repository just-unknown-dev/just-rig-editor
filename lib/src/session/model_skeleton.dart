import 'dart:io';
import 'dart:typed_data';

import 'package:just_editor_core/just_editor_core.dart' show PackageAssetPaths;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';

/// A model's skeleton as Rig Studio shows it: its nodes' names and tree,
/// which of them are joints, and the model data they came from.
final class ModelSkeleton {
  /// The skeleton of [data], the model at [path].
  ModelSkeleton(this.path, this.data)
    : topology = SkeletonTopology.of(data),
      joints = {
        for (final skin in data.skins)
          for (final j in skin.joints) j,
      };

  /// The model's project-relative path.
  final String path;

  /// The model.
  final ModelData data;

  /// Its node tree.
  final SkeletonTopology topology;

  /// Every node that is a joint of a skin; empty for a model of rigid parts.
  final Set<int> joints;

  /// How many nodes.
  int get nodeCount => topology.nodeCount;

  /// Node [node]'s name, or `node <n>` for one without.
  String nameOf(int node) => topology.nameOf(node) ?? 'node $node';

  /// The node called [name], or -1.
  int indexOf(String name) => topology.indexOf(name);

  /// Whether [node] is a bone: a joint, or any node of a model with no
  /// skin.
  bool isBone(int node) => joints.isEmpty || joints.contains(node);

  /// The bones, and the nodes above them that hold them (an `Armature`),
  /// in the tree's order: what a bone tree lists.
  late final List<int> listed = () {
    final keep = List<bool>.filled(nodeCount, false);
    for (var n = 0; n < nodeCount; n++) {
      if (!isBone(n)) continue;
      for (var p = n; p >= 0 && !keep[p]; p = topology.parents[p]) {
        keep[p] = true;
      }
    }
    return [
      for (final n in topology.order)
        if (keep[n]) n,
    ];
  }();

  /// The names of the bones, in the tree's order.
  List<String> get boneNames => [
    for (final n in listed)
      if (isBone(n)) nameOf(n),
  ];

  /// Its clips' names.
  List<String> get clipNames => [for (final a in data.animations) a.name];

  /// Its humanoid bones, found from its bones' names and tree.
  HumanoidAutoMapResult autoMap() => HumanoidAutoMap.map(
    [for (var n = 0; n < nodeCount; n++) topology.nameOf(n)],
    topology.parents,
    candidates: joints.isEmpty ? null : joints,
  );

  /// Reads the model at [path] (project-relative, under [root]).
  static Future<ModelSkeleton> read(String root, String path) async {
    final file = PackageAssetPaths.of(root).absolute(path);
    final bytes = await File(file).readAsBytes();
    return ModelSkeleton(path, await loadModelData(bytes, name: path));
  }

  /// [bytes] read as the model at [path].
  static Future<ModelSkeleton> fromBytes(String path, Uint8List bytes) async =>
      ModelSkeleton(path, await loadModelData(bytes, name: path));
}

/// Whether [path] names a 3-D model Rig Studio reads.
bool isModelPath(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.glb') || lower.endsWith('.gltf');
}

/// Every file under [root]'s `assets/` whose name ends in one of [endings]
/// (lower case), project-relative and sorted.
Future<List<String>> projectFilesEnding(
  String root,
  List<String> endings,
) async {
  final dir = Directory('$root/assets');
  final found = <String>[];
  if (!await dir.exists()) return found;
  try {
    await for (final f in dir.list(recursive: true, followLinks: false)) {
      final path = f.path.replaceAll(r'\', '/');
      final lower = path.toLowerCase();
      if (f is File && endings.any(lower.endsWith)) {
        found.add(path.substring(root.length + 1));
      }
    }
  } on FileSystemException {
    return found;
  }
  return found..sort();
}
