import 'package:flutter/widgets.dart';

import '../../shared/widgets/glaze_toast.dart';

/// What came of importing files of one kind. It says nothing on screen by
/// itself: files of several kinds share one message at the end.
class ImportResult {
  /// How many were added.
  final int added;

  /// What to tell the user, one line for each thing worth knowing.
  final List<String> lines;

  /// Names of the files that turned out not to be readable.
  final List<String> unreadable;

  /// Offered with the message when this is all there was to import.
  final ToastAction? action;

  /// Where to see what was added, when that is not the list of its kind.
  final String? route;

  /// A question that comes after the message.
  final Future<void> Function(BuildContext context)? followUp;

  const ImportResult({
    this.added = 0,
    this.lines = const [],
    this.unreadable = const [],
    this.action,
    this.route,
    this.followUp,
  });
}

/// Shows [lines] as one message, as an error when nothing was [added].
void showImportMessage(
  BuildContext context,
  List<String> lines, {
  required int added,
  ToastAction? action,
}) {
  if (lines.isEmpty) return;
  GlazeToast.show(
    context,
    lines.join('\n'),
    isError: added == 0,
    duration: lines.length > 1 || added == 0
        ? 6000
        : action == null
        ? 2500
        : 5000,
    action: action,
  );
}
