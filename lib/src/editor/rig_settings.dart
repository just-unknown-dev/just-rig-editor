import 'package:flutter/material.dart';
import 'package:just_editor_core/just_editor_core.dart';

import 'rig_look.dart';

/// Rig Studio's preferences, kept with the editor's ([EditorPrefs]): the
/// 3-D views' background and ground grid, and how wide each window's side
/// panels were dragged.
abstract final class RigStudioPrefs {
  /// The 3-D views' background when nothing has been chosen: the backdrop
  /// every preview window has ([PreviewLook.backdrop]), a light black.
  static const Color defaultBackground = PreviewLook.backdrop;

  /// The 3-D views' background colour.
  static final SettingPref<int> background = SettingPref.integer(
    'rig_editor.background',
    defaultBackground.toARGB32(),
  );

  /// Whether the 3-D views draw the ground's grid.
  static final SettingPref<bool> grid = SettingPref.boolean(
    'rig_editor.grid',
    true,
  );

  /// The width a side panel called [id] was last dragged to; [width] until
  /// it has been.
  static SettingPref<double> panelWidth(String id, double width) =>
      SettingPref.decimal('rig_editor.panel.$id', width);
}

/// Hands Rig Studio's windows the editor's preferences: the module puts
/// one round each window it opens. A window with none (a test's) uses the
/// defaults and keeps nothing.
class RigStudioScope extends InheritedWidget {
  /// [prefs] for [child].
  const RigStudioScope({super.key, required this.prefs, required super.child});

  /// The editor's preferences.
  final EditorPrefs prefs;

  /// The preferences round [context], or null.
  static EditorPrefs? prefsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RigStudioScope>()?.prefs;

  @override
  bool updateShouldNotify(RigStudioScope old) => !identical(old.prefs, prefs);
}

/// Builds a 3-D view's look ([builder]: its background and whether the
/// ground's grid shows) from the settings, again whenever they change.
class RigViewLook extends StatelessWidget {
  /// A look for [builder].
  const RigViewLook({super.key, required this.builder});

  /// Builds the view with the background and the grid's setting.
  final Widget Function(BuildContext context, Color background, bool grid)
  builder;

  @override
  Widget build(BuildContext context) {
    final prefs = RigStudioScope.prefsOf(context);
    if (prefs == null) {
      return builder(context, RigStudioPrefs.defaultBackground, true);
    }
    return ListenableBuilder(
      listenable: Listenable.merge([
        prefs.watch(RigStudioPrefs.background),
        prefs.watch(RigStudioPrefs.grid),
      ]),
      builder: (context, _) => builder(
        context,
        Color(prefs.get(RigStudioPrefs.background)),
        prefs.get(RigStudioPrefs.grid),
      ),
    );
  }
}

/// Rig Studio's page in the editor's settings: the 3-D views' background
/// and ground grid.
class RigSettingsPage extends StatelessWidget {
  /// The page, changing [prefs].
  const RigSettingsPage({super.key, required this.prefs});

  /// The editor's preferences.
  final EditorPrefs prefs;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      prefs.watch(RigStudioPrefs.background),
      prefs.watch(RigStudioPrefs.grid),
    ]),
    builder: (context, _) {
      final background = Color(prefs.get(RigStudioPrefs.background));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              SizedBox(
                width: 150,
                child: Text('3-D view background', style: rigLabelStyle),
              ),
              SizedBox(
                width: 140,
                child: MiniColorField(
                  color: background,
                  title: 'Rig Studio background',
                  onChanged: (c) =>
                      prefs.set(RigStudioPrefs.background, c.toARGB32()),
                ),
              ),
              const SizedBox(width: 8),
              EditorIconButton(
                icon: Icons.restart_alt_rounded,
                tooltip: 'Back to the preview backdrop',
                onTap: background == RigStudioPrefs.defaultBackground
                    ? null
                    : () => prefs.set(
                        RigStudioPrefs.background,
                        RigStudioPrefs.defaultBackground.toARGB32(),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // The words switch it too.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () =>
                prefs.set(RigStudioPrefs.grid, !prefs.get(RigStudioPrefs.grid)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                EditorToggle(
                  value: prefs.get(RigStudioPrefs.grid),
                  label: 'Ground grid',
                  onChanged: (v) => prefs.set(RigStudioPrefs.grid, v),
                ),
                const SizedBox(width: 6),
                Text('Ground grid under the model', style: rigLabelStyle),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'The rig, bone mask and retarget windows draw their models on '
            'this background, the ground under them gridded. Drag the edge '
            'of a window\'s side panel to size it; each keeps its width.',
            style: rigHintStyle,
          ),
        ],
      );
    },
  );
}

/// Which side of a window a [RigSidePanel] stands on.
enum RigPanelSide {
  /// The left: its handle on its right edge.
  left,

  /// The right: its handle on its left edge.
  right,
}

/// A window's side panel, sized by dragging its inner edge: kept between
/// [min] and [max], and remembered under [id] in the editor's preferences
/// when there are some ([RigStudioScope]).
class RigSidePanel extends StatefulWidget {
  /// A panel [width] wide until dragged.
  const RigSidePanel({
    super.key,
    required this.id,
    required this.width,
    required this.child,
    this.side = RigPanelSide.left,
    this.min = 160,
    this.max = 640,
  });

  /// Names it among the windows' panels, for remembering its width.
  final String id;

  /// Its width until dragged.
  final double width;

  /// What it holds.
  final Widget child;

  /// Which side it stands on.
  final RigPanelSide side;

  /// The narrowest and widest it is dragged to.
  final double min, max;

  @override
  State<RigSidePanel> createState() => _RigSidePanelState();
}

class _RigSidePanelState extends State<RigSidePanel> {
  double? _width;

  SettingPref<double> get _pref =>
      RigStudioPrefs.panelWidth(widget.id, widget.width);

  double _widthNow(EditorPrefs? prefs) =>
      (_width ?? prefs?.get(_pref) ?? widget.width).clamp(
        widget.min,
        widget.max,
      );

  @override
  Widget build(BuildContext context) {
    final prefs = RigStudioScope.prefsOf(context);
    final width = _widthNow(prefs);
    final left = widget.side == RigPanelSide.left;
    final handle = MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => setState(
          () => _width = (_widthNow(prefs) + (left ? d.delta.dx : -d.delta.dx))
              .clamp(widget.min, widget.max),
        ),
        onHorizontalDragEnd: (_) {
          final w = _width;
          if (w != null) prefs?.set(_pref, w);
        },
        child: SizedBox(
          width: 5,
          child: Center(
            child: VerticalDivider(width: 1, color: EditorTheme.borderStrong),
          ),
        ),
      ),
    );
    final panel = SizedBox(width: width, child: widget.child);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: left ? [panel, handle] : [handle, panel],
    );
  }
}
