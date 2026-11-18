// Bendable parts' maths: a disc's outline traced round its edge (the
// largest island only), simplified within its tolerance and grown
// outward; an L cut into triangles that cover it exactly, points added
// inside; weights from the nearest bones adding up to 1, at most four;
// a brush that adds, takes away, smooths and sets, keeping locked bones.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_rig_editor/just_rig_editor.dart';

/// A [size]² picture with an opaque disc of [radius] at its middle, and a
/// speck in its corner.
Uint8List _disc(int size, double radius) {
  final alpha = Uint8List(size * size);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final dx = x + 0.5 - size / 2, dy = y + 0.5 - size / 2;
      if (dx * dx + dy * dy <= radius * radius) alpha[y * size + x] = 255;
    }
  }
  alpha[0] = 255;
  return alpha;
}

double _triangleArea(List<double> p, List<int> t) {
  var sum = 0.0;
  for (var k = 0; k < t.length; k += 3) {
    final a = t[k] * 2, b = t[k + 1] * 2, c = t[k + 2] * 2;
    sum +=
        ((p[b] - p[a]) * (p[c + 1] - p[a + 1]) -
                (p[b + 1] - p[a + 1]) * (p[c] - p[a]))
            .abs() /
        2;
  }
  return sum;
}

void main() {
  test('an outline traced, simplified and grown', () {
    final outline = traceOutline(_disc(40, 12), 40, 40);
    final area = polygonArea(outline).abs();
    expect(area, closeTo(math.pi * 144, 20), reason: 'the disc, not the speck');
    for (var i = 0; i < outline.length; i += 2) {
      final r = math.sqrt(
        math.pow(outline[i] - 20, 2) + math.pow(outline[i + 1] - 20, 2),
      );
      expect(r, closeTo(12, 1.2));
    }
    final simple = simplifyOutline(outline, 1);
    expect(simple.length, lessThan(outline.length ~/ 2));
    expect(simple.length, greaterThanOrEqualTo(6));
    for (var i = 0; i < outline.length; i += 2) {
      // Every traced point stays within the tolerance of the simple one.
      var best = double.infinity;
      final n = simple.length ~/ 2;
      for (var k = 0; k < n; k++) {
        final j = (k + 1) % n;
        best = math.min(
          best,
          segmentDistance(
            outline[i],
            outline[i + 1],
            simple[k * 2],
            simple[k * 2 + 1],
            simple[j * 2],
            simple[j * 2 + 1],
          ),
        );
      }
      expect(best, lessThanOrEqualTo(1.0001));
    }
    final grown = growOutline(simple, 2, width: 40, height: 40);
    expect(polygonArea(grown).abs(), greaterThan(polygonArea(simple).abs()));
    for (var i = 0; i < grown.length; i += 2) {
      final before = math.sqrt(
        math.pow(simple[i] - 20, 2) + math.pow(simple[i + 1] - 20, 2),
      );
      final after = math.sqrt(
        math.pow(grown[i] - 20, 2) + math.pow(grown[i + 1] - 20, 2),
      );
      expect(after - before, closeTo(2, 0.6), reason: 'outward, both ways');
    }
    final reversed = <double>[
      for (var i = simple.length - 2; i >= 0; i -= 2) ...[
        simple[i],
        simple[i + 1],
      ],
    ];
    expect(
      polygonArea(growOutline(reversed, 2)).abs(),
      closeTo(polygonArea(grown).abs(), 1e-6),
    );
    expect(traceOutline(Uint8List(16), 4, 4), isEmpty);
  });

  test('an L cut into triangles covering it, points added inside', () {
    // An L, 30 tall, its foot 30 wide, 10 thick.
    const l = <double>[0, 0, 10, 0, 10, 20, 30, 20, 30, 30, 0, 30];
    final plain = triangulate(l);
    expect(plain.hull, 6);
    expect(plain.triangles, hasLength(4 * 3));
    expect(_triangleArea(plain.points, plain.triangles), closeTo(500, 1e-6));
    final dense = triangulate(l, spacing: 4, extra: const [5, 5, 50, 50]);
    expect(dense.pointCount, greaterThan(20));
    expect(dense.hull, 6);
    expect(_triangleArea(dense.points, dense.triangles), closeTo(500, 1e-6));
    for (var i = 0; i < dense.pointCount; i++) {
      final x = dense.points[i * 2], y = dense.points[i * 2 + 1];
      expect(x <= 10 || y >= 20, isTrue, reason: 'inside the L: ($x, $y)');
    }
    // Every triangle turns the outline's way.
    final turn = polygonArea(l).sign;
    final p = dense.points, t = dense.triangles;
    for (var k = 0; k < t.length; k += 3) {
      final a = t[k] * 2, b = t[k + 1] * 2, c = t[k + 2] * 2;
      final cross =
          (p[b] - p[a]) * (p[c + 1] - p[a + 1]) -
          (p[b + 1] - p[a + 1]) * (p[c] - p[a]);
      expect(cross * turn, greaterThan(0));
    }
  });

  test('weights from the nearest bones, adding up to 1', () {
    // Points along a line; bones: 0..10, 10..20, and a far one.
    final points = <double>[
      for (var x = 0; x <= 20; x += 2) ...[x.toDouble(), 1],
    ];
    const bones = <double>[0, 0, 10, 0, 10, 0, 20, 0, 0, 100, 1, 100];
    final weights = autoWeights(points, bones, maxBones: 2, smoothing: 0);
    for (final point in weights) {
      expect(point.length, lessThanOrEqualTo(2));
      expect(point.fold(0.0, (s, w) => s + w.weight), closeTo(1, 1e-9));
      expect(point.any((w) => w.bone == 2), isFalse, reason: 'far away');
    }
    expect(weights.first.first.bone, 0);
    expect(weights.last.first.bone, 1);
    final only = autoWeights(points, bones, only: {1});
    expect(only.every((p) => p.single.bone == 1), isTrue);
    final mesh = triangulate(const [0, 0, 20, 0, 20, 4, 0, 4], spacing: 3);
    final smooth = autoWeights(
      mesh.points,
      bones,
      triangles: mesh.triangles,
      smoothing: 2,
    );
    for (final point in smooth) {
      expect(point.fold(0.0, (s, w) => s + w.weight), closeTo(1, 1e-9));
    }
  });

  test('a brush adds, takes away, smooths and sets; locked bones stay', () {
    final points = <double>[0, 0, 5, 0, 50, 0];
    final start = [
      [
        const MeshWeight2D(0, 0.5),
        const MeshWeight2D(1, 0.3),
        const MeshWeight2D(2, 0.2),
      ],
      [const MeshWeight2D(0, 1)],
      [const MeshWeight2D(1, 1)],
    ];
    final added = paintWeights(
      start,
      points,
      x: 0,
      y: 0,
      radius: 10,
      bone: 1,
      strength: 1,
    );
    expect(weightOf(added[0], 1), closeTo(1, 1e-9));
    expect(added[2], start[2], reason: 'outside the brush');
    expect(weightOf(added[1], 1), greaterThan(0), reason: 'half way out, some');
    expect(added[1].fold(0.0, (s, w) => s + w.weight), closeTo(1, 1e-9));

    final locked = paintWeights(
      start,
      points,
      x: 0,
      y: 0,
      radius: 10,
      bone: 1,
      strength: 1,
      locked: {2},
    );
    expect(weightOf(locked[0], 2), closeTo(0.2, 1e-9));
    expect(weightOf(locked[0], 1), closeTo(0.8, 1e-9));

    final taken = paintWeights(
      start,
      points,
      x: 0,
      y: 0,
      radius: 10,
      bone: 0,
      mode: WeightBrush.subtract,
      strength: 1,
    );
    expect(weightOf(taken[0], 0), 0);
    expect(weightOf(taken[0], 1), closeTo(0.6, 1e-9));
    expect(weightOf(taken[1], 0), 1, reason: 'no other bone to take it');

    final set = paintWeights(
      start,
      points,
      x: 0,
      y: 0,
      radius: 10,
      bone: 2,
      mode: WeightBrush.set,
      value: 0.6,
      strength: 1,
    );
    expect(weightOf(set[0], 2), closeTo(0.6, 1e-9));
    expect(set[0].fold(0.0, (s, w) => s + w.weight), closeTo(1, 1e-9));

    final smoothed = paintWeights(
      start,
      points,
      x: 0,
      y: 0,
      radius: 100,
      bone: 0,
      mode: WeightBrush.smooth,
      strength: 1,
      triangles: const [0, 1, 2],
    );
    expect(
      weightOf(smoothed[1], 1),
      greaterThan(0),
      reason: 'from its neighbours',
    );
    for (final point in smoothed) {
      expect(point.fold(0.0, (s, w) => s + w.weight), closeTo(1, 1e-9));
    }
  });
}
