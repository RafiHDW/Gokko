import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/surface_colors.dart';
import '../../../shared/widgets/content_width.dart';
import '../../../shared/widgets/menu_group.dart';

class SettingsContent extends StatelessWidget {
  const SettingsContent({super.key, required this.child, this.maxWidth = 900});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inputs = theme.inputDecorationTheme;
    const radius = BorderRadius.all(Radius.circular(10));
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: color),
    );

    return ContentWidth(
      maxWidth: maxWidth,
      child: Theme(
        data: theme.copyWith(
          inputDecorationTheme: inputs.copyWith(
            border: border(context.surfaces.hairlineBorder),
            enabledBorder: border(context.surfaces.hairlineBorder),
            focusedBorder: border(context.cs.primary),
            errorBorder: border(context.cs.error),
            focusedErrorBorder: border(context.cs.error),
          ),
        ),
        child: QuietMenuGroups(
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

typedef SettingsSection = ({String label, IconData icon, Widget child});

/// A fixed section index for desktop and a single, continuous list on phones.
class SettingsSections extends StatefulWidget {
  const SettingsSections({
    super.key,
    required this.sections,
    required this.padding,
    this.controller,
    this.leading,
  });

  final List<SettingsSection> sections;
  final EdgeInsets padding;
  final ScrollController? controller;

  /// Drawn above the first section and scrolls with it.
  final Widget? leading;

  @override
  State<SettingsSections> createState() => _SettingsSectionsState();
}

class _SettingsSectionsState extends State<SettingsSections> {
  final _keys = <String, GlobalKey>{};
  String? _active;
  GlobalKey? _scrollTarget;

  GlobalKey _keyFor(String label) => _keys.putIfAbsent(label, GlobalKey.new);

  Future<void> _showSection(SettingsSection section) async {
    final key = _keyFor(section.label);
    final target = key.currentContext;
    if (target == null) return;
    setState(() => _active = section.label);
    _scrollTarget = key;
    final scrollable = Scrollable.of(target);
    final render = target.findRenderObject()!;
    final offset =
        RenderAbstractViewport.of(render).getOffsetToReveal(render, 0).offset -
        widget.padding.top;
    if (MediaQuery.disableAnimationsOf(context)) {
      scrollable.position.jumpTo(
        offset.clamp(0.0, scrollable.position.maxScrollExtent),
      );
    } else {
      await scrollable.position.animateTo(
        offset.clamp(0.0, scrollable.position.maxScrollExtent),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
    if (_scrollTarget == key) _scrollTarget = null;
  }

  bool _updateSection(ScrollUpdateNotification notification) {
    if (notification.depth != 0 || _scrollTarget != null) return false;
    var active = widget.sections.first.label;
    for (final section in widget.sections) {
      final target = _keyFor(section.label).currentContext?.findRenderObject();
      if (target == null) continue;
      final viewport = RenderAbstractViewport.of(target);
      final offset = viewport.getOffsetToReveal(target, 0).offset;
      if (offset > notification.metrics.pixels + widget.padding.top + 24) break;
      active = section.label;
    }
    if (active != _active) setState(() => _active = active);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return SettingsContent(
      maxWidth: 1152,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Beside the Settings list a rail would be a third column of links.
          final showRail =
              isDesktopLayout(context) &&
              PaneContent.widthOf(context) == null &&
              constraints.maxWidth >= 600;
          final active =
              widget.sections.any((section) => section.label == _active)
              ? _active
              : widget.sections.first.label;
          return Row(
            children: [
              if (showRail)
                SizedBox(
                  width: 220,
                  child: ListView(
                    primary: false,
                    padding: EdgeInsets.fromLTRB(12, widget.padding.top, 12, 8),
                    children: [
                      for (final section in widget.sections)
                        _SectionButton(
                          section: section,
                          selected: section.label == active,
                          onTap: () => _showSection(section),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 900),
                    decoration: showRail
                        ? BoxDecoration(
                            border: BorderDirectional(
                              start: BorderSide(
                                color: context.surfaces.quietHairlineBorder,
                              ),
                            ),
                          )
                        : null,
                    child: NotificationListener<ScrollUpdateNotification>(
                      onNotification: showRail ? _updateSection : null,
                      child: SingleChildScrollView(
                        controller: widget.controller,
                        padding: widget.padding.add(
                          EdgeInsets.symmetric(horizontal: showRail ? 12 : 0),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ?widget.leading,
                            for (final section in widget.sections)
                              Padding(
                                key: _keyFor(section.label),
                                padding: const EdgeInsets.only(bottom: 4),
                                child: section.child,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionButton extends StatelessWidget {
  const _SectionButton({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final SettingsSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Semantics(
      selected: selected,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(section.icon, size: 16),
        label: Text(section.label),
        style: OutlinedButton.styleFrom(
          alignment: AlignmentDirectional.centerStart,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
          foregroundColor: selected
              ? context.cs.onSurface
              : context.cs.onSurfaceVariant,
          backgroundColor: selected
              ? context.cs.primary.withValues(alpha: 0.09)
              : null,
          side: BorderSide(
            color: selected
                ? context.surfaces.hairlineBorder
                : Colors.transparent,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(10)),
          ),
        ),
      ),
    ),
  );
}
