import 'dart:math' as math;

import 'mesh_outline.dart' show segmentDistance;

/// How much one bone moves a mesh point.
final class MeshWeight2D {
  /// [bone] (an index) moves the point by [weight].
  const MeshWeight2D(this.bone, this.weight);

  /// The bone, by index.
  final int bone;

  /// How much, 0–1; a point's weights add up to 1.
  final double weight;

  @override
  bool operator ==(Object other) =>
      other is MeshWeight2D && other.bone == bone && other.weight == weight;

  @override
  int get hashCode => Object.hash(bone, weight);

  @override
  String toString() => 'MeshWeight2D($bone, $weight)';
}

/// Each of [points]'s (pairs) bones and weights, from how near each bone
/// is: [bones] are segments in the points' space, four floats a bone (a
/// zero-length bone is a point); only those in [only] count when given.
/// A bone's pull falls with its distance to the power [power]; a point
/// keeps its [maxBones] strongest; with [triangles], weights are then
/// evened out with their neighbours' [smoothing] times, so the bend runs
/// smoothly across a joint.
List<List<MeshWeight2D>> autoWeights(
  List<double> points,
  List<double> bones, {
  Set<int>? only,
  List<int> triangles = const [],
  double power = 2,
  int maxBones = 4,
  int smoothing = 1,
}) {
  final count = points.length ~/ 2;
  final boneCount = bones.length ~/ 4;
  final using = [
    for (var b = 0; b < boneCount; b++)
      if (only == null || only.contains(b)) b,
  ];
  if (using.isEmpty) {
    return [for (var i = 0; i < count; i++) const []];
  }
  // Every bone's pull on every point, then evened out.
  var dense = List<double>.filled(count * using.length, 0);
  for (var i = 0; i < count; i++) {
    final x = points[i * 2], y = points[i * 2 + 1];
    var sum = 0.0;
    for (var k = 0; k < using.length; k++) {
      final b = using[k] * 4;
      final d = segmentDistance(
        x,
        y,
        bones[b],
        bones[b + 1],
        bones[b + 2],
        bones[b + 3],
      );
      final pull = 1 / math.pow(math.max(d, 1e-3), power);
      dense[i * using.length + k] = pull;
      sum += pull;
    }
    for (var k = 0; k < using.length; k++) {
      dense[i * using.length + k] /= sum;
    }
  }
  final neighbours = meshNeighbours(count, triangles);
  for (var pass = 0; pass < smoothing; pass++) {
    final next = List<double>.of(dense);
    for (var i = 0; i < count; i++) {
      final around = neighbours[i];
      if (around.isEmpty) continue;
      for (var k = 0; k < using.length; k++) {
        var mean = 0.0;
        for (final j in around) {
          mean += dense[j * using.length + k];
        }
        mean /= around.length;
        next[i * using.length + k] =
            dense[i * using.length + k] * 0.5 + mean * 0.5;
      }
    }
    dense = next;
  }
  return [
    for (var i = 0; i < count; i++)
      _strongest([
        for (var k = 0; k < using.length; k++)
          MeshWeight2D(using[k], dense[i * using.length + k]),
      ], maxBones),
  ];
}

/// Each point's neighbours in [triangles] (index triples), for [count]
/// points.
List<List<int>> meshNeighbours(int count, List<int> triangles) {
  final sets = [for (var i = 0; i < count; i++) <int>{}];
  for (var t = 0; t + 2 < triangles.length; t += 3) {
    for (var e = 0; e < 3; e++) {
      final a = triangles[t + e], b = triangles[t + (e + 1) % 3];
      if (a >= count || b >= count) continue;
      sets[a].add(b);
      sets[b].add(a);
    }
  }
  return [for (final s in sets) s.toList()];
}

/// The [max] heaviest of [weights], the rest dropped (and those under
/// 1 %), scaled to add up to 1; heaviest first.
List<MeshWeight2D> _strongest(List<MeshWeight2D> weights, int max) {
  final sorted = [...weights]..sort((a, b) => b.weight.compareTo(a.weight));
  final kept = sorted.take(max).where((w) => w.weight > 0).toList();
  if (kept.isEmpty) return const [];
  var sum = kept.fold(0.0, (s, w) => s + w.weight);
  final strong = kept.where((w) => w.weight / sum >= 0.01).toList();
  sum = strong.fold(0.0, (s, w) => s + w.weight);
  return [for (final w in strong) MeshWeight2D(w.bone, w.weight / sum)];
}

/// [weights] with the [max] heaviest kept, those under 1 % dropped, and
/// scaled to add up to 1.
List<MeshWeight2D> normalizeWeights(
  List<MeshWeight2D> weights, {
  int max = 4,
}) => _strongest(weights, max);

/// What a weight brush stroke does.
enum WeightBrush {
  /// The bone takes more of each point.
  add,

  /// The bone takes less (the other bones take it up).
  subtract,

  /// Each point's weights move toward its neighbours'.
  smooth,

  /// The bone takes the stroke's value.
  set,
}

/// [weights] after a brush dab at ([x], [y]) [radius] wide over [points]
/// (pairs): each point within it changed by [strength] (0–1), fading to
/// nothing at the edge. [bone] is the bone painted; [value] is what
/// [WeightBrush.set] sets. [locked] bones keep their weights; the others
/// share what is left so a point's weights still add up to 1. A point
/// keeps its [maxBones] heaviest. [triangles] find the neighbours for
/// [WeightBrush.smooth].
List<List<MeshWeight2D>> paintWeights(
  List<List<MeshWeight2D>> weights,
  List<double> points, {
  required double x,
  required double y,
  required double radius,
  required int bone,
  WeightBrush mode = WeightBrush.add,
  double strength = 0.5,
  double value = 1,
  Set<int> locked = const {},
  List<int> triangles = const [],
  int maxBones = 4,
}) {
  final out = List<List<MeshWeight2D>>.of(weights);
  final neighbours = mode == WeightBrush.smooth
      ? meshNeighbours(weights.length, triangles)
      : const <List<int>>[];
  for (var i = 0; i < weights.length && i * 2 + 1 < points.length; i++) {
    final dx = points[i * 2] - x, dy = points[i * 2 + 1] - y;
    final d = math.sqrt(dx * dx + dy * dy);
    if (d >= radius) continue;
    final fall = (1 - d / radius) * (1 - d / radius) * strength.clamp(0.0, 1.0);
    if (fall <= 0) continue;
    if (mode == WeightBrush.smooth) {
      out[i] = _smoothed(weights, i, neighbours[i], fall, locked, maxBones);
      continue;
    }
    if (locked.contains(bone)) continue;
    final now = weightOf(weights[i], bone);
    final target = switch (mode) {
      WeightBrush.add => now + fall * (1 - now),
      WeightBrush.subtract => now * (1 - fall),
      WeightBrush.set => now + (value.clamp(0.0, 1.0) - now) * fall,
      WeightBrush.smooth => now,
    };
    out[i] = setWeight(
      weights[i],
      bone,
      target,
      locked: locked,
      maxBones: maxBones,
    );
  }
  return out;
}

/// The weight [bone] has in [weights]; 0 for none.
double weightOf(List<MeshWeight2D> weights, int bone) {
  for (final w in weights) {
    if (w.bone == bone) return w.weight;
  }
  return 0;
}

/// [weights] with [bone] at [weight], the other unlocked bones scaled to
/// share what is left (a point that only [bone] and [locked] bones move
/// keeps the rest on [bone]: nothing else can take it).
List<MeshWeight2D> setWeight(
  List<MeshWeight2D> weights,
  int bone,
  double weight, {
  Set<int> locked = const {},
  int maxBones = 4,
}) {
  var lockedSum = 0.0;
  var othersSum = 0.0;
  for (final w in weights) {
    if (w.bone == bone) continue;
    if (locked.contains(w.bone)) {
      lockedSum += w.weight;
    } else {
      othersSum += w.weight;
    }
  }
  var mine = weight.clamp(0.0, math.max(0.0, 1 - lockedSum)).toDouble();
  var rest = math.max(0.0, 1 - lockedSum - mine);
  if (othersSum <= 1e-12) {
    mine += rest;
    rest = 0;
  }
  final scale = othersSum <= 1e-12 ? 0.0 : rest / othersSum;
  return _strongest([
    if (mine > 0) MeshWeight2D(bone, mine),
    for (final w in weights)
      if (w.bone != bone)
        MeshWeight2D(
          w.bone,
          locked.contains(w.bone) ? w.weight : w.weight * scale,
        ),
  ], maxBones);
}

List<MeshWeight2D> _smoothed(
  List<List<MeshWeight2D>> weights,
  int i,
  List<int> around,
  double amount,
  Set<int> locked,
  int maxBones,
) {
  if (around.isEmpty) return weights[i];
  final mean = <int, double>{};
  for (final j in around) {
    for (final w in weights[j]) {
      mean[w.bone] = (mean[w.bone] ?? 0) + w.weight / around.length;
    }
  }
  final own = {for (final w in weights[i]) w.bone: w.weight};
  final bonesHere = {...own.keys, ...mean.keys};
  final mixed = <MeshWeight2D>[
    for (final b in bonesHere)
      MeshWeight2D(
        b,
        locked.contains(b)
            ? own[b] ?? 0
            : (own[b] ?? 0) * (1 - amount) + (mean[b] ?? 0) * amount,
      ),
  ];
  // Locked bones keep theirs; the others share the rest.
  var lockedSum = 0.0, othersSum = 0.0;
  for (final w in mixed) {
    if (locked.contains(w.bone)) {
      lockedSum += w.weight;
    } else {
      othersSum += w.weight;
    }
  }
  final scale = othersSum <= 1e-12
      ? 0.0
      : math.max(0.0, 1 - lockedSum) / othersSum;
  return _strongest([
    for (final w in mixed)
      MeshWeight2D(
        w.bone,
        locked.contains(w.bone) ? w.weight : w.weight * scale,
      ),
  ], maxBones);
}
