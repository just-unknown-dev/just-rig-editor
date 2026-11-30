import 'dart:io';

import 'package:just_editor_core/just_editor_core.dart'
    show PackageAssetPaths, ProjectFiles;
import 'package:just_game_engine/just_game_engine.dart';

import 'model_skeleton.dart';

/// A model's rig being edited, outside any widget: which of its bones is
/// which humanoid bone, its root and axes — with the model's skeleton to
/// pick from, undo, finding the humanoid bones by name, and saving beside
/// the model (`<model>.rig.json`).
class RigSession {
  /// A session on [initial] for the model at [modelPath], its files read
  /// under [root] (the working directory when null).
  RigSession(RigFile initial, {required this.modelPath, String? root})
    : root = (root ?? Directory.current.path).replaceAll('\\', '/'),
      rig = Signal(initial, debugLabel: 'rig'),
      _saved = initial;

  /// The file ending of a rig.
  static const String extension = RigFile.extension;

  /// The rig as it is now.
  final Signal<RigFile> rig;

  /// The model's skeleton, once read; null before, or when it can't be.
  final Signal<ModelSkeleton?> skeleton = Signal(null, debugLabel: 'rigModel');

  /// The bone picked in the tree or on the model, by name; null for none.
  final Signal<String?> selected = Signal(null, debugLabel: 'rigSelected');

  /// What the last search for humanoid bones noticed.
  final Signal<List<String>> notes = Signal(const [], debugLabel: 'rigNotes');

  /// A word for the author: saved, or why not.
  final Signal<String?> message = Signal(null, debugLabel: 'rigMessage');

  /// The model the rig is for, project-relative.
  final String modelPath;

  /// The project root its paths are under.
  final String root;

  /// Where the rig is saved: beside its model.
  String get path => RigFile.sidecarOf(modelPath);

  RigFile _saved;
  final List<RigFile> _undo = [], _redo = [];
  bool _disposed = false;

  /// Whether there is work not saved.
  bool get isDirty => !identical(_saved, rig.value) && _saved != rig.value;

  /// Whether [undo] has something to undo.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether [redo] has something to redo.
  bool get canRedo => _redo.isNotEmpty;

  /// The model's file name, for a header.
  String get fileName => modelPath.split('/').last;

  /// Says [text] to the author.
  void say(String text) => message.forceSet(text);

  /// Makes [next] the rig, as one step to undo.
  void apply(RigFile next) {
    if (next == rig.value) return;
    _undo.add(rig.value);
    _redo.clear();
    rig.value = next;
  }

  /// Goes back one step.
  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(rig.value);
    rig.value = _undo.removeLast();
  }

  /// Goes forward the step [undo] went back.
  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(rig.value);
    rig.value = _redo.removeLast();
  }

  /// Maps [bone] to the model's bone [name]; unmaps it when [name] is null
  /// or empty. A bone mapped to [name] before lets go of it.
  void setBone(HumanoidBone bone, String? name) {
    var next = rig.value;
    if (name != null && name.isNotEmpty) {
      final other = next.humanoidOf(name);
      if (other != null && other != bone) next = next.withBone(other, null);
    }
    apply(next.withBone(bone, name));
  }

  /// The humanoid bone the model's bone [name] is, or null.
  HumanoidBone? humanoidOf(String name) => rig.value.humanoidOf(name);

  /// Finds the humanoid bones by the model's bone names and tree: every
  /// one, or with [keep] only those not mapped yet. One step to undo.
  void autoMap({bool keep = false}) {
    final model = skeleton.value;
    if (model == null) return;
    final found = model.autoMap();
    notes.value = found.notes;
    final map = keep
        ? {...found.humanoid, ...rig.value.humanoid}
        : found.humanoid;
    apply(rig.value.copyWith(humanoid: map));
    final missing = rig.value.missingRequired;
    say(
      missing.isEmpty
          ? 'Found ${map.length} humanoid bones.'
          : 'Found ${map.length} humanoid bones; ${missing.length} required '
                'still to pick.',
    );
  }

  /// Sets the bone the body moves by (empty: the hips).
  void setRoot(String bone) => apply(rig.value.copyWith(root: bone.trim()));

  /// Sets which way the model faces.
  void setForward(RigAxis axis) => apply(rig.value.copyWith(forward: axis));

  /// Sets which way is up.
  void setUp(RigAxis axis) => apply(rig.value.copyWith(up: axis));

  /// Picks the bone called [name] (null: none).
  void select(String? name) => selected.value = name;

  /// Adds a chain from the picked bone (else the skeleton's top bone) down
  /// its line of only children to the last, named after its first bone:
  /// `tail_01` makes a chain "tail" to the tail's tip. One step to undo.
  void addChain() {
    final model = skeleton.value;
    var start = selected.value ?? '';
    if (start.isEmpty && model != null) {
      final top = model.topology.rootJoint;
      if (top >= 0) start = model.nameOf(top);
    }
    final taken = {for (final c in rig.value.chains) c.name};
    final stem = _chainStem(start);
    var name = stem;
    for (var i = 2; taken.contains(name); i++) {
      name = '$stem $i';
    }
    apply(
      rig.value.copyWith(
        chains: [
          ...rig.value.chains,
          RigChain(name: name, start: start, end: _lastBelow(start)),
        ],
      ),
    );
  }

  /// Replaces chain [index] with [chain]; one step to undo. A first bone
  /// the last is not below moves the last to the end of its line.
  void setChain(int index, RigChain chain) {
    final list = [...rig.value.chains];
    if (index < 0 || index >= list.length) return;
    var next = chain;
    if (next.start != list[index].start &&
        !endsOf(next.start).contains(next.end)) {
      next = next.copyWith(end: _lastBelow(next.start));
    }
    list[index] = next;
    apply(rig.value.copyWith(chains: list));
  }

  /// Takes chain [index] away; one step to undo.
  void removeChain(int index) {
    final list = [...rig.value.chains];
    if (index < 0 || index >= list.length) return;
    list.removeAt(index);
    apply(rig.value.copyWith(chains: list));
  }

  /// The bones that can end a chain starting at [start]: it and every
  /// bone below it, in the tree's order.
  List<String> endsOf(String start) {
    final model = skeleton.value;
    final n = model?.indexOf(start) ?? -1;
    if (model == null || n < 0) return const [];
    return [
      for (final c in model.topology.subtreeOf(n))
        if (model.isBone(c)) model.nameOf(c),
    ];
  }

  /// The chain each of the model's bones is on, by bone name.
  Map<String, String> chainOfBones() {
    final model = skeleton.value;
    if (model == null) return const {};
    final out = <String, String>{};
    for (final c in rig.value.chains) {
      final a = model.indexOf(c.start), b = model.indexOf(c.end);
      if (a < 0 || b < 0) continue;
      for (final n in model.topology.pathBetween(a, b)) {
        out.putIfAbsent(model.nameOf(n), () => c.name);
      }
    }
    return out;
  }

  /// The last bone of [start]'s line of only children: where a chain
  /// from it most likely ends.
  String _lastBelow(String start) {
    final model = skeleton.value;
    var n = model?.indexOf(start) ?? -1;
    if (model == null || n < 0) return start;
    while (true) {
      final below = [
        for (final c in model.topology.childrenOf(n))
          if (model.isBone(c)) c,
      ];
      if (below.length != 1) break;
      n = below.single;
    }
    return model.nameOf(n);
  }

  /// Adds a spring from the picked bone (else the top bone) to the end of
  /// its line of only children, named after it; one step to undo.
  void addSpring() {
    final model = skeleton.value;
    var start = selected.value ?? '';
    if (start.isEmpty && model != null) {
      final top = model.topology.rootJoint;
      if (top >= 0) start = model.nameOf(top);
    }
    final taken = {for (final s in rig.value.springs) s.name};
    final stem = _chainStem(start);
    var name = stem;
    for (var i = 2; taken.contains(name); i++) {
      name = '$stem $i';
    }
    apply(
      rig.value.copyWith(
        springs: [
          ...rig.value.springs,
          RigSpring(name: name, start: start, end: _lastBelow(start)),
        ],
      ),
    );
  }

  /// Replaces spring [index] with [spring]; one step to undo. A first bone
  /// the last is not below moves the last to the end of its line.
  void setSpring(int index, RigSpring spring) {
    final list = [...rig.value.springs];
    if (index < 0 || index >= list.length) return;
    var next = spring;
    if (next.start != list[index].start &&
        !endsOf(next.start).contains(next.end)) {
      next = next.copyWith(end: _lastBelow(next.start));
    }
    list[index] = next;
    apply(rig.value.copyWith(springs: list));
  }

  /// Takes spring [index] away; one step to undo.
  void removeSpring(int index) {
    final list = [...rig.value.springs];
    if (index < 0 || index >= list.length) return;
    list.removeAt(index);
    apply(rig.value.copyWith(springs: list));
  }

  /// Adds a ball on the picked bone (else the top bone) that springs are
  /// kept out of; one step to undo.
  void addCollider() {
    final model = skeleton.value;
    var bone = selected.value ?? '';
    if (bone.isEmpty && model != null) {
      final top = model.topology.rootJoint;
      if (top >= 0) bone = model.nameOf(top);
    }
    apply(
      rig.value.copyWith(
        colliders: [
          ...rig.value.colliders,
          RigCollider(bone: bone),
        ],
      ),
    );
  }

  /// Replaces collider [index] with [collider]; one step to undo.
  void setCollider(int index, RigCollider collider) {
    final list = [...rig.value.colliders];
    if (index < 0 || index >= list.length) return;
    list[index] = collider;
    apply(rig.value.copyWith(colliders: list));
  }

  /// Takes collider [index] away; one step to undo.
  void removeCollider(int index) {
    final list = [...rig.value.colliders];
    if (index < 0 || index >= list.length) return;
    list.removeAt(index);
    apply(rig.value.copyWith(colliders: list));
  }

  /// The expression being edited, by name; null for none.
  final Signal<String?> expression = Signal(null, debugLabel: 'rigFace');

  /// The model's face shapes (morph targets), by name, each once.
  List<String> get faceShapes {
    final model = skeleton.value;
    if (model == null) return const [];
    return [
      ...{...model.data.morphs.names},
    ];
  }

  /// Adds an expression with no shapes set yet and picks it; one step to
  /// undo.
  void addExpression() {
    final taken = {for (final e in rig.value.expressions) e.name};
    var name = 'expression';
    for (var i = 2; taken.contains(name); i++) {
      name = 'expression $i';
    }
    apply(
      rig.value.copyWith(
        expressions: [
          ...rig.value.expressions,
          RigExpression(name: name),
        ],
      ),
    );
    expression.value = name;
  }

  /// Calls the expression [from] [to] (trimmed); nothing when [to] is
  /// empty or taken. One step to undo.
  void renameExpression(String from, String to) {
    final name = to.trim();
    if (name.isEmpty ||
        name == from ||
        rig.value.expressionNamed(name) != null) {
      return;
    }
    apply(
      rig.value.copyWith(
        expressions: [
          for (final e in rig.value.expressions)
            e.name == from ? e.copyWith(name: name) : e,
        ],
      ),
    );
    if (expression.value == from) expression.value = name;
  }

  /// Takes the expression [name] away; one step to undo.
  void removeExpression(String name) {
    apply(
      rig.value.copyWith(
        expressions: [
          for (final e in rig.value.expressions)
            if (e.name != name) e,
        ],
      ),
    );
    if (expression.value == name) expression.value = null;
  }

  /// Sets face shape [shape] to [weight] in the expression [name] (0 takes
  /// it out); one step to undo.
  void setExpressionWeight(String name, String shape, double weight) {
    apply(
      rig.value.copyWith(
        expressions: [
          for (final e in rig.value.expressions)
            if (e.name != name)
              e
            else
              e.copyWith(
                weights: {
                  for (final w in e.weights.entries)
                    if (w.key != shape) w.key: w.value,
                  if (weight > 0) shape: weight,
                },
              ),
        ],
      ),
    );
  }

  /// The face shapes the picked expression sets, for showing it on the
  /// model; null with none picked.
  Map<String, double>? get expressionShown {
    final name = expression.value;
    return name == null ? null : rig.value.expressionNamed(name)?.weights;
  }

  /// A chain's name from its first bone's: `tail_01` → `tail`.
  static String _chainStem(String bone) {
    final stem = bone
        .replaceAll(RegExp(r'^(mixamorig:|DEF-|ORG-)'), '')
        .replaceAll(RegExp(r'[\s_.\-]*\d+$'), '')
        .trim();
    return stem.isEmpty ? 'chain' : stem;
  }

  /// What is wrong with the rig on its model, in words: the rig's own
  /// problems, and mapped bones the model does not have.
  List<String> problems() {
    final out = rig.value.validate();
    final model = skeleton.value;
    if (model == null) return out;
    for (final e in rig.value.humanoid.entries) {
      if (model.indexOf(e.value) < 0) {
        out.add('${e.key.key} is "${e.value}", which the model has not.');
      }
    }
    if (rig.value.root.isNotEmpty && model.indexOf(rig.value.root) < 0) {
      out.add('The root "${rig.value.root}" is not a bone of the model.');
    }
    for (final c in rig.value.chains) {
      final a = model.indexOf(c.start), b = model.indexOf(c.end);
      for (final (bone, n) in [(c.start, a), (c.end, b)]) {
        if (bone.isNotEmpty && n < 0) {
          out.add('Chain "${c.name}": "$bone" is not a bone of the model.');
        }
      }
      if (a >= 0 && b >= 0 && model.topology.pathBetween(a, b).isEmpty) {
        out.add('Chain "${c.name}": ${c.end} is not below ${c.start}.');
      }
    }
    for (final s in rig.value.springs) {
      for (final bone in [s.start, s.end]) {
        if (bone.isNotEmpty && model.indexOf(bone) < 0) {
          out.add('Spring "${s.name}": "$bone" is not a bone of the model.');
        }
      }
    }
    for (final c in rig.value.colliders) {
      if (c.bone.isNotEmpty && model.indexOf(c.bone) < 0) {
        out.add('A collider is on "${c.bone}", which the model has not.');
      }
    }
    final shapes = {...model.data.morphs.names};
    for (final e in rig.value.expressions) {
      for (final shape in e.weights.keys) {
        if (!shapes.contains(shape)) {
          out.add(
            'Expression "${e.name}": the model has no face shape '
            '"$shape".',
          );
        }
      }
    }
    return out;
  }

  /// Reads the model's skeleton; with [findBones], maps the humanoid bones
  /// when the rig has none yet.
  Future<void> load({bool findBones = false}) async {
    try {
      final model = await ModelSkeleton.read(root, modelPath);
      if (_disposed) return;
      skeleton.value = model;
      if (findBones && !rig.value.isHumanoid) {
        final untouched = identical(_saved, rig.value);
        autoMap();
        // A rig found on opening is the starting point, not an edit: none
        // to undo, and nothing to save on closing (the game finds the same
        // bones by name when there is no rig file).
        _undo.clear();
        if (untouched) _saved = rig.value;
      }
    } catch (e) {
      if (!_disposed) say('Could not read $modelPath: $e');
    }
  }

  /// Why the rig can't be saved at [key], or null when it can.
  String? whyNotWritable(String key) {
    if (!ProjectFiles.isContained(key)) {
      return '$key is outside the project: copy the model into the project '
          'to give it a rig.';
    }
    if (!PackageAssetPaths.of(root).isWritable(key)) {
      return "$key is in pub's shared cache, which is read-only: copy the "
          'model into the project to give it a rig.';
    }
    return null;
  }

  /// Saves the rig beside its model, whole or not at all, and returns the
  /// path. Throws a [FileSystemException], writing nothing, where it can't
  /// ([whyNotWritable]).
  Future<String> save() async {
    final target = path;
    final why = whyNotWritable(target);
    if (why != null) throw FileSystemException(why, target);
    final current = rig.value;
    await ProjectFiles.writeString(
      PackageAssetPaths.of(root).absolute(target),
      '${current.encode()}\n',
    );
    _saved = current;
    _fresh = false;
    rig.forceSet(rig.value);
    say('Saved ${target.split('/').last}');
    return target;
  }

  /// Opens the rig of the model at [path] — a model (`.glb`, `.gltf`) or
  /// its rig (`.rig.json`) — and starts reading the model. A model with no
  /// rig yet starts with the humanoid bones found by name.
  static Future<RigSession> open(String path, {String? root}) async {
    final base = (root ?? Directory.current.path).replaceAll('\\', '/');
    final model = RigFile.modelOf(path) ?? path;
    final file = PackageAssetPaths.of(base).file(RigFile.sidecarOf(model));
    var rig = const RigFile();
    var fresh = true;
    if (await file.exists()) {
      rig = RigFile.parse(await file.readAsString());
      fresh = false;
    }
    final session = RigSession(rig, modelPath: model, root: base);
    final readOnly = session.whyNotWritable(session.path);
    if (readOnly != null) session.say(readOnly);
    session._fresh = fresh;
    session.load(findBones: fresh);
    return session;
  }

  bool _fresh = false;

  /// Whether the rig has no file yet: one is made when it is first saved.
  bool get isNew => _fresh;

  /// Lets go of the signals.
  void dispose() {
    _disposed = true;
    rig.dispose();
    skeleton.dispose();
    selected.dispose();
    expression.dispose();
    notes.dispose();
    message.dispose();
  }
}
