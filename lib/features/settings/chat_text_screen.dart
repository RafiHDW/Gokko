import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/shell/shell_header_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/google_font_cache_service.dart';
import '../../shared/theme/messenger_palette.dart';
import '../../shared/theme/theme_preset.dart';
import '../../shared/theme/theme_provider.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_scaffold.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/list_controls.dart';
import '../../shared/widgets/menu_group.dart';
import 'widgets/chat_text_preview.dart';
import 'widgets/settings_content.dart';
import 'widgets/theme_color_picker.dart';

Future<void> openChatText(BuildContext context) async {
  if (floatOnDesktop(context, 'chat-text', push: true)) return;
  await Navigator.of(
    context,
    rootNavigator: true,
  ).push<void>(MaterialPageRoute<void>(builder: (_) => const ChatTextScreen()));
}

/// Google fonts offered for reading, downloaded the first time one is picked.
const _readingFonts = [
  'Lexend',
  'Atkinson Hyperlegible',
  'Nunito',
  'Literata',
  'Lora',
  'Merriweather',
];
const _easyReadFonts = {'Lexend', 'Atkinson Hyperlegible'};

/// Quiet tints for text, offered before the accents.
const _textTints = ['#C4B5E0', '#A7C0DC', '#B9DDD3', '#FFE66D', '#98A2B3'];

/// Font, size and colors of chat messages, kept in the theme in use. Every
/// color serves both the reader's and the character's messages.
class ChatTextScreen extends ConsumerWidget {
  const ChatTextScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preset = ref.watch(themeProvider.select((s) => s.activePreset));
    final dialogueOff = preset.dialogueColorOff ?? false;
    final colors = context.colors;
    final text = colors.charText ?? context.cs.onSurface;
    final topPad = DetachedShellHost.drawsChrome(context)
        ? 8.0
        : MediaQuery.paddingOf(context).top + 76;

    void update(ThemePreset Function(ThemePreset p) change) => unawaited(
      ref
          .read(themeProvider.notifier)
          .updatePreset(change(ref.read(themeProvider).activePreset)),
    );

    Widget colorRow(
      String labelKey,
      String? chosen,
      Color shown,
      ThemePreset Function(ThemePreset p, String? hex) set, {
      ThemeColorOff? off,
    }) => MenuItem(
      iconWidget: _Swatch(shown),
      label: labelKey.tr(),
      value: off != null && off.selected
          ? off.label
          : chosen?.toUpperCase() ?? 'chat_text_auto'.tr(),
      onTap: () => showThemeColorPicker(
        context,
        label: labelKey.tr(),
        showPreviewOverlay: false,
        current: chosen,
        palette: [..._textTints, ...kStarterAccents.keys],
        allowNull: true,
        nullLabel: 'chat_text_auto'.tr(),
        off: off,
        onChanged: (hex) =>
            update((p) => set(p, hex == null || hex.isEmpty ? null : hex)),
      ),
    );

    return GlazeScaffold(
      title: 'chat_text_title'.tr(),
      extendBodyBehindHeader: true,
      showBackground: false,
      onBack: () {
        if (!popDesktopWindow(context)) Navigator.pop(context);
      },
      body: SettingsContent(
        child: Padding(
          padding: EdgeInsets.only(top: topPad),
          child: Column(
            children: [
              // Stays put while the settings scroll, so every change is seen.
              const ChatTextPreview(),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.only(
                    top: 8,
                    bottom: MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  children: [
                    MenuGroup(
                      header: 'theme_font'.tr(),
                      items: [
                        MenuRangeItem(
                          label: 'theme_font_size'.tr(),
                          value: preset.chatFontSizeValue.clamp(10, 28),
                          min: 10,
                          max: 28,
                          divisions: 18,
                          decimalPlaces: 0,
                          unit: 'px',
                          onChanged: (v) => update(
                            (p) => p.copyWith(chatFontSize: v.roundToDouble()),
                          ),
                          onReset: preset.chatFontSize is num
                              ? () => update(
                                  (p) => p.copyWith(chatFontSize: 'system'),
                                )
                              : null,
                        ),
                        MenuItem(
                          icon: Icons.text_fields_rounded,
                          label: 'theme_chat_font'.tr(),
                          value: _fontLabel(preset),
                          onTap: () => _pickFont(context, ref, preset),
                        ),
                      ],
                    ),
                    MenuGroup(
                      header: 'chat_text_colors'.tr(),
                      items: [
                        colorRow(
                          'chat_text_color_text',
                          preset.chatTextColor,
                          text,
                          (p, hex) => p.copyWith(chatTextColor: hex),
                        ),
                        colorRow(
                          'chat_text_color_italic',
                          preset.charItalicColor,
                          colors.charItalic ?? text,
                          (p, hex) => p.copyWith(
                            userItalicColor: hex,
                            charItalicColor: hex,
                          ),
                        ),
                        colorRow(
                          'chat_text_color_bold',
                          preset.boldColor,
                          colors.charBold ?? text,
                          (p, hex) => p.copyWith(boldColor: hex),
                        ),
                        colorRow(
                          'chat_text_color_code',
                          preset.codeColor,
                          colors.charCode ?? text,
                          (p, hex) => p.copyWith(codeColor: hex),
                        ),
                        colorRow(
                          'chat_text_color_dialogue',
                          preset.charQuoteColor,
                          dialogueOff ? text : colors.charQuote ?? text,
                          (p, hex) => p.copyWith(
                            userQuoteColor: hex,
                            charQuoteColor: hex,
                            dialogueColorOff: null,
                          ),
                          off: (
                            label: 'off'.tr(),
                            selected: dialogueOff,
                            onSelect: () => update(
                              (p) => p.copyWith(
                                userQuoteColor: null,
                                charQuoteColor: null,
                                dialogueColorOff: true,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    MenuGroup(
                      items: [
                        MenuItem(
                          icon: Icons.restart_alt_rounded,
                          label: 'chat_text_reset'.tr(),
                          onTap: () => _confirmReset(context, update),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmReset(
    BuildContext context,
    void Function(ThemePreset Function(ThemePreset p)) update,
  ) {
    unawaited(
      GlazeBottomSheet.show<void>(
        context,
        title: 'chat_text_reset'.tr(),
        bigInfo: BottomSheetBigInfo(
          icon: Icons.restart_alt_rounded,
          description: 'chat_text_reset_confirm'.tr(),
          buttonText: 'chat_text_reset'.tr(),
          onButtonTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            update(_withoutTextSettings);
          },
        ),
      ),
    );
  }

  static ThemePreset _withoutTextSettings(ThemePreset p) => p.copyWith(
    chatFontSize: 'system',
    chatLetterSpacing: 0,
    chatFontMode: kGlazeDefault.chatFontMode,
    chatGoogleFontName: null,
    chatTextColor: null,
    boldColor: null,
    codeColor: null,
    userTextColor: null,
    charTextColor: null,
    userItalicColor: null,
    charItalicColor: null,
    userQuoteColor: null,
    charQuoteColor: null,
    dialogueColorOff: null,
  );

  static String _fontLabel(ThemePreset p) => switch (p.chatFontMode) {
    'glaze' => 'theme_font_glaze'.tr(),
    'system' => 'theme_font_system'.tr(),
    'google' => p.chatGoogleFontName ?? p.googleFontName ?? '',
    'custom' => p.chatFontName ?? 'theme_custom_font'.tr(),
    _ => 'theme_font_same_as_ui'.tr(),
  };

  void _pickFont(BuildContext context, WidgetRef ref, ThemePreset preset) {
    final mode = preset.chatFontMode;
    final google = mode == 'google' ? _fontLabel(preset) : '';
    GlazePickerItem plain(String value, String label) =>
        GlazePickerItem(label: label, isActive: mode == value, value: value);
    showGlazePickerSheet(
      context,
      title: 'theme_chat_font'.tr(),
      items: [
        plain('glaze', 'theme_font_glaze'.tr()),
        plain('system', 'theme_font_system'.tr()),
        plain('ui', 'theme_font_same_as_ui'.tr()),
        // The file an imported theme brought along.
        if (preset.hasChatFont)
          plain('custom', preset.chatFontName ?? 'theme_custom_font'.tr()),
        for (final name in {if (google.isNotEmpty) google, ..._readingFonts})
          GlazePickerItem(
            label: name,
            hint: _easyReadFonts.contains(name)
                ? 'chat_text_easy_read'.tr()
                : null,
            isActive: google == name,
            value: 'google:$name',
          ),
      ],
      onSelect: (value) => unawaited(_setFont(context, ref, value as String)),
    );
  }

  Future<void> _setFont(
    BuildContext context,
    WidgetRef ref,
    String choice,
  ) async {
    final google = choice.startsWith('google:') ? choice.substring(7) : null;
    if (google != null) {
      // Offline, the chat would silently fall back to the system font.
      final font = await GoogleFontCacheService.instance.loadFont(google);
      if (!context.mounted) return;
      if (font == null) {
        GlazeToast.show(context, '${'theme_failed_load_font'.tr()}$google');
        return;
      }
    }
    final notifier = ref.read(themeProvider.notifier)
      ..setIgnoreCustomFont(false);
    final preset = ref.read(themeProvider).activePreset;
    await notifier.updatePreset(
      google == null
          ? preset.copyWith(chatFontMode: choice)
          : preset.copyWith(chatFontMode: 'google', chatGoogleFontName: google),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: context.cs.outlineVariant),
      ),
    ),
  );
}
