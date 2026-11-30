import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:just_editor_core/just_editor_core.dart' show EditorKeys;
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart' show Attachment2DKind;
import 'package:just_signals/just_signals.dart';

import '../mesh/mesh.dart' show WeightBrush;
import '../preview/preview.dart';
import '../session/session.dart';
import 'rig_look.dart';
import 'rig_settings.dart';

/// Rig Studio's 2-D skeleton window (`.skeleton2d.json`): bones in a tree
/// and on a stage, parts from an atlas on them, IK — and, animating, clips
/// keyed on a dope sheet. Ctrl+S saves, Ctrl+Z undoes, K keys the picked
/// bone, Space plays.
class Skeleton2DEditor extends StatefulWidget {
  /// The skeleton at [path] (one not there yet starts new), under [root].
  const Skeleton2DEditor({
    super.key,
    required this.path,
    this.root,
    this.onClose,
    this.onSaved,
    this.fullScreen,
    this.onToggleFullScreen,
    this.setCloseGuard,
  });

  /// The skeleton, project-relative.
  final String path;

  /// The project root; the working directory when null.
  final String? root;

  /// Closes the window.
  final VoidCallback? onClose;

  /// Told the path of a skeleton just saved.
  final void Function(String path)? onSaved;

  /// Whether the window fills the editor.
  final ValueListenable<bool>? fullScreen;

  /// Switches the window between a dialog and filling the editor.
  final VoidCallback? onToggleFullScreen;

  /// Registers what to ask before the window goes.
  final void Function(Future<bool> Function()? guard)? setCloseGuard;

  @override
  State<Skeleton2DEditor> createState() => Skeleton2DEditorState();
}

/// The 2-D skeleton window's state: its session, once open.
class Skeleton2DEditorState extends State<Skeleton2DEditor>
    with SingleTickerProviderStateMixin {
  Skeleton2DSession? _session;
  String? _error;
  String? _toast;
  Timer? _toastTimer;
  void Function()? _stopMessages;
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;

  /// The open session; null while it opens.
  Skeleton2DSession? get session => _session;

  @override
  void initState() {
    super.initState();
    widget.setCloseGuard?.call(_mayLeave);
    _open();
  }

  Future<void> _open() async {
    try {
      final s = await Skeleton2DSession.open(widget.path, root: widget.root);
      if (!mounted) return s.dispose();
      _stopMessages = s.message.watch(() => _show(s.message.value));
      setState(() => _session = s);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open: $e');
    }
  }

  void _show(String? text) {
    if (!mounted || text == null) return;
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  @override
  void dispose() {
    widget.setCloseGuard?.call(null);
    _ticker.dispose();
    _toastTimer?.cancel();
    _stopMessages?.call();
    _session?.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final s = _session;
    if (s == null) return;
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    final clip = s.file.value.clips[s.clip.value];
    if (clip == null || clip.duration <= 0) return;
    var t = s.time.value + dt;
    if (t > clip.duration) t = clip.loop ? t % clip.duration : clip.duration;
    s.time.value = t;
  }

  /// Plays or stops the shown clip.
  void togglePlay() {
    if (_ticker.isActive) {
      _ticker.stop();
    } else {
      _last = Duration.zero;
      _ticker.start();
    }
    setState(() {});
  }

  /// Saves the skeleton.
  Future<void> save() async {
    final s = _session;
    if (s == null) return;
    try {
      widget.onSaved?.call(await s.save());
    } on FileSystemException catch (e) {
      _show('Could not save: ${e.message}');
    }
  }

  Future<bool> _mayLeave() {
    final s = _session;
    return mayLeaveUnsaved(
      context,
      dirty: s != null && s.isDirty,
      title: 'Save the skeleton?',
      save: () async {
        await save();
        return !(_session?.isDirty ?? false);
      },
    );
  }

  /// Closes the window, asking first when there is work not saved.
  Future<void> close() async {
    if (await _mayLeave()) widget.onClose?.call();
  }

  KeyEventResult _onKey(KeyEvent event) {
    final s = _session;
    if (s == null || event is! KeyDownEvent) return KeyEventResult.ignored;
    final ctrl = EditorKeys.primaryPressed;
    final key = event.logicalKey;
    if (ctrl && key == LogicalKeyboardKey.keyS) {
      save();
    } else if (ctrl && key == LogicalKeyboardKey.keyZ) {
      HardwareKeyboard.instance.isShiftPressed ? s.redo() : s.undo();
    } else if (ctrl && key == LogicalKeyboardKey.keyY) {
      s.redo();
    } else if (!ctrl && key == LogicalKeyboardKey.keyK) {
      s.keyPose();
    } else if (!ctrl && key == LogicalKeyboardKey.space) {
      togglePlay();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    if (s == null) {
      return Material(
        color: EditorTheme.dialogBg,
        child: _error == null
            ? const PreviewLoader(label: 'Opening…')
            : Center(child: Text(_error!, style: rigHintStyle)),
      );
    }
    return WorkspaceKeyScope(
      onKey: _onKey,
      child: Material(
        color: EditorTheme.dialogBg,
        child: SignalConsumer(
          signals: [
            s.file,
            s.selected,
            s.mode,
            s.clip,
            s.atlas,
            s.painting,
            s.skin,
            s.brush,
            s.brushRadius,
            s.brushStrength,
            s.lockedBones,
          ],
          builder: (context, _) {
            final animating = s.mode.value == Skeleton2DMode.animate;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WorkspaceHeader(
                  icon: Icons.accessibility_new_rounded,
                  title: 'Skeleton 2D',
                  file: s.fileName,
                  dirty: s.isDirty,
                  onSave: save,
                  onUndo: s.canUndo ? s.undo : null,
                  onRedo: s.canRedo ? s.redo : null,
                  tools: [
                    SizedBox(
                      width: 170,
                      child: EditorSegmented<Skeleton2DMode>(
                        value: s.mode.value,
                        expand: true,
                        options: const [
                          (Skeleton2DMode.rig, 'Rig'),
                          (Skeleton2DMode.animate, 'Animate'),
                        ],
                        onChanged: (m) => s.mode.value = m,
                      ),
                    ),
                  ],
                  fullScreen: widget.fullScreen,
                  onToggleFullScreen: widget.onToggleFullScreen,
                  onClose: close,
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RigSidePanel(
                        id: 'skeleton2d.bones',
                        width: 220,
                        child: _bones(s),
                      ),
                      Expanded(child: Skeleton2DStage(session: s)),
                      RigSidePanel(
                        id: 'skeleton2d.side',
                        side: RigPanelSide.right,
                        width: 300,
                        min: 240,
                        child: animating ? _clips(s) : _inspector(s),
                      ),
                    ],
                  ),
                ),
                if (animating)
                  _DopeSheet(
                    session: s,
                    playing: _ticker.isActive,
                    onPlay: togglePlay,
                  ),
                if (_toast != null)
                  Container(
                    height: 24,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    color: EditorTheme.panelRaised,
                    child: Text(_toast!, style: rigBodyStyle),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _bones(Skeleton2DSession s) {
    final f = s.file.value;
    final depth = <String, int>{};
    for (final b in f.bones) {
      depth[b.name] = b.parent.isEmpty ? 0 : (depth[b.parent] ?? 0) + 1;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: Row(
            children: [
              Text('BONES', style: rigLabelStyle),
              const Spacer(),
              EditorIconButton(
                icon: Icons.add_rounded,
                tooltip: 'Add a bone under the picked one',
                onTap: () => s.addBone(),
              ),
              EditorIconButton(
                icon: Icons.delete_outline_rounded,
                tooltip: 'Remove the picked bone and what hangs below it',
                onTap: s.selected.value == null
                    ? null
                    : () => s.removeBone(s.selected.value!),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final b in f.bones)
                InkWell(
                  onTap: () => s.selected.value = b.name,
                  child: Container(
                    height: 24,
                    padding: EdgeInsets.only(
                      left: 8.0 + 12 * (depth[b.name] ?? 0),
                    ),
                    color: b.name == s.selected.value
                        ? EditorTheme.selectionBg
                        : null,
                    alignment: Alignment.centerLeft,
                    child: Text(b.name, style: rigBodyStyle),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  static Widget _number(String label, double value, ValueChanged<double> set) =>
      rigLabelled(
        label,
        SizedBox(
          height: 26,
          child: CommitTextField(
            value: _short(value),
            accept: (t) => double.tryParse(t.trim())?.isFinite ?? false,
            onCommit: (t) => set(double.parse(t.trim())),
            style: rigBodyStyle,
            decoration: editorFieldDecoration(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 6,
              ),
            ),
          ),
        ),
      );

  static String _short(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  static Widget _text(String label, String value, ValueChanged<String> set) =>
      rigLabelled(
        label,
        SizedBox(
          height: 26,
          child: CommitTextField(
            value: value,
            onCommit: set,
            style: rigBodyStyle,
            decoration: editorFieldDecoration(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 6,
              ),
            ),
          ),
        ),
      );

  Widget _inspector(Skeleton2DSession s) {
    final f = s.file.value;
    final bone = f.boneNamed(s.selected.value ?? '');
    final regions = s.atlas.value?.regionNames.toList() ?? const <String>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
      children: [
        if (bone == null)
          Text('Pick a bone in the tree or on the stage.', style: rigHintStyle)
        else ...[
          const EditorSectionHeader(
            'Bone',
            padding: EdgeInsets.only(bottom: 4),
          ),
          _text(
            'Name',
            bone.name,
            (v) => s.setBone(bone.name, bone.copyWith(name: v.trim())),
          ),
          rigLabelled(
            'Parent',
            RigChoice<String>(
              value: bone.parent,
              options: {
                '',
                for (final b in f.bones)
                  if (b.name != bone.name) b.name,
              }.toList(),
              label: (n) => n.isEmpty ? '— root' : n,
              onChanged: (p) => s.setBone(bone.name, bone.copyWith(parent: p)),
            ),
          ),
          _number(
            'X',
            bone.x,
            (v) => s.setBone(bone.name, bone.copyWith(x: v)),
          ),
          _number(
            'Y',
            bone.y,
            (v) => s.setBone(bone.name, bone.copyWith(y: v)),
          ),
          _number(
            'Turn °',
            bone.rotation,
            (v) => s.setBone(bone.name, bone.copyWith(rotation: v)),
          ),
          _number(
            'Length',
            bone.length,
            (v) => s.setBone(bone.name, bone.copyWith(length: v)),
          ),
          _number(
            'Scale X',
            bone.scaleX,
            (v) => s.setBone(bone.name, bone.copyWith(scaleX: v)),
          ),
          _number(
            'Scale Y',
            bone.scaleY,
            (v) => s.setBone(bone.name, bone.copyWith(scaleY: v)),
          ),
        ],
        const EditorSectionHeader(
          'Parts',
          padding: EdgeInsets.fromLTRB(0, 12, 0, 4),
        ),
        _text('Atlas', f.atlas, (v) => s.setAtlas(v.trim())),
        Row(
          children: [
            Expanded(
              child: rigLabelled(
                'Skin',
                RigChoice<String>(
                  value: s.skin.value,
                  options: ['', ...s.otherSkins],
                  label: (n) => n.isEmpty ? 'default' : n,
                  onChanged: (n) => s.skin.value = n,
                ),
              ),
            ),
            EditorIconButton(
              icon: Icons.add_rounded,
              tooltip:
                  'Add a skin: a costume showing other pictures in '
                  'some slots',
              onTap: s.addSkin,
              size: 22,
              iconSize: 14,
            ),
            EditorIconButton(
              icon: Icons.delete_outline_rounded,
              tooltip: 'Remove the skin',
              onTap: s.skin.value.isEmpty
                  ? null
                  : () => s.removeSkin(s.skin.value),
              size: 22,
              iconSize: 14,
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text('Hitbox on the picked bone', style: rigLabelStyle),
            ),
            EditorIconButton(
              icon: Icons.crop_free_rounded,
              tooltip:
                  'Add a hitbox along the picked bone: an outline the '
                  'game reads, drawn by nothing',
              onTap: bone == null ? null : s.addHitbox,
              size: 22,
              iconSize: 14,
            ),
          ],
        ),
        if (regions.isNotEmpty)
          rigLabelled(
            'Add part',
            RigChoice<String>(
              value: '',
              options: ['', ...regions],
              label: (n) => n.isEmpty ? 'on the picked bone…' : n,
              onChanged: (n) {
                if (n.isNotEmpty) s.addPart(n);
              },
            ),
          ),
        for (var i = 0; i < f.slots.length; i++)
          Container(
            height: 26,
            padding: const EdgeInsets.only(left: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${f.slots[i].name} · ${f.slots[i].bone}',
                    overflow: TextOverflow.ellipsis,
                    style: rigBodyStyle,
                  ),
                ),
                EditorIconButton(
                  icon: Icons.arrow_upward_rounded,
                  tooltip: 'Drawn earlier',
                  onTap: i == 0 ? null : () => s.moveSlot(i, -1),
                  size: 20,
                  iconSize: 13,
                ),
                EditorIconButton(
                  icon: Icons.arrow_downward_rounded,
                  tooltip: 'Drawn later',
                  onTap: i == f.slots.length - 1
                      ? null
                      : () => s.moveSlot(i, 1),
                  size: 20,
                  iconSize: 13,
                ),
                ..._bendButtons(s, i),
                EditorIconButton(
                  icon: Icons.delete_outline_rounded,
                  tooltip: 'Remove the part',
                  onTap: () => s.removeSlot(i),
                  size: 20,
                  iconSize: 13,
                ),
              ],
            ),
          ),
        if (s.skin.value.isNotEmpty && regions.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 2),
            child: Text(
              'What "${s.skin.value}" shows in each slot:',
              style: rigHintStyle,
            ),
          ),
          for (var i = 0; i < f.slots.length; i++)
            rigLabelled(
              f.slots[i].name,
              RigChoice<String>(
                value: s.skinPart(i) ?? '',
                options: ['', ...regions],
                label: (n) => n.isEmpty ? '— the default\'s' : n,
                onChanged: (n) => s.setSkinPart(i, n.isEmpty ? null : n),
              ),
            ),
        ],
        if (bone != null) ..._flipBooks(s, bone.name),
        if (s.painting.value != null) ..._brush(s),
        Row(
          children: [
            const Expanded(
              child: EditorSectionHeader(
                'IK',
                padding: EdgeInsets.fromLTRB(0, 12, 0, 4),
              ),
            ),
            EditorIconButton(
              icon: Icons.add_rounded,
              tooltip:
                  'IK for the picked bone (and its parent), reaching a new target bone',
              onTap: bone == null ? null : s.addIk,
            ),
          ],
        ),
        for (var i = 0; i < f.ik.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${f.ik[i].bones.join(' → ')} ⟶ ${f.ik[i].target}',
                    overflow: TextOverflow.ellipsis,
                    style: rigBodyStyle,
                  ),
                ),
                EditorIconButton(
                  icon: Icons.swap_vert_rounded,
                  tooltip: 'Bend the other way',
                  onTap: () => s.setIk(
                    i,
                    f.ik[i].copyWith(bendPositive: !f.ik[i].bendPositive),
                  ),
                  size: 20,
                  iconSize: 13,
                ),
                EditorIconButton(
                  icon: Icons.delete_outline_rounded,
                  tooltip: 'Remove the IK',
                  onTap: () => s.removeIk(i),
                  size: 20,
                  iconSize: 13,
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Slot [i]'s bend buttons: make a stiff part bendable; paint a
  /// bendable one's weights, or make it stiff again.
  List<Widget> _bendButtons(Skeleton2DSession s, int i) {
    final part = s.shownPart(i)?.$2;
    if (part == null || part.kind == Attachment2DKind.box) return const [];
    final slot = s.file.value.slots[i].name;
    if (!part.isMesh) {
      return [
        EditorIconButton(
          icon: Icons.gesture_rounded,
          tooltip:
              'Make it bendable: a mesh round its picture, held by the '
              'bones near it',
          onTap: s.atlas.value == null ? null : () => s.makeBendable(i),
          size: 20,
          iconSize: 13,
        ),
      ];
    }
    final painting = s.painting.value == slot;
    return [
      EditorIconButton(
        icon: Icons.brush_rounded,
        tooltip: painting
            ? 'Stop painting weights'
            : "Paint its weights: how much the picked bone moves each point",
        isActive: painting,
        onTap: () => s.painting.value = painting ? null : slot,
        size: 20,
        iconSize: 13,
      ),
      EditorIconButton(
        icon: Icons.crop_square_rounded,
        tooltip: 'Make it stiff again',
        onTap: () => s.makeStiff(i),
        size: 20,
        iconSize: 13,
      ),
    ];
  }

  /// The picked bone's stiff parts' flip-book fields: the frames shown in
  /// turn, and how fast.
  List<Widget> _flipBooks(Skeleton2DSession s, String bone) {
    final f = s.file.value;
    return [
      for (var i = 0; i < f.slots.length; i++)
        if (f.slots[i].bone == bone)
          if (s.shownPart(i) case (
            final name,
            final part,
          ) when part.kind == Attachment2DKind.region) ...[
            _text(
              '${f.slots[i].name} frames',
              part.sequence.join(', '),
              (v) => s.setPart(
                i,
                name,
                part.copyWith(
                  sequence: [
                    for (final n in v.split(','))
                      if (n.trim().isNotEmpty) n.trim(),
                  ],
                ),
              ),
            ),
            if (part.sequence.isNotEmpty)
              _number(
                'Frames/s',
                part.fps,
                (v) => s.setPart(i, name, part.copyWith(fps: v < 0 ? 0 : v)),
              ),
          ],
    ];
  }

  /// The weight brush: what it does, its size and strength, and whether
  /// the picked bone is locked.
  List<Widget> _brush(Skeleton2DSession s) {
    final bone = s.selected.value;
    final locked = bone != null && s.lockedBones.value.contains(bone);
    return [
      const EditorSectionHeader(
        'Weights',
        padding: EdgeInsets.fromLTRB(0, 12, 0, 4),
      ),
      Text(
        bone == null
            ? 'Pick the bone to paint, then drag over the part.'
            : 'Painting "$bone": drag over the part. Red moves with it; '
                  'blue does not.',
        style: rigHintStyle,
      ),
      const SizedBox(height: 6),
      EditorSegmented<WeightBrush>(
        value: s.brush.value,
        expand: true,
        options: const [
          (WeightBrush.add, 'Add'),
          (WeightBrush.subtract, 'Take'),
          (WeightBrush.smooth, 'Smooth'),
          (WeightBrush.set, 'Set'),
        ],
        onChanged: (b) => s.brush.value = b,
      ),
      const SizedBox(height: 6),
      _number(
        'Size',
        s.brushRadius.value,
        (v) => s.brushRadius.value = v.clamp(1, 500).toDouble(),
      ),
      _number(
        'Strength',
        s.brushStrength.value,
        (v) => s.brushStrength.value = v.clamp(0, 1).toDouble(),
      ),
      Row(
        children: [
          Expanded(
            child: Text(
              locked ? '"$bone" is locked' : 'Lock the picked bone',
              style: rigBodyStyle,
            ),
          ),
          EditorIconButton(
            icon: locked ? Icons.lock_rounded : Icons.lock_open_rounded,
            tooltip: 'Locked bones keep their weights while others are painted',
            isActive: locked,
            onTap: bone == null
                ? null
                : () => s.lockedBones.value = locked
                      ? ({...s.lockedBones.value}..remove(bone))
                      : {...s.lockedBones.value, bone},
          ),
        ],
      ),
    ];
  }

  Widget _clips(Skeleton2DSession s) {
    final f = s.file.value;
    final clip = f.clips[s.clip.value];
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
      children: [
        Row(
          children: [
            const Expanded(
              child: EditorSectionHeader(
                'Clips',
                padding: EdgeInsets.only(bottom: 4),
              ),
            ),
            EditorIconButton(
              icon: Icons.add_rounded,
              tooltip: 'Add a clip',
              onTap: s.addClip,
            ),
            EditorIconButton(
              icon: Icons.flip_rounded,
              tooltip: "A mirrored copy: each bone's keys on its twin",
              onTap: clip == null ? null : s.mirrorCopy,
            ),
            EditorIconButton(
              icon: Icons.delete_outline_rounded,
              tooltip: 'Remove the clip',
              onTap: clip == null ? null : s.removeClip,
            ),
          ],
        ),
        if (f.clips.isEmpty)
          Text(
            'No clips yet: add one, pick a bone, pose it, press K.',
            style: rigHintStyle,
          )
        else ...[
          rigLabelled(
            'Clip',
            RigChoice<String>(
              value: s.clip.value ?? '',
              options: f.clips.keys.toList(),
              label: (n) => n,
              onChanged: (n) {
                s.clip.value = n;
                s.time.value = 0;
              },
            ),
          ),
          if (clip != null) ...[
            _text('Name', clip.name, (v) => s.setClip(rename: v)),
            _number(
              'Seconds',
              clip.duration,
              (v) => s.setClip(duration: v <= 0 ? 0.1 : v),
            ),
            Row(
              children: [
                EditorToggle(
                  value: clip.loop,
                  label: 'Loops',
                  onChanged: (v) => s.setClip(loop: v),
                ),
                const SizedBox(width: 6),
                Text('Loops', style: rigLabelStyle),
              ],
            ),
          ],
        ],
        if (clip != null && f.slots.isNotEmpty) ...[
          Row(
            children: [
              const Expanded(
                child: EditorSectionHeader(
                  'Draw order',
                  padding: EdgeInsets.fromLTRB(0, 12, 0, 4),
                ),
              ),
              EditorIconButton(
                icon: Icons.backspace_outlined,
                tooltip: 'Take the draw order key here away',
                onTap:
                    clip.drawOrder.any(
                      (k) => (k.$1 - s.time.value).abs() < 1e-6,
                    )
                    ? s.removeDrawOrderKey
                    : null,
                size: 22,
                iconSize: 14,
              ),
            ],
          ),
          for (final (i, slot) in s.drawOrderNow().indexed)
            Container(
              height: 24,
              padding: const EdgeInsets.only(left: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      slot,
                      overflow: TextOverflow.ellipsis,
                      style: rigBodyStyle,
                    ),
                  ),
                  EditorIconButton(
                    icon: Icons.arrow_upward_rounded,
                    tooltip: 'Drawn earlier from here on (a key)',
                    onTap: i == 0 ? null : () => s.moveInDrawOrder(slot, -1),
                    size: 20,
                    iconSize: 13,
                  ),
                  EditorIconButton(
                    icon: Icons.arrow_downward_rounded,
                    tooltip: 'Drawn later from here on (a key)',
                    onTap: i == f.slots.length - 1
                        ? null
                        : () => s.moveInDrawOrder(slot, 1),
                    size: 20,
                    iconSize: 13,
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 10),
        Text(
          'Drag the picked bone on the stage to turn it: a key at the time '
          'shown. K keys its turn, place and stretch.',
          style: rigHintStyle,
        ),
      ],
    );
  }
}

/// The shown clip's keys in time: a row per keyed bone, a diamond per key
/// (a click picks the bone and goes to it; a right-click takes it away),
/// a ruler to scrub, play and key.
class _DopeSheet extends StatelessWidget {
  const _DopeSheet({
    required this.session,
    required this.playing,
    required this.onPlay,
  });

  final Skeleton2DSession session;
  final bool playing;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final s = session;
    return SignalConsumer(
      signals: [s.time, s.file, s.clip, s.selected],
      builder: (context, _) {
        final clip = s.file.value.clips[s.clip.value];
        final duration = clip?.duration ?? 1;
        final rows = clip?.bones.entries.toList() ?? const [];
        return Container(
          height: 150,
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: EditorTheme.borderStrong)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  EditorIconButton(
                    icon: playing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    tooltip: playing ? 'Stop (Space)' : 'Play (Space)',
                    onTap: clip == null ? null : onPlay,
                  ),
                  EditorButton(
                    label: 'Key',
                    icon: Icons.key_rounded,
                    onPressed: clip == null || s.selected.value == null
                        ? null
                        : s.keyPose,
                  ),
                  Expanded(
                    child: Slider(
                      value: s.time.value.clamp(0, duration),
                      max: duration <= 0 ? 1 : duration,
                      onChanged: clip == null ? null : (v) => s.time.value = v,
                    ),
                  ),
                  SizedBox(
                    width: 90,
                    child: Text(
                      '${s.time.value.toStringAsFixed(2)} / ${duration.toStringAsFixed(2)} s',
                      style: rigHintStyle,
                    ),
                  ),
                ],
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final width = box.maxWidth - 120;
                    return ListView(
                      children: [
                        for (final row in rows)
                          SizedBox(
                            height: 20,
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 120,
                                  child: Text(
                                    row.key,
                                    overflow: TextOverflow.ellipsis,
                                    style: rigLabelStyle.copyWith(
                                      color: row.key == s.selected.value
                                          ? EditorTheme.accent
                                          : null,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: width,
                                  child: Stack(
                                    children: [
                                      for (final t in {
                                        for (final keys in row.value.values)
                                          for (final k in keys) k.time,
                                      })
                                        Positioned(
                                          left:
                                              (t / duration).clamp(0.0, 1.0) *
                                              (width - 10),
                                          top: 4,
                                          child: GestureDetector(
                                            onTap: () {
                                              s.selected.value = row.key;
                                              s.time.value = t;
                                            },
                                            onSecondaryTap: () {
                                              s.beginGroup();
                                              for (final channel
                                                  in row.value.keys) {
                                                s.removeKey(
                                                  row.key,
                                                  channel,
                                                  t,
                                                );
                                              }
                                              s.endGroup();
                                            },
                                            child: Transform.rotate(
                                              angle: 0.785398,
                                              child: Container(
                                                width: 9,
                                                height: 9,
                                                color: EditorTheme.accent,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
