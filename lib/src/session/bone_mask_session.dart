import 'dart:io';
import 'dart:typed_data';

import 'package:just_editor_core/just_editor_core.dart'
    show PackageAssetPaths, ProjectFiles;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';

import 'model_skeleton.dart';

/// A bone mask (`.bonemask.json`) being edited, outside any widget: its
/// rules, a model to see it on (with that model's rig, for body parts),
/// each bone's weight as the engine works it out — with undo and saving.
class BoneMaskSession {
  /// A session on [initial], saved at [path] (none until the first save),
  /// its files read under [root] (the working directory when null). A new
  /// mask is saved into [folder].
  BoneMaskSession(
    BoneMaskFile initial, {
    this.path,
    String? root,
    this.folder = 'assets/masks',
  }) : root = (root ?? Directory.current.path).replaceAll('\\', '/'),
       mask = Signal(initial, debugLabel: 'boneMask'),
       _saved = initial;

  /// The file ending of a bone mask.
  static const String extension = BoneMaskFile.extension;

  /// The mask as it is now.
  final Signal<BoneMaskFile> mask;

  /// The model it is seen on, project-relative; empty for none.
  final Signal<String> previewModel = Signal('', debugLabel: 'maskModel');

  /// That model's skeleton, once read.
  final Signal<ModelSkeleton?> skeleton = Signal(null, debugLabel: 'maskBones');

  /// That model's rig, once read; null for one with none.
  final Signal<RigFile?> rig = Signal(null, debugLabel: 'maskRig');

  /// The bone picked in the tree or on the model, by name.
  final Signal<String?> selected = Signal(null, debugLabel: 'maskSelected');

  /// The project's 3-D models, for picking the one to see the mask on.
  final Signal<List<String>> models = Signal(
    const [],
    debugLabel: 'maskModels',
  );

  /// A word for the author: saved, or why not.
  final Signal<String?> message = Signal(null, debugLabel: 'maskMessage');

  /// Where it is saved; null until it is.
  String? path;

  /// The project root its paths are under.
  final String root;

  /// Where a new mask is saved.
  final String folder;

  BoneMaskFile _saved;
  final List<BoneMaskFile> _undo = [], _redo = [];
  bool _disposed = false;
  int _reads = 0;

  /// Whether there is work not saved. A new mask left as it started is
  /// not: closing it asks nothing.
  bool get isDirty => _saved != mask.value;

  /// Whether [undo] has something to undo.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether [redo] has something to redo.
  bool get canRedo => _redo.isNotEmpty;

  /// The file's name, for a header.
  String get fileName => path?.split('/').last ?? 'New bone mask';

  /// Says [text] to the author.
  void say(String text) => message.forceSet(text);

  /// Makes [next] the mask, as one step to undo.
  void apply(BoneMaskFile next) {
    if (next == mask.value) return;
    _undo.add(mask.value);
    _redo.clear();
    mask.value = next;
  }

  /// Goes back one step.
  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(mask.value);
    mask.value = _undo.removeLast();
  }

  /// Goes forward the step [undo] went back.
  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(mask.value);
    mask.value = _redo.removeLast();
  }

  /// Picks the bone called [name] (null: none).
  void select(String? name) => selected.value = name;

  // ---- What it lets through.

  Float32List? _weights;
  Object? _weightsOf;

  /// Each node of the preview model's weight, 0–1, as the engine works
  /// it out; null before the model is read.
  Float32List? get weights {
    final model = skeleton.value;
    if (model == null) return null;
    final key = (model, mask.value, rig.value);
    if (_weights != null && _weightsOf == key) return _weights;
    final r = rig.value;
    _weightsOf = key;
    return _weights = resolveBoneMask(
      mask.value,
      model.topology,
      r == null ? null : RigBinding.of(model.data, r),
    );
  }

  /// The weight of the bone called [name] on the preview model; null when
  /// it has no such bone (or none is read).
  double? weightOf(String name) {
    final w = weights;
    final node = skeleton.value?.indexOf(name) ?? -1;
    return w == null || node < 0 ? null : w[node];
  }

  /// How much of [part] the mask lets through, 0–1: its mapped bones'
  /// weights, averaged; null when the preview model has none of it.
  double? weightOfPart(HumanoidBodyPart part) {
    final w = weights, model = skeleton.value, r = rig.value;
    if (w == null || model == null || r == null) return null;
    var sum = 0.0;
    var count = 0;
    for (final bone in HumanoidBone.values) {
      if (bone.part != part) continue;
      final name = r.boneOf(bone);
      final node = name == null ? -1 : model.indexOf(name);
      if (node < 0) continue;
      sum += w[node];
      count++;
    }
    return count == 0 ? null : sum / count;
  }

  /// Whether a rule names [part].
  bool hasPart(HumanoidBodyPart part) =>
      mask.value.entries.any((e) => e.group == part.name);

  // ---- Edits.

  /// A rule for [part]: added when there is none, else every rule naming
  /// it taken away.
  void togglePart(HumanoidBodyPart part) {
    final entries = mask.value.entries;
    if (hasPart(part)) {
      apply(
        mask.value.copyWith(
          entries: [
            for (final e in entries)
              if (e.group != part.name) e,
          ],
        ),
      );
    } else {
      apply(
        mask.value.copyWith(
          entries: [
            ...entries,
            BoneMaskEntry(group: part.name),
          ],
        ),
      );
    }
  }

  /// The bone called [name] (and, when [recursive], what hangs below it)
  /// takes [weight]: its last rule changed, or a rule added.
  void setBone(String name, double weight, {bool recursive = true}) {
    final entries = [...mask.value.entries];
    final at = entries.lastIndexWhere((e) => e.bone == name);
    final w = weight.clamp(0.0, 1.0);
    if (at >= 0) {
      entries[at] = entries[at].copyWith(weight: w, recursive: recursive);
    } else {
      entries.add(BoneMaskEntry(bone: name, weight: w, recursive: recursive));
    }
    apply(mask.value.copyWith(entries: entries));
  }

  /// Rule [index] made [entry].
  void updateEntry(int index, BoneMaskEntry entry) {
    final entries = [...mask.value.entries];
    if (index < 0 || index >= entries.length) return;
    entries[index] = entry;
    apply(mask.value.copyWith(entries: entries));
  }

  /// Rule [index] taken away.
  void removeEntry(int index) {
    final entries = [...mask.value.entries];
    if (index < 0 || index >= entries.length) return;
    entries.removeAt(index);
    apply(mask.value.copyWith(entries: entries));
  }

  /// Rule [from] moved to [to] (later rules win).
  void moveEntry(int from, int to) {
    final entries = [...mask.value.entries];
    if (from < 0 || from >= entries.length) return;
    final e = entries.removeAt(from);
    entries.insert(to.clamp(0, entries.length), e);
    apply(mask.value.copyWith(entries: entries));
  }

  /// What a bone no rule covers takes.
  void setDefault(double weight) =>
      apply(mask.value.copyWith(defaultWeight: weight.clamp(0.0, 1.0)));

  /// Where a layer through it blends rotations.
  void setSpace(BoneMaskSpace space) =>
      apply(mask.value.copyWith(space: space));

  // ---- The model it is seen on.

  /// Sees the mask on the model at [modelPath], reading it and its rig;
  /// the mask remembers it as the rig it was made against.
  Future<void> setPreviewModel(String modelPath) async {
    previewModel.value = modelPath;
    final ticket = ++_reads;
    if (modelPath.isEmpty) {
      skeleton.value = null;
      rig.value = null;
      return;
    }
    if (mask.value.rig != RigFile.sidecarOf(modelPath)) {
      // A hint for tools, not an edit to undo.
      final hinted = mask.value.copyWith(rig: RigFile.sidecarOf(modelPath));
      if (identical(_saved, mask.value)) _saved = hinted;
      mask.value = hinted;
    }
    try {
      final model = await ModelSkeleton.read(root, modelPath);
      RigFile? found;
      final file = PackageAssetPaths.of(
        root,
      ).file(RigFile.sidecarOf(modelPath));
      if (await file.exists()) {
        found = RigFile.parse(await file.readAsString());
      } else {
        // No rig yet: the bones found by name stand in, as in the game.
        final auto = model.autoMap();
        if (auto.humanoid.isNotEmpty) found = auto.toRig();
      }
      if (_disposed || ticket != _reads) return;
      rig.value = found;
      skeleton.value = model;
    } catch (e) {
      if (!_disposed && ticket == _reads) say('Could not read $modelPath: $e');
    }
  }

  /// Finds the project's models; sees the mask on the one it was made
  /// against, else the first with a rig, else the first.
  Future<void> findModels() async {
    final found = await projectFilesEnding(root, const ['.glb', '.gltf']);
    if (_disposed) return;
    models.value = found;
    if (previewModel.value.isNotEmpty || found.isEmpty) return;
    final hinted = RigFile.modelOf(mask.value.rig);
    String pick = found.first;
    if (hinted != null && found.contains(hinted)) {
      pick = hinted;
    } else {
      for (final m in found) {
        if (await PackageAssetPaths.of(
          root,
        ).file(RigFile.sidecarOf(m)).exists()) {
          pick = m;
          break;
        }
      }
    }
    if (_disposed) return;
    await setPreviewModel(pick);
  }

  // ---- Saving.

  /// Why the mask can't be saved at [key], or null when it can.
  String? whyNotWritable(String key) {
    if (!ProjectFiles.isContained(key)) {
      return '$key is outside the project: copy it into the project to '
          'change it.';
    }
    if (!PackageAssetPaths.of(root).isWritable(key)) {
      return "$key is in pub's shared cache, which is read-only: copy it "
          'into the project to change it.';
    }
    return null;
  }

  /// A free path for a new mask in [folder]: `<folder>/mask.bonemask.json`,
  /// numbered when taken.
  String freePath([String name = 'mask']) {
    var n = 1;
    String at() => '$folder/${n == 1 ? name : '${name}_$n'}.$extension';
    while (PackageAssetPaths.of(root).file(at()).existsSync()) {
      n++;
    }
    return at();
  }

  /// Saves the mask to [to] (or where it already lives, or a free path in
  /// [folder]), whole or not at all, and returns the path. Throws a
  /// [FileSystemException], writing nothing, where it can't
  /// ([whyNotWritable]).
  Future<String> save({String? to}) async {
    final target = to ?? path ?? freePath();
    final why = whyNotWritable(target);
    if (why != null) throw FileSystemException(why, target);
    final current = mask.value;
    await ProjectFiles.writeString(
      PackageAssetPaths.of(root).absolute(target),
      '${current.encode()}\n',
    );
    path = target;
    _saved = current;
    mask.forceSet(mask.value);
    say('Saved ${target.split('/').last}');
    return target;
  }

  /// Opens the `.bonemask.json` at [path], and starts reading a model to
  /// see it on.
  static Future<BoneMaskSession> open(String path, {String? root}) async {
    final base = (root ?? Directory.current.path).replaceAll('\\', '/');
    final session = BoneMaskSession(
      BoneMaskFile.parse(
        await PackageAssetPaths.of(base).file(path).readAsString(),
      ),
      path: path,
      root: base,
      folder: path.contains('/')
          ? path.substring(0, path.lastIndexOf('/'))
          : 'assets/masks',
    );
    final readOnly = session.whyNotWritable(path);
    if (readOnly != null) session.say(readOnly);
    session.findModels();
    return session;
  }

  /// A new mask, saved into [folder]; it starts as the upper body.
  static BoneMaskSession create({String? root, String? folder}) {
    final session = BoneMaskSession(
      const BoneMaskFile(
        entries: [
          BoneMaskEntry(group: 'body'),
          BoneMaskEntry(group: 'head'),
          BoneMaskEntry(group: 'leftArm'),
          BoneMaskEntry(group: 'leftHand'),
          BoneMaskEntry(group: 'rightArm'),
          BoneMaskEntry(group: 'rightHand'),
          BoneMaskEntry(group: 'hips', weight: 0, recursive: false),
        ],
      ),
      root: root,
      folder: folder == null || folder.isEmpty ? 'assets/masks' : folder,
    );
    session.findModels();
    return session;
  }

  /// Lets go of the signals.
  void dispose() {
    _disposed = true;
    _reads++;
    mask.dispose();
    previewModel.dispose();
    skeleton.dispose();
    rig.dispose();
    selected.dispose();
    models.dispose();
    message.dispose();
  }
}
