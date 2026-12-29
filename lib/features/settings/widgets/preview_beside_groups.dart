import 'package:flutter/widgets.dart';

import '../../../shared/widgets/group_columns.dart';

/// A page whose [preview] stays put while its settings scroll, so every change
/// is seen: above them, or beside them where there is room for two columns.
class PreviewBesideGroups extends StatelessWidget {
  const PreviewBesideGroups({
    super.key,
    required this.preview,
    required this.groups,
  });

  final Widget preview;

  /// The settings, scrolling by themselves.
  final Widget groups;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final beside = box.maxWidth >= kTwoColumnWidth;
      return Flex(
        direction: beside ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: beside
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Flexible(
            flex: beside ? 1 : 0,
            fit: beside ? FlexFit.tight : FlexFit.loose,
            child: preview,
          ),
          Expanded(
            child: beside
                ? SizedBox(height: box.maxHeight, child: groups)
                : groups,
          ),
        ],
      );
    },
  );
}
