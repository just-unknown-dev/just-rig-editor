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
import 'bone_tree.dart';
import 'chains_panel.dart';
import 'faces_panel.dart';
import 'humanoid_map_panel.dart';
import 'rig_look.dart';
import 'rig_settings.dart';
import 'springs_panel.dart';

/// Rig Studio's rig window: a 3-D model's rig (`<model>.rig.json`). Its
/// bones in a tree and on the model, which of them is each humanoid bone
/// (found by name, fixed by hand), its named chains (a tail, a wing), its
/// expressions (sets of face shapes), its spring bones and colliders, its
/// root and which way it faces.
class RigEditor extends StatefulWidget {
  /// The rig of the model at [path] (a model, or its `.rig.json`), under
  /// [root].
  const RigEditor({
    super.key,
    required this.path,
    this.root,
    this.onClose,
    this.onSaved,
    this.fullScreen,
    this.onToggleFullScreen,
    this.setCloseGuard,
  });

  /// The model, or its rig, project-relative.
  final String path;

  /// The project root; the working directory when null.
  final String? root;

  /// Closes the window.
  final VoidCallback? onClose;

  /// Told the path of a rig just saved.
  final void Function(String path)? onSaved;

  /// Whether the window fills the editor.
  final ValueListenable<bool>? fullScreen;

  /// Switches the window between a dialog and filling the editor.
  final VoidCallback? onToggleFullScreen;

  /// Registers what to ask before the window goes.
  final void Function(Future<bool> Function()? guard)? setCloseGuard;

  @override
  State<RigEditor> createState() => RigEditorState();
}

/// The rig window's state: its session, once open.
class RigEditorState extends State<RigEditor> {
  RigSession? _session;
  String? _error;
  _Panel _panel = _Panel.humanoid;
  String? _toast;
  Timer? _toastTimer;
  void Function()? _stopMessages;

  /// The open session; null while it opens, or when it could not.
  RigSession? get session => _session;

  @override
  void initState() {
    super.initState();
    widget.setCloseGuard?.call(_mayLeave);
    _open();
  }

  Future<void> _open() async {
    try {
      final s = await RigSession.open(widget.path, root: widget.root);
      if (!mounted) return s.dispose();
      _stopMessages = s.message.watch(() => _showToast(s.message.value));
      setState(() => _session = s);
      if (s.message.value != null) _showToast(s.message.value);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the rig: $e');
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

  /// Saves the rig beside its model.
  Future<void> save() async {
    final s = _session;
    if (s == null) return;
    try {
      widget.onSaved?.call(await s.save());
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
      title: 'Save the rig?',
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
        child: Center(child: Text(_error ?? 'Opening…', style: rigHintStyle)),
      );
    }
    return WorkspaceKeyScope(
      onKey: _onKey,
      child: Material(
        color: EditorTheme.dialogBg,
        child: SignalConsumer(
          // Not the picked bone: a pick rebuilds only what shows it (the
          // tree, the model's ring, the panels' buttons), not the window.
          signals: [s.rig, s.skeleton, s.notes, s.expression],
          builder: (context, _) {
            final model = s.skeleton.value;
            final rig = s.rig.value;
            final mapped = <String>{...rig.humanoid.values};
            final onChain = s.chainOfBones();
            final problems = s.problems();
            Color? colorOf(int node) {
              final name = model?.nameOf(node);
              if (name == null) return null;
              return mapped.contains(name)
                  ? EditorTheme.accent
                  : onChain.containsKey(name)
                  ? EditorTheme.warning
                  : EditorTheme.textMuted;
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WorkspaceHeader(
                  icon: Icons.accessibility_new_rounded,
                  title: 'Rig',
                  file: s.fileName,
                  dirty: s.isDirty,
                  onSave: save,
                  onUndo: s.canUndo ? s.undo : null,
                  onRedo: s.canRedo ? s.redo : null,
                  tools: [
                    EditorButton(
                      label: 'Find bones',
                      icon: Icons.auto_fix_high_rounded,
                      onPressed: model == null ? null : () => s.autoMap(),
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
                        id: 'rig.bones',
                        width: 250,
                        child: model == null
                            ? Center(
                                child: Text(
                                  'Reading the model…',
                                  style: rigHintStyle,
                                ),
                              )
                            : BoneTree(
                                skeleton: model,
                                // Followed by the rows themselves: a pick
                                // rebuilds two of them, not the tree.
                                selection: s.selected,
                                onSelect: s.select,
                                colorOf: colorOf,
                                badgeOf: (n) {
                                  final name = model.nameOf(n);
                                  final h = s.humanoidOf(name);
                                  return h == null
                                      ? onChain[name]
                                      : humanoidLabel(h);
                                },
                              ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: RigViewLook(
                                builder: (context, background, grid) =>
                                    SignalConsumer(
                                      signals: [s.selected],
                                      builder: (context, _) => RigModelStage(
                                        root: s.root,
                                        modelPath: s.modelPath,
                                        selected: s.selected.value,
                                        onPick: s.select,
                                        colorOf: colorOf,
                                        faces: _panel == _Panel.faces
                                            ? s.expressionShown
                                            : null,
                                        background: background,
                                        showGrid: grid,
                                      ),
                                    ),
                              ),
                            ),
                            _axes(s, rig, model),
                            if (problems.isNotEmpty || s.notes.value.isNotEmpty)
                              _problems(problems, s.notes.value),
                          ],
                        ),
                      ),
                      RigSidePanel(
                        id: 'rig.panel',
                        side: RigPanelSide.right,
                        width: 330,
                        min: 260,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                              child: EditorSegmented<_Panel>(
                                value: _panel,
                                expand: true,
                                options: const [
                                  (_Panel.humanoid, 'Humanoid'),
                                  (_Panel.chains, 'Chains'),
                                  (_Panel.faces, 'Expressions'),
                                  (_Panel.springs, 'Springs'),
                                ],
                                onChanged: (v) => setState(() => _panel = v),
                              ),
                            ),
                            Expanded(
                              child: switch (_panel) {
                                _Panel.humanoid => HumanoidMapPanel(session: s),
                                _Panel.chains => ChainsPanel(session: s),
                                _Panel.faces => FacesPanel(session: s),
                                _Panel.springs => SpringsPanel(session: s),
                              },
                            ),
                          ],
                        ),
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

  Widget _axes(RigSession s, RigFile rig, ModelSkeleton? model) => Container(
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: EditorTheme.border)),
    ),
    child: Wrap(
      spacing: 16,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 240,
          child: rigLabelled(
            'Root',
            RigChoice<String>(
              value: rig.root,
              options: {'', ...?model?.boneNames, rig.root}.toList(),
              label: (n) => n.isEmpty ? 'the hips' : n,
              onChanged: s.setRoot,
            ),
            tooltip: 'The bone the body moves by: its travel is root motion.',
          ),
        ),
        SizedBox(
          width: 170,
          child: rigLabelled(
            'Faces',
            RigChoice<RigAxis>(
              value: rig.forward,
              options: RigAxis.values,
              label: (a) => a.key,
              onChanged: s.setForward,
            ),
          ),
        ),
        SizedBox(
          width: 170,
          child: rigLabelled(
            'Up',
            RigChoice<RigAxis>(
              value: rig.up,
              options: RigAxis.values,
              label: (a) => a.key,
              onChanged: s.setUp,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _problems(List<String> problems, List<String> notes) => Container(
    constraints: const BoxConstraints(maxHeight: 110),
    padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
    child: ListView(
      shrinkWrap: true,
      children: [
        for (final p in problems)
          Text(
            '• $p',
            style: rigHintStyle.copyWith(color: EditorTheme.warning),
          ),
        for (final n in notes)
          if (!problems.any((p) => p.contains(n)))
            Text('· $n', style: rigHintStyle),
      ],
    ),
  );
}

/// The rig window's right-hand tabs.
enum _Panel { humanoid, chains, faces, springs }
