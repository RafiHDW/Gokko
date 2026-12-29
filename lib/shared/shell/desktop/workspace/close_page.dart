import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'docked_pages_provider.dart';

/// Leaves the sheet or screen [context] is in, wherever it is shown: steps its
/// docked page back (closing it from its root), or pops its route.
void closeSheet(BuildContext context) {
  if (!popDockedPage(context)) Navigator.of(context).pop();
}

/// Back action for a tool screen opened with `startExpanded: true`: a docked
/// page on desktop, a `/settings/...` route on phones, where back returns to
/// More.
void closeExpandedToolScreen(BuildContext context) {
  if (!popDockedPage(context)) GoRouter.of(context).go('/settings');
}
