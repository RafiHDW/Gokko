import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/community_links.dart';
import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../catalog/widgets/third_party_providers_screen.dart';
import 'menu_actions.dart';
import '../tools/tools_workspace.dart';

Future<void> _openLink(String url) async {
  final uri = Uri.parse(url);
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// A null title is a group that stands on its own, outside any category.
typedef MoreGroup = ({String? title, IconData icon, List<ToolTile> rows});

/// Build navigation once so a search result performs the same action as its row.
List<MoreGroup> moreGroups(
  BuildContext context, {
  required List<ToolTile> roleplay,
  required ToolTile appearance,
  required ToolTile backups,
  required List<ToolTile> data,
  required ToolTile glossary,
}) {
  return [
    (
      title: null,
      icon: Icons.settings_outlined,
      rows: [
        ToolTile(
          icon: Icons.settings_outlined,
          label: 'menu_app_settings'.tr(),
          subtitle: 'menu_app_settings_hint'.tr(),
          view: 'settings',
          onTap: () => goOrFloat(context, 'settings', push: true),
        ),
      ],
    ),
    (
      title: 'more_roleplay'.tr(),
      icon: Icons.auto_stories_outlined,
      rows: roleplay,
    ),
    (
      title: 'more_app'.tr(),
      icon: Icons.apps_rounded,
      rows: [
        appearance,
        backups,
        ToolTile(
          icon: Icons.extension_outlined,
          label: 'menu_third_party_providers'.tr(),
          subtitle: 'menu_third_party_providers_hint'.tr(),
          view: 'third-party-providers',
          onTap: () => openThirdPartyProvidersScreen(context),
        ),
      ],
    ),
    (title: 'more_data'.tr(), icon: Icons.storage_rounded, rows: data),
    (
      title: 'more_help'.tr(),
      icon: Icons.help_outline_rounded,
      rows: [
        ToolTile(
          icon: Icons.info_outline_rounded,
          label: 'menu_about'.tr(),
          subtitle: 'menu_about_hint'.tr(),
          view: 'about',
          onTap: () => goOrFloat(context, 'about', push: true),
        ),
        ToolTile(
          icon: Icons.forum_outlined,
          iconWidget: Center(
            child: SvgPicture.asset(
              'assets/logos/discord.svg',
              width: 20,
              height: 20,
              colorFilter: ColorFilter.mode(
                context.cs.primary,
                BlendMode.srcIn,
              ),
            ),
          ),
          label: 'about_discord'.tr(),
          subtitle: 'about_join_community'.tr(),
          onTap: () => _openLink(gokkoDiscordUrl),
        ),
        ToolTile(
          icon: Icons.replay_rounded,
          label: 'onboarding_replay'.tr(),
          subtitle: 'onboarding_replay_hint'.tr(),
          onTap: () => replayOnboarding(context),
        ),
        glossary,
        ToolTile(
          icon: Icons.receipt_long_outlined,
          label: 'logs_title'.tr(),
          subtitle: 'logs_menu_hint'.tr(),
          view: 'logs',
          onTap: () => goOrFloat(context, 'logs', push: true),
        ),
      ],
    ),
  ];
}
