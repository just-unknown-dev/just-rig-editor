import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_signals/just_signals.dart';

import '../session/session.dart';
import 'rig_look.dart';

/// The humanoid bones by body part, each with the model's bone it is: a
/// list to pick from, the bone picked on the model to put there, the
/// required ones marked when missing. Fingers fold away.
class HumanoidMapPanel extends StatefulWidget {
  /// The rig [session] edits.
  const HumanoidMapPanel({super.key, required this.session});

  /// What is edited.
  final RigSession session;

  @override
  State<HumanoidMapPanel> createState() => _HumanoidMapPanelState();
}

class _HumanoidMapPanelState extends State<HumanoidMapPanel> {
  bool _fingers = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final rig = s.rig.value;
    final names = s.skeleton.value?.boneNames ?? const <String>[];
    final children = <Widget>[];
    for (final part in HumanoidBodyPart.values) {
      final bones = [
        for (final b in HumanoidBone.values)
          if (b.part == part && (_fingers || !b.isFinger)) b,
      ];
      children.add(EditorSectionHeader(bodyPartLabel(part)));
      for (final bone in bones) {
        final mapped = rig.boneOf(bone) ?? '';
        final missing = bone.isRequired && mapped.isEmpty;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 6, 4),
            child: Row(
              children: [
                SizedBox(
                  width: 118,
                  child: Text(
                    '${humanoidLabel(bone)}${bone.isRequired ? ' *' : ''}',
                    overflow: TextOverflow.ellipsis,
                    style: rigLabelStyle.copyWith(
                      color: missing ? EditorTheme.error : null,
                      fontWeight: bone.isRequired ? FontWeight.w600 : null,
                    ),
                  ),
                ),
                Expanded(
                  child: RigChoice<String>(
                    value: mapped,
                    options: {'', ...names, mapped}.toList(),
                    label: (n) => n.isEmpty ? '—' : n,
                    color: missing ? EditorTheme.error : null,
                    onChanged: (n) => s.setBone(bone, n),
                  ),
                ),
                // Its own listener: a pick rebuilds these buttons, not
                // every row with its list of the model's bones.
                SignalConsumer(
                  signals: [s.selected],
                  builder: (context, _) {
                    final selected = s.selected.value;
                    return EditorIconButton(
                      icon: Icons.ads_click,
                      tooltip: selected == null
                          ? 'Pick a bone on the model or in the tree first'
                          : 'Make $selected the '
                                '${humanoidLabel(bone).toLowerCase()}',
                      onTap: selected == null
                          ? null
                          : () => s.setBone(bone, selected),
                      size: 22,
                      iconSize: 13,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      }
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Text(
            'Which of the model\'s bones is each humanoid bone. * must be '
            'mapped: clips from any humanoid then play on this one.',
            style: rigHintStyle,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Row(
            children: [
              EditorToggle(
                value: _fingers,
                label: 'Show fingers',
                onChanged: (v) => setState(() => _fingers = v),
              ),
              const SizedBox(width: 6),
              Text('Show fingers', style: rigLabelStyle),
            ],
          ),
        ),
        ...children,
      ],
    );
  }
}
