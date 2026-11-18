// Rig Studio's windows on a project with the mannequin: the rig window
// opens a model with its bones found, lists them, saves beside it; the
// mask window's figure toggles body parts and its rules show.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_graphics_engine/testing.dart' show morphFaceGlb;
import 'package:just_rig_editor/just_rig_editor.dart';

import '../support/temp_project.dart';

void main() {
  late TempProject project;

  /// Lets files be read (and models parsed in an isolate) until [done]
  /// says so, for at most a few seconds.
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
    }
    await tester.pump();
  }

  void bigView(WidgetTester tester) {
    tester.view
      ..physicalSize = const Size(1500, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('the rig window: bones found, listed, saved beside the model', (
    tester,
  ) async {
    await tester.runAsync(() async => project = await TempProject.create());
    bigView(tester);
    final key = GlobalKey<RigEditorState>();
    final saved = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RigEditor(
            key: key,
            path: TempProject.mannequinPath,
            root: project.root,
            onSaved: saved.add,
          ),
        ),
      ),
    );
    await settle(
      tester,
      () => key.currentState?.session?.skeleton.value != null,
    );
    final s = key.currentState!.session!;
    expect(s.skeleton.value, isNotNull);
    expect(find.text('upper_arm.L'), findsWidgets);
    expect(find.text('Left upper arm'), findsWidgets, reason: 'its badge');
    expect(find.text('Find bones'), findsOneWidget);
    await tester.tap(find.text('upper_arm.L').first);
    await tester.pump();
    expect(s.selected.value, 'upper_arm.L');
    // Its chains: one added from the picked bone.
    await tester.tap(find.text('Chains'));
    await tester.pump();
    expect(find.text('No chains yet.'), findsOneWidget);
    await tester.tap(find.text('Add chain'));
    await tester.pump();
    expect(s.rig.value.chains.single.end, 'hand.L');
    expect(find.text('IK on its end'), findsWidgets);
    await tester.runAsync(() => key.currentState!.save());
    await tester.pump();
    expect(saved, ['${TempProject.mannequinPath}.rig.json']);
    expect(
      project.file('${TempProject.mannequinPath}.rig.json').existsSync(),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => project.dispose());
  });

  testWidgets('the rig window\'s faces: an expression, a slider a shape', (
    tester,
  ) async {
    await tester.runAsync(() async {
      project = await TempProject.create();
      await project.file('assets/models/face.glb').writeAsBytes(morphFaceGlb());
    });
    bigView(tester);
    final key = GlobalKey<RigEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RigEditor(
            key: key,
            path: 'assets/models/face.glb',
            root: project.root,
          ),
        ),
      ),
    );
    await settle(
      tester,
      () => key.currentState?.session?.skeleton.value != null,
    );
    final s = key.currentState!.session!;
    await tester.tap(find.text('Expressions'));
    await tester.pump();
    await tester.tap(find.text('Add expression'));
    await tester.pump();
    expect(s.expression.value, 'expression');
    expect(find.text('SHAPES IN EXPRESSION'), findsOneWidget);
    expect(find.text('blinkR'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => project.dispose());
  });

  testWidgets('the 2-D skeleton window: a bone added, a clip keyed', (
    tester,
  ) async {
    await tester.runAsync(() async => project = await TempProject.create());
    bigView(tester);
    final key = GlobalKey<Skeleton2DEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Skeleton2DEditor(
            key: key,
            path: 'assets/skeletons/goblin.skeleton2d.json',
            root: project.root,
          ),
        ),
      ),
    );
    await settle(tester, () => key.currentState?.session != null);
    final s = key.currentState!.session!;
    expect(find.text('root'), findsWidgets);
    s.selected.value = 'root';
    await tester.pump();
    await tester.tap(find.byTooltip('Add a bone under the picked one'));
    await tester.pump();
    expect(s.file.value.bones.map((b) => b.name), ['root', 'bone']);
    expect(find.text('BONE'), findsOneWidget, reason: 'its inspector');
    await tester.tap(find.text('Animate'));
    await tester.pump();
    await tester.tap(find.byTooltip('Add a clip'));
    await tester.pump();
    await tester.tap(find.text('Key'));
    await tester.pump();
    expect(s.file.value.clips['clip']!.bones['bone'], isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => project.dispose());
  });

  testWidgets('the mask window: a body part clicked on the figure', (
    tester,
  ) async {
    await tester.runAsync(() async => project = await TempProject.create());
    bigView(tester);
    final key = GlobalKey<BoneMaskEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoneMaskEditor(key: key, root: project.root),
        ),
      ),
    );
    await settle(
      tester,
      () => key.currentState?.session?.skeleton.value != null,
    );
    final s = key.currentState!.session!;
    expect(s.previewModel.value, TempProject.mannequinPath);
    expect(find.text('RULES (LATER ONES WIN)'), findsOneWidget);
    expect(find.text('Left arm'), findsOneWidget, reason: 'a rule');
    final figure = find.byType(BodySilhouette);
    final origin = tester.getTopLeft(figure);
    // The right leg: on the viewer's left, low down.
    await tester.tapAt(origin + const Offset(50, 150));
    await tester.pump();
    expect(s.hasPart(HumanoidBodyPart.rightLeg), isTrue);
    expect(s.weightOf('thigh.R'), 1);
    expect(s.mask.value.entries.last.group, 'rightLeg');
    // Again: taken out.
    await tester.tapAt(origin + const Offset(50, 150));
    await tester.pump();
    expect(s.hasPart(HumanoidBodyPart.rightLeg), isFalse);
    // A rule taken away by its button.
    await tester.tap(find.byTooltip('Take this rule away').first);
    await tester.pump();
    expect(s.hasPart(HumanoidBodyPart.body), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => project.dispose());
  });

  testWidgets('the retarget window: clips listed, one picked, exported', (
    tester,
  ) async {
    await tester.runAsync(() async {
      project = await TempProject.create();
      await project
          .file('assets/models/twin.glb')
          .writeAsBytes(
            await project.file(TempProject.mannequinPath).readAsBytes(),
          );
    });
    bigView(tester);
    final key = GlobalKey<RetargetEditorState>();
    final saved = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RetargetEditor(
            key: key,
            sourcePath: TempProject.mannequinPath,
            root: project.root,
            onSaved: saved.add,
          ),
        ),
      ),
    );
    await settle(
      tester,
      () => key.currentState?.session.targetModel.value != null,
    );
    final s = key.currentState!.session;
    expect(s.target.value, 'assets/models/twin.glb');
    expect(find.text('walk'), findsOneWidget);
    await tester.tap(find.text('idle'));
    await tester.pump();
    expect(s.clip.value, 'idle');
    expect(find.textContaining('#idle'), findsOneWidget);
    await tester.runAsync(() => key.currentState!.export());
    await tester.pump();
    expect(saved, ['assets/models/twin_from_mannequin.anims.glb']);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => project.dispose());
  });
}
