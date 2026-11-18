import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:just_game_engine/just_game_engine.dart';

import '../mesh/mesh.dart';

/// [file]'s setup pose: every bone's world transform, six floats a bone
/// (see `worldOf2D`), skeleton space.
Float64List setupWorldOf2D(Skeleton2DFile file) {
  final data = Skeleton2DData.of(file);
  final out = Float64List(data.boneCount * 6);
  worldOf2D(Pose2D(data), out);
  return out;
}

/// The point at ([x], [y]) in the skeleton, in bone [bone]'s own space by
/// [world] (six floats a bone).
(double, double) intoBone2D(Float64List world, int bone, double x, double y) {
  final o = bone * 6;
  final a = world[o], b = world[o + 1], c = world[o + 2], d = world[o + 3];
  final det = a * d - b * c;
  if (det.abs() < 1e-12) return (0, 0);
  final dx = x - world[o + 4], dy = y - world[o + 5];
  return ((d * dx - b * dy) / det, (-c * dx + a * dy) / det);
}

/// Each bone's index in [file], by name.
Map<String, int> boneIndices2D(Skeleton2DFile file) => {
  for (var i = file.bones.length - 1; i >= 0; i--) file.bones[i].name: i,
};

/// A weighted mesh [part]'s points (pairs) in the skeleton for [world]: the
/// bones that hold each, mixed by weight.
List<double> meshPoints2D(
  Attachment2D part,
  Float64List world,
  Map<String, int> bones,
) {
  final out = <double>[];
  for (final point in part.weights) {
    var px = 0.0, py = 0.0, sum = 0.0;
    for (final w in point) {
      final b = bones[w.bone];
      if (b == null) continue;
      final o = b * 6;
      px += (world[o] * w.x + world[o + 1] * w.y + world[o + 4]) * w.weight;
      py += (world[o + 2] * w.x + world[o + 3] * w.y + world[o + 5]) * w.weight;
      sum += w.weight;
    }
    out.addAll(sum > 0 ? [px / sum, py / sum] : [0, 0]);
  }
  return out;
}

/// [points] (pairs, skeleton space) held as [weights] (bones by index)
/// say: each hold's point in its bone by [world], bones named from [file].
List<List<VertexWeight2D>> holdsOf2D(
  Skeleton2DFile file,
  Float64List world,
  List<double> points,
  List<List<MeshWeight2D>> weights,
) => [
  for (var i = 0; i < weights.length; i++)
    [
      for (final w in weights[i])
        () {
          final (x, y) = intoBone2D(
            world,
            w.bone,
            points[i * 2],
            points[i * 2 + 1],
          );
          return VertexWeight2D(
            bone: file.bones[w.bone].name,
            x: x,
            y: y,
            weight: w.weight,
          );
        }(),
    ],
];

/// [file]'s skins with bones [gone] taken off its bendable parts: a
/// point's other bones share its weight, and a point only those held stays
/// where it was, on its slot's bone. Slots on [gone] bones are left as
/// they are (they go with their bone).
List<Skin2D> skinsWithoutBones(Skeleton2DFile file, Set<String> gone) {
  final world = setupWorldOf2D(file);
  final bones = boneIndices2D(file);
  final slotBones = {for (final s in file.slots) s.name: s.bone};
  Attachment2D strip(String slot, Attachment2D part) {
    if (!part.isWeighted ||
        !part.weights.any((p) => p.any((w) => gone.contains(w.bone)))) {
      return part;
    }
    final home = bones[slotBones[slot]];
    if (home == null) return part;
    final points = meshPoints2D(part, world, bones);
    return part.copyWith(
      weights: [
        for (var i = 0; i < part.weights.length; i++)
          () {
            final kept = [
              for (final w in part.weights[i])
                if (!gone.contains(w.bone)) w,
            ];
            final sum = kept.fold(0.0, (s, w) => s + w.weight);
            if (kept.isEmpty || sum <= 0) {
              final (x, y) = intoBone2D(
                world,
                home,
                points[i * 2],
                points[i * 2 + 1],
              );
              return [
                VertexWeight2D(
                  bone: file.bones[home].name,
                  x: x,
                  y: y,
                  weight: 1,
                ),
              ];
            }
            return [
              for (final w in kept)
                VertexWeight2D(
                  bone: w.bone,
                  x: w.x,
                  y: w.y,
                  weight: w.weight / sum,
                ),
            ];
          }(),
      ],
    );
  }

  return [
    for (final s in file.skins)
      Skin2D(
        name: s.name,
        attachments: {
          for (final slot in s.attachments.entries)
            slot.key: {
              for (final a in slot.value.entries)
                a.key: strip(slot.key, a.value),
            },
        },
      ),
  ];
}

/// [region]'s alpha, upright (as the part shows, not as the page stores
/// it), one byte a pixel, a row of its frame's width at a time; null when
/// the page cannot be read.
Future<Uint8List?> regionAlpha2D(ui.Image page, SpriteRegion region) async {
  final bytes = await page.toByteData();
  if (bytes == null) return null;
  final f = region.frame;
  final w = (region.rotated ? f.height : f.width).round();
  final h = (region.rotated ? f.width : f.height).round();
  final out = Uint8List(w * h);
  final left = f.left.round(), top = f.top.round(), right = f.right.round();
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      // A rotated region is stored a quarter turn clockwise.
      final px = region.rotated ? right - 1 - y : left + x;
      final py = region.rotated ? top + x : top + y;
      if (px < 0 || py < 0 || px >= page.width || py >= page.height) continue;
      out[y * w + x] = bytes.getUint8((py * page.width + px) * 4 + 3);
    }
  }
  return out;
}

/// Slot [slotIndex]'s stiff [part] made bendable: its picture's opaque
/// outline ([alpha], upright, as [regionAlpha2D] reads it; its whole frame
/// when null or empty) traced within [detail] pixels and grown [grow]
/// pixels, cut into triangles with points [spacing] pixels apart (and
/// along the bones crossing it), each point held by the nearby bones
/// (the setup pose's) — looking just as it did.
Attachment2D bendPart2D(
  Skeleton2DFile file,
  int slotIndex,
  Attachment2D part,
  SpriteRegion region,
  Uint8List? alpha, {
  double detail = 1.5,
  double grow = 1,
  double? spacing,
}) {
  final frame = region.frame;
  final frameW = region.rotated ? frame.height : frame.width;
  final frameH = region.rotated ? frame.width : frame.height;
  var outline = alpha == null
      ? const <double>[]
      : traceOutline(alpha, frameW.round(), frameH.round());
  if (outline.length < 6) {
    outline = [0, 0, frameW, 0, frameW, frameH, 0, frameH];
  } else {
    outline = growOutline(
      simplifyOutline(outline, detail),
      grow,
      width: frameW,
      height: frameH,
    );
  }
  // Into the whole (untrimmed) picture's pixels.
  final ox = region.trimmed ? region.spriteSourceOffset.dx : 0.0;
  final oy = region.trimmed ? region.spriteSourceOffset.dy : 0.0;
  final sw = region.sourceSize.width, sh = region.sourceSize.height;
  final picture = [
    for (var i = 0; i < outline.length; i++) outline[i] + (i.isEven ? ox : oy),
  ];

  // Picture pixels → the skeleton: the part's place in its bone (as the
  // engine draws a stiff part), then the bone's setup place.
  final world = setupWorldOf2D(file);
  final bones = boneIndices2D(file);
  final slotBone = bones[file.slots[slotIndex].bone] ?? 0;
  final w = part.width > 0 ? part.width : sw;
  final h = part.height > 0 ? part.height : sh;
  final fx = sw > 0 ? w / sw : 1.0, fy = sh > 0 ? h / sh : 1.0;
  final r = part.rotation * math.pi / 180;
  final cr = math.cos(r), sr = math.sin(r);
  final o = slotBone * 6;
  (double, double) toSkeleton(double px, double py) {
    final ax = (-w / 2 + px * fx) * part.scaleX;
    final ay = (-h / 2 + py * fy) * part.scaleY;
    final bx = ax * cr - ay * sr + part.x, by = ax * sr + ay * cr + part.y;
    return (
      world[o] * bx + world[o + 1] * by + world[o + 4],
      world[o + 2] * bx + world[o + 3] * by + world[o + 5],
    );
  }

  // Its inverse, for the bones' points.
  final (x0, y0) = toSkeleton(0, 0);
  final (x1, y1) = toSkeleton(1, 0);
  final (x2, y2) = toSkeleton(0, 1);
  final ia = x1 - x0, ib = x2 - x0, ic = y1 - y0, id = y2 - y0;
  final det = ia * id - ib * ic;
  (double, double) toPicture(double x, double y) => det.abs() < 1e-12
      ? (0, 0)
      : (
          (id * (x - x0) - ib * (y - y0)) / det,
          (-ic * (x - x0) + ia * (y - y0)) / det,
        );

  final gap = spacing ?? math.max(6.0, math.sqrt(sw * sw + sh * sh) / 6);
  final along = <double>[];
  final segments = <double>[];
  for (var b = 0; b < file.bones.length; b++) {
    final ox = world[b * 6 + 4], oy = world[b * 6 + 5];
    final len = file.bones[b].length;
    final tx = ox + world[b * 6] * len, ty = oy + world[b * 6 + 2] * len;
    segments.addAll([ox, oy, tx, ty]);
    if (len <= 0) continue;
    final (ax, ay) = toPicture(ox, oy);
    final (bx, by) = toPicture(tx, ty);
    final steps =
        (math.sqrt(math.pow(bx - ax, 2) + math.pow(by - ay, 2)) / (gap / 2))
            .ceil();
    for (var k = 0; k <= steps; k++) {
      final t = steps == 0 ? 0.0 : k / steps;
      along.addAll([ax + (bx - ax) * t, ay + (by - ay) * t]);
    }
  }
  final mesh = triangulate(picture, spacing: gap, extra: along);
  final points = <double>[];
  for (var i = 0; i < mesh.pointCount; i++) {
    final (x, y) = toSkeleton(mesh.points[i * 2], mesh.points[i * 2 + 1]);
    points.addAll([x, y]);
  }
  // The bones near enough to hold it: those with length coming within a
  // third of its size, and its own.
  var minX = double.infinity, minY = double.infinity;
  var maxX = -double.infinity, maxY = -double.infinity;
  for (var i = 0; i < points.length; i += 2) {
    minX = math.min(minX, points[i]);
    maxX = math.max(maxX, points[i]);
    minY = math.min(minY, points[i + 1]);
    maxY = math.max(maxY, points[i + 1]);
  }
  final reach =
      math.sqrt(math.pow(maxX - minX, 2) + math.pow(maxY - minY, 2)) / 3;
  final near = <int>{slotBone};
  for (var b = 0; b < file.bones.length; b++) {
    if (file.bones[b].length <= 0) continue;
    final s = b * 4;
    for (var i = 0; i < points.length; i += 2) {
      if (segmentDistance(
            points[i],
            points[i + 1],
            segments[s],
            segments[s + 1],
            segments[s + 2],
            segments[s + 3],
          ) <=
          reach) {
        near.add(b);
        break;
      }
    }
  }
  final weights = autoWeights(
    points,
    segments,
    only: near,
    triangles: mesh.triangles,
  );
  return part.copyWith(
    kind: Attachment2DKind.mesh,
    vertices: const [],
    weights: holdsOf2D(file, world, points, weights),
    uvs: [
      for (var i = 0; i < mesh.points.length; i++)
        mesh.points[i] / (i.isEven ? (sw > 0 ? sw : 1) : (sh > 0 ? sh : 1)),
    ],
    triangles: mesh.triangles,
    hull: mesh.hull,
  );
}

/// A bendable [part] (slot [slotIndex]'s) after a weight brush dab at
/// ([x], [y]) in the skeleton's setup pose, painting [bone] (see
/// `paintWeights`).
Attachment2D paintPart2D(
  Skeleton2DFile file,
  Attachment2D part, {
  required double x,
  required double y,
  required double radius,
  required String bone,
  WeightBrush mode = WeightBrush.add,
  double strength = 0.5,
  double value = 1,
  Set<String> locked = const {},
}) {
  final bones = boneIndices2D(file);
  final painted = bones[bone];
  if (!part.isWeighted || painted == null) return part;
  final world = setupWorldOf2D(file);
  final points = meshPoints2D(part, world, bones);
  final weights = [
    for (final point in part.weights)
      [
        for (final w in point)
          if (bones[w.bone] case final b?) MeshWeight2D(b, w.weight),
      ],
  ];
  final next = paintWeights(
    weights,
    points,
    x: x,
    y: y,
    radius: radius,
    bone: painted,
    mode: mode,
    strength: strength,
    value: value,
    locked: {for (final l in locked) ?bones[l]},
    triangles: part.triangles,
  );
  return part.copyWith(weights: holdsOf2D(file, world, points, next));
}
