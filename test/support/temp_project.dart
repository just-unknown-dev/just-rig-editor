import 'dart:io';

import 'package:just_graphics_engine/testing.dart';

/// A project folder in the system's temp folder, with the CC0 mannequin at
/// [mannequinPath]: deleted when [dispose]d.
final class TempProject {
  TempProject._(this.root);

  /// The mannequin model, project-relative.
  static const String mannequinPath = 'assets/models/mannequin.glb';

  /// Makes one.
  static Future<TempProject> create() async {
    final dir = await Directory.systemTemp.createTemp('rig_studio_test');
    final root = dir.path.replaceAll('\\', '/');
    final model = File('$root/$mannequinPath');
    await model.create(recursive: true);
    await model.writeAsBytes(mannequinGlb());
    return TempProject._(root);
  }

  /// Its folder: absolute, forward slashes.
  final String root;

  /// The file at [path] (project-relative).
  File file(String path) => File('$root/$path');

  /// Deletes it.
  Future<void> dispose() async {
    try {
      await Directory(root).delete(recursive: true);
    } on FileSystemException {
      // A file still held open on Windows: the system cleans temp up.
    }
  }
}
