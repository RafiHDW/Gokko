import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../theme/app_colors.dart';
import 'glaze_popup_menu.dart';

/// The last press, for the menus it opens; null after a key press.
({Offset position, bool secondary})? _lastPress;

/// Remembers where the pointer last went down, so that any
/// `GlazeBottomSheet.show` caller can open as a desktop menu at what was
/// pressed, without passing it along. Mount once, above the app.
class PointerPositionTracker extends StatefulWidget {
  final Widget child;

  const PointerPositionTracker({super.key, required this.child});

  @override
  State<PointerPositionTracker> createState() => _PointerPositionTrackerState();
}

class _PointerPositionTrackerState extends State<PointerPositionTracker> {
  static final _activators = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };

  /// A menu opened with the keyboard belongs to the focused control, not to
  /// wherever the mouse was left.
  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && _activators.contains(event.logicalKey)) {
      _lastPress = null;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (e) => _lastPress = (
      position: e.position,
      secondary: e.buttons & kSecondaryButton != 0,
    ),
    child: widget.child,
  );
}

/// A second action at the end of a menu row: the mark of the chosen option, or
/// "edit" beside the item it belongs to.
class DesktopPopupAction {
  final IconData icon;
  final String? label;
  final Color? color;
  final VoidCallback onTap;

  const DesktopPopupAction({
    required this.icon,
    this.label,
    this.color,
    required this.onTap,
  });
}

/// One row of a desktop menu.
class DesktopPopupEntry {
  final String label;
  final IconData? icon;

  /// Arbitrary leading widget, shown instead of [icon].
  final Widget? iconWidget;
  final Color? iconColor;
  final String? hint;
  final bool isDestructive;
  final VoidCallback onTap;
  final List<DesktopPopupAction> actions;

  const DesktopPopupEntry({
    required this.label,
    required this.onTap,
    this.icon,
    this.iconWidget,
    this.iconColor,
    this.hint,
    this.isDestructive = false,
    this.actions = const [],
  });
}

/// Opens [entries] as a menu instead of a bottom sheet: on a desktop window a
/// sheet for "Rename / Delete" is a band across the whole screen.
///
/// It hangs under the button that was pressed, like the chat's own menu, or
/// starts at the pointer after a right click and for anything larger than a
/// button. It is the same menu either way (see [showGlazePopupMenu]).
Future<T?> showDesktopPopup<T>(
  BuildContext context, {
  String? title,
  required List<DesktopPopupEntry> entries,
}) {
  final (anchor, fromStart) = _anchor(context);
  final byKeyboard = _lastPress == null;
  return showGlazePopupMenu<T>(
    context: context,
    anchor: anchor,
    fromStart: fromStart,
    items: [
      if (title != null && title.isNotEmpty) _PopupTitle<T>(title),
      for (final (index, entry) in entries.indexed)
        _PopupRow<T>(entry: entry, autofocus: byKeyboard && index == 0),
    ],
  );
}

/// Anything taller is a row or a card, where a menu belongs at the pointer.
const double _maxButtonHeight = 64;

/// Anything wider is a row of a form, whose menu starts where it was pressed.
const double _maxButtonWidth = 304;

/// What the menu that is open now hangs from: one that opens from its rows
/// takes its place.
(Rect, bool)? _openAnchor;

(Rect, bool) _anchor(BuildContext context) {
  final overlay =
      Navigator.of(
            context,
            rootNavigator: true,
          ).overlay?.context.findRenderObject()
          as RenderBox?;
  Rect local(Rect global) => overlay == null
      ? global
      : Rect.fromPoints(
          overlay.globalToLocal(global.topLeft),
          overlay.globalToLocal(global.bottomRight),
        );

  final press = _lastPress;
  if (press == null) {
    final focused = FocusManager.instance.primaryFocus;
    if (focused?.context != null && focused is! FocusScopeNode) {
      return _openAnchor = (local(focused!.rect), false);
    }
    final size = MediaQuery.sizeOf(context);
    return _openAnchor = (size.center(Offset.zero) & Size.zero, true);
  }

  final point = (local(press.position & Size.zero), true);
  if (press.secondary) return _openAnchor = point;

  final hit = HitTestResult();
  WidgetsBinding.instance.hitTestInView(
    hit,
    press.position,
    View.of(context).viewId,
  );
  for (final target in hit.path.map((entry) => entry.target)) {
    if (target is RenderMetaData && target.metaData == _menuRowMark) {
      return _openAnchor ?? point;
    }
    if (target is! RenderBox || !_takesTap(target)) continue;
    final box = target.localToGlobal(Offset.zero) & target.size;
    if (box.height > _maxButtonHeight) break;
    final button = local(box);
    return _openAnchor = button.width <= _maxButtonWidth
        ? (button, false)
        : (
            Rect.fromLTRB(
              point.$1.left,
              button.top,
              point.$1.left,
              button.bottom,
            ),
            true,
          );
  }
  return _openAnchor = point;
}

bool _takesTap(RenderBox box) => switch (box) {
  RenderSemanticsGestureHandler(:final onTap) => onTap != null,
  RenderSemanticsAnnotations(:final properties) => properties.onTap != null,
  _ => false,
};

const _menuRowMark = #desktopPopupRow;

class _PopupTitle<T> extends PopupMenuEntry<T> {
  const _PopupTitle(this.title);

  final String title;

  @override
  double get height => 32;

  @override
  bool represents(T? value) => false;

  @override
  State<_PopupTitle<T>> createState() => _PopupTitleState<T>();
}

class _PopupTitleState<T> extends State<_PopupTitle<T>> {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
    child: Text(
      widget.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: context.cs.onSurfaceVariant,
      ),
    ),
  );
}

class _PopupRow<T> extends PopupMenuEntry<T> {
  const _PopupRow({required this.entry, required this.autofocus});

  final DesktopPopupEntry entry;
  final bool autofocus;

  @override
  double get height => 44;

  @override
  bool represents(T? value) => false;

  @override
  State<_PopupRow<T>> createState() => _PopupRowState<T>();
}

class _PopupRowState<T> extends State<_PopupRow<T>> {
  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final entry = widget.entry;
    final color = entry.isDestructive ? cs.error : cs.onSurface;
    final hint = entry.hint;
    return MetaData(
      metaData: _menuRowMark,
      child: Semantics(
        button: true,
        child: InkWell(
          autofocus: widget.autofocus,
          mouseCursor: SystemMouseCursors.click,
          onTap: () => runFromGlazePopupMenu(context, entry.onTap),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.height),
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: 16,
                end: entry.actions.isEmpty ? 16 : 6,
                top: 6,
                bottom: 6,
              ),
              child: Row(
                children: [
                  if (entry.iconWidget case final icon?) ...[
                    SizedBox.square(dimension: 20, child: Center(child: icon)),
                    const SizedBox(width: 14),
                  ] else if (entry.icon case final icon?) ...[
                    Icon(
                      icon,
                      size: 20,
                      color:
                          entry.iconColor ??
                          (entry.isDestructive ? color : cs.onSurfaceVariant),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          entry.label,
                          style: TextStyle(fontSize: 15, color: color),
                        ),
                        if (hint != null && hint.isNotEmpty)
                          Text(
                            hint,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (final action in entry.actions)
                    IconButton(
                      tooltip: action.label,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      iconSize: 20,
                      color: action.color ?? cs.onSurfaceVariant,
                      icon: Icon(action.icon, semanticLabel: action.label),
                      onPressed: () =>
                          runFromGlazePopupMenu(context, action.onTap),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
