import 'dart:math' as math;
import 'dart:typed_data';

/// The outline of an image's opaque part, as a polygon: [x0, y0, x1, y1,
/// …] in pixels (a pixel's corners on whole numbers), turning one way all
/// round. The largest opaque island's outline when there are several;
/// empty when nothing is opaque.
///
/// [alpha] is the image's alpha, [width] a row, top row first; a pixel
/// counts when its alpha is over [threshold]. Holes are not traced: a
/// part's mesh covers them.
List<double> traceOutline(
  Uint8List alpha,
  int width,
  int height, {
  int threshold = 8,
}) {
  if (width <= 0 || height <= 0 || alpha.length < width * height) {
    return const [];
  }
  bool filled(int x, int y) =>
      x >= 0 &&
      y >= 0 &&
      x < width &&
      y < height &&
      alpha[y * width + x] > threshold;
  // Marching squares over the cells between pixel centres, a ring of
  // empty pixels round the image. A segment's ends are edge middles,
  // keyed by doubled coordinates; each runs with the opaque side to its
  // left, so the segments of an outline chain end to start.
  final next = <int, int>{};
  int key(int x2, int y2) => (x2 + 4) * 1048576 + (y2 + 4);
  // Edge middles of the cell at (x, y), doubled: top, right, bottom, left.
  for (var y = -1; y < height; y++) {
    for (var x = -1; x < width; x++) {
      final tl = filled(x, y), tr = filled(x + 1, y);
      final br = filled(x + 1, y + 1), bl = filled(x, y + 1);
      final kind = (tl ? 8 : 0) | (tr ? 4 : 0) | (br ? 2 : 0) | (bl ? 1 : 0);
      if (kind == 0 || kind == 15) continue;
      final mids = [
        (2 * x + 1, 2 * y),
        (2 * x + 2, 2 * y + 1),
        (2 * x + 1, 2 * y + 2),
        (2 * x, 2 * y + 1),
      ];
      // Corners, doubled, and whether each is opaque.
      final corners = [
        (2 * x, 2 * y, tl),
        (2 * x + 2, 2 * y, tr),
        (2 * x + 2, 2 * y + 2, br),
        (2 * x, 2 * y + 2, bl),
      ];
      for (final (a, b) in _cases[kind]) {
        var (ax, ay) = mids[a];
        var (bx, by) = mids[b];
        // The corner both edges touch (top-left for opposite edges):
        // opaque on the left of a → b, empty on the right.
        final c = corners[_sharedCorner(a, b)];
        final nx = -(by - ay), ny = bx - ax;
        final mx = (ax + bx) / 2, my = (ay + by) / 2;
        final side = (c.$1 - mx) * nx + (c.$2 - my) * ny;
        if ((side > 0) != c.$3) {
          (ax, ay, bx, by) = (bx, by, ax, ay);
        }
        next[key(ax, ay)] = key(bx, by);
      }
    }
  }
  // Chain the segments into loops; keep the largest.
  var best = const <double>[];
  var bestArea = 0.0;
  final seen = <int>{};
  for (final start in next.keys) {
    if (seen.contains(start)) continue;
    final loop = <double>[];
    var at = start;
    while (seen.add(at)) {
      // Doubled, ringed coordinates back to pixels: a sample sits at its
      // pixel's centre.
      loop
        ..add((at ~/ 1048576 - 4) / 2 + 0.5)
        ..add((at % 1048576 - 4) / 2 + 0.5);
      final to = next[at];
      if (to == null) break;
      at = to;
    }
    final area = polygonArea(loop).abs();
    if (area > bestArea) {
      bestArea = area;
      best = loop;
    }
  }
  return best;
}

/// Each marching-squares case's segments, as pairs of edges (0 top,
/// 1 right, 2 bottom, 3 left). A saddle keeps its opaque corners apart.
const List<List<(int, int)>> _cases = [
  [],
  [(3, 2)],
  [(2, 1)],
  [(3, 1)],
  [(0, 1)],
  [(0, 1), (3, 2)],
  [(0, 2)],
  [(0, 3)],
  [(3, 0)],
  [(0, 2)],
  [(3, 0), (2, 1)],
  [(0, 1)],
  [(3, 1)],
  [(2, 1)],
  [(3, 2)],
  [],
];

/// The corner (0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left)
/// edges [a] and [b] meet at; top-left for opposite edges.
int _sharedCorner(int a, int b) {
  final pair = a < b ? (a, b) : (b, a);
  return switch (pair) {
    (0, 1) => 1,
    (1, 2) => 2,
    (2, 3) => 3,
    (0, 3) => 0,
    _ => 0,
  };
}

/// [points]'s signed area (pairs, a closed loop): positive turning
/// clockwise on screen (+Y down).
double polygonArea(List<double> points) {
  var sum = 0.0;
  final n = points.length ~/ 2;
  for (var i = 0; i < n; i++) {
    final j = (i + 1) % n;
    sum +=
        points[i * 2] * points[j * 2 + 1] - points[j * 2] * points[i * 2 + 1];
  }
  return sum / 2;
}

/// [outline] (a closed loop of pairs) with the points it can lose while
/// staying within [tolerance] pixels of where it was (Douglas–Peucker),
/// and never fewer than three.
List<double> simplifyOutline(List<double> outline, double tolerance) {
  final n = outline.length ~/ 2;
  if (n <= 3) return List.of(outline);
  // Split the loop at its first point and the point farthest from it.
  var far = 0;
  var farD = -1.0;
  for (var i = 1; i < n; i++) {
    final dx = outline[i * 2] - outline[0],
        dy = outline[i * 2 + 1] - outline[1];
    final d = dx * dx + dy * dy;
    if (d > farD) {
      farD = d;
      far = i;
    }
  }
  final keep = List<bool>.filled(n, false)
    ..[0] = true
    ..[far] = true;
  void run(int from, int to) {
    // Points from..to going round (to may wrap past the end).
    final count = (to - from + n) % n;
    if (count < 2) return;
    final ax = outline[from * 2], ay = outline[from * 2 + 1];
    final bx = outline[(to % n) * 2], by = outline[(to % n) * 2 + 1];
    var worst = -1;
    var worstD = tolerance;
    for (var k = 1; k < count; k++) {
      final i = (from + k) % n;
      final d = _segmentDistance(
        outline[i * 2],
        outline[i * 2 + 1],
        ax,
        ay,
        bx,
        by,
      );
      if (d > worstD) {
        worstD = d;
        worst = i;
      }
    }
    if (worst < 0) return;
    keep[worst] = true;
    run(from, worst);
    run(worst, to);
  }

  run(0, far);
  run(far, n);
  final out = <double>[
    for (var i = 0; i < n; i++)
      if (keep[i]) ...[outline[i * 2], outline[i * 2 + 1]],
  ];
  if (out.length >= 6) return out;
  // Too few: the first point and the two farthest from each other's line.
  return [
    outline[0],
    outline[1],
    outline[(far ~/ 2) * 2],
    outline[(far ~/ 2) * 2 + 1],
    outline[far * 2],
    outline[far * 2 + 1],
  ];
}

/// [outline] (a closed loop of pairs) moved [distance] pixels outward,
/// each point along the mean of its two sides' normals (a sharp corner
/// moved at most twice as far), kept within 0..[width] × 0..[height].
List<double> growOutline(
  List<double> outline,
  double distance, {
  double width = double.infinity,
  double height = double.infinity,
}) {
  final n = outline.length ~/ 2;
  if (n < 3 || distance == 0) return List.of(outline);
  // Outward is to the right of the way round when it turns clockwise on
  // screen.
  final turn = polygonArea(outline) >= 0 ? 1.0 : -1.0;
  final out = List<double>.filled(outline.length, 0);
  for (var i = 0; i < n; i++) {
    final p = (i - 1 + n) % n, q = (i + 1) % n;
    final (n1x, n1y) = _normal(outline, p, i, turn);
    final (n2x, n2y) = _normal(outline, i, q, turn);
    var mx = n1x + n2x, my = n1y + n2y;
    final len = math.sqrt(mx * mx + my * my);
    if (len < 1e-9) {
      mx = n1x;
      my = n1y;
    } else {
      mx /= len;
      my /= len;
    }
    // Keep the sides `distance` out: 1 / cos(half the corner), capped.
    final cosHalf = mx * n1x + my * n1y;
    final reach = distance / math.max(cosHalf, 0.5);
    out[i * 2] = (outline[i * 2] + mx * reach).clamp(0, width).toDouble();
    out[i * 2 + 1] = (outline[i * 2 + 1] + my * reach)
        .clamp(0, height)
        .toDouble();
  }
  return out;
}

/// The outward normal of the side from point [a] to [b].
(double, double) _normal(List<double> pts, int a, int b, double turn) {
  final dx = pts[b * 2] - pts[a * 2], dy = pts[b * 2 + 1] - pts[a * 2 + 1];
  final len = math.sqrt(dx * dx + dy * dy);
  if (len < 1e-12) return (0, 0);
  // Clockwise on screen (+Y down): outward is (dy, -dx); the other way
  // round, the opposite.
  return (dy / len * turn, -dx / len * turn);
}

double _segmentDistance(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
) {
  final abx = bx - ax, aby = by - ay;
  final l2 = abx * abx + aby * aby;
  var t = l2 < 1e-12 ? 0.0 : ((px - ax) * abx + (py - ay) * aby) / l2;
  t = t.clamp(0.0, 1.0);
  final dx = px - (ax + abx * t), dy = py - (ay + aby * t);
  return math.sqrt(dx * dx + dy * dy);
}

/// The distance from (px, py) to the segment a → b.
double segmentDistance(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
) => _segmentDistance(px, py, ax, ay, bx, by);
