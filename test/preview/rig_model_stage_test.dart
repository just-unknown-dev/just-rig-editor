// Rig Studio's 3-D stage on a device that only records: the model loads
// and is drawn frame after frame with its bones over it, and nothing asks
// for a repaint while a frame paints (the error that, thrown every frame,
// froze the editor when a rig window opened). Once still it stops drawing,
// and a turn of the view draws it again.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart'
    show NullGpuDevice, Renderer3D, rendererNullShaders;
import 'package:just_rig_editor/just_rig_editor.dart';

import '../support/temp_project.dart';

int _presents(NullGpuDevice device) =>
    device.log.where((e) => e == 'submit+present').length;

void main() {
  testWidgets('the model drawn every frame, no repaint asked mid-paint', (
    tester,
  ) async {
    late TempProject project;
    await tester.runAsync(() async => project = await TempProject.create());
    final device = NullGpuDevice(shaders: rendererNullShaders);
    final renderer = (await tester.runAsync(
      () => Renderer3D.tryCreate(device: device),
    ))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 400,
            child: RigModelStage(
              root: project.root,
              modelPath: TempProject.mannequinPath,
              renderer: renderer,
              selected: 'upper_arm.L',
            ),
          ),
        ),
      ),
    );
    // The model is read and uploaded in the background, then drawn.
    bool drawn() => device.log.any((e) => e.startsWith('drawIndexed'));
    for (var i = 0; i < 100 && !drawn(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(drawn(), isTrue, reason: 'the model is drawn');
    final before = _presents(device);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.takeException(), isNull);
    expect(_presents(device), greaterThan(before), reason: 'drawn each frame');

    // Still: no longer drawn every frame.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 16));
    final still = _presents(device);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_presents(device), still, reason: 'nothing changed, nothing drawn');

    // Framed again from its corner button: drawn again.
    expect(find.byTooltip('Frame the model'), findsOneWidget);
    await tester.tap(find.byTooltip('Frame the model'));
    await tester.pump(const Duration(milliseconds: 16));
    expect(_presents(device), greaterThan(still), reason: 'framed again');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 16));
    final framed = _presents(device);

    // Turned: drawn again.
    final stage = find.byType(RigModelStage);
    await tester.drag(stage, const Offset(40, 0));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_presents(device), greaterThan(framed), reason: 'drawn as it turns');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => project.dispose());
  });
}
