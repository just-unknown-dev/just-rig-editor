import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';

import '../session/session.dart';
import 'rig_look.dart';

/// A rig's expressions: named sets of the model's face shapes (morph
/// targets) — `happy`, `blink`, `aa` — each shape's weight on a slider,
/// the picked expression shown on the model. A face shapes component shows
/// them in the game by name.
class FacesPanel extends StatelessWidget {
  /// The expressions of the rig [session] edits.
  const FacesPanel({super.key, required this.session});

  /// What is edited.
  final RigSession session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final shapes = s.faceShapes;
    final expressions = s.rig.value.expressions;
    final picked = s.expression.value;
    final current = picked == null ? null : s.rig.value.expressionNamed(picked);
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Text(
            shapes.isEmpty
                ? 'This model has no face shapes (morph targets).'
                : 'Named sets of the model\'s ${shapes.length} face shapes. '
                      'A Face Shapes component shows one by name.',
            style: rigHintStyle,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              EditorButton(
                label: 'Add expression',
                icon: Icons.add_rounded,
                onPressed: shapes.isEmpty ? null : s.addExpression,
              ),
            ],
          ),
        ),
        for (final e in expressions)
          InkWell(
            onTap: () => s.expression.value = e.name,
            child: Container(
              height: 30,
              padding: const EdgeInsets.only(left: 12, right: 4),
              color: e.name == picked ? EditorTheme.selectionBg : null,
              child: Row(
                children: [
                  Icon(
                    Icons.face_retouching_natural,
                    size: 14,
                    color: EditorTheme.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: e.name == picked
                        ? SizedBox(
                            height: 24,
                            child: CommitTextField(
                              key: ValueKey('expression ${e.name}'),
                              value: e.name,
                              accept: (t) => t.trim().isNotEmpty,
                              onCommit: (t) => s.renameExpression(e.name, t),
                              style: rigBodyStyle,
                              decoration: editorFieldDecoration(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 5,
                                ),
                              ),
                            ),
                          )
                        : Text(
                            e.name,
                            overflow: TextOverflow.ellipsis,
                            style: rigBodyStyle,
                          ),
                  ),
                  Text('${e.weights.length}', style: rigHintStyle),
                  EditorIconButton(
                    icon: Icons.delete_outline_rounded,
                    tooltip: 'Remove ${e.name}',
                    onTap: () => s.removeExpression(e.name),
                    size: 22,
                    iconSize: 14,
                  ),
                ],
              ),
            ),
          ),
        if (current != null) ...[
          EditorSectionHeader(
            'Shapes in ${current.name}',
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          ),
          for (final shape in shapes)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 8, 2),
              child: rigLabelled(
                shape,
                EditorSlider(
                  key: ValueKey('${current.name}/$shape'),
                  value: current.weights[shape] ?? 0,
                  min: 0,
                  max: 1,
                  step: 0.05,
                  decimals: 2,
                  onChanged: (_) {},
                  onChangeEnd: (w) =>
                      s.setExpressionWeight(current.name, shape, w),
                ),
              ),
            ),
        ],
      ],
    );
  }
}
