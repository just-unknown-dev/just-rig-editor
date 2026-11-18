// Rig Studio reads the engine and the editor core through their public
// libraries only, so they can change their insides freely, and never
// imports the host editor, whose insides a plugin cannot reach. This walks
// every import the package's library reaches. (That every file under lib/
// is reached, or internal, is library_layout_test's.)

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _directive = RegExp(
  r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

/// Every file under lib/ reachable from [entry] by relative paths and
/// `package:just_rig_editor/` ones, plus every `package:` URI met on the
/// way.
(Set<String>, Set<String>) reachable(String entry) {
  final seen = <String>{};
  final packages = <String>{};
  void visit(File file) {
    final path = file.absolute.uri.normalizePath().toFilePath();
    if (!seen.add(path)) return;
    for (final m in _directive.allMatches(file.readAsStringSync())) {
      final uri = m.group(1)!;
      File? next;
      if (uri.startsWith('package:just_rig_editor/')) {
        next = File('lib/${uri.substring('package:just_rig_editor/'.length)}');
      } else if (uri.startsWith('package:')) {
        packages.add(uri);
      } else if (!uri.contains(':')) {
        next = File.fromUri(file.absolute.uri.resolve(uri));
      }
      if (next != null && next.existsSync()) visit(next);
    }
  }

  visit(File(entry));
  return (seen, packages);
}

void main() {
  final (_, packages) = reachable('lib/just_rig_editor.dart');

  for (final name in ['just_game_engine', 'just_editor_core']) {
    test('$name is read through its public libraries only', () {
      final used = packages.where((p) => p.startsWith('package:$name/'));
      expect(used, isNotEmpty);
      expect(used.where((p) => p.contains('/src/')), isEmpty);
      expect(used.where((p) => p.endsWith('/testing.dart')), isEmpty);
    });
  }

  test('the host editor is never imported', () {
    expect(
      packages.where((p) => p.startsWith('package:just_game_engine_editor/')),
      isEmpty,
    );
  });
}
