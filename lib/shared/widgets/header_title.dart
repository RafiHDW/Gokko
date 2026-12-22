import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'help_tip.dart';

/// The text size a header gives the title in it: 22 on a page, 18 in a sheet
/// and, as the fallback, anywhere else.
class HeaderTitleSize extends InheritedWidget {
  final double size;

  const HeaderTitleSize({super.key, required this.size, required super.child});

  static const double page = 22;
  static const double sheet = 18;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HeaderTitleSize>()?.size ??
      sheet;

  @override
  bool updateShouldNotify(HeaderTitleSize oldWidget) => size != oldWidget.size;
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
      if (help case final term?) HelpTip(term: term),
    ],
  );
}
