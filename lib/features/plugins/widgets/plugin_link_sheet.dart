import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../runtime/plugin_api.dart';
import '../runtime/plugin_link.dart';

/// Asks whether a plugin may open [link]. The host is never shortened: where
/// the link goes is what the user decides on.
Future<PluginLinkAnswer?> showPluginLinkSheet(
  BuildContext context, {
  required String pluginName,
  required PluginLink link,
}) {
  void answer(PluginLinkAnswer value) =>
      Navigator.of(context, rootNavigator: true).pop(value);
  return GlazeBottomSheet.show<PluginLinkAnswer>(
    context,
    title: 'plugins_link_title'.tr(namedArgs: {'name': pluginName}),
    child: LinkDestination(link: link),
    items: [
      BottomSheetItem(
        label: 'plugins_link_once'.tr(),
        icon: Icons.open_in_new_rounded,
        onTap: () => answer(PluginLinkAnswer.once),
      ),
      BottomSheetItem(
        label: 'plugins_link_always'.tr(),
        icon: Icons.done_all_rounded,
        onTap: () => answer(PluginLinkAnswer.always),
      ),
      BottomSheetItem(
        label: 'plugins_link_deny'.tr(),
        icon: Icons.close_rounded,
        onTap: () => answer(PluginLinkAnswer.deny),
      ),
      BottomSheetItem(
        label: 'plugins_link_never'.tr(),
        icon: Icons.block_rounded,
        isDestructive: true,
        onTap: () => answer(PluginLinkAnswer.never),
      ),
    ],
  );
}

/// Where a link leads, for a sheet that asks before opening it.
class LinkDestination extends StatelessWidget {
  const LinkDestination({super.key, required this.link});

  final PluginLink link;

  /// Of the address itself, whose tail says little to a reader.
  static const _maxAddress = 300;

  @override
  Widget build(BuildContext context) {
    final address = '${link.uri}';
    final muted = TextStyle(
      fontSize: 13,
      height: 1.4,
      color: context.cs.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('plugins_link_body'.tr(), style: muted),
          const SizedBox(height: 6),
          Text(
            link.destination,
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontSize: 20,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: context.cs.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            address.length > _maxAddress
                ? '${address.substring(0, _maxAddress)}…'
                : address,
            textDirection: TextDirection.ltr,
            style: muted,
          ),
        ],
      ),
    );
  }
}
