import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine_3d.dart' show AnimationData;
import 'package:just_signals/just_signals.dart';

import '../preview/preview.dart';
import '../session/session.dart';
import 'rig_look.dart';
import 'rig_settings.dart';

/// Rig Studio's retarget window: one model's clips played on another, side
/// by side on one clock — the source as made, the target as the game bakes
/// it (its limbs lined up with the source's rest, its hips moved by their
/// heights) — and exported as a file of clips the target plays as its own.
class RetargetEditor extends StatefulWidget {
  /// Retargeting the clips of the model at [sourcePath], under [root].
  const RetargetEditor({
    super.key,
    required this.sourcePath,
    this.root,
    this.onClose,
    this.onSaved,
    this.fullScreen,
    this.onToggleFullScreen,
  });

  /// The model whose clips are retargeted, project-relative.
  final String sourcePath;

  /// The project root; the working directory when null.
  final String? root;

  /// Closes the window.
  final VoidCallback? onClose;

  /// Told the path of a file of clips just written.
  final void Function(String path)? onSaved;

  /// Whether the window fills the editor.
  final ValueListenable<bool>? fullScreen;

  /// Switches the window between a dialog and filling the editor.
  final VoidCallback? onToggleFullScreen;

  @override
  State<RetargetEditor> createState() => RetargetEditorState();
}

/// The retarget window's state: its session.
class RetargetEditorState extends State<RetargetEditor>
    with SingleTickerProviderStateMixin {
  late final RetargetSession _session = RetargetSession(
    sourcePath: widget.sourcePath,
    root: widget.root,
  );
  late final Ticker _ticker = createTicker(_tick);
  final ValueNotifier<double> _time = ValueNotifier(0);
  Duration _last = Duration.zero;
  bool _playing = true;
  String? _toast;
  Timer? _toastTimer;
  void Function()? _stopMessages;

  /// The session.
  RetargetSession get session => _session;

  @override
  void initState() {
    super.initState();
    _stopMessages = _session.message.watch(
      () => _showToast(_session.message.value),
    );
    _session.findModels();
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (!_playing) return;
    final clip = _session.baked(_session.clip.value);
    final length = clip?.duration ?? 0;
    if (length <= 0) return;
    _time.value = (_time.value + dt) % length;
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
    _ticker.dispose();
    _time.dispose();
    _toastTimer?.cancel();
    _stopMessages?.call();
    _session.dispose();
    super.dispose();
  }

  /// Writes every clip, retargeted, beside the target.
  Future<void> export() async {
    try {
      final (path, _) = await _session.export();
      widget.onSaved?.call(path);
    } on FileSystemException catch (e) {
      _showToast('Could not export: ${e.message}');
    } catch (e) {
      _showToast('Could not export: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    return Material(
      color: EditorTheme.dialogBg,
      child: SignalConsumer(
        signals: [
          s.source,
          s.target,
          s.sourceModel,
          s.targetModel,
          s.sourceRig,
          s.targetRig,
          s.clip,
          s.autoAlign,
          s.chainMap,
          s.models,
        ],
        builder: (context, _) {
          final clipName = s.clip.value;
          final sourceClip = s.sourceModel.value?.data.animations
              .where((a) => a.name == clipName)
              .firstOrNull;
          final targetClip = s.isReady ? s.baked(clipName) : null;
          final problems = s.problems();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WorkspaceHeader(
                icon: Icons.swap_horiz_rounded,
                title: 'Retarget',
                file:
                    '${s.source.value.split('/').last} → '
                    '${s.target.value.isEmpty ? '…' : s.target.value.split('/').last}',
                showHistory: false,
                tools: [
                  EditorButton(
                    label: 'Export clips',
                    icon: Icons.file_download_outlined,
                    onPressed: s.isReady ? export : null,
                  ),
                ],
                fullScreen: widget.fullScreen,
                onToggleFullScreen: widget.onToggleFullScreen,
                onClose: widget.onClose,
              ),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RigSidePanel(
                      id: 'retarget.side',
                      width: 270,
                      min: 220,
                      child: _side(s, problems),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: _stage(
                                    'As made',
                                    s.source.value,
                                    sourceClip,
                                  ),
                                ),
                                VerticalDivider(
                                  width: 1,
                                  color: EditorTheme.border,
                                ),
                                Expanded(
                                  child: _stage(
                                    'Retargeted',
                                    s.target.value,
                                    targetClip,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _transport(targetClip?.duration ?? 0),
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
    );
  }

  Widget _stage(String label, String path, AnimationData? clip) => Stack(
    children: [
      Positioned.fill(
        child: path.isEmpty
            ? Center(child: Text('Pick a model.', style: rigHintStyle))
            : RigViewLook(
                builder: (context, background, grid) => RigModelStage(
                  root: _session.root,
                  modelPath: path,
                  clip: clip,
                  time: _time,
                  background: background,
                  showGrid: grid,
                ),
              ),
      ),
      Positioned(
        left: 10,
        top: 8,
        child: Text(label.toUpperCase(), style: rigLabelStyle),
      ),
    ],
  );

  Widget _transport(double length) => Container(
    height: 34,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: EditorTheme.border)),
    ),
    child: Row(
      children: [
        EditorIconButton(
          icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          tooltip: _playing ? 'Pause' : 'Play',
          onTap: () => setState(() => _playing = !_playing),
        ),
        Expanded(
          child: ValueListenableBuilder<double>(
            valueListenable: _time,
            builder: (context, t, _) => Slider(
              value: length <= 0 ? 0 : t.clamp(0, length),
              max: length <= 0 ? 1 : length,
              onChanged: length <= 0
                  ? null
                  : (v) {
                      _playing = false;
                      _time.value = v;
                      setState(() {});
                    },
            ),
          ),
        ),
        ValueListenableBuilder<double>(
          valueListenable: _time,
          builder: (context, t, _) => Text(
            '${t.toStringAsFixed(2)} / ${length.toStringAsFixed(2)} s',
            style: rigHintStyle,
          ),
        ),
      ],
    ),
  );

  Widget _side(RetargetSession s, List<String> problems) {
    final models = s.models.value;
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 16),
      children: [
        rigLabelled(
          'From',
          RigChoice<String>(
            value: s.source.value,
            options: {...models, s.source.value}.toList(),
            label: (p) => p.split('/').last,
            onChanged: s.setSource,
          ),
        ),
        rigLabelled(
          'Onto',
          RigChoice<String>(
            value: s.target.value,
            options: {'', ...models, s.target.value}.toList(),
            label: (p) => p.isEmpty ? '—' : p.split('/').last,
            onChanged: s.setTarget,
          ),
        ),
        Row(
          children: [
            EditorToggle(
              value: s.autoAlign.value,
              label: 'Line up limbs',
              onChanged: s.setAutoAlign,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Tooltip(
                message:
                    "Turn the target's arms and legs, before anything plays, "
                    "to lie as the source's do at rest: a T-posed clip on an "
                    'A-posed model.',
                child: Text(
                  'Line up limbs with the source\'s rest',
                  style: rigLabelStyle,
                ),
              ),
            ),
          ],
        ),
        for (final p in problems)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              p,
              style: rigHintStyle.copyWith(color: EditorTheme.warning),
            ),
          ),
        if (s.chainPairs.isNotEmpty) ...[
          const EditorSectionHeader(
            'Chains',
            padding: EdgeInsets.fromLTRB(0, 12, 0, 4),
          ),
          for (final (chain, from) in s.chainPairs)
            rigLabelled(
              chain.name,
              RigChoice<String>(
                value: from ?? '',
                options: {'', ...s.sourceChains, ?from}.toList(),
                label: (n) => n.isEmpty ? '—' : n,
                color: from == null ? EditorTheme.warning : null,
                onChanged: (n) => s.pairChain(chain.name, n),
              ),
              tooltip: 'The source chain ${chain.name} takes its turns from.',
            ),
        ],
        const EditorSectionHeader(
          'Clips',
          padding: EdgeInsets.fromLTRB(0, 12, 0, 4),
        ),
        for (final name in s.clips)
          InkWell(
            onTap: () => s.show(name),
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              color: name == s.clip.value ? EditorTheme.selectionBg : null,
              child: Row(
                children: [
                  Icon(
                    Icons.movie_outlined,
                    size: 13,
                    color: EditorTheme.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: rigBodyStyle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (s.clip.value.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: SelectableText(
              'An animator state plays it on the target as\n'
              '${s.keyOf(s.clip.value)}',
              style: rigHintStyle,
            ),
          ),
      ],
    );
  }
}
