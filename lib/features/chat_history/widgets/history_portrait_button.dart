import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/utils/image_src.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/image_viewer.dart';

/// Opens the picture of a chat row full screen, the way messengers do, while
/// the rest of the row still opens the chat. A long press and a right click go
/// through to the row.
class HistoryPortraitButton extends StatelessWidget {
  const HistoryPortraitButton({
    super.key,
    required this.name,
    required this.path,
    required this.enabled,
    required this.onRowTap,
    required this.child,
  });

  final String name;
  final String? path;

  /// False where a tap anywhere on the row means something else, as while
  /// rows are being selected.
  final bool enabled;

  /// What a tap does when the picture file turns out to be gone.
  final VoidCallback onRowTap;
  final Widget child;

  /// Widens the tap area of a 40 or 42 wide portrait to a full touch target.
  static const double endGap = 4;

  @override
  Widget build(BuildContext context) {
    final padded = Padding(
      padding: const EdgeInsetsDirectional.only(end: endGap),
      child: child,
    );
    // Without a picture the tap is the row's.
    if (!enabled || (path ?? '').isEmpty) return padded;
    final cs = context.cs;
    return Semantics(
      container: true,
      button: true,
      label: 'character_view_cover'.tr(),
      child: Stack(
        children: [
          padded,
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(5),
                mouseCursor: SystemMouseCursors.click,
                focusColor: cs.primary.withValues(alpha: .4),
                onTap: () => _view(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _view(BuildContext context) {
    final image = imageProviderForSrc(path!);
    if (image == null || (image is FileImage && !image.file.existsSync())) {
      onRowTap();
      return;
    }
    ImageViewer.show(context, imageProvider: image, description: name);
  }
}
