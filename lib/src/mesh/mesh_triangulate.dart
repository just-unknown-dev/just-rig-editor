import 'dart:math' as math;

import 'mesh_outline.dart';

/// A part's mesh: its [points] (pairs; the first [hull] are its outline,
/// in order round it), and its [triangles] (three indices each, all turning
/// the way the outline does).
final class MeshShape2D {
  /// A mesh of [points] and [triangles].
  const MeshShape2D(this.points, this.triangles, this.hull);

  /// x, y pairs.
  final List<double> points;

  /// Index triples into [points].
  final List<int> triangles;

  /// How many first [points] are the outline.
  final int hull;

  /// How many points.
  int get pointCount => points.length ~/ 2;
}

/// The mesh inside [outline] (a closed loop of pairs, either way round, no
/// side crossing another): the outline cut into triangles, points added
/// inside on a grid [spacing] apart (none for 0) and at [extra] (pairs —
/// along bones, so a part bends where they do), the triangles' sides
/// flipped until none is long where a short one would do (Delaunay).
MeshShape2D triangulate(
  List<double> outline, {
  double spacing = 0,
  List<double> extra = const [],
}) {
  // Points too close to the one before are dropped.
  final hull = <double>[];
  for (var i = 0; i < outline.length ~/ 2; i++) {
    final x = outline[i * 2], y = outline[i * 2 + 1];
    final n = hull.length;
    if (n >= 2 &&
        (hull[n - 2] - x).abs() < 1e-6 &&
        (hull[n - 1] - y).abs() < 1e-6) {
      continue;
    }
    hull.addAll([x, y]);
  }
  final h = hull.length ~/ 2;
  if (h >= 2 &&
      (hull[0] - hull[h * 2 - 2]).abs() < 1e-6 &&
      (hull[1] - hull[h * 2 - 1]).abs() < 1e-6) {
    hull.removeRange(h * 2 - 2, h * 2);
  }
  final count = hull.length ~/ 2;
  if (count < 3) return MeshShape2D(hull, const [], count);
  final turn = polygonArea(hull) >= 0 ? 1.0 : -1.0;
  final points = List<double>.of(hull);
  final triangles = _earClip(points, count, turn);
  _flipAll(points, triangles, turn);

  // Inside points: a grid, then the extra ones; each not too near the
  // outline or another.
  final inside = <double>[];
  if (spacing > 0) {
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (var i = 0; i < count; i++) {
      minX = math.min(minX, hull[i * 2]);
      maxX = math.max(maxX, hull[i * 2]);
      minY = math.min(minY, hull[i * 2 + 1]);
      maxY = math.max(maxY, hull[i * 2 + 1]);
    }
    for (var y = minY + spacing / 2; y < maxY; y += spacing) {
      for (var x = minX + spacing / 2; x < maxX; x += spacing) {
        inside.addAll([x, y]);
      }
    }
  }
  inside.addAll(extra);
  final gap = spacing > 0 ? spacing * 0.45 : 1.0;
  for (var k = 0; k < inside.length ~/ 2; k++) {
    final x = inside[k * 2], y = inside[k * 2 + 1];
    if (!pointInPolygon(hull, x, y)) continue;
    if (_nearOutline(hull, x, y, gap) || _nearPoint(points, count, x, y, gap)) {
      continue;
    }
    if (_insert(points, triangles, x, y)) _flipAll(points, triangles, turn);
  }
  return MeshShape2D(points, triangles, count);
}

/// Whether (x, y) is inside [polygon] (pairs, a closed loop).
bool pointInPolygon(List<double> polygon, double x, double y) {
  var inside = false;
  final n = polygon.length ~/ 2;
  for (var i = 0, j = n - 1; i < n; j = i++) {
    final xi = polygon[i * 2], yi = polygon[i * 2 + 1];
    final xj = polygon[j * 2], yj = polygon[j * 2 + 1];
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
      inside = !inside;
    }
  }
  return inside;
}

double _cross(List<double> p, int a, int b, int c) =>
    (p[b * 2] - p[a * 2]) * (p[c * 2 + 1] - p[b * 2 + 1]) -
    (p[b * 2 + 1] - p[a * 2 + 1]) * (p[c * 2] - p[b * 2]);

/// The outline's first [count] points cut into triangles, an ear at a
/// time.
List<int> _earClip(List<double> p, int count, double turn) {
  final left = [for (var i = 0; i < count; i++) i];
  final out = <int>[];
  var guard = 0;
  while (left.length > 3 && guard++ < count * count) {
    var clipped = false;
    var bestAt = 0;
    var bestCross = -double.infinity;
    for (var k = 0; k < left.length; k++) {
      final a = left[(k - 1 + left.length) % left.length];
      final b = left[k];
      final c = left[(k + 1) % left.length];
      final cross = _cross(p, a, b, c) * turn;
      if (cross > bestCross) {
        bestCross = cross;
        bestAt = k;
      }
      if (cross <= 1e-12) continue;
      var empty = true;
      for (final o in left) {
        if (o == a || o == b || o == c) continue;
        if (_inTriangle(p, o, a, b, c, turn)) {
          empty = false;
          break;
        }
      }
      if (!empty) continue;
      out.addAll([a, b, c]);
      left.removeAt(k);
      clipped = true;
      break;
    }
    if (!clipped) {
      // Rounding left no clean ear: cut the most convex corner.
      final k = bestAt;
      out.addAll([
        left[(k - 1 + left.length) % left.length],
        left[k],
        left[(k + 1) % left.length],
      ]);
      left.removeAt(k);
    }
  }
  if (left.length == 3) out.addAll(left);
  return out;
}

/// Whether point [o] is in triangle a b c (turning [turn]), its sides
/// counted in.
bool _inTriangle(List<double> p, int o, int a, int b, int c, double turn) =>
    _cross(p, a, b, o) * turn >= -1e-12 &&
    _cross(p, b, c, o) * turn >= -1e-12 &&
    _cross(p, c, a, o) * turn >= -1e-12;

bool _nearOutline(List<double> hull, double x, double y, double gap) {
  final n = hull.length ~/ 2;
  for (var i = 0; i < n; i++) {
    final j = (i + 1) % n;
    final d = segmentDistance(
      x,
      y,
      hull[i * 2],
      hull[i * 2 + 1],
      hull[j * 2],
      hull[j * 2 + 1],
    );
    if (d < gap) return true;
  }
  return false;
}

bool _nearPoint(List<double> points, int from, double x, double y, double gap) {
  for (var i = from; i < points.length ~/ 2; i++) {
    final dx = points[i * 2] - x, dy = points[i * 2 + 1] - y;
    if (dx * dx + dy * dy < gap * gap) return true;
  }
  return false;
}

/// Adds (x, y) to [points], splitting the triangle it is in three; false
/// when it is in none, or on a side.
bool _insert(List<double> points, List<int> triangles, double x, double y) {
  for (var t = 0; t < triangles.length; t += 3) {
    final a = triangles[t], b = triangles[t + 1], c = triangles[t + 2];
    final ax = points[a * 2], ay = points[a * 2 + 1];
    final bx = points[b * 2], by = points[b * 2 + 1];
    final cx = points[c * 2], cy = points[c * 2 + 1];
    final d = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy);
    if (d.abs() < 1e-12) continue;
    final u = ((by - cy) * (x - cx) + (cx - bx) * (y - cy)) / d;
    final v = ((cy - ay) * (x - cx) + (ax - cx) * (y - cy)) / d;
    final w = 1 - u - v;
    if (u < 1e-6 || v < 1e-6 || w < 1e-6) continue;
    final i = points.length ~/ 2;
    points.addAll([x, y]);
    triangles
      ..setRange(t, t + 3, [a, b, i])
      ..addAll([b, c, i, c, a, i]);
    return true;
  }
  return false;
}

/// Flips shared sides until every triangle's corners keep the others'
/// out of its circle — where the four corners round a side make a convex
/// shape (so the mesh stays inside its outline).
void _flipAll(List<double> p, List<int> tris, double turn) {
  // Each side, one way round, to the triangle that has it that way.
  final sides = <int, int>{};
  int key(int a, int b) => a * 1000003 + b;
  void index(int t, {bool remove = false}) {
    for (var e = 0; e < 3; e++) {
      final k = key(tris[t + e], tris[t + (e + 1) % 3]);
      if (remove) {
        sides.remove(k);
      } else {
        sides[k] = t;
      }
    }
  }

  for (var t = 0; t < tris.length; t += 3) {
    index(t);
  }
  for (var pass = 0; pass < 100; pass++) {
    var any = false;
    for (var t = 0; t < tris.length; t += 3) {
      for (var e = 0; e < 3; e++) {
        final u = tris[t + e], v = tris[t + (e + 1) % 3];
        final a = tris[t + (e + 2) % 3];
        final o = sides[key(v, u)];
        if (o == null || o == t) continue;
        var b = -1;
        for (var k = 0; k < 3; k++) {
          final x = tris[o + k];
          if (x != u && x != v) b = x;
        }
        if (b < 0 || !_inCircle(p, u, v, a, b, turn)) continue;
        // u b v a must be convex for the new side a b to be inside.
        if (_cross(p, u, b, v) * turn <= 1e-12 ||
            _cross(p, b, v, a) * turn <= 1e-12 ||
            _cross(p, v, a, u) * turn <= 1e-12 ||
            _cross(p, a, u, b) * turn <= 1e-12) {
          continue;
        }
        index(t, remove: true);
        index(o, remove: true);
        tris
          ..setRange(t, t + 3, [u, b, a])
          ..setRange(o, o + 3, [b, v, a]);
        index(t);
        index(o);
        any = true;
        break;
      }
    }
    if (!any) return;
  }
}

/// Whether [d] is inside the circle through a b c (turning [turn]).
bool _inCircle(List<double> p, int a, int b, int c, int d, double turn) {
  final ax = p[a * 2] - p[d * 2], ay = p[a * 2 + 1] - p[d * 2 + 1];
  final bx = p[b * 2] - p[d * 2], by = p[b * 2 + 1] - p[d * 2 + 1];
  final cx = p[c * 2] - p[d * 2], cy = p[c * 2 + 1] - p[d * 2 + 1];
  final det =
      (ax * ax + ay * ay) * (bx * cy - cx * by) -
      (bx * bx + by * by) * (ax * cy - cx * ay) +
      (cx * cx + cy * cy) * (ax * by - bx * ay);
  // The determinant is positive inside for a triangle turning the way the
  // shoelace area counts positive.
  return det * turn > 1e-9;
}
