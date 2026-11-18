import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/foundation.dart' show ValueListenable, mapEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:just_editor_core/just_editor_core.dart'
    show EditorIconButton, EditorTheme, OrbitFlyEditorView, PackageAssetPaths;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart'
    show PosedModel, gltfToEngine;

/// A 3-D model in its rest pose with its bones drawn over it: a dot at each
/// joint, a line to its parent, coloured by [colorOf] — a rig's mapped
/// bones, a mask's weights — the [selected] one ringed. A click on a joint
/// picks it ([onPick]). The editor's orbit view looks at it, framed whole
/// when it opens: drag to turn round it, the right or middle button to
/// slide, the wheel to come closer, the corner's button to frame it again.
/// It stands on a grid ([showGrid]) over [background].
class RigModelStage extends StatefulWidget {
  /// The model at [modelPath] (project-relative, under [root]).
  const RigModelStage({
    super.key,
    required this.root,
    required this.modelPath,
    this.selected,
    this.onPick,
    this.colorOf,
    this.isBone,
    this.repaint,
    this.clip,
    this.time,
    this.faces,
    this.renderer,
    this.background = defaultBackground,
    this.showGrid = true,
  });

  /// [background] unless told otherwise: a dark grey.
  static const Color defaultBackground = Color(0xFF23272E);

  /// The project root.
  final String root;

  /// The model shown, project-relative.
  final String modelPath;

  /// The bone ringed, by name.
  final String? selected;

  /// Told the name of the bone clicked.
  final void Function(String bone)? onPick;

  /// A bone's colour, by node index; null for the plain one.
  final Color? Function(int node)? colorOf;

  /// Which nodes are bones to draw; every joint of a skin when null.
  final bool Function(int node)? isBone;

  /// Repaints the bones when it fires (what [colorOf] reads changed).
  final Listenable? repaint;

  /// A clip of the model's to pose it in, at [time]; null for its rest.
  final AnimationData? clip;

  /// Seconds into [clip].
  final ValueListenable<double>? time;

  /// Face shapes (morph targets) to show, by name, over the pose; null
  /// for the pose's own.
  final Map<String, double>? faces;

  /// What draws it; the windows' shared renderer when null. A test passes
  /// one on a device that only records.
  final Renderer3D? renderer;

  /// What it is drawn over.
  final Color background;

  /// Whether the ground under the model is gridded.
  final bool showGrid;

  @override
  State<RigModelStage> createState() => _RigModelStageState();
}

class _RigModelStageState extends State<RigModelStage>
    with SingleTickerProviderStateMixin {
  static Future<Renderer3D?>? _renderer;
  static String? _unsupported;

  Renderer3D? _gpu;
  String? _loaded;
  String? _problem;
  PosedModel? _posed;
  late Render3DScene _scene = _backed(Render3DScene());

  /// Where the model's root stands: at the origin, in the engine's axes.
  final Matrix4 _root = Matrix4.identity()..multiply(gltfToEngine);

  /// The model's box as it opened, to frame it by; null before it has.
  Aabb3? _home;

  /// The ground's height (the engine's +Y is down: the box's lowest point)
  /// and the grid's spacing there, metres.
  double _ground = 0, _gridStep = 0.25;
  final Render3DView _camera = Render3DView();
  final OrbitFlyEditorView _orbit =
      OrbitFlyEditorView.of(OutputCamera(viewportSize: const Size(400, 400)))
        ..fieldOfView = math.pi / 4
        ..yaw = 0.6
        ..pitch = -0.2
        ..distance = 4;

  /// Each node's place in the engine's axes, while shown.
  Float32List _points = Float32List(0);
  List<int> _bones = const [];
  Int32List _parents = Int32List(0);
  List<String?> _names = const [];

  final ValueNotifier<int> _drawn = ValueNotifier(0);
  Offset? _down;
  double _moved = 0;

  /// Poses the model once a frame, before anything paints ([_frame]),
  /// while it is [_live].
  late final Ticker _ticker = createTicker((_) => _frame());

  /// Whether it is drawn every frame: while something is changing (a
  /// turn of the view, a clip's time) and a moment after. A model that
  /// stands still is drawn when something changes only, not sixty times a
  /// second for nothing.
  bool _live = false;
  Timer? _calm;

  /// How long it goes on drawing every frame after the last change, so a
  /// frame skipped while the GPU was behind is drawn again.
  static const Duration calmAfter = Duration(milliseconds: 600);

  @override
  void initState() {
    super.initState();
    widget.time?.addListener(_wake);
    final given = widget.renderer;
    if (given != null) {
      _gpu = given;
      return;
    }
    (_renderer ??= Renderer3D.tryCreate(
      onUnsupported: (r) => _unsupported = r,
    )).then((r) {
      if (mounted) setState(() => _gpu = r);
    });
  }

  @override
  void didUpdateWidget(RigModelStage old) {
    super.didUpdateWidget(old);
    if (!identical(old.time, widget.time)) {
      old.time?.removeListener(_wake);
      widget.time?.addListener(_wake);
    }
    if (old.background != widget.background) _backed(_scene);
    if (!identical(old.clip, widget.clip) ||
        !mapEquals(old.faces, widget.faces) ||
        old.background != widget.background) {
      _wake();
    }
    if (old.showGrid != widget.showGrid) _drawn.value++;
  }

  /// [scene] over [RigModelStage.background], with no sky.
  Render3DScene _backed(Render3DScene scene) {
    double linear(double c) => c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    final b = widget.background;
    scene.environment
      ..sky = false
      ..clearColor = (linear(b.r), linear(b.g), linear(b.b));
    return scene;
  }

  /// Frames the model whole again, as it opened.
  void _frameModel() {
    final home = _home;
    if (home == null) return;
    _orbit.focusOn(home);
    _wake();
  }

  /// A round grid spacing for a model [size] metres across: a sixth of it,
  /// rounded up to 1, 2.5 or 5 of a power of ten.
  static double _stepFor(double size) {
    final want = math.max(size / 6, 1e-3);
    final unit = math.pow(10, (math.log(want) / math.ln10).floor()).toDouble();
    for (final f in const [1.0, 2.5, 5.0]) {
      if (unit * f >= want) return unit * f;
    }
    return unit * 10;
  }

  @override
  void dispose() {
    widget.time?.removeListener(_wake);
    _calm?.cancel();
    _ticker.dispose();
    _drawn.dispose();
    super.dispose();
  }

  /// Something changed: drawn every frame from now until it has been
  /// still for [calmAfter].
  void _wake() {
    if (!mounted || _posed == null) return;
    _frame();
    if (!_ticker.isActive) _ticker.start();
    if (!_live) setState(() => _live = true);
    _calm?.cancel();
    _calm = Timer(calmAfter, () {
      if (!mounted) return;
      _ticker.stop();
      setState(() => _live = false);
    });
  }

  Future<void> _load(String path) async {
    _loaded = path;
    _problem = null;
    final gpu = _gpu;
    if (gpu == null || path.isEmpty) return;
    try {
      final file = PackageAssetPaths.of(widget.root).absolute(path);
      final data = await loadModelData(
        await File(file).readAsBytes(),
        name: path,
      );
      final model = await gpu.uploader.upload(data);
      final posed = PosedModel(model);
      if (!mounted || _loaded != path) return;
      // Added at the origin, as the engine adds models: `place` turns
      // glTF's axes into the engine's. (Given them here too, they were
      // turned twice, and the box framed lay under the ground.)
      _scene = _backed(Render3DScene())
        ..addModel(model, Matrix4.identity(), posed: posed);
      // Posed and placed before it is framed: the box is where it stands.
      posed
        ..update()
        ..place(_root);
      final box = Aabb3();
      for (final i in _scene.instances) {
        box.addBox(i.bounds);
      }
      if (!box.isEmpty) {
        _home = box;
        _ground = box.max.y;
        final across = math.max(
          box.max.y - box.min.y,
          math.max(box.max.x - box.min.x, box.max.z - box.min.z),
        );
        _gridStep = _stepFor(across);
        _orbit.focusOn(box);
      }
      final topology = SkeletonTopology.of(data);
      final joints = {
        for (final s in data.skins)
          for (final j in s.joints) j,
      };
      setState(() {
        _posed = posed;
        _parents = topology.parents;
        _names = [
          for (var n = 0; n < data.nodes.length; n++) topology.nameOf(n),
        ];
        _bones = [
          for (final n in topology.order)
            if (widget.isBone?.call(n) ??
                (joints.isEmpty || joints.contains(n)))
              n,
        ];
        _points = Float32List(data.nodes.length * 3);
      });
      _wake();
    } catch (e) {
      if (mounted && _loaded == path) {
        setState(() => _problem = 'Could not load $path: $e');
      }
    }
  }

  AnimationClip? _sampler;

  /// Poses the model, places the camera and has the bones drawn again.
  /// [_ticker] calls it before the frame paints, and [_wake] on a change:
  /// the 3-D view's own frame callback ([_sized]) runs while it paints,
  /// when asking anything to paint again is an error — one that, thrown
  /// every frame, froze the editor.
  void _frame() {
    final posed = _posed;
    if (posed != null) {
      final clip = widget.clip;
      posed.pose.setRest(posed.model.data);
      if (clip != null) {
        final sampler = _sampler != null && identical(_sampler!.data, clip)
            ? _sampler!
            : _sampler = AnimationClip(clip);
        sampler.sample(widget.time?.value ?? 0, posed.pose);
      }
      final faces = widget.faces;
      if (faces != null) {
        final names = posed.model.data.morphs.names;
        final weights = posed.pose.weights;
        for (var i = 0; i < names.length && i < weights.length; i++) {
          final w = faces[names[i]];
          if (w != null) weights[i] = w;
        }
      }
      posed
        ..update()
        ..place(_root);
      final m = posed.nodeMatrices;
      for (var n = 0; n * 3 < _points.length; n++) {
        // glTF's axes into the engine's: y and z turned round.
        _points[n * 3] = m[n * 16 + 12];
        _points[n * 3 + 1] = -m[n * 16 + 13];
        _points[n * 3 + 2] = -m[n * 16 + 14];
      }
    }
    _camera.lookAt(_orbit.eye, _orbit.pivot);
    _drawn.value++;
  }

  /// Keeps the orbit's size the view's. Called as the view paints, so it
  /// sets plain fields only.
  void _sized(Duration elapsed, Size size) {
    if (size != _orbit.viewportSize && !size.isEmpty) {
      _orbit.viewportSize = size;
    }
  }

  void _pick(Offset at, Size size) {
    final onPick = widget.onPick;
    if (onPick == null || _bones.isEmpty) return;
    final m = _camera.projection.multiplied(_camera.view);
    var best = -1;
    var bestDistance = 14.0;
    for (final n in _bones) {
      final p = projectPoint(
        m,
        size,
        _points[n * 3],
        _points[n * 3 + 1],
        _points[n * 3 + 2],
      );
      if (p == null) continue;
      final d = (p - at).distance;
      if (d < bestDistance) {
        best = n;
        bestDistance = d;
      }
    }
    final name = best < 0 ? null : _names[best];
    if (name != null) onPick(name);
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.modelPath;
    final gpu = _gpu;
    if (gpu == null) {
      return _note(
        _unsupported == null
            ? 'Starting the 3-D view…'
            : 'The 3-D view needs Flutter GPU: $_unsupported',
      );
    }
    if (path != _loaded) _load(path);
    if (path.isEmpty) return _note('No model to show.');
    if (_problem != null) return _note(_problem!);
    return LayoutBuilder(
      builder: (context, constraints) => Listener(
        onPointerDown: (e) {
          _down = e.localPosition;
          _moved = 0;
        },
        onPointerMove: (e) {
          _moved += e.delta.distance;
          if (e.buttons == kPrimaryButton) {
            _orbit.orbit(e.delta);
            _wake();
          } else if (e.buttons & (kSecondaryButton | kMiddleMouseButton) != 0) {
            _orbit.pan(e.delta);
            _wake();
          }
        },
        onPointerUp: (e) {
          if (_down != null && _moved < 4) {
            _pick(e.localPosition, constraints.biggest);
          }
          _down = null;
        },
        onPointerSignal: (e) {
          if (e is PointerScrollEvent) {
            _orbit.dolly(-e.scrollDelta.dy * 0.0015);
            _wake();
          }
        },
        child: ClipRect(
          child: Stack(
            children: [
              Positioned.fill(child: _viewOn(gpu)),
              Positioned.fill(
                child: IgnorePointer(
                  // Drawn again every frame on its own, not with the window;
                  // kept to the view: the grid reaches past it, toward the
                  // horizon.
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _BonesPainter(
                        this,
                        repaint: Listenable.merge([
                          _drawn,
                          if (widget.repaint != null) widget.repaint!,
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
              if (_home != null)
                Positioned(
                  top: 6,
                  right: 6,
                  child: EditorIconButton(
                    icon: Icons.center_focus_strong_rounded,
                    tooltip: 'Frame the model',
                    onTap: _frameModel,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Scene3DView? _view;

  /// The 3-D view, the same widget while what it draws is: a rebuild with
  /// another widget would render the model again, and a pick (the ring
  /// round a bone) or a rename rebuilds the stage without changing it.
  Scene3DView _viewOn(Renderer3D gpu) {
    final view = _view;
    if (view != null &&
        identical(view.renderer, gpu) &&
        identical(view.scene, _scene) &&
        view.animate == _live) {
      return view;
    }
    return _view = Scene3DView(
      renderer: gpu,
      scene: _scene,
      camera: _camera,
      fieldOfView: _orbit.fieldOfView,
      animate: _live,
      onFrame: _sized,
    );
  }

  Widget _note(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11, color: EditorTheme.textMuted),
      ),
    ),
  );
}

/// [x], [y], [z] (engine axes) on a view of [size] through [m] (projection
/// · view; clip y points down); null behind the eye.
Offset? projectPoint(Matrix4 m, Size size, double x, double y, double z) {
  final s = m.storage;
  final cx = s[0] * x + s[4] * y + s[8] * z + s[12];
  final cy = s[1] * x + s[5] * y + s[9] * z + s[13];
  final w = s[3] * x + s[7] * y + s[11] * z + s[15];
  if (w <= 1e-6) return null;
  return Offset((cx / w + 1) / 2 * size.width, (cy / w + 1) / 2 * size.height);
}

/// The bones over the model: a line from each to its parent bone, a dot at
/// each, the selected one ringed.
final class _BonesPainter extends CustomPainter {
  _BonesPainter(this.stage, {required Listenable repaint})
    : super(repaint: repaint);

  final _RigModelStageState stage;

  /// Cells each way from the grid's middle, and every how many a line is
  /// brighter.
  static const int _cells = 16, _majorEvery = 4;

  /// The ground under the model as a grid: a line every grid step, every
  /// fourth brighter, the X axis red and the Z axis blue where they cross
  /// it. Dark lines over a light background, light ones over a dark.
  void _paintGrid(Canvas canvas, Size size, Matrix4 m) {
    final step = stage._gridStep;
    final y = stage._ground;
    final home = stage._home!;
    final block = step * _majorEvery;
    // Centred under the model, on a bright line, so the lines stay put.
    final cx = ((home.min.x + home.max.x) / 2 / block).roundToDouble() * block;
    final cz = ((home.min.z + home.max.z) / 2 / block).roundToDouble() * block;
    final half = _cells * step;
    final light = stage.widget.background.computeLuminance() > 0.45;
    final ink = light ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    final minor = <double>[], major = <double>[];
    final xAxis = <double>[], zAxis = <double>[];
    void line(double x0, double z0, double x1, double z1, List<double> into) {
      // In pieces, so a line reaching behind the viewer keeps its front.
      const pieces = 8;
      Offset? last;
      for (var k = 0; k <= pieces; k++) {
        final t = k / pieces;
        final p = projectPoint(
          m,
          size,
          x0 + (x1 - x0) * t,
          y,
          z0 + (z1 - z0) * t,
        );
        if (p != null && last != null) {
          into.addAll([last.dx, last.dy, p.dx, p.dy]);
        }
        last = p;
      }
    }

    final firstX = (cx / step).round(), firstZ = (cz / step).round();
    for (var i = -_cells; i <= _cells; i++) {
      final x = cx + i * step, z = cz + i * step;
      line(
        x,
        cz - half,
        x,
        cz + half,
        x.abs() < step / 100
            ? zAxis
            : ((firstX + i) % _majorEvery == 0 ? major : minor),
      );
      line(
        cx - half,
        z,
        cx + half,
        z,
        z.abs() < step / 100
            ? xAxis
            : ((firstZ + i) % _majorEvery == 0 ? major : minor),
      );
    }
    void draw(List<double> points, Color color, double width) {
      if (points.isEmpty) return;
      canvas.drawRawPoints(
        PointMode.lines,
        Float32List.fromList(points),
        Paint()
          ..color = color
          ..strokeWidth = width,
      );
    }

    draw(minor, ink.withValues(alpha: 0.07), 1);
    draw(major, ink.withValues(alpha: 0.16), 1);
    draw(xAxis, const Color(0xFFE06A60).withValues(alpha: 0.75), 1.5);
    draw(zAxis, const Color(0xFF5B8FE0).withValues(alpha: 0.75), 1.5);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final camera = stage._camera;
    final m = camera.projection.multiplied(camera.view);
    if (stage.widget.showGrid && stage._home != null) {
      _paintGrid(canvas, size, m);
    }
    final points = stage._points;
    if (points.isEmpty) return;
    final colorOf = stage.widget.colorOf;
    final plain = EditorTheme.textPrimary.withValues(alpha: 0.55);
    final bones = stage._bones;
    final isBone = <int>{...bones};
    final at = <int, Offset>{};
    for (final n in bones) {
      final p = projectPoint(
        m,
        size,
        points[n * 3],
        points[n * 3 + 1],
        points[n * 3 + 2],
      );
      if (p != null) at[n] = p;
    }
    final line = Paint()
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    for (final n in bones) {
      var parent = stage._parents[n];
      while (parent >= 0 && !isBone.contains(parent)) {
        parent = stage._parents[parent];
      }
      final a = at[n], b = parent < 0 ? null : at[parent];
      if (a == null || b == null) continue;
      line.color = (colorOf?.call(n) ?? plain).withValues(alpha: 0.7);
      canvas.drawLine(b, a, line);
    }
    final selected = stage.widget.selected;
    final dot = Paint();
    for (final n in bones) {
      final p = at[n];
      if (p == null) continue;
      dot.color = colorOf?.call(n) ?? plain;
      canvas.drawCircle(p, 3.5, dot);
      if (selected != null && stage._names[n] == selected) {
        canvas.drawCircle(
          p,
          7,
          Paint()
            ..color = EditorTheme.accent
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BonesPainter old) => true;
}
