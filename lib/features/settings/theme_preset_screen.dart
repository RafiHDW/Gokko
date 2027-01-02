import 'package:collection/collection.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/shell/nav_height_provider.dart';
import '../../shared/shell/shell_header_provider.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/theme/messenger_palette.dart';
import '../../shared/theme/theme_preset.dart';
import '../../shared/theme/theme_provider.dart';
import 'chat_customize_screen.dart';
import 'chat_text_screen.dart';
import 'theme_library.dart';
import 'theme_preset_actions.dart';
import 'widgets/chat_layout_picker.dart';
import 'widgets/palette_preview.dart';
import '../../shared/widgets/glaze_scaffold.dart';
import '../../shared/widgets/group_columns.dart';
import '../../shared/widgets/menu_group.dart';
import 'app_settings_provider.dart';
import 'widgets/settings_content.dart';
import 'widgets/theme_color_picker.dart';
import 'widgets/theme_mode_bar.dart';

/// Appearance controls for color mode, accent, and chat layout.
class ThemePresetScreen extends ConsumerWidget {
  const ThemePresetScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(themeProvider);
    final activePreset = theme.activePreset;
    final currentHex = colorToHex(activePreset.accent).toUpperCase();
    final isMaterialYou = activePreset.isMaterialYou;

    final topPad = DetachedShellHost.of(context)
        ? 0.0
        : MediaQuery.of(context).padding.top + 74.0;
    final bottomPad = ref.watch(navHeightProvider) + 24;

    return GlazeScaffold(
      title: 'section_appearance'.tr(),
      useShellHeader: true,
      headerBranchIndex: 3,
      extendBodyBehindHeader: true,
      // Opened from More -> Application or a search hit: back returns there.
      onBack: () => context.canPop() ? context.pop() : context.go('/settings'),
      showBackground: false,
      body: SettingsContent(
        child: ListView(
          padding: EdgeInsets.fromLTRB(0, topPad + 8, 0, bottomPad),
          children: [
            ...GroupColumns.inList(context, [
              if (activePreset.isGokkoMade)
                MenuGroup(
                  header: 'theme_yours'.tr(),
                  items: [
                    MenuItem(
                      icon: Icons.drive_file_rename_outline,
                      label: 'theme_name_label'.tr(),
                      value: activePreset.name,
                      onTap: () => _rename(context, ref, activePreset),
                    ),
                  ],
                ),
              _buildModeGroup(ref, activePreset),
              _buildAccentGroup(
                context,
                ref,
                currentHex: currentHex,
                isMaterialYou: isMaterialYou,
                theme: theme,
              ),
              MenuGroup(
                header: 'theme_presets'.tr(),
                helpTerm: 'themes',
                items: [
                  MenuItem(
                    icon: Icons.folder_open_rounded,
                    label: 'theme_tab_my'.tr(),
                    value: activePreset.isBuiltIn ? null : activePreset.name,
                    onTap: () => openThemeLibrary(context),
                  ),
                  if (activePreset.hasChatFont || activePreset.hasCustomFont)
                    MenuSwitchItem(
                      label: 'theme_custom_font'.tr(),
                      description: 'theme_custom_font_subtitle'.tr(),
                      value: !theme.ignoreCustomFont,
                      onChanged: (v) => ref
                          .read(themeProvider.notifier)
                          .setIgnoreCustomFont(!v),
                    ),
                ],
              ),
              MenuGroup(
                header: 'settings_group_chat'.tr(),
                items: [
                  MenuItem(
                    icon: Icons.palette_outlined,
                    label: 'chat_customize_title'.tr(),
                    subtitle: 'chat_customize_desc'.tr(),
                    onTap: () => openChatCustomize(context),
                  ),
                  MenuItem(
                    icon: Icons.text_fields_rounded,
                    label: 'chat_text_title'.tr(),
                    subtitle: 'chat_text_desc'.tr(),
                    onTap: () => openChatText(context),
                  ),
                  MenuItem(
                    icon: Icons.view_agenda_outlined,
                    label: 'menu_chat_layout'.tr(),
                    value: chatLayoutLabel(activePreset.chatLayout),
                    onTap: () => showChatLayoutPicker(
                      context,
                      current: activePreset.chatLayout,
                      onSelect: ref.read(themeProvider.notifier).setChatLayout,
                    ),
                  ),
                ],
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _buildModeGroup(WidgetRef ref, ThemePreset activePreset) {
    return MenuGroup(
      header: 'theme_title'.tr(),
      headerIcon: Icons.brightness_6_outlined,
      items: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: ThemeModeBar(),
        ),
        if (activePreset.isBuiltIn || activePreset.isGokkoMade)
          MenuSwitchItem(
            label: 'theme_pure_black'.tr(),
            value: activePreset.palettePureBlack ?? false,
            onChanged: ref.read(themeProvider.notifier).setPureBlack,
          ),
      ],
    );
  }

  Widget _buildAccentGroup(
    BuildContext context,
    WidgetRef ref, {
    required String currentHex,
    required bool isMaterialYou,
    required ThemeSettings theme,
  }) {
    final notifier = ref.read(themeProvider.notifier);
    final active = theme.activePreset;
    // Material You is a theme of its own, so it is not offered inside one.
    final showMaterialYou =
        defaultTargetPlatform == TargetPlatform.android && !active.isGokkoMade;
    final ownAccent = active.id == kGlazeDefault.id || active.isGokkoMade;
    final customSelected =
        ownAccent && !kStarterAccents.containsKey(currentHex);
    final saved = theme.presets.firstWhere(
      (p) => p.id == kGlazeDefault.id,
      orElse: () => kGlazeDefault,
    );
    ColorScheme scheme(String hex) => AppTheme.colorSchemeFor(
      (active.isGokkoMade ? active : saved).copyWith(
        accentColor: hex,
        pureBlack: active.palettePureBlack ?? true,
      ),
      isDark: theme.isDark,
    );

    return MenuGroup(
      header: 'theme_accent_color'.tr(),
      headerIcon: Icons.palette_outlined,
      items: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Column(
            children: [
              for (final row in kStarterAccents.entries.slices(3))
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final MapEntry(key: hex, value: key) in row)
                      Expanded(
                        child: PalettePreview(
                          label: key.tr(),
                          semanticsLabel: '${key.tr()} · $hex',
                          scheme: scheme(hex),
                          selected: ownAccent && currentHex == hex,
                          onTap: () => notifier.selectStarterAccent(hex),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        MenuItem(
          label: 'theme_accent_custom'.tr(),
          icon: Icons.colorize_rounded,
          value: customSelected ? currentHex : null,
          onTap: () =>
              _openCustomColorPicker(context, ref, currentHex: currentHex),
        ),
        if (showMaterialYou)
          MenuSwitchItem(
            label: 'Material You',
            value: isMaterialYou,
            onChanged: (enabled) {
              if (enabled) {
                final materialPreset = theme.presets.firstWhere(
                  (p) => p.id == kMaterialYouPresetId,
                  orElse: () => const ThemePreset(
                    id: kMaterialYouPresetId,
                    name: 'Material You',
                  ),
                );
                notifier.applyPreset(materialPreset);
              } else {
                notifier.applyPreset(saved);
              }
            },
          ),
        Consumer(
          builder: (context, ref, _) => MenuSwitchItem(
            label: 'theme_character_colors'.tr(),
            description: 'theme_character_colors_desc'.tr(),
            value: ref.watch(
              appSettingsProvider.select(
                (s) => s.value?.characterColors ?? false,
              ),
            ),
            onChanged: (value) {
              ref
                  .read(appSettingsProvider.notifier)
                  .change((s) => s.copyWith(characterColors: value));
            },
          ),
        ),
      ],
    );
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    ThemePreset preset,
  ) async {
    final name = await askThemeName(
      context,
      title: 'theme_rename_theme'.tr(),
      confirmLabel: 'action_rename'.tr(),
      initial: preset.name,
    );
    if (name == null || !context.mounted) return;
    // Other windows can edit the theme while the sheet is open.
    final current = ref
        .read(themeProvider)
        .presets
        .where((p) => p.id == preset.id)
        .firstOrNull;
    if (current == null) return;
    await ref
        .read(themeProvider.notifier)
        .updatePreset(current.copyWith(name: name));
  }

  void _openCustomColorPicker(
    BuildContext context,
    WidgetRef ref, {
    required String currentHex,
  }) {
    showThemeColorPicker(
      context,
      label: 'theme_accent_color'.tr(),
      showPreviewOverlay: false,
      current: currentHex,
      palette: kStarterAccents.keys.toList(),
      allowNull: false,
      nullLabel: 'theme_default_value'.tr(),
      onChanged: (hex) {
        if (hex != null && hex.isNotEmpty) {
          ref.read(themeProvider.notifier).setAccentHex(hex);
        }
      },
    );
  }
}
