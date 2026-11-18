import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'rig_look.dart';

/// A humanoid figure facing the viewer — its left on the viewer's right,
/// as Unity's avatar mask draws it — whose body parts light by how much
/// of each [valueOf] says, a click on one telling [onTap].
class BodySilhouette extends StatelessWidget {
  /// A figure lit by [valueOf].
  const BodySilhouette({super.key, required this.valueOf, this.onTap});

  /// How lit each part is, 0–1; null for a part the model has none of.
  final double? Function(HumanoidBodyPart part) valueOf;

  /// Told the part clicked.
  final ValueChanged<HumanoidBodyPart>? onTap;

  /// The figure's size.
  static const Size size = Size(120, 200);

  /// Each part's shape, in [size].
  static final Map<HumanoidBodyPart, Path> shapes = {
    HumanoidBodyPart.head: Path()
      ..addOval(Rect.fromCircle(center: const Offset(60, 22), radius: 15)),
    HumanoidBodyPart.body: Path()
      ..addRRect(RRect.fromLTRBR(42, 40, 78, 112, const Radius.circular(8))),
    HumanoidBodyPart.rightArm: Path()
      ..addRRect(RRect.fromLTRBR(25, 42, 39, 98, const Radius.circular(6))),
    HumanoidBodyPart.leftArm: Path()
      ..addRRect(RRect.fromLTRBR(81, 42, 95, 98, const Radius.circular(6))),
    HumanoidBodyPart.rightHand: Path()
      ..addOval(Rect.fromCircle(center: const Offset(32, 108), radius: 8)),
    HumanoidBodyPart.leftHand: Path()
      ..addOval(Rect.fromCircle(center: const Offset(88, 108), radius: 8)),
    HumanoidBodyPart.rightLeg: Path()
      ..addRRect(RRect.fromLTRBR(43, 116, 58, 192, const Radius.circular(6))),
    HumanoidBodyPart.leftLeg: Path()
      ..addRRect(RRect.fromLTRBR(62, 116, 77, 192, const Radius.circular(6))),
  };

  /// The part at [at] in the figure, or null.
  static HumanoidBodyPart? partAt(Offset at) {
    for (final e in shapes.entries) {
      if (e.value.contains(at)) return e.key;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTapUp: (d) {
      final part = partAt(d.localPosition);
      if (part != null) onTap?.call(part);
    },
    child: MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: SizedBox.fromSize(
        size: size,
        child: CustomPaint(painter: _FigurePainter(valueOf)),
      ),
    ),
  );
}

final class _FigurePainter extends CustomPainter {
  _FigurePainter(this.valueOf);

  final double? Function(HumanoidBodyPart part) valueOf;

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in BodySilhouette.shapes.entries) {
      final v = valueOf(e.key);
      final fill = Paint()
        ..color = v == null
            ? EditorTheme.panelRaised
            : weightColor(v).withValues(alpha: 0.25 + 0.65 * v);
      canvas
        ..drawPath(e.value, fill)
        ..drawPath(
          e.value,
          Paint()
            ..color = EditorTheme.borderStrong
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
    }
  }

  @override
  bool shouldRepaint(_FigurePainter old) => true;
}
