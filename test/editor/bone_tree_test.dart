// The bone tree following a pick through a listenable: a pick builds the
// row picked now and the one picked before, not every row; the picked row
// is the one lit.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_editor_core/kit.dart' show EditorTheme;
import 'package:just_graphics_engine/testing.dart' show mannequinGlb;
import 'package:just_rig_editor/just_rig_editor.dart';

void main() {
  testWidgets('a pick builds the two rows it changes', (tester) async {
    final skeleton = (await tester.runAsync(
      () => ModelSkeleton.fromBytes('mannequin.glb', mannequinGlb()),
    ))!;
    final picked = ValueNotifier<String?>(null);
    addTearDown(picked.dispose);
    var built = 0;
    tester.view
      ..physicalSize = const Size(300, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoneTree(
            skeleton: skeleton,
            selection: picked,
            onSelect: (name) => picked.value = name,
            badgeOf: (_) {
              built++;
              return null;
            },
          ),
        ),
      ),
    );
    expect(built, greaterThan(10), reason: 'every row, the first time');

    built = 0;
    await tester.tap(find.text('upper_arm.L'));
    await tester.pump();
    expect(picked.value, 'upper_arm.L');
    expect(built, 1, reason: 'only the row picked');

    built = 0;
    picked.value = 'thigh.R';
    await tester.pump();
    expect(built, 2, reason: 'the row picked before and the one now');

    final lit = tester.widget<Container>(
      find
          .ancestor(of: find.text('thigh.R'), matching: find.byType(Container))
          .first,
    );
    expect(lit.color, EditorTheme.selectionBg);
  });
}
