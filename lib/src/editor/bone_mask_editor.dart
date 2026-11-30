import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_editor_core/just_editor_core.dart' show EditorKeys;
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_signals/just_signals.dart';

import '../preview/preview.dart';
import '../session/session.dart';
import 'body_silhouette.dart';
import 'bone_tree.dart';
import 'rig_look.dart';
import 'rig_settings.dart';

/// Rig Studio's bone mask window (`.bonemask.json`): body parts on a
/// figure, bones in a tree, a weight for each — the model tinted by what
/// the mask lets through — and the rules it is made of, in order.
class BoneMaskEditor extends StatefulWidget {
  /// The mask at [path], or a new one saved into [folder] when [path] is
  /// null.
  const BoneMaskEditor({
    super.key,
    this.path,
    this.root,
    this.folder,
    this.onClose,
    this.onSaved,
    this.fullScreen,
    this.onToggleFullScreen,
    this.setCloseGuard,
  });

  /// The mask, project-relative; null for a new one.
  final String? path;

  /// The project root; the working directory when null.
  final String? root;

  /// Where a new mask is saved.
  final String? folder;

  /// Closes the window.
  final VoidCallback? onClose;

  /// Told the path of a mask just saved.
  final void Function(String path)? onSaved;

  /// Whether the window fills the editor.
  final ValueListenable<bool>? fullScreen;

  /// Switches the window between a dialog and filling the editor.
  final VoidCallback? onToggleFullScreen;

  /// Registers what to ask before the window goes.
  final void Function(Future<bool> Function()? guard)? setCloseGuard;

  @override
  State<BoneMaskEditor> createState() => BoneMaskEditorState();
}

/// The bone mask window's state: its session, once open.
class BoneMaskEditorState extends State<BoneMaskEditor> {
  BoneMaskSession? _session;
  String? _error;
  String? _toast;
  Timer? _toastTimer;
  void Function()? _stopMessages;

  /// The open session; null while it opens, or when it could not.
  BoneMaskSession? get session => _session;

  @override
  void initState() {
    super.initState();
    widget.setCloseGuard?.call(_mayLeave);
    _open();
  }

  Future<void> _open() async {
    try {
      final path = widget.path;
      final s = path == null
          ? BoneMaskSession.create(root: widget.root, folder: widget.folder)
          : await BoneMaskSession.open(path, root: widget.root);
      if (!mounted) return s.dispose();
      _stopMessages = s.message.watch(() => _showToast(s.message.value));
      setState(() => _session = s);
      if (s.message.value != null) _showToast(s.message.value);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the mask: $e');
    }
  }

  void _showToast(String? text) {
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
    _toastTimer?.cancel();
    _stopMessages?.call();
    _session?.dispose();
    super.dispose();
  }

  /// Saves the mask: asks a new one for a name first.
  Future<void> save() async {
    final s = _session;
    if (s == null) return;
    var target = s.path;
    if (target == null) {
      const ext = '.${BoneMaskSession.extension}';
      final name = await showEditorPrompt(
        context,
        title: 'Name this bone mask',
        initial: 'upper_body',
        actionLabel: 'Save',
        validate: (text) => RegExp(r'^[A-Za-z0-9_\-]*$').hasMatch(text)
            ? null
            : 'Letters, digits, _ and - only: it names a file.',
      );
      if (name == null || name.isEmpty || !mounted) return;
      target = '${s.folder}/$name$ext';
      if (File('${s.root}/$target').existsSync() &&
          !await showEditorConfirm(
            context,
            title: 'Replace $name$ext?',
            message:
                'Another bone mask is saved there. Saving writes over it, '
                'and that cannot be undone.',
            confirmLabel: 'Replace',
          )) {
        return;
      }
    }
    try {
      widget.onSaved?.call(await s.save(to: target));
    } on FileSystemException catch (e) {
      _showToast('Could not save: ${e.message}');
    } catch (e) {
      _showToast('Could not save: $e');
    }
  }

  Future<bool> _mayLeave() {
    final s = _session;
    return mayLeaveUnsaved(
      context,
      dirty: s != null && s.isDirty,
      title: 'Save the bone mask?',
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
            s.mask,
            s.skeleton,
            s.rig,
            s.selected,
            s.models,
            s.previewModel,
          ],
          builder: (context, _) {
            final model = s.skeleton.value;
            final weights = s.weights;
            Color? colorOf(int node) =>
                weights == null || node >= weights.length
                ? null
                : weightColor(weights[node]);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WorkspaceHeader(
                  icon: Icons.brush_outlined,
                  title: 'Bone mask',
                  file: s.fileName,
                  dirty: s.isDirty,
                  onSave: save,
                  onUndo: s.canUndo ? s.undo : null,
                  onRedo: s.canRedo ? s.redo : null,
                  fullScreen: widget.fullScreen,
                  onToggleFullScreen: widget.onToggleFullScreen,
                  onClose: close,
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RigSidePanel(
                        id: 'mask.bones',
                        width: 260,
                        child: _left(s, model, colorOf),
                      ),
                      Expanded(
                        child: s.previewModel.value.isEmpty
                            ? Center(
                                child: Text(
                                  'No 3-D model in the project to see it on.',
                                  style: rigHintStyle,
                                ),
                              )
                            : RigViewLook(
                                builder: (context, background, grid) =>
                                    RigModelStage(
                                      root: s.root,
                                      modelPath: s.previewModel.value,
                                      selected: s.selected.value,
                                      onPick: s.select,
                                      colorOf: colorOf,
                                      background: background,
                                      showGrid: grid,
                                    ),
                              ),
                      ),
                      RigSidePanel(
                        id: 'mask.rules',
                        side: RigPanelSide.right,
                        width: 320,
                        min: 240,
                        child: _rules(s),
                      ),
                    ],
                  ),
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

  Widget _left(
    BoneMaskSession s,
    ModelSkeleton? model,
    Color? Function(int node) colorOf,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
        child: rigLabelled(
          'Seen on',
          RigChoice<String>(
            value: s.previewModel.value,
            options: {...s.models.value, s.previewModel.value}.toList(),
            label: (p) => p.isEmpty ? '—' : p.split('/').last,
            onChanged: s.setPreviewModel,
          ),
        ),
      ),
      Center(
        child: BodySilhouette(valueOf: s.weightOfPart, onTap: s.togglePart),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
        child: Text(
          s.rig.value == null
              ? 'This model has no humanoid bones: body parts cover nothing '
                    'on it.'
              : 'Click a body part to add it, again to take it out.',
          style: rigHintStyle,
        ),
      ),
      const Divider(height: 12),
      Expanded(
        child: model == null
            ? const PreviewLoader(label: 'Reading the model…')
            : BoneTree(
                skeleton: model,
                selected: s.selected.value,
                onSelect: s.select,
                colorOf: colorOf,
                trailing: (n) {
                  final w = s.weights;
                  if (w == null || !model.isBone(n)) return null;
                  return Text(
                    w[n].toStringAsFixed(2),
                    style: rigHintStyle.copyWith(color: weightColor(w[n])),
                  );
                },
              ),
      ),
    ],
  );

  Widget _rules(BoneMaskSession s) {
    final mask = s.mask.value;
    final selected = s.selected.value;
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 16),
      children: [
        rigLabelled(
          'Everything else',
          EditorSlider(
            value: mask.defaultWeight,
            min: 0,
            max: 1,
            step: 0.05,
            decimals: 2,
            onChanged: (_) {},
            onChangeEnd: s.setDefault,
          ),
          tooltip: 'What a bone no rule covers takes.',
        ),
        rigLabelled(
          'Turns in',
          EditorSegmented<BoneMaskSpace>(
            value: mask.space,
            options: const [
              (BoneMaskSpace.local, 'each bone'),
              (BoneMaskSpace.mesh, 'the model'),
            ],
            tooltips: const {
              BoneMaskSpace.local:
                  'A masked bone follows what the bones under it do.',
              BoneMaskSpace.mesh:
                  "A masked bone keeps the way its clip faces it in the "
                  'model: an aim that stays on target.',
            },
            onChanged: s.setSpace,
          ),
        ),
        EditorSectionHeader(
          'Rules (later ones win)',
          padding: const EdgeInsets.fromLTRB(0, 10, 0, 4),
          trailing: EditorButton(
            label: selected == null ? 'Add a bone' : 'Add $selected',
            icon: Icons.add,
            onPressed: selected == null ? null : () => s.setBone(selected, 1),
          ),
        ),
        if (mask.entries.isEmpty)
          Text(
            'No rules: every bone takes what "Everything else" says.',
            style: rigHintStyle,
          ),
        for (var i = 0; i < mask.entries.length; i++) _rule(s, i),
      ],
    );
  }

  Widget _rule(BoneMaskSession s, int i) {
    final e = s.mask.value.entries[i];
    final last = s.mask.value.entries.length - 1;
    return EditorCard(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                e.group.isNotEmpty
                    ? Icons.accessibility_new_rounded
                    : Icons.linear_scale_rounded,
                size: 13,
                color: EditorTheme.textMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  e.bodyPart != null
                      ? bodyPartLabel(e.bodyPart!)
                      : e.humanoidBone != null
                      ? humanoidLabel(e.humanoidBone!)
                      : e.label,
                  overflow: TextOverflow.ellipsis,
                  style: rigBodyStyle.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              EditorIconButton(
                icon: Icons.arrow_upward,
                tooltip: 'Earlier',
                onTap: i == 0 ? null : () => s.moveEntry(i, i - 1),
                size: 22,
                iconSize: 13,
              ),
              EditorIconButton(
                icon: Icons.arrow_downward,
                tooltip: 'Later (wins over earlier ones)',
                onTap: i == last ? null : () => s.moveEntry(i, i + 1),
                size: 22,
                iconSize: 13,
              ),
              EditorIconButton(
                icon: Icons.close,
                tooltip: 'Take this rule away',
                onTap: () => s.removeEntry(i),
                size: 22,
                iconSize: 13,
              ),
            ],
          ),
          rigLabelled(
            'Takes',
            EditorSlider(
              value: e.weight,
              min: 0,
              max: 1,
              step: 0.05,
              decimals: 2,
              onChanged: (_) {},
              onChangeEnd: (w) => s.updateEntry(i, e.copyWith(weight: w)),
            ),
          ),
          Row(
            children: [
              EditorToggle(
                value: e.recursive,
                label: 'and below',
                onChanged: (on) => s.updateEntry(i, e.copyWith(recursive: on)),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'and what hangs below',
                  overflow: TextOverflow.ellipsis,
                  style: rigLabelStyle,
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message:
                      'Over how many bones down the weight rises to its full '
                      'value (0: all at once).',
                  child: Text(
                    'Ramp over bones',
                    overflow: TextOverflow.ellipsis,
                    style: rigLabelStyle,
                  ),
                ),
              ),
              EditorIconButton(
                icon: Icons.remove,
                tooltip: 'Fewer bones',
                onTap: e.blendDepth <= 0
                    ? null
                    : () => s.updateEntry(
                        i,
                        e.copyWith(blendDepth: e.blendDepth - 1),
                      ),
                size: 20,
                iconSize: 12,
              ),
              Text('${e.blendDepth}', style: rigBodyStyle),
              EditorIconButton(
                icon: Icons.add,
                tooltip: 'More bones',
                onTap: () =>
                    s.updateEntry(i, e.copyWith(blendDepth: e.blendDepth + 1)),
                size: 20,
                iconSize: 12,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
