// Rig Studio's settings: a side panel sized by dragging its edge and
// keeping its width; the settings page's grid switch and background reset;
// and a 3-D view's look following both.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_rig_editor/just_rig_editor.dart';

/// The editor's settings store, in memory.
class _MemoryStore extends OverlaySettingsStore {
  _MemoryStore() : super(Completer<Never>().future);

  final Map<String, String> values = {};

  @override
  Future<OverlayUiSettings> loadSettings() async =>
      const OverlayUiSettings.defaults();
  @override
  Future<void> saveSettings(OverlayUiSettings settings) async {}
  @override
  Future<Map<String, String>> readAll() async => Map.of(values);
  @override
  Future<void> writeRaw(String key, String value) async => values[key] = value;
}

void main() {
  late EditorPrefs prefs;
  setUp(() => prefs = EditorPrefs(store: _MemoryStore()));
  tearDown(() => prefs.dispose());

  Widget scoped(Widget child) => MaterialApp(
    home: Scaffold(
      body: RigStudioScope(prefs: prefs, child: child),
    ),
  );

  testWidgets('a side panel is sized by its edge, and keeps the width', (
    tester,
  ) async {
    Widget panel() => scoped(
      Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RigSidePanel(
            id: 'test',
            width: 200,
            child: const ColoredBox(key: Key('panel'), color: Colors.red),
          ),
          const Expanded(child: SizedBox()),
        ],
      ),
    );
    await tester.pumpWidget(panel());
    final box = find.byKey(const Key('panel'));
    expect(tester.getSize(box).width, 200);
    // The edge: just right of the panel.
    await tester.dragFrom(
      tester.getTopRight(box) + const Offset(2, 50),
      const Offset(60, 0),
    );
    await tester.pump();
    expect(tester.getSize(box).width, closeTo(260, 1));
    expect(
      prefs.get(RigStudioPrefs.panelWidth('test', 200)),
      closeTo(260, 1),
      reason: 'kept',
    );
    // Opened again: as wide as it was left.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(panel());
    expect(tester.getSize(box).width, closeTo(260, 1));
    // Never narrower than its least.
    await tester.dragFrom(
      tester.getTopRight(box) + const Offset(2, 50),
      const Offset(-400, 0),
    );
    await tester.pump();
    expect(tester.getSize(box).width, 160);
  });

  testWidgets('the settings page switches the grid and resets the '
      'background; a view follows them', (tester) async {
    final seen = <(Color, bool)>[];
    await tester.pumpWidget(
      scoped(
        Column(
          children: [
            RigSettingsPage(prefs: prefs),
            RigViewLook(
              builder: (context, background, grid) {
                seen.add((background, grid));
                return const SizedBox();
              },
            ),
          ],
        ),
      ),
    );
    expect(seen.last, (RigStudioPrefs.defaultBackground, true));
    expect(
      tester
          .widget<EditorIconButton>(
            find.widgetWithIcon(EditorIconButton, Icons.restart_alt_rounded),
          )
          .onTap,
      isNull,
      reason: 'already the default',
    );

    await tester.tap(find.text('Ground grid under the model'));
    await tester.pump();
    expect(prefs.get(RigStudioPrefs.grid), isFalse);
    expect(seen.last.$2, isFalse, reason: 'the view follows');

    await prefs.set(RigStudioPrefs.background, 0xFF404040);
    await tester.pump();
    expect(seen.last.$1, const Color(0xFF404040));
    await tester.tap(
      find.widgetWithIcon(EditorIconButton, Icons.restart_alt_rounded),
    );
    await tester.pump();
    expect(
      prefs.get(RigStudioPrefs.background),
      RigStudioPrefs.defaultBackground.toARGB32(),
    );
  });
}
