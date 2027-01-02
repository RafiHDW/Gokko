import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'help_tip.dart';

/// The text size a header gives the title in it: 22 on a page, 18 in a sheet
/// and, as the fallback, anywhere else.
class HeaderTitleSize extends InheritedWidget {
  final double size;

  /// A header in a narrow column: the title stands without its help button and
  /// the main action shrinks to its icon, so the name still fits.
  final bool tight;

  const HeaderTitleSize({
    super.key,
    required this.size,
    this.tight = false,
    required super.child,
  });

  static const double page = 22;
  static const double sheet = 18;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HeaderTitleSize>()?.size ??
      sheet;

  static bool tightOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HeaderTitleSize>()?.tight ??
      false;

  @override
  bool updateShouldNotify(HeaderTitleSize oldWidget) =>
      size != oldWidget.size || tight != oldWidget.tight;
}

/// A header's title with its glossary [help] beside it, for `titleWidget`.
/// It takes the size of the header it is in, so it reads like a plain title.
class HeaderTitle extends StatelessWidget {
  final String text;

  /// The glossary term the help button opens; none without one.
  final String? help;

  const HeaderTitle(this.text, {super.key, this.help});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: HeaderTitleSize.of(context),
            fontWeight: FontWeight.w500,
            color: context.cs.onSurface,
          ),
        ),
      ),
      if (help case final term? when !HeaderTitleSize.tightOf(context))
        HelpTip(term: term),
    ],
  );
}
