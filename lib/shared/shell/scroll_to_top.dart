import 'package:flutter/material.dart';

extension ScrollToTop on ScrollController {
  /// Returns a re-tapped tab's list to the top, without motion when the system
  /// asks for none. Does nothing unless exactly one scroll view is attached and
  /// laid out: a list under another page may never have been.
  void scrollToTop(BuildContext context) {
    if (positions.length != 1 || !position.hasContentDimensions) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      jumpTo(0);
      return;
    }
    animateTo(
      0,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
    );
  }
}
