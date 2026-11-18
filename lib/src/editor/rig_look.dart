import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';

/// Rig Studio's body text.
TextStyle get rigBodyStyle =>
    TextStyle(fontSize: 11.5, color: EditorTheme.textPrimary);

/// Rig Studio's small labels.
TextStyle get rigLabelStyle => TextStyle(
  fontSize: 10.5,
  color: EditorTheme.textSecondary,
  fontWeight: FontWeight.w500,
);

/// Rig Studio's muted hints.
TextStyle get rigHintStyle =>
    TextStyle(fontSize: 10.5, color: EditorTheme.textMuted);

/// A humanoid bone's name for a person: `leftUpperArm` → `Left upper arm`.
String humanoidLabel(HumanoidBone bone) => _words(bone.key);

/// A body part's name for a person: `leftArm` → `Left arm`.
String bodyPartLabel(HumanoidBodyPart part) => _words(part.name);

String _words(String camel) {
  final spaced = camel.replaceAllMapped(
    RegExp('([a-z])([A-Z])'),
    (m) => '${m[1]} ${m[2]!.toLowerCase()}',
  );
  return spaced[0].toUpperCase() + spaced.substring(1);
}

/// [value] of a weight's colour: grey at 0, the accent at 1.
Color weightColor(double value) => Color.lerp(
  EditorTheme.textMuted.withValues(alpha: 0.6),
  EditorTheme.accent,
  value.clamp(0.0, 1.0),
)!;

/// A label over [child], for a panel's rows.
Widget rigLabelled(String label, Widget child, {String? tooltip}) => Padding(
  padding: const EdgeInsets.only(bottom: 6),
  child: Row(
    children: [
      SizedBox(
        width: 92,
        child: Tooltip(
          message: tooltip ?? '',
          child: Text(label, style: rigLabelStyle),
        ),
      ),
      Expanded(child: child),
    ],
  ),
);

/// A small dropdown of [options], showing [label] of each: the editor's own
/// ([EditorDropdown]), whose list is built only when it opens, with a
/// search box once the list is long (a model's bones).
///
/// A Material dropdown built every option of every one of them on each
/// build, to size itself: a rig window with a row a humanoid bone, each
/// listing the model's fifty bones, built thousands of them on a click.
class RigChoice<T> extends StatelessWidget {
  /// A choice of [value] among [options].
  const RigChoice({
    super.key,
    required this.value,
    required this.options,
    required this.label,
    required this.onChanged,
    this.tooltip,
    this.color,
  });

  /// What is chosen.
  final T value;

  /// What can be.
  final List<T> options;

  /// Each option's text.
  final String Function(T value) label;

  /// Told the new choice.
  final ValueChanged<T> onChanged;

  /// Said when the pointer rests on it.
  final String? tooltip;

  /// The text's colour; the theme's when null.
  final Color? color;

  /// Past this many options the list opens with a search box.
  static const int searchFrom = 12;

  @override
  Widget build(BuildContext context) => EditorDropdown<T>(
    value: options.contains(value) ? value : null,
    options: [
      for (final o in options) EditorDropdownOption(value: o, label: label(o)),
    ],
    onChanged: onChanged,
    height: 24,
    fontSize: 11.5,
    searchable: options.length > searchFrom,
    tooltip: tooltip,
    textColor: color,
  );
}
