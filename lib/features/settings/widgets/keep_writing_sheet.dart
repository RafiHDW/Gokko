import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/navigation/router.dart' show rootNavigatorKey;
import '../../../core/platform/battery_limit.dart';
import '../../../core/services/notifications/keep_writing_ask.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';

/// Offers to lift the battery limit when the user is back from leaving a reply
/// half-written. Shows nothing otherwise.
Future<void> offerKeepWriting(BatteryLimit limit) async {
  // The callers sit above MaterialApp: only the root navigator has an Overlay.
  final context = rootNavigatorKey.currentContext;
  if (context == null) return;
  if (!await KeepWritingAsk(limit).takePending() || !context.mounted) return;
  await showKeepWritingSheet(context, limit);
}

Future<void> showKeepWritingSheet(BuildContext context, BatteryLimit limit) {
  void close() => Navigator.of(context, rootNavigator: true).pop();
  return GlazeBottomSheet.show<void>(
    context,
    title: 'keep_writing_ask_title'.tr(),
    bigInfo: BottomSheetBigInfo(
      icon: Icons.screen_lock_portrait_outlined,
      description: 'keep_writing_ask_body'.tr(),
      buttonText: 'keep_writing_ask_yes'.tr(),
      onButtonTap: () {
        close();
        limit.askToLift();
      },
    ),
    items: [
      BottomSheetItem(
        label: 'keep_writing_ask_no'.tr(),
        centered: true,
        onTap: close,
      ),
    ],
  );
}
