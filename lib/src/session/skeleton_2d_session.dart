import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:just_editor_core/just_editor_core.dart'
    show PackageAssetPaths, ProjectFiles;
import 'package:just_game_engine/just_game_engine.dart';

import '../mesh/mesh.dart' show WeightBrush;
import 'skeleton_2d_meshes.dart';

/// What the 2-D skeleton window edits: the skeleton's setup pose (rig) or
/// its clips (animate).
enum Skeleton2DMode {
  /// Bones, slots, parts and IK.
  rig,

  /// Clips: poses keyed in time.
  animate,
}

/// A 2-D skeleton (`.skeleton2d.json`) being edited, outside any widget:
/// its bones, slots, parts and IK in the setup pose; its clips, keyed in
/// time — every change one step to undo, a bone's rename carried through
/// everything that names it — saved whole.
class Skeleton2DSession {
  /// A session on [initial], saved at [path], under [root] (the working
  /// directory when null).
  Skeleton2DSession(Skeleton2DFile initial, {required this.path, String? root})
    : root = (root ?? Directory.current.path).replaceAll('\\', '/'),
      file = Signal(initial, debugLabel: 'skeleton2d'),
      _saved = initial;

  /// The file ending of a 2-D skeleton.
  static const String extension = Skeleton2DFile.extension;

  /// The skeleton as it is now.
  final Signal<Skeleton2DFile> file;

  /// Where it is saved, project-relative.
  final String path;

  /// The project root.
  final String root;

  /// The bone picked, by name; null for none.
  final Signal<String?> selected = Signal(null, debugLabel: 'skeleton2dBone');

  /// Rig or animate.
  final Signal<Skeleton2DMode> mode = Signal(
    Skeleton2DMode.rig,
    debugLabel: 'skeleton2dMode',
  );

  /// The clip shown and keyed, by name; null for none.
  final Signal<String?> clip = Signal(null, debugLabel: 'skeleton2dClip');

  /// Seconds into [clip].
  final Signal<double> time = Signal(0, debugLabel: 'skeleton2dTime');

  /// The atlas its parts come from, once read; null before, or with none.
  final Signal<SpriteAtlas?> atlas = Signal(
    null,
    debugLabel: 'skeleton2dAtlas',
  );

  /// A word for the author.
  final Signal<String?> message = Signal(null, debugLabel: 'skeleton2dSay');

  /// The skin being edited and shown, by name; empty for the default.
  final Signal<String> skin = Signal('', debugLabel: 'skeleton2dSkin');

  /// The slot whose bendable part's weights are being painted, by name;
  /// null when the stage poses bones.
  final Signal<String?> painting = Signal(null, debugLabel: 'skeleton2dPaint');

  /// What the weight brush does.
  final Signal<WeightBrush> brush = Signal(
    WeightBrush.add,
    debugLabel: 'skeleton2dBrush',
  );

  /// The weight brush's size (skeleton pixels across, half each way).
  final Signal<double> brushRadius = Signal(12, debugLabel: 'skeleton2dSize');

  /// How much a dab changes, 0–1.
  final Signal<double> brushStrength = Signal(
    0.3,
    debugLabel: 'skeleton2dStrength',
  );

  /// Bones the brush leaves alone.
  final Signal<Set<String>> lockedBones = Signal(
    const {},
    debugLabel: 'skeleton2dLocked',
  );

  Skeleton2DFile _saved;
  final List<Skeleton2DFile> _undo = [], _redo = [];
  Skeleton2DData? _data;
  Skeleton2DFile? _dataOf;

  /// Whether there is work not saved: the skeleton differs from the one
  /// saved (or opened), not just is another copy of it. A drag that ends
  /// where it began, or a field set to what it held, makes a new copy the
  /// same as before; closing then asks nothing.
  bool get isDirty {
    final now = file.value;
    if (identical(_saved, now)) return false;
    if (!identical(_checked, now)) {
      _checked = now;
      _checkedDirty = now.encode() != (_savedText ??= _saved.encode());
    }
    return _checkedDirty;
  }

  /// [_saved] as text, once asked for; [_checked] and whether it differed.
  String? _savedText;
  Skeleton2DFile? _checked;
  bool _checkedDirty = false;

  /// Whether [undo] has something to undo.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether [redo] has something to redo.
  bool get canRedo => _redo.isNotEmpty;

  /// The file's name, for a header.
  String get fileName => path.split('/').last;

  /// The skeleton compiled for posing (again only when it changed).
  Skeleton2DData get data {
    final f = file.value;
    if (!identical(_dataOf, f)) {
      _data = Skeleton2DData.of(f);
      _dataOf = f;
    }
    return _data!;
  }

  /// Says [text] to the author.
  void say(String text) => message.forceSet(text);

  Skeleton2DFile? _groupStart;

  /// Makes [next] the skeleton, as one step to undo (inside [beginGroup]
  /// and [endGroup], all of them one step).
  void apply(Skeleton2DFile next) {
    if (identical(next, file.value)) return;
    if (_groupStart == null) {
      _undo.add(file.value);
      _redo.clear();
    }
    file.value = next;
  }

  /// Starts a run of changes — a drag — that undo takes back as one.
  void beginGroup() => _groupStart ??= file.value;

  /// Ends the run [beginGroup] started.
  void endGroup() {
    final start = _groupStart;
    _groupStart = null;
    if (start == null || identical(start, file.value)) return;
    _undo.add(start);
    _redo.clear();
  }

  /// Goes back one step.
  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(file.value);
    file.value = _undo.removeLast();
  }

  /// Goes forward the step [undo] went back.
  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(file.value);
    file.value = _redo.removeLast();
  }

  // ── Bones ─────────────────────────────────────────────────────────────

  String _free(String stem, Iterable<String> taken) {
    final names = taken.toSet();
    if (!names.contains(stem)) return stem;
    for (var i = 2; ; i++) {
      if (!names.contains('$stem $i')) return '$stem $i';
    }
  }

  /// Adds a bone under [parent] (the picked bone, else the first), at its
  /// tip, and picks it; one step to undo.
  void addBone([String? parent]) {
    final f = file.value;
    final under =
        parent ?? selected.value ?? (f.bones.isEmpty ? '' : f.bones.first.name);
    final p = f.boneNamed(under);
    final name = _free('bone', [for (final b in f.bones) b.name]);
    final bone = Bone2D(
      name: name,
      parent: p == null ? '' : p.name,
      x: p?.length ?? 0,
      length: 40,
    );
    // After its parent's last descendant: parents stay first.
    final at = p == null ? f.bones.length : _afterSubtree(f, p.name);
    apply(f.copyWith(bones: [...f.bones]..insert(at, bone)));
    selected.value = name;
  }

  int _afterSubtree(Skeleton2DFile f, String name) {
    final i = f.bones.indexWhere((b) => b.name == name);
    final below = {name};
    var at = i + 1;
    while (at < f.bones.length && below.contains(f.bones[at].parent)) {
      below.add(f.bones[at].name);
      at++;
    }
    return at;
  }

  /// Replaces the bone called [name] with [bone]; one step to undo. A new
  /// name is carried through everything that names it.
  void setBone(String name, Bone2D bone) {
    final f = file.value;
    final i = f.bones.indexWhere((b) => b.name == name);
    if (i < 0) return;
    var next = f.copyWith(bones: [...f.bones]..[i] = bone);
    if (bone.name != name) {
      if (bone.name.trim().isEmpty || f.boneNamed(bone.name) != null) {
        say('"${bone.name}" is taken.');
        return;
      }
      next = _renamed(next, name, bone.name);
      if (selected.value == name) selected.value = bone.name;
    }
    apply(next);
  }

  /// [f] with every mention of bone [from] made [to].
  static Skeleton2DFile _renamed(Skeleton2DFile f, String from, String to) {
    String r(String n) => n == from ? to : n;
    return f.copyWith(
      bones: [for (final b in f.bones) b.copyWith(parent: r(b.parent))],
      slots: [for (final s in f.slots) s.copyWith(bone: r(s.bone))],
      skins: [
        for (final s in f.skins)
          Skin2D(
            name: s.name,
            attachments: {
              for (final slot in s.attachments.entries)
                slot.key: {
                  for (final a in slot.value.entries)
                    a.key: a.value.renameBone(from, to),
                },
            },
          ),
      ],
      ik: [
        for (final c in f.ik)
          c.copyWith(
            bones: [for (final b in c.bones) r(b)],
            target: r(c.target),
          ),
      ],
      groups: {
        for (final g in f.groups.entries)
          g.key: [for (final b in g.value) r(b)],
      },
      mirror: {for (final m in f.mirror.entries) r(m.key): r(m.value)},
      clips: {
        for (final c in f.clips.entries)
          c.key: c.value.copyWith(
            bones: {for (final b in c.value.bones.entries) r(b.key): b.value},
          ),
      },
    );
  }

  /// Takes the bone called [name] away, and what hangs below it, its
  /// slots, keys and IK; one step to undo.
  void removeBone(String name) {
    final f = file.value;
    if (f.boneNamed(name) == null) return;
    final gone = {name};
    for (final b in f.bones) {
      if (gone.contains(b.parent)) gone.add(b.name);
    }
    final slots = [
      for (final s in f.slots)
        if (!gone.contains(s.bone)) s,
    ];
    final kept = {for (final s in slots) s.name};
    // Bendable parts let go of the bones going, first.
    final skins = skinsWithoutBones(f, gone);
    apply(
      f.copyWith(
        bones: [
          for (final b in f.bones)
            if (!gone.contains(b.name)) b,
        ],
        slots: slots,
        skins: [
          for (final s in skins)
            Skin2D(
              name: s.name,
              attachments: {
                for (final a in s.attachments.entries)
                  if (kept.contains(a.key)) a.key: a.value,
              },
            ),
        ],
        ik: [
          for (final c in f.ik)
            if (!gone.contains(c.target) && !c.bones.any(gone.contains)) c,
        ],
        groups: {
          for (final g in f.groups.entries)
            g.key: [
              for (final b in g.value)
                if (!gone.contains(b)) b,
            ],
        },
        mirror: {
          for (final m in f.mirror.entries)
            if (!gone.contains(m.key) && !gone.contains(m.value))
              m.key: m.value,
        },
        clips: {
          for (final c in f.clips.entries)
            c.key: _withBones(c.value, {
              for (final b in c.value.bones.entries)
                if (!gone.contains(b.key)) b.key: b.value,
            }),
        },
      ),
    );
    if (gone.contains(selected.value)) selected.value = null;
  }

  // ── Slots, parts, IK ──────────────────────────────────────────────────

  /// Adds a slot on the picked bone showing the atlas region [image]
  /// (the default skin's part of the same name); one step to undo.
  void addPart(String image) {
    final f = file.value;
    final bone = selected.value ?? (f.bones.isEmpty ? '' : f.bones.first.name);
    if (bone.isEmpty) return;
    final name = _free(image, [for (final s in f.slots) s.name]);
    final skin = f.skins.isEmpty
        ? const Skin2D(name: 'default')
        : f.skins.first;
    final withPart = Skin2D(
      name: skin.name,
      attachments: {
        ...skin.attachments,
        name: {image: Attachment2D(image: image)},
      },
    );
    apply(
      f.copyWith(
        slots: [
          ...f.slots,
          Slot2D(name: name, bone: bone, attachment: image),
        ],
        skins: [withPart, ...f.skins.skip(1)],
      ),
    );
  }

  /// Replaces slot [index]'s default-skin part called [name] with [part];
  /// one step to undo.
  void setPart(int index, String name, Attachment2D part) {
    final f = file.value;
    if (index < 0 || index >= f.slots.length || f.skins.isEmpty) return;
    final slot = f.slots[index].name;
    final skin = f.skins.first;
    apply(
      f.copyWith(
        skins: [
          Skin2D(
            name: skin.name,
            attachments: {
              ...skin.attachments,
              slot: {...?skin.attachments[slot], name: part},
            },
          ),
          ...f.skins.skip(1),
        ],
      ),
    );
  }

  /// Moves slot [index] [by] places in the draw order; one step to undo.
  void moveSlot(int index, int by) {
    final f = file.value;
    final to = index + by;
    if (index < 0 ||
        index >= f.slots.length ||
        to < 0 ||
        to >= f.slots.length) {
      return;
    }
    final slots = [...f.slots];
    final s = slots.removeAt(index);
    slots.insert(to, s);
    apply(f.copyWith(slots: slots));
  }

  /// Takes slot [index] away (its parts, and what clips key of it); one
  /// step to undo.
  void removeSlot(int index) {
    final f = file.value;
    if (index < 0 || index >= f.slots.length) return;
    final name = f.slots[index].name;
    if (painting.value == name) painting.value = null;
    apply(
      f.copyWith(
        slots: [...f.slots]..removeAt(index),
        skins: [
          for (final s in f.skins)
            Skin2D(name: s.name, attachments: {...s.attachments}..remove(name)),
        ],
        clips: {
          for (final c in f.clips.entries)
            c.key: c.value.copyWith(
              attachments: {...c.value.attachments}..remove(name),
              colors: {...c.value.colors}..remove(name),
              drawOrder: [
                for (final (t, order) in c.value.drawOrder)
                  (
                    t,
                    [
                      for (final s in order)
                        if (s != name) s,
                    ],
                  ),
              ],
            ),
        },
      ),
    );
  }

  /// Adds a hitbox on the picked bone: a slot showing a box along it (its
  /// length, a third as thick), which the game reads and nothing draws;
  /// one step to undo.
  void addHitbox() {
    final f = file.value;
    final bone = f.boneNamed(selected.value ?? '');
    if (bone == null) {
      say('Pick the bone the hitbox goes on.');
      return;
    }
    final long = bone.length > 0 ? bone.length : 10.0;
    final half = (long / 3).clamp(4.0, 64.0) / 2;
    final name = _free('${bone.name} hitbox', [
      for (final s in f.slots) s.name,
    ]);
    final skin = f.skins.isEmpty
        ? const Skin2D(name: 'default')
        : f.skins.first;
    apply(
      f.copyWith(
        slots: [
          ...f.slots,
          Slot2D(name: name, bone: bone.name, attachment: 'hitbox'),
        ],
        skins: [
          Skin2D(
            name: skin.name,
            attachments: {
              ...skin.attachments,
              name: {
                'hitbox': Attachment2D(
                  kind: Attachment2DKind.box,
                  vertices: [0, -half, long, -half, long, half, 0, half],
                ),
              },
            },
          ),
          ...f.skins.skip(1),
        ],
      ),
    );
  }

  // ── Skins ─────────────────────────────────────────────────────────────

  /// The skins besides the default (the first), by name.
  List<String> get otherSkins => [
    for (final s in file.value.skins.skip(1)) s.name,
  ];

  /// Adds a skin, wearing nothing of its own yet (every part the
  /// default's), and edits it; one step to undo.
  void addSkin() {
    final f = file.value;
    final skins = f.skins.isEmpty ? [const Skin2D(name: 'default')] : f.skins;
    final name = _free('skin', [for (final s in skins) s.name]);
    apply(
      f.copyWith(
        skins: [
          ...skins,
          Skin2D(name: name),
        ],
      ),
    );
    skin.value = name;
  }

  /// Takes the skin called [name] away (never the default); one step to
  /// undo.
  void removeSkin(String name) {
    final f = file.value;
    final i = f.skins.indexWhere((s) => s.name == name);
    if (i <= 0) return;
    apply(f.copyWith(skins: [...f.skins]..removeAt(i)));
    if (skin.value == name) skin.value = '';
  }

  /// The atlas region the edited skin ([skin]) shows in slot [index] in
  /// place of the default's; null when it shows the default's.
  String? skinPart(int index) {
    final f = file.value;
    if (index < 0 || index >= f.slots.length) return null;
    final slot = f.slots[index];
    for (final s in f.skins.skip(1)) {
      if (s.name == skin.value) {
        return s.attachments[slot.name]?[slot.attachment]?.image;
      }
    }
    return null;
  }

  /// Makes the edited skin ([skin]) show [image] in slot [index] in place
  /// of the default's part (the default's again for null); one step to
  /// undo.
  void setSkinPart(int index, String? image) {
    final f = file.value;
    final at = f.skins.indexWhere((s) => s.name == skin.value);
    if (index < 0 || index >= f.slots.length || at <= 0) return;
    final slot = f.slots[index];
    final s = f.skins[at];
    final parts = {...?s.attachments[slot.name]};
    if (image == null) {
      parts.remove(slot.attachment);
    } else {
      final base = f.skins.first.attachments[slot.name]?[slot.attachment];
      parts[slot.attachment] = (base ?? const Attachment2D()).copyWith(
        image: image,
        kind: Attachment2DKind.region,
        vertices: const [],
        weights: const [],
        uvs: const [],
        triangles: const [],
        hull: 0,
        sequence: const [],
      );
    }
    final attachments = {...s.attachments, slot.name: parts}
      ..removeWhere((_, v) => v.isEmpty);
    apply(
      f.copyWith(
        skins: [...f.skins]
          ..[at] = Skin2D(name: s.name, attachments: attachments),
      ),
    );
  }

  /// Adds IK: the picked bone and its parent (two bones; the picked one
  /// alone when it has none) reaching for a new target bone at its tip,
  /// made under the root; one step to undo.
  void addIk() {
    final f = file.value;
    final tip = f.boneNamed(selected.value ?? '');
    if (tip == null || f.bones.isEmpty) return;
    final parent = f.boneNamed(tip.parent);
    final data = this.data;
    final b = data.boneIndex(tip.name);
    final world = Float64List(data.boneCount * 6);
    worldOf2D(Pose2D(data), world);
    final tx = world[b * 6 + 4] + world[b * 6] * tip.length;
    final ty = world[b * 6 + 5] + world[b * 6 + 2] * tip.length;
    final rootBone = f.bones.first.name;
    final target = _free('${tip.name} target', [
      for (final x in f.bones) x.name,
    ]);
    apply(
      f.copyWith(
        bones: [
          ...f.bones,
          Bone2D(name: target, parent: rootBone, x: tx, y: ty),
        ],
        ik: [
          ...f.ik,
          Ik2DConstraint(
            name: _free(tip.name, [for (final c in f.ik) c.name]),
            bones: parent == null ? [tip.name] : [parent.name, tip.name],
            target: target,
          ),
        ],
      ),
    );
  }

  /// Replaces IK [index] with [ik]; one step to undo.
  void setIk(int index, Ik2DConstraint ik) {
    final f = file.value;
    if (index < 0 || index >= f.ik.length) return;
    apply(f.copyWith(ik: [...f.ik]..[index] = ik));
  }

  /// Takes IK [index] away; one step to undo.
  void removeIk(int index) {
    final f = file.value;
    if (index < 0 || index >= f.ik.length) return;
    apply(f.copyWith(ik: [...f.ik]..removeAt(index)));
  }

  // ── Clips ─────────────────────────────────────────────────────────────

  static Clip2D _withBones(
    Clip2D c,
    Map<String, Map<String, List<Key2D>>> bones,
  ) => c.copyWith(bones: bones);

  /// Adds a clip, a second long, and shows it; one step to undo.
  void addClip() {
    final f = file.value;
    final name = _free('clip', f.clips.keys);
    apply(
      f.copyWith(
        clips: {
          ...f.clips,
          name: Clip2D(name: name),
        },
      ),
    );
    clip.value = name;
    time.value = 0;
  }

  /// Sets the shown clip's [duration] and [loop]; one step to undo.
  void setClip({double? duration, bool? loop, String? rename}) {
    final f = file.value;
    final c = f.clips[clip.value];
    if (c == null) return;
    final name = rename?.trim() ?? c.name;
    if (name.isEmpty || (name != c.name && f.clips.containsKey(name))) {
      say('"$name" is taken.');
      return;
    }
    final next = c.copyWith(name: name, duration: duration, loop: loop);
    apply(
      f.copyWith(
        clips: {
          for (final e in f.clips.entries)
            if (e.key == c.name) name: next else e.key: e.value,
        },
      ),
    );
    clip.value = name;
  }

  /// Adds a mirrored copy of the shown clip — each bone's keys on its twin
  /// (`arm.L` and `arm.R`, or the file's mirror pairs) — and shows it; one
  /// step to undo. Said when no bone has a twin.
  void mirrorCopy() {
    final f = file.value;
    final c = f.clips[clip.value];
    if (c == null) return;
    if (!f.bones.any((b) => f.twinOf(b.name) != null)) {
      say('No bone has a twin: name them .L and .R, or pair them.');
      return;
    }
    final name = _free('${c.name} mirrored', f.clips.keys);
    apply(
      f.copyWith(
        clips: {
          ...f.clips,
          name: f.mirroredClip(c).copyWith(name: name),
        },
      ),
    );
    clip.value = name;
  }

  /// Takes the shown clip away; one step to undo.
  void removeClip() {
    final f = file.value;
    final name = clip.value;
    if (name == null || !f.clips.containsKey(name)) return;
    apply(f.copyWith(clips: {...f.clips}..remove(name)));
    clip.value = f.clips.keys.where((k) => k != name).firstOrNull;
  }

  /// The pose shown: the setup pose, or the shown clip at [time].
  Pose2D poseNow() {
    final data = this.data;
    final pose = Pose2D(data);
    final c = data.clips[clip.value];
    if (mode.value == Skeleton2DMode.animate && c != null) {
      pose.sample(c, time.value);
    }
    solveIk2D(pose, Float64List(data.boneCount * 6));
    return pose;
  }

  /// Keys bone [bone]'s [channel] (one of `boneChannels2D`) at [time] to
  /// [value] (relative to the setup pose, as clips are) in the shown clip;
  /// a key already there is replaced. One step to undo.
  void key(String bone, String channel, double value, {double? at}) {
    final f = file.value;
    final c = f.clips[clip.value];
    if (c == null || !boneChannels2D.contains(channel)) return;
    final t = at ?? time.value;
    final keys = [
      for (final k in c.bones[bone]?[channel] ?? const <Key2D>[])
        if ((k.time - t).abs() > 1e-6) k,
      Key2D(t, value),
    ]..sort((a, b) => a.time.compareTo(b.time));
    final bones = {
      ...c.bones,
      bone: {...?c.bones[bone], channel: keys},
    };
    apply(f.copyWith(clips: {...f.clips, c.name: _withBones(c, bones)}));
  }

  /// Keys the picked bone's turn, place and stretch as the pose shows them
  /// now, at [time]: the K key.
  void keyPose() {
    final bone = selected.value;
    final data = this.data;
    final b = data.boneIndex(bone ?? '');
    if (bone == null || b < 0 || data.clips[clip.value] == null) return;
    final pose = poseNow();
    const n = Bone2DChannel.count;
    final setup = data.setup;
    double rel(int c, {bool scale = false}) {
      final v = pose.bones[b * n + c], s = setup[b * n + c];
      return scale ? (s.abs() < 1e-9 ? 1 : v / s) : v - s;
    }

    final before = file.value;
    final keyed = <(String, double)>[
      ('rotate', rel(Bone2DChannel.rotation)),
      ('x', rel(Bone2DChannel.x)),
      ('y', rel(Bone2DChannel.y)),
      ('scaleX', rel(Bone2DChannel.scaleX, scale: true)),
      ('scaleY', rel(Bone2DChannel.scaleY, scale: true)),
    ];
    for (final (channel, value) in keyed) {
      key(bone, channel, value);
    }
    // One step, not five.
    final after = file.value;
    _undo.removeRange(_undo.length - keyed.length, _undo.length);
    _undo.add(before);
    file.value = after;
  }

  /// The slots in the order the pose shows draws them, by name.
  List<String> drawOrderNow() {
    final names = [for (final s in file.value.slots) s.name];
    return [for (final i in poseNow().drawOrder) names[i]];
  }

  /// Keys the shown clip's draw order at [time] with slot [slot] moved [by]
  /// places from where the pose has it; one step to undo.
  void moveInDrawOrder(String slot, int by) {
    final f = file.value;
    final c = f.clips[clip.value];
    if (c == null) return;
    final order = drawOrderNow();
    final from = order.indexOf(slot);
    final to = from + by;
    if (from < 0 || to < 0 || to >= order.length) return;
    order
      ..removeAt(from)
      ..insert(to, slot);
    final t = time.value;
    final keys = [
      for (final k in c.drawOrder)
        if ((k.$1 - t).abs() > 1e-6) k,
      (t, order),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    apply(
      f.copyWith(
        clips: {
          ...f.clips,
          c.name: c.copyWith(drawOrder: keys),
        },
      ),
    );
  }

  /// Takes the shown clip's draw order key at [time] away; one step to
  /// undo.
  void removeDrawOrderKey() {
    final f = file.value;
    final c = f.clips[clip.value];
    if (c == null) return;
    final t = time.value;
    final keys = [
      for (final k in c.drawOrder)
        if ((k.$1 - t).abs() > 1e-6) k,
    ];
    if (keys.length == c.drawOrder.length) return;
    apply(
      f.copyWith(
        clips: {
          ...f.clips,
          c.name: c.copyWith(drawOrder: keys),
        },
      ),
    );
  }

  /// Takes the key of [bone]'s [channel] at [at] away; one step to undo.
  void removeKey(String bone, String channel, double at) {
    final f = file.value;
    final c = f.clips[clip.value];
    final keys = c?.bones[bone]?[channel];
    if (c == null || keys == null) return;
    final kept = [
      for (final k in keys)
        if ((k.time - at).abs() > 1e-6) k,
    ];
    final channels = {...c.bones[bone]!, channel: kept}
      ..removeWhere((_, v) => v.isEmpty);
    final bones = {...c.bones, bone: channels}
      ..removeWhere((_, v) => v.isEmpty);
    apply(f.copyWith(clips: {...f.clips, c.name: _withBones(c, bones)}));
  }

  /// Turns the picked bone by [degrees]: its setup turn in rig mode, a key
  /// at [time] in animate mode.
  void turnSelected(double degrees) {
    final name = selected.value;
    final bone = file.value.boneNamed(name ?? '');
    if (name == null || bone == null) return;
    if (mode.value == Skeleton2DMode.rig) {
      setBone(name, bone.copyWith(rotation: bone.rotation + degrees));
      return;
    }
    final data = this.data;
    final b = data.boneIndex(name);
    final pose = poseNow();
    final r = pose.bones[b * Bone2DChannel.count + Bone2DChannel.rotation];
    key(name, 'rotate', r + degrees - bone.rotation);
  }

  // ── Bendable parts ────────────────────────────────────────────────────

  /// Slot [index]'s part shown in the default skin, and its name; null for
  /// none.
  (String, Attachment2D)? shownPart(int index) {
    final f = file.value;
    if (index < 0 || index >= f.slots.length || f.skins.isEmpty) return null;
    final slot = f.slots[index];
    final part = f.skins.first.attachments[slot.name]?[slot.attachment];
    return part == null ? null : (slot.attachment, part);
  }

  /// Makes slot [index]'s stiff part bendable: a mesh round its picture's
  /// opaque outline, held by the bones near it (see `bendPart2D`), looking
  /// as it did; one step to undo. False, said why, when it cannot.
  Future<bool> makeBendable(
    int index, {
    double detail = 1.5,
    double grow = 1,
    double? spacing,
  }) async {
    final shown = shownPart(index);
    if (shown == null) {
      say('The slot shows no part.');
      return false;
    }
    final (name, part) = shown;
    if (part.kind != Attachment2DKind.region) {
      say('"$name" bends already.');
      return false;
    }
    final atlas = this.atlas.value;
    final region = atlas?.getRegion(part.image);
    if (atlas == null ||
        region == null ||
        region.pageIndex >= atlas.pages.length) {
      say('"${part.image}" is not in the atlas.');
      return false;
    }
    final page = atlas.pages[region.pageIndex].image;
    final alpha = page == null ? null : await regionAlpha2D(page, region);
    final f = file.value;
    final bent = bendPart2D(
      f,
      index,
      part,
      region,
      alpha,
      detail: detail,
      grow: grow,
      spacing: spacing,
    );
    if (!identical(file.value, f)) return false;
    setPart(index, name, bent);
    say(
      '"$name" bends: ${bent.pointCount} points, '
      '${bent.triangles.length ~/ 3} triangles.',
    );
    return true;
  }

  /// Makes slot [index]'s bendable part stiff again: its rectangle on its
  /// slot's bone; one step to undo.
  void makeStiff(int index) {
    final shown = shownPart(index);
    if (shown == null || !shown.$2.isMesh) return;
    painting.value = null;
    setPart(
      index,
      shown.$1,
      shown.$2.copyWith(
        kind: Attachment2DKind.region,
        vertices: const [],
        weights: const [],
        uvs: const [],
        triangles: const [],
        hull: 0,
      ),
    );
  }

  /// A weight brush dab at ([x], [y]) in the skeleton's setup pose on the
  /// part being [painting], painting the picked bone's weight; one step to
  /// undo (a stroke inside [beginGroup] … [endGroup] is one).
  void paintAt(double x, double y) {
    final f = file.value;
    final index = f.slots.indexWhere((s) => s.name == painting.value);
    final bone = selected.value;
    final shown = shownPart(index);
    if (shown == null || bone == null || !shown.$2.isWeighted) return;
    setPart(
      index,
      shown.$1,
      paintPart2D(
        f,
        shown.$2,
        x: x,
        y: y,
        radius: brushRadius.value,
        bone: bone,
        mode: brush.value,
        strength: brushStrength.value,
        locked: lockedBones.value,
      ),
    );
  }

  // ── Files ─────────────────────────────────────────────────────────────

  /// Reads the atlas the skeleton names, for its parts' images.
  Future<void> loadAtlas() async {
    final at = file.value.atlas;
    if (at.isEmpty) {
      atlas.value = null;
      return;
    }
    try {
      final paths = PackageAssetPaths.of(root);
      final json = await paths.file(at).readAsString();
      final dir = at.contains('/')
          ? at.substring(0, at.lastIndexOf('/') + 1)
          : '';
      atlas.value = await SpriteAtlas.fromJson(
        (jsonDecode(json) as Map).cast<String, dynamic>(),
        basePath: dir,
        loadImage: (image) async {
          final bytes = await paths.file(image).readAsBytes();
          final codec = await ui.instantiateImageCodec(bytes);
          return (await codec.getNextFrame()).image;
        },
      );
    } catch (e) {
      say('Could not read the atlas $at: $e');
      atlas.value = null;
    }
  }

  /// Sets the atlas its parts come from, and reads it.
  Future<void> setAtlas(String path) async {
    apply(file.value.copyWith(atlas: path));
    await loadAtlas();
  }

  /// Saves the skeleton, whole or not at all; the path written.
  Future<String> save() async {
    if (!ProjectFiles.isContained(path) ||
        !PackageAssetPaths.of(root).isWritable(path)) {
      throw FileSystemException('$path can\'t be written here.', path);
    }
    final current = file.value;
    await ProjectFiles.writeString(
      PackageAssetPaths.of(root).absolute(path),
      '${current.encode()}\n',
    );
    _saved = current;
    _savedText = null;
    _checked = null;
    file.forceSet(current);
    say('Saved $fileName');
    return path;
  }

  /// Opens the skeleton at [path]; a path not there yet starts a new one —
  /// a root bone and nothing else, its starting point: closing it before
  /// any change asks nothing, and writes no file.
  static Future<Skeleton2DSession> open(String path, {String? root}) async {
    final base = (root ?? Directory.current.path).replaceAll('\\', '/');
    final f = PackageAssetPaths.of(base).file(path);
    final skeleton = await f.exists()
        ? Skeleton2DFile.parse(await f.readAsString())
        : const Skeleton2DFile(bones: [Bone2D(name: 'root')]);
    final session = Skeleton2DSession(skeleton, path: path, root: base);
    session.clip.value = skeleton.clips.keys.firstOrNull;
    await session.loadAtlas();
    return session;
  }

  /// Lets go of the signals.
  void dispose() {
    for (final s in <Signal<Object?>>[
      file,
      selected,
      mode,
      clip,
      time,
      atlas,
      message,
      painting,
      skin,
      brush,
      brushRadius,
      brushStrength,
      lockedBones,
    ]) {
      s.dispose();
    }
  }
}
