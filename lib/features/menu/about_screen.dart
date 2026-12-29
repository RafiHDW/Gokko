import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_version.dart';
import '../../core/constants/build_channel.dart' show hasUpdateFeed;
import '../../core/constants/community_links.dart';
import '../../core/services/update_check_coordinator.dart';
import '../../core/state/dev_mode_provider.dart';
import '../../shared/shell/desktop/workspace/docked_pages_provider.dart';
import '../../shared/shell/nav_height_provider.dart';
import '../../shared/shell/shell_header_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/glaze_logo.dart';
import '../../shared/widgets/glaze_scaffold.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/group_columns.dart';
import '../../shared/widgets/menu_group.dart';
import '../diagnostics/diagnostics_share.dart';
import '../settings/app_settings_provider.dart';
import '../settings/widgets/settings_content.dart';

class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  Future<void> _openLink(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // `.tr()` does not listen for locale changes; this keeps labels current.
    ref.watch(appSettingsProvider.select((state) => state.value?.language));
    // A docked page's frame supplies the title row, so the space reserved for
    // a header would be a gap.
    final topPad = DetachedShellHost.of(context)
        ? 0.0
        : MediaQuery.of(context).padding.top + 74.0;
    final bottomPad = ref.watch(navHeightProvider) + 40;

    return GlazeScaffold(
      title: 'menu_about'.tr(),
      useShellHeader: true,
      headerBranchIndex: 3,
      extendBodyBehindHeader: true,
      onBack: () => context.go('/settings'),
      showBackground: false,
      body: SettingsContent(
        child: ListView(
          padding: EdgeInsets.fromLTRB(0, topPad + 8, 0, bottomPad),
          children: [
            const _Hero(),
            ...GroupColumns.inList(context, [
              if (hasUpdateFeed) const _UpdatesSection(),
              const _AuthorsSection(),
              _CommunitySection(onLink: _openLink),
              _LicenseSection(onLink: _openLink),
              const _DiagnosticsSection(),
            ]),
          ],
        ),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SvgPicture.string(
                glazeFilledLogoSvg,
                width: 104,
                height: 104,
                colorFilter: ColorFilter.mode(cs.primary, BlendMode.srcIn),
              ),
              SvgPicture.string(
                gokkoWordmarkSvg,
                height: 44,
                semanticsLabel: 'Gokko',
                colorFilter: ColorFilter.mode(cs.onSurface, BlendMode.srcIn),
              ),
              const SizedBox(height: 10),
              Text(
                'about_based_on'.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              const _VersionBadge(),
              if (buildDate.isNotEmpty || showBuildBranch) ...[
                const SizedBox(height: 6),
                if (buildDate.isNotEmpty)
                  Text(
                    buildDate,
                    style: TextStyle(
                      fontSize: 11,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                    ),
                  ),
                if (showBuildBranch)
                  Text(
                    buildBranch,
                    style: TextStyle(
                      fontSize: 11,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                    ),
                  ),
              ],
              const SizedBox(height: 16),
              Text(
                'about_description'.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommunitySection extends StatelessWidget {
  final Future<void> Function(String url) onLink;

  const _CommunitySection({required this.onLink});

  @override
  Widget build(BuildContext context) {
    return MenuGroup(
      header: 'about_community_header'.tr(),
      headerIcon: Icons.people_outline_rounded,
      items: [
        _LinkTile(
          svgAsset: 'assets/logos/github.svg',
          label: 'btn_github'.tr(),
          subtitle: 'about_source_code'.tr(),
          brandColor: context.cs.onSurface,
          onTap: () => onLink('https://github.com/RafiHDW/Gokko'),
        ),
        _LinkTile(
          svgAsset: 'assets/logos/discord.svg',
          label: 'about_discord'.tr(),
          subtitle: 'about_join_community'.tr(),
          brandColor: const Color(0xFF5865F2),
          onTap: () => onLink(gokkoDiscordUrl),
        ),
        _LinkTile(
          svgAsset: 'assets/logos/kofi.svg',
          label: 'about_kofi'.tr(),
          subtitle: 'about_support_project'.tr(),
          brandColor: const Color(0xFFFF6433),
          useIconColor: false,
          onTap: () => onLink('https://ko-fi.com/rafihdw'),
        ),
      ],
    );
  }
}

class _UpdatesSection extends StatefulWidget {
  const _UpdatesSection();

  @override
  State<_UpdatesSection> createState() => _UpdatesSectionState();
}

class _UpdatesSectionState extends State<_UpdatesSection> {
  bool _checking = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await runManualUpdateCheck(context);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final subtitle = buildDate.isNotEmpty
        ? 'update_current_build'.tr(namedArgs: {'date': buildDate})
        : 'update_check_subtitle'.tr();
    return MenuGroup(
      header: 'update_section_header'.tr(),
      headerIcon: Icons.system_update_alt_rounded,
      items: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _checking ? null : _check,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: _checking
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: GlazeSpinner(color: cs.primary),
                          )
                        : Icon(
                            Icons.refresh_rounded,
                            size: 22,
                            color: cs.primary,
                          ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'update_check_button'.tr(),
                          style: TextStyle(
                            color: cs.onSurface,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 14,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AuthorsSection extends StatelessWidget {
  const _AuthorsSection();

  @override
  Widget build(BuildContext context) {
    return MenuGroup(
      header: 'about_authors_header'.tr(),
      headerIcon: Icons.code_rounded,
      items: [
        _AuthorTile(
          name: 'RafiHDW',
          role: 'about_role_rafihdw'.tr(),
          initial: 'R',
          accentColor: context.cs.primary,
          nameColor: context.cs.primary,
          imageAsset: 'assets/rafihdw.png',
        ),
        _AuthorTile(
          name: 'hydall',
          role: 'about_role_hydall'.tr(),
          initial: 'H',
          accentColor: const Color(0xFFC42A4A),
          imageAsset: 'assets/hydall.jpg',
        ),
        _AuthorTile(
          name: 'danvitv',
          role: "${'about_role_danvitv'.tr()} · ${'about_danvitv_until'.tr()}",
          initial: 'D',
          accentColor: const Color(0xFF79CE96),
          imageAsset: 'assets/danvitv.png',
        ),
      ],
    );
  }
}

class _DiagnosticsSection extends StatelessWidget {
  const _DiagnosticsSection();

  @override
  Widget build(BuildContext context) {
    return MenuGroup(
      header: 'logs_title'.tr(),
      headerIcon: Icons.receipt_long_outlined,
      items: [
        MenuItem(
          icon: Icons.archive_outlined,
          label: 'logs_share_all'.tr(),
          subtitle: 'logs_share_all_hint'.tr(),
          onTap: () => DiagnosticsShare.shareAll(context),
        ),
        MenuItem(
          icon: Icons.receipt_long_outlined,
          label: 'logs_title'.tr(),
          subtitle: 'logs_menu_hint'.tr(),
          onTap: () => goOrDock(context, 'logs'),
        ),
      ],
    );
  }
}

/// Version chip. Tapping it 7 times toggles developer mode and remembers the
/// new state. Replaces the old hidden tap target on the author tile.
class _VersionBadge extends ConsumerStatefulWidget {
  const _VersionBadge();

  @override
  ConsumerState<_VersionBadge> createState() => _VersionBadgeState();
}

class _VersionBadgeState extends ConsumerState<_VersionBadge> {
  int _taps = 0;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _handleTap() {
    _resetTimer?.cancel();
    _taps++;
    if (_taps >= 7) {
      _taps = 0;
      final enabled = !ref.read(devModeProvider);
      ref.read(devModeProvider.notifier).set(enabled);
      GlazeToast.show(
        context,
        enabled ? 'dev_mode_enabled'.tr() : 'dev_mode_disabled'.tr(),
      );
    } else {
      _resetTimer = Timer(const Duration(seconds: 3), () => _taps = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: _handleTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            'v$appVersion',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: cs.primary,
              letterSpacing: 0.3,
            ),
          ),
        ),
      ),
    );
  }
}

class _LicenseSection extends StatelessWidget {
  final Future<void> Function(String url) onLink;

  const _LicenseSection({required this.onLink});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return MenuGroup(
      header: 'about_license_header'.tr(),
      headerIcon: Icons.gavel_rounded,
      items: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      onLink('https://www.gnu.org/licenses/agpl-3.0.html'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'AGPL-3.0',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: cs.primary,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.open_in_new_rounded,
                          size: 13,
                          color: cs.primary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'about_license_text'.tr(),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'about_copyright'.tr(),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.85),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LinkTile extends StatefulWidget {
  final String svgAsset;
  final String label;
  final String subtitle;
  final Color brandColor;
  final bool useIconColor;
  final VoidCallback onTap;

  const _LinkTile({
    required this.svgAsset,
    required this.label,
    required this.subtitle,
    required this.brandColor,
    this.useIconColor = true,
    required this.onTap,
  });

  @override
  State<_LinkTile> createState() => _LinkTileState();
}

class _LinkTileState extends State<_LinkTile> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) {
          setState(() => _pressed = false);
          widget.onTap();
        },
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          color: _pressed
              ? cs.primary.withValues(alpha: 0.08)
              : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: widget.brandColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.all(8),
                child: SvgPicture.asset(
                  widget.svgAsset,
                  width: 22,
                  height: 22,
                  colorFilter: widget.useIconColor
                      ? ColorFilter.mode(widget.brandColor, BlendMode.srcIn)
                      : null,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.label,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: TextStyle(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: cs.onSurfaceVariant.withValues(alpha: 0.35),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuthorTile extends StatelessWidget {
  final String name;
  final String role;
  final String initial;
  final Color accentColor;
  final Color? nameColor;
  final String? imageAsset;

  const _AuthorTile({
    required this.name,
    required this.role,
    required this.initial,
    required this.accentColor,
    this.nameColor,
    this.imageAsset,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              gradient: imageAsset == null
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [accentColor, accentColor.withValues(alpha: 0.6)],
                    )
                  : null,
              image: imageAsset != null
                  ? DecorationImage(
                      image: AssetImage(imageAsset!),
                      fit: BoxFit.cover,
                    )
                  : null,
              borderRadius: BorderRadius.circular(10),
              border: imageAsset != null
                  ? Border.all(color: accentColor.withValues(alpha: 0.4))
                  : null,
            ),
            alignment: Alignment.center,
            child: imageAsset != null
                ? null
                : Text(
                    initial,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    color: nameColor ?? cs.onSurface,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  role,
                  style: TextStyle(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
