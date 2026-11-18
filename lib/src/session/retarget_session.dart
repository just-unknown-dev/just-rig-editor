import 'dart:io';

import 'package:just_editor_core/just_editor_core.dart'
    show PackageAssetPaths, ProjectFiles;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';

import 'model_skeleton.dart';

/// Clips of one model played on another, outside any widget: the two
/// models and their rigs (their files, or found by name), the source's
/// clips, each baked onto the target as the game bakes it — and exported
/// as a file of clips the target plays as its own.
class RetargetSession {
  /// Retargeting from the model at [sourcePath] onto [targetPath] (empty:
  /// pick one), under [root] (the working directory when null).
  RetargetSession({
    required String sourcePath,
    String targetPath = '',
    String? root,
  }) : root = (root ?? Directory.current.path).replaceAll('\\', '/'),
       source = Signal(sourcePath, debugLabel: 'retargetSource'),
       target = Signal(targetPath, debugLabel: 'retargetTarget');

  /// The model the clips are made for, project-relative.
  final Signal<String> source;

  /// The model they are played on, project-relative; empty for none yet.
  final Signal<String> target;

  /// The source's skeleton, once read.
  final Signal<ModelSkeleton?> sourceModel = Signal(
    null,
    debugLabel: 'retargetSourceModel',
  );

  /// The target's skeleton, once read.
  final Signal<ModelSkeleton?> targetModel = Signal(
    null,
    debugLabel: 'retargetTargetModel',
  );

  /// The source's rig: its file, or its bones found by name.
  final Signal<RigFile?> sourceRig = Signal(null, debugLabel: 'retargetRigA');

  /// The target's rig: its file, or its bones found by name.
  final Signal<RigFile?> targetRig = Signal(null, debugLabel: 'retargetRigB');

  /// The clip shown, by name in the source.
  final Signal<String> clip = Signal('', debugLabel: 'retargetClip');

  /// Whether the target's limbs are first lined up with the source's rest.
  final Signal<bool> autoAlign = Signal(true, debugLabel: 'retargetAlign');

  /// Which source chain each target chain takes its turns from, by name,
  /// where they are not called the same.
  final Signal<Map<String, String>> chainMap = Signal(
    const {},
    debugLabel: 'retargetChainMap',
  );

  /// The project's 3-D models, for picking.
  final Signal<List<String>> models = Signal(
    const [],
    debugLabel: 'retargetModels',
  );

  /// A word for the author.
  final Signal<String?> message = Signal(null, debugLabel: 'retargetMessage');

  /// The project root.
  final String root;

  final Map<String, AnimationData?> _baked = {};
  bool _disposed = false;
  int _reads = 0;

  /// Says [text] to the author.
  void say(String text) => message.forceSet(text);

  /// The source's clips' names.
  List<String> get clips => sourceModel.value?.clipNames ?? const [];

  /// Whether the two can be retargeted: both read, and the same bones,
  /// both with humanoid bones, or chains they both name.
  bool get isReady =>
      sourceModel.value != null &&
      targetModel.value != null &&
      (_humanoids || _sameBones || _chains);

  bool get _humanoids =>
      (sourceRig.value?.isHumanoid ?? false) &&
      (targetRig.value?.isHumanoid ?? false);

  bool get _chains => chainPairs.any((p) => p.$2 != null);

  bool get _sameBones {
    final a = sourceModel.value, b = targetModel.value;
    if (a == null || b == null || a.data.animations.isEmpty) return false;
    return Retarget3D.sameBones(a.data, b.data, a.data.animations.first) !=
        null;
  }

  /// The target's chains, each with the source chain it takes its turns
  /// from — paired in [chainMap], else the one of the same name; null
  /// where the source has none.
  List<(RigChain, String?)> get chainPairs {
    final a = sourceRig.value, b = targetRig.value;
    if (b == null) return const [];
    return [
      for (final c in b.chains)
        (
          c,
          switch (chainMap.value[c.name] ?? c.name) {
            final name when a?.chainNamed(name) != null => name,
            _ => null,
          },
        ),
    ];
  }

  /// The source's chains' names.
  List<String> get sourceChains => [
    for (final c in sourceRig.value?.chains ?? const <RigChain>[]) c.name,
  ];

  /// Makes the target's chain [target] take its turns from the source's
  /// chain [source] (empty: the one of the same name).
  void pairChain(String target, String source) {
    final next = {...chainMap.value};
    if (source.isEmpty || source == target) {
      next.remove(target);
    } else {
      next[target] = source;
    }
    chainMap.value = next;
    _baked.clear();
    clip.forceSet(clip.value);
  }

  /// What keeps the clips from playing on the target, in words.
  List<String> problems() {
    final out = <String>[];
    final a = sourceModel.value, b = targetModel.value;
    if (a == null || b == null) return out;
    if (a.clipNames.isEmpty) out.add('${a.path} has no clips.');
    if (_sameBones) return out;
    if (!_humanoids && _chains) return out;
    final hasChains =
        (sourceRig.value?.chains.isNotEmpty ?? false) &&
        (targetRig.value?.chains.isNotEmpty ?? false);
    for (final (model, rig) in [(a, sourceRig.value), (b, targetRig.value)]) {
      final name = model.path.split('/').last;
      if (rig == null || !rig.isHumanoid) {
        if (!hasChains) {
          out.add('$name has no humanoid bones or chains: set up its rig.');
        }
      } else if (rig.missingRequired.isNotEmpty) {
        out.add(
          '$name leaves out '
          '${rig.missingRequired.map((b) => b.key).join(', ')}.',
        );
      }
    }
    if (hasChains && !_humanoids) {
      out.add(
        'No chain of ${b.path.split('/').last} has a partner of the same '
        'name: pair them under Chains.',
      );
    }
    return out;
  }

  /// The source's clip [name] baked onto the target; null when it can't
  /// be. Kept until a model, a rig or the lining up changes.
  AnimationData? baked(String name) {
    if (_baked.containsKey(name)) return _baked[name];
    final a = sourceModel.value, b = targetModel.value;
    AnimationData? clip;
    for (final x in a?.data.animations ?? const <AnimationData>[]) {
      if (x.name == name) clip = x;
    }
    if (a == null || b == null || clip == null) return null;
    final same = Retarget3D.sameBones(a.data, b.data, clip);
    final ra = sourceRig.value, rb = targetRig.value;
    if (same != null) return _baked[name] = Retarget3D.remap(clip, same);
    if (ra == null || rb == null) return _baked[name] = null;
    final options = Retarget3DOptions(
      autoAlign: autoAlign.value,
      chainMap: chainMap.value,
    );
    return _baked[name] =
        Retarget3D.humanoid(
          source: a.data,
          sourceRig: ra,
          target: b.data,
          targetRig: rb,
          clip: clip,
          options: options,
        ) ??
        Retarget3D.chains(
          source: a.data,
          sourceRig: ra,
          target: b.data,
          targetRig: rb,
          clip: clip,
          options: options,
        );
  }

  /// The source's clip [name] as the target plays it from the source file
  /// (`<source>#<name>`): what an animator state names.
  String keyOf(String name) => ClipRef(name, source: source.value).key;

  /// Lines up the target's limbs first, or not.
  void setAutoAlign(bool on) {
    autoAlign.value = on;
    _baked.clear();
    clip.forceSet(clip.value);
  }

  /// Plays the source's clip [name].
  void show(String name) => clip.value = name;

  /// Retargets from the model at [path].
  Future<void> setSource(String path) async {
    source.value = path;
    await _read();
  }

  /// Retargets onto the model at [path].
  Future<void> setTarget(String path) async {
    target.value = path;
    await _read();
  }

  /// Reads both models and their rigs.
  Future<void> _read() async {
    final ticket = ++_reads;
    _baked.clear();
    Future<(ModelSkeleton?, RigFile?)> read(String path) async {
      if (path.isEmpty) return (null, null);
      try {
        final model = await ModelSkeleton.read(root, path);
        final file = PackageAssetPaths.of(root).file(RigFile.sidecarOf(path));
        if (await file.exists()) {
          return (model, RigFile.parse(await file.readAsString()));
        }
        final auto = model.autoMap();
        return (model, auto.humanoid.isEmpty ? null : auto.toRig());
      } catch (e) {
        say('Could not read $path: $e');
        return (null, null);
      }
    }

    final (a, ra) = await read(source.value);
    final (b, rb) = await read(target.value);
    if (_disposed || ticket != _reads) return;
    sourceModel.value = a;
    sourceRig.value = ra;
    targetModel.value = b;
    targetRig.value = rb;
    if (!clips.contains(clip.value)) {
      clip.value = clips.isEmpty ? '' : clips.first;
    }
  }

  /// Finds the project's models; picks a target other than the source.
  Future<void> findModels() async {
    final found = await projectFilesEnding(root, const ['.glb', '.gltf']);
    if (_disposed) return;
    models.value = found;
    if (target.value.isEmpty) {
      final other = found.where((m) => m != source.value);
      if (other.isNotEmpty) target.value = other.first;
    }
    await _read();
  }

  /// Where [export] writes by default: beside the target,
  /// `<target>_from_<source>.anims.glb`.
  String get exportPath {
    String stem(String p) {
      final name = p.split('/').last;
      final dot = name.indexOf('.');
      return dot < 0 ? name : name.substring(0, dot);
    }

    final t = target.value;
    final folder = t.contains('/') ? t.substring(0, t.lastIndexOf('/')) : '';
    final name = '${stem(t)}_from_${stem(source.value)}.anims.glb';
    return folder.isEmpty ? name : '$folder/$name';
  }

  /// Bakes every clip of the source onto the target and writes them, with
  /// the target's nodes, to [to] ([exportPath] when null): a file whose
  /// clips the target plays by name (`<file>#<clip>`), with no work at
  /// run time. Returns the path written and how many clips.
  Future<(String, int)> export({String? to}) async {
    final b = targetModel.value;
    if (b == null) throw StateError('No model to retarget onto.');
    final target = to ?? exportPath;
    if (!ProjectFiles.isContained(target) ||
        !PackageAssetPaths.of(root).isWritable(target)) {
      throw FileSystemException('$target can\'t be written here.', target);
    }
    final all = [for (final name in clips) ?baked(name)];
    await ProjectFiles.writeBytes(
      PackageAssetPaths.of(root).absolute(target),
      writeAnimationGlb(b.data, all, generator: 'Rig Studio'),
    );
    say('Wrote ${all.length} clips to ${target.split('/').last}');
    return (target, all.length);
  }

  /// Lets go of the signals.
  void dispose() {
    _disposed = true;
    _reads++;
    for (final s in [
      source,
      target,
      sourceModel,
      targetModel,
      sourceRig,
      targetRig,
      clip,
      autoAlign,
      chainMap,
      models,
      message,
    ]) {
      s.dispose();
    }
  }
}
