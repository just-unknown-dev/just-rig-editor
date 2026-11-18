import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';

import '../session/session.dart';
import 'rig_look.dart';

/// A rig's spring bones — hair, tails, a cape's edge that swing — and the
/// balls they are kept out of: each spring's bones, how stiff it is, how
/// fast its swing dies, how hard it falls. A Spring Bones component runs
/// them in the game.
class SpringsPanel extends StatelessWidget {
  /// The springs of the rig [session] edits.
  const SpringsPanel({super.key, required this.session});

  /// What is edited.
  final RigSession session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final rig = s.rig.value;
    final names = s.skeleton.value?.boneNames ?? const <String>[];
    final ready = s.skeleton.value != null;
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Text(
            'Runs of bones that swing on their own, pulled back toward the '
            'clips, and the balls they are kept out of. A Spring Bones '
            'component runs them.',
            style: rigHintStyle,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              EditorButton(
                label: 'Add spring',
                icon: Icons.add_rounded,
                onPressed: ready ? s.addSpring : null,
              ),
              EditorButton(
                label: 'Add collider',
                icon: Icons.circle_outlined,
                onPressed: ready ? s.addCollider : null,
              ),
            ],
          ),
        ),
        for (var i = 0; i < rig.springs.length; i++)
          _card(
            key: ValueKey('spring $i'),
            children: [
              rigLabelled(
                'Name',
                SizedBox(
                  height: 26,
                  child: CommitTextField(
                    value: rig.springs[i].name,
                    accept: (t) => t.trim().isNotEmpty,
                    onCommit: (t) =>
                        s.setSpring(i, rig.springs[i].copyWith(name: t.trim())),
                    style: rigBodyStyle,
                    decoration: editorFieldDecoration(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 6,
                      ),
                    ),
                  ),
                ),
              ),
              rigLabelled(
                'First bone',
                RigChoice<String>(
                  value: rig.springs[i].start,
                  options: {'', ...names, rig.springs[i].start}.toList(),
                  label: (n) => n.isEmpty ? '—' : n,
                  onChanged: (n) =>
                      s.setSpring(i, rig.springs[i].copyWith(start: n)),
                ),
              ),
              rigLabelled(
                'Tip',
                RigChoice<String>(
                  value: rig.springs[i].end,
                  options: {
                    '',
                    ...s.endsOf(rig.springs[i].start),
                    rig.springs[i].end,
                  }.toList(),
                  label: (n) => n.isEmpty ? 'the end of its line' : n,
                  onChanged: (n) =>
                      s.setSpring(i, rig.springs[i].copyWith(end: n)),
                ),
              ),
              for (final (label, value, max, write) in [
                (
                  'Stiffness',
                  rig.springs[i].stiffness,
                  4.0,
                  (double v) => rig.springs[i].copyWith(stiffness: v),
                ),
                (
                  'Drag',
                  rig.springs[i].drag,
                  1.0,
                  (double v) => rig.springs[i].copyWith(drag: v),
                ),
                (
                  'Gravity',
                  rig.springs[i].gravity,
                  2.0,
                  (double v) => rig.springs[i].copyWith(gravity: v),
                ),
                (
                  'Keeps off',
                  rig.springs[i].radius,
                  0.2,
                  (double v) => rig.springs[i].copyWith(radius: v),
                ),
              ])
                rigLabelled(
                  label,
                  EditorSlider(
                    value: value.clamp(0, max).toDouble(),
                    min: 0,
                    max: max,
                    step: max / 40,
                    decimals: 2,
                    onChanged: (_) {},
                    onChangeEnd: (v) => s.setSpring(i, write(v)),
                  ),
                ),
              _remove('Remove the spring', () => s.removeSpring(i)),
            ],
          ),
        if (rig.colliders.isNotEmpty)
          const EditorSectionHeader(
            'Colliders',
            padding: EdgeInsets.fromLTRB(12, 12, 12, 4),
          ),
        for (var i = 0; i < rig.colliders.length; i++)
          _card(
            key: ValueKey('collider $i'),
            children: [
              rigLabelled(
                'Bone',
                RigChoice<String>(
                  value: rig.colliders[i].bone,
                  options: {'', ...names, rig.colliders[i].bone}.toList(),
                  label: (n) => n.isEmpty ? '—' : n,
                  onChanged: (n) =>
                      s.setCollider(i, rig.colliders[i].copyWith(bone: n)),
                ),
              ),
              rigLabelled(
                'Radius',
                EditorSlider(
                  value: rig.colliders[i].radius.clamp(0, 1).toDouble(),
                  min: 0,
                  max: 1,
                  step: 0.01,
                  decimals: 2,
                  onChanged: (_) {},
                  onChangeEnd: (v) =>
                      s.setCollider(i, rig.colliders[i].copyWith(radius: v)),
                ),
              ),
              _remove('Remove the collider', () => s.removeCollider(i)),
            ],
          ),
      ],
    );
  }

  static Widget _card({Key? key, required List<Widget> children}) => Container(
    key: key,
    margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
    padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
    decoration: BoxDecoration(
      color: EditorTheme.panelRaised,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: EditorTheme.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  static Widget _remove(String tooltip, VoidCallback onTap) => Align(
    alignment: Alignment.centerRight,
    child: EditorIconButton(
      icon: Icons.delete_outline_rounded,
      tooltip: tooltip,
      onTap: onTap,
      size: 22,
      iconSize: 14,
    ),
  );
}
