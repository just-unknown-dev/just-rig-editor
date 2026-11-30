import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_signals/just_signals.dart';

import '../session/session.dart';

/// A 2-D skeleton on a stage: its parts drawn as the game draws them (the
/// engine's own `Skeleton2DRenderItem`), its bones over them — the picked
/// one lit. A click picks a bone; dragging the picked one turns it (its
/// setup turn rigging, a key animating), one step to undo a drag. The
/// wheel zooms. While a bendable part's weights are painted, its mesh
/// shows red where the picked bone holds it, blue where not, and a drag
/// paints (one step to undo a stroke).
class Skeleton2DStage extends StatefulWidget {
  /// A stage for [session].
  const Skeleton2DStage({super.key, required this.session});

  /// What is shown and edited.
  final Skeleton2DSession session;

  @override
  State<Skeleton2DStage> createState() => _Skeleton2DStageState();
}

class _Skeleton2DStageState extends State<Skeleton2DStage> {
  final World _world = World()..initialize();
  late final Skeleton2DComponent _component = Skeleton2DComponent();
  late final Entity _entity = _world.createEntityWithComponents([
    TransformComponent(),
    _component,
  ]);
  late final Skeleton2DRenderItem _item = Skeleton2DRenderItem(_component);
  double _zoom = 2;
  double? _dragAngle;

  /// Where the skeleton stands (skeleton space, +Y down): the lowest point
  /// of its bones in their setup pose, the root at least. Kept for the
  /// file it was found in; a clip playing does not move it.
  double _ground = 0;
  Skeleton2DFile? _groundOf;

  double _groundNow() {
    final s = widget.session;
    final file = s.file.value;
    if (identical(file, _groundOf)) return _ground;
    _groundOf = file;
    final data = s.data;
    final world = setupWorldOf2D(file);
    var low = 0.0;
    for (var b = 0; b < data.boneCount; b++) {
      final y = world[b * 6 + 5];
      final tip = y + world[b * 6 + 2] * data.file.bones[b].length;
      low = math.max(low, math.max(y, tip));
    }
    return _ground = low;
  }

  Offset? _hover;
  bool _stroking = false;

  @override
  void dispose() {
    _world.dispose();
    super.dispose();
  }

  /// The world of the pose shown (skeleton space), refreshed.
  Float64List _pose() {
    final s = widget.session;
    final instance = Skeleton2DInstance(s.path, s.data, s.atlas.value);
    instance
      ..pose.setFrom(s.poseNow())
      // Flip-books turn with the clip's time.
      ..elapsed = s.mode.value == Skeleton2DMode.animate ? s.time.value : 0;
    _component.skin = s.skin.value;
    instance
      ..endStep()
      ..beginStep();
    _component.instance = instance;
    return instance.world;
  }

  /// Slot [slot]'s bendable part as shown: its points where the bones put
  /// them now, its triangles, each point's weight of the picked bone.
  _MeshView? _meshOf(int slot, Float64List world) {
    final s = widget.session;
    final part = s.shownPart(slot)?.$2;
    if (part == null || !part.isMesh) return null;
    final mesh = s.data.meshOf(part);
    final points = Float64List(mesh.pointCount * 2);
    mesh.skin(world, s.data.slotBones[slot], points);
    final bone = s.selected.value;
    return _MeshView(points, mesh.triangles, [
      for (var i = 0; i < mesh.pointCount; i++)
        i < part.weights.length
            ? part.weights[i]
                  .where((w) => w.bone == bone)
                  .fold(0.0, (sum, w) => sum + w.weight)
            : (s.data.file.slots[slot].bone == bone ? 1.0 : 0.0),
    ]);
  }

  /// The hitboxes shown now: each an outline in the skeleton.
  List<List<Offset>> _boxes(Float64List world) {
    final s = widget.session;
    final data = s.data;
    final pose = _component.instance?.pose;
    if (pose == null) return const [];
    return [
      for (var slot = 0; slot < data.slotCount; slot++)
        if (data.attachment(slot, pose.attachments[slot], skin: s.skin.value)
            case final part? when part.kind == Attachment2DKind.box)
          [
            for (var i = 0; i + 1 < part.vertices.length; i += 2)
              () {
                final o = data.slotBones[slot] * 6;
                final x = part.vertices[i], y = part.vertices[i + 1];
                return Offset(
                  world[o] * x + world[o + 1] * y + world[o + 4],
                  world[o + 2] * x + world[o + 3] * y + world[o + 5],
                );
              }(),
          ],
    ];
  }

  Offset _toSkeleton(Offset p, Size size) =>
      (p - size.center(Offset.zero)) / _zoom;

  int _boneAt(Offset at, Float64List world) {
    final data = widget.session.data;
    var best = -1;
    var bestD = 10 / _zoom;
    for (var b = 0; b < data.boneCount; b++) {
      final o = Offset(world[b * 6 + 4], world[b * 6 + 5]);
      final len = data.file.bones[b].length;
      final tip = o + Offset(world[b * 6], world[b * 6 + 2]) * len;
      final d = _segmentDistance(at, o, tip);
      if (d < bestD) {
        bestD = d;
        best = b;
      }
    }
    return best;
  }

  static double _segmentDistance(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final l2 = ab.distanceSquared;
    if (l2 < 1e-9) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / l2).clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return SignalConsumer(
      signals: [
        s.file,
        s.selected,
        s.time,
        s.clip,
        s.mode,
        s.atlas,
        s.painting,
        s.skin,
        s.brushRadius,
      ],
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          final world = _pose();
          final paintSlot = s.mode.value == Skeleton2DMode.rig
              ? s.data.slotIndex(s.painting.value ?? '')
              : -1;
          final painting = paintSlot >= 0 && s.selected.value != null;
          return Listener(
            onPointerHover: (e) => setState(() => _hover = e.localPosition),
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                setState(() {
                  _zoom = (_zoom * (e.scrollDelta.dy > 0 ? 0.9 : 1.1)).clamp(
                    0.2,
                    20.0,
                  );
                });
              }
            },
            child: GestureDetector(
              onTapUp: (d) {
                final at = _toSkeleton(d.localPosition, size);
                if (painting) {
                  s.paintAt(at.dx, at.dy);
                  return;
                }
                final b = _boneAt(at, world);
                s.selected.value = b < 0 ? null : s.data.file.bones[b].name;
              },
              onPanStart: (d) {
                if (painting) {
                  _stroking = true;
                  s.beginGroup();
                  final at = _toSkeleton(d.localPosition, size);
                  s.paintAt(at.dx, at.dy);
                  return;
                }
                final b = s.data.boneIndex(s.selected.value ?? '');
                if (b < 0) return;
                final at = _toSkeleton(d.localPosition, size);
                _dragAngle = math.atan2(
                  at.dy - world[b * 6 + 5],
                  at.dx - world[b * 6 + 4],
                );
                s.beginGroup();
              },
              onPanUpdate: (d) {
                if (_stroking) {
                  _hover = d.localPosition;
                  final at = _toSkeleton(d.localPosition, size);
                  s.paintAt(at.dx, at.dy);
                  return;
                }
                final from = _dragAngle;
                final b = s.data.boneIndex(s.selected.value ?? '');
                if (from == null || b < 0) return;
                final now = _pose();
                final at = _toSkeleton(d.localPosition, size);
                final angle = math.atan2(
                  at.dy - now[b * 6 + 5],
                  at.dx - now[b * 6 + 4],
                );
                var turn = (angle - from) * 180 / math.pi;
                if (turn > 180) turn -= 360;
                if (turn < -180) turn += 360;
                _dragAngle = angle;
                s.turnSelected(turn);
              },
              onPanEnd: (_) {
                _dragAngle = null;
                _stroking = false;
                s.endGroup();
              },
              child: CustomPaint(
                size: size,
                painter: _StagePainter(
                  world: _world,
                  entity: _entity,
                  item: _item,
                  bones: world,
                  data: s.data,
                  selected: s.data.boneIndex(s.selected.value ?? ''),
                  zoom: _zoom,
                  ground: _groundNow(),
                  mesh: paintSlot >= 0 ? _meshOf(paintSlot, world) : null,
                  boxes: _boxes(world),
                  brush: painting && _hover != null
                      ? (_toSkeleton(_hover!, size), s.brushRadius.value)
                      : null,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A bendable part as the stage shows it while its weights are painted.
final class _MeshView {
  const _MeshView(this.points, this.triangles, this.weights);

  /// Its points in the skeleton (pairs).
  final Float64List points;

  /// Three point indices a triangle.
  final List<int> triangles;

  /// Each point's weight of the picked bone.
  final List<double> weights;
}

class _StagePainter extends CustomPainter {
  _StagePainter({
    required this.world,
    required this.entity,
    required this.item,
    required this.bones,
    required this.data,
    required this.selected,
    required this.zoom,
    this.ground = 0,
    this.mesh,
    this.brush,
    this.boxes = const [],
  });

  final World world;
  final Entity entity;
  final Skeleton2DRenderItem item;
  final Float64List bones;
  final Skeleton2DData data;
  final int selected;
  final double zoom;

  /// Where the skeleton stands, in its space: the ground line.
  final double ground;
  final _MeshView? mesh;
  final (Offset, double)? brush;
  final List<List<Offset>> boxes;

  /// A weight's colour: blue (0) through green to red (1).
  static Color _heat(double w) {
    final t = w.clamp(0.0, 1.0);
    return Color.lerp(
      t < 0.5 ? const Color(0xFF2E6BFF) : const Color(0xFF3BD16F),
      t < 0.5 ? const Color(0xFF3BD16F) : const Color(0xFFFF4A3D),
      t < 0.5 ? t * 2 : (t - 0.5) * 2,
    )!.withValues(alpha: 0.55);
  }

  void _paintMesh(Canvas canvas, _MeshView m) {
    final n = m.points.length ~/ 2;
    canvas.drawVertices(
      ui.Vertices(
        ui.VertexMode.triangles,
        [
          for (var i = 0; i < n; i++)
            Offset(m.points[i * 2], m.points[i * 2 + 1]),
        ],
        colors: [for (final w in m.weights) _heat(w)],
        indices: m.triangles,
      ),
      BlendMode.dst,
      Paint(),
    );
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.5)
      ..strokeWidth = 1 / zoom
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (var t = 0; t + 2 < m.triangles.length; t += 3) {
      final a = m.triangles[t] * 2, b = m.triangles[t + 1] * 2;
      final c = m.triangles[t + 2] * 2;
      path
        ..moveTo(m.points[a], m.points[a + 1])
        ..lineTo(m.points[b], m.points[b + 1])
        ..lineTo(m.points[c], m.points[c + 1])
        ..close();
    }
    canvas.drawPath(path, line);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = PreviewLook.backdrop);
    final centre = size.center(Offset.zero);
    // A cell every 16 of the skeleton's units, a bright line through its
    // root, and the ground it stands on.
    PreviewGrid2D.paint(
      canvas,
      Offset.zero & size,
      origin: centre,
      cell: 16 * zoom,
      groundY: centre.dy + ground * zoom,
    );
    canvas
      ..save()
      ..translate(centre.dx, centre.dy)
      ..scale(zoom);
    item.render(canvas, RenderContext(world: world, size: size), entity);
    if (mesh case final m?) _paintMesh(canvas, m);
    // Hitboxes: drawn by nothing in the game, outlined here.
    final hit = Paint()
      ..color = const Color(0xFFFFB13B)
      ..strokeWidth = 1.5 / zoom
      ..style = PaintingStyle.stroke;
    for (final box in boxes) {
      if (box.length < 3) continue;
      canvas.drawPath(Path()..addPolygon(box, true), hit);
    }
    for (var b = 0; b < data.boneCount; b++) {
      final o = Offset(bones[b * 6 + 4], bones[b * 6 + 5]);
      final len = data.file.bones[b].length;
      final tip = o + Offset(bones[b * 6], bones[b * 6 + 2]) * len;
      final lit = b == selected;
      final paint = Paint()
        ..color = (lit ? EditorTheme.accent : EditorTheme.textMuted).withValues(
          alpha: 0.9,
        )
        ..strokeWidth = (lit ? 3 : 2) / zoom
        ..style = PaintingStyle.stroke;
      if (len > 0) canvas.drawLine(o, tip, paint);
      canvas.drawCircle(o, 3 / zoom, paint..style = PaintingStyle.fill);
    }
    if (brush case (final at, final radius)) {
      canvas.drawCircle(
        at,
        radius,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.8)
          ..strokeWidth = 1 / zoom
          ..style = PaintingStyle.stroke,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StagePainter old) => true;
}
