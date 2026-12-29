import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../plugins/runtime/plugin_link.dart';
import '../../plugins/widgets/plugin_link_sheet.dart';

bool _asking = false;

/// Asks whether to open [url], which a message's own code wants opened, and
/// returns the address to open or null. The code decides where a tap leads, so
/// the reader sees the site first. While one question is up, others are
/// dropped.
Future<String?> confirmScriptLink(BuildContext context, String url) async {
  final link = PluginLink.parse(url);
  if (_asking || link == null || !context.mounted) return null;
  _asking = true;
  try {
    void answer(bool open) =>
        Navigator.of(context, rootNavigator: true).pop(open);
    final open = await GlazeBottomSheet.show<bool>(
      context,
      title: 'script_link_title'.tr(),
      child: LinkDestination(link: link),
      items: [
        BottomSheetItem(
          label: 'script_link_open'.tr(),
          icon: Icons.open_in_new_rounded,
          onTap: () => answer(true),
        ),
        BottomSheetItem(
          label: 'plugins_link_deny'.tr(),
          icon: Icons.close_rounded,
          onTap: () => answer(false),
        ),
      ],
    );
    return open ?? false ? '${link.uri}' : null;
  } finally {
    _asking = false;
  }
}
