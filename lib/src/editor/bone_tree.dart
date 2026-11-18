import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';

import '../session/session.dart';
import 'rig_look.dart';

/// A model's bones as a tree: folded and opened by their arrows, found by
/// a search, picked by a click. Each row can carry a [badgeOf] (the
/// humanoid bone it is) and a [trailing] widget (a weight).
class BoneTree extends StatefulWidget {
  /// The bones of [skeleton].
  const BoneTree({
    super.key,
    required this.skeleton,
    this.selected,
    this.selection,
    this.onSelect,
    this.badgeOf,
    this.colorOf,
    this.trailing,
  });

  /// Whose bones.
  final ModelSkeleton skeleton;

  /// The bone picked, by name.
  final String? selected;

  /// The bone picked, followed: given, a pick rebuilds the two rows it
  /// changes rather than the whole tree, which need not be built again
  /// for it. Wins over [selected].
  final ValueListenable<String?>? selection;

  /// Told the name of a bone clicked.
  final ValueChanged<String>? onSelect;

  /// A short word after a bone's name — the humanoid bone it is — or null.
  final String? Function(int node)? badgeOf;

  /// A bone's dot colour; the plain one when null.
  final Color? Function(int node)? colorOf;

  /// A widget at a bone's row's end, or null.
  final Widget? Function(int node)? trailing;

  @override
  State<BoneTree> createState() => _BoneTreeState();
}

class _BoneTreeState extends State<BoneTree> {
  final Set<int> _folded = {};
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final s = widget.skeleton;
    final t = s.topology;
    final listed = s.listed;
    final top = listed.isEmpty
        ? 0
        : listed.map((n) => t.depths[n]).reduce((a, b) => a < b ? a : b);
    final filter = _filter.toLowerCase();
    final rows = <int>[];
    for (final n in listed) {
      if (filter.isNotEmpty) {
        if (s.nameOf(n).toLowerCase().contains(filter)) rows.add(n);
        continue;
      }
      var hidden = false;
      for (var p = t.parents[n]; p >= 0; p = t.parents[p]) {
        if (_folded.contains(p)) {
          hidden = true;
          break;
        }
      }
      if (!hidden) rows.add(n);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(6),
          child: EditorSearchField(
            hint: 'Find a bone',
            width: double.infinity,
            onChanged: (v) => setState(() => _filter = v),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemExtent: 24,
            itemBuilder: (context, i) {
              final n = rows[i];
              final name = s.nameOf(n);
              final selection = widget.selection;
              if (selection == null) {
                return _row(n, name, name == widget.selected, filter, top);
              }
              return _PickedRow(
                selection: selection,
                name: name,
                builder: (on) => _row(n, name, on, filter, top),
              );
            },
          ),
        ),
      ],
    );
  }

  late final Set<int> _hasChildren = _parentsOf(widget.skeleton);

  static Set<int> _parentsOf(ModelSkeleton s) => {
    for (final n in s.listed)
      if (s.topology.parents[n] >= 0) s.topology.parents[n],
  };

  @override
  void didUpdateWidget(BoneTree old) {
    super.didUpdateWidget(old);
    if (!identical(old.skeleton, widget.skeleton)) {
      _hasChildren
        ..clear()
        ..addAll(_parentsOf(widget.skeleton));
    }
  }

  /// Bone [n]'s row, called [name]; [on] when it is the one picked.
  Widget _row(int n, String name, bool on, String filter, int top) {
    final s = widget.skeleton;
    final t = s.topology;
    final hasChildren = _hasChildren;
    final depth = filter.isEmpty ? t.depths[n] - top : 0;
    final folds = filter.isEmpty && hasChildren.contains(n);
    final badge = widget.badgeOf?.call(n);
    final trailing = widget.trailing?.call(n);
    return InkWell(
      onTap: () => widget.onSelect?.call(name),
      child: Container(
        color: on ? EditorTheme.selectionBg : null,
        padding: EdgeInsets.only(left: 4.0 + depth * 12, right: 6),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              child: folds
                  ? InkWell(
                      onTap: () => setState(() {
                        if (!_folded.remove(n)) _folded.add(n);
                      }),
                      child: Icon(
                        _folded.contains(n)
                            ? Icons.chevron_right
                            : Icons.expand_more,
                        size: 14,
                        color: EditorTheme.textMuted,
                      ),
                    )
                  : null,
            ),
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: s.isBone(n)
                    ? (widget.colorOf?.call(n) ?? EditorTheme.textSecondary)
                    : Colors.transparent,
                border: s.isBone(n)
                    ? null
                    : Border.all(color: EditorTheme.textMuted),
              ),
            ),
            Expanded(
              child: Text(
                name,
                overflow: TextOverflow.ellipsis,
                style: rigBodyStyle.copyWith(
                  color: s.isBone(n)
                      ? EditorTheme.textPrimary
                      : EditorTheme.textMuted,
                  fontWeight: on ? FontWeight.w600 : null,
                ),
              ),
            ),
            if (badge != null)
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    badge,
                    overflow: TextOverflow.ellipsis,
                    style: rigHintStyle.copyWith(color: EditorTheme.accent),
                  ),
                ),
              ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// A row that follows the pick on its own: built again when it becomes the
/// picked bone or stops being it, and left alone for any other pick.
class _PickedRow extends StatefulWidget {
  const _PickedRow({
    required this.selection,
    required this.name,
    required this.builder,
  });

  final ValueListenable<String?> selection;
  final String name;
  final Widget Function(bool on) builder;

  @override
  State<_PickedRow> createState() => _PickedRowState();
}

class _PickedRowState extends State<_PickedRow> {
  late bool _on = widget.selection.value == widget.name;

  @override
  void initState() {
    super.initState();
    widget.selection.addListener(_changed);
  }

  @override
  void didUpdateWidget(_PickedRow old) {
    super.didUpdateWidget(old);
    if (!identical(old.selection, widget.selection)) {
      old.selection.removeListener(_changed);
      widget.selection.addListener(_changed);
    }
    // The list reuses rows by place: this may be another bone's now.
    _on = widget.selection.value == widget.name;
  }

  @override
  void dispose() {
    widget.selection.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final on = widget.selection.value == widget.name;
    if (on == _on || !mounted) return;
    setState(() => _on = on);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_on);
}
