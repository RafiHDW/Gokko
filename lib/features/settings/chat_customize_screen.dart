import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;

import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/shell/shell_header_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/messenger_palette.dart';
import '../../shared/theme/theme_preset.dart';
import '../../shared/theme/theme_provider.dart';
import '../../shared/widgets/glaze_scaffold.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/menu_group.dart';
import '../image_gen/image_gen_settings.dart';
import 'chat_text_screen.dart';
import 'widgets/chat_customize_preview.dart';
import 'widgets/chat_layout_picker.dart';
import 'widgets/settings_content.dart';
import 'widgets/theme_color_picker.dart';

Future<void> openChatCustomize(BuildContext context) async {
  if (floatOnDesktop(context, 'chat-customize', push: true)) return;
  await Navigator.of(context, rootNavigator: true).push<void>(
    glazePageRoute<void>(builder: (_) => const ChatCustomizeScreen()),
  );
}

/// Quiet page colors offered for a plain background, before the accents.
const _backgroundTints = [
  '#000000',
  '#14110D',
  '#101820',
  '#1A1423',
  '#12201A',
  '#F6F1E7',
];

/// The longest side a background photo is stored at. It is kept inside the
/// theme, so a full-size camera picture would be written with every change.
const _maxPhotoSide = 1920;

/// How chats look: their background, text and layout, kept in the theme in use.
class ChatCustomizeScreen extends ConsumerWidget {
  const ChatCustomizeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preset = ref.watch(themeProvider.select((s) => s.activePreset));
    final topPad = DetachedShellHost.drawsChrome(context)
        ? 8.0
        : MediaQuery.paddingOf(context).top + 76;
    final mode = preset.chatBgMode;
    // Pictures drawn from the story go over whatever is chosen here.
    final drawn = ref.watch(
      imageGenSettingsProvider.select((s) => s.value?.backgrounds ?? false),
    );
    final hasImage = switch (mode) {
      _ when drawn => true,
      'color' => false,
      'custom' => preset.hasChatBgImage,
      'avatar' => true,
      _ => preset.hasBgImage,
    };

    return GlazeScaffold(
      title: 'chat_customize_title'.tr(),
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
              const ChatCustomizePreview(),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.only(
                    top: 8,
                    bottom: MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  children: [
                    MenuGroup(
                      header: 'theme_chat_bg'.tr(),
                      items: [
                        _BackgroundModes(
                          mode: mode,
                          inheritsImage: preset.hasBgImage,
                          onSelect: (value) =>
                              unawaited(_setMode(context, ref, value)),
                        ),
                        if (mode == 'color')
                          MenuItem(
                            icon: Icons.colorize_rounded,
                            label: 'theme_chat_bg_color'.tr(),
                            value: (preset.chatBgColor ?? '').toUpperCase(),
                            onTap: () => _pickColor(context, ref, preset),
                          ),
                        if (mode == 'custom')
                          MenuItem(
                            icon: Icons.photo_library_outlined,
                            label: 'chat_bg_change_photo'.tr(),
                            onTap: () => unawaited(_pickPhoto(context, ref)),
                          ),
                        if (hasImage) ...[
                          MenuRangeItem(
                            label: 'chat_bg_blur'.tr(),
                            value: preset.bgBlur.clamp(0, 30),
                            min: 0,
                            max: 30,
                            divisions: 30,
                            decimalPlaces: 0,
                            unit: 'px',
                            onChanged: (v) => _update(
                              ref,
                              (p) => p.copyWith(bgBlur: v.roundToDouble()),
                            ),
                          ),
                          MenuRangeItem(
                            label: 'chat_bg_dim'.tr(),
                            value: (preset.bgDim * 100).clamp(0, 100),
                            min: 0,
                            max: 100,
                            divisions: 20,
                            decimalPlaces: 0,
                            unit: '%',
                            onChanged: (v) =>
                                _update(ref, (p) => p.copyWith(bgDim: v / 100)),
                          ),
                        ],
                      ],
                    ),
                    MenuGroup(
                      header: 'chat_text_title'.tr(),
                      items: [
                        MenuRangeItem(
                          label: 'theme_font_size'.tr(),
                          value: preset.chatFontSizeValue.clamp(10, 28),
                          min: 10,
                          max: 28,
                          divisions: 18,
                          decimalPlaces: 0,
                          unit: 'px',
                          onChanged: (v) => _update(
                            ref,
                            (p) => p.copyWith(chatFontSize: v.roundToDouble()),
                          ),
                        ),
                        MenuItem(
                          icon: Icons.text_fields_rounded,
                          label: 'chat_customize_font_colors'.tr(),
                          onTap: () => unawaited(openChatText(context)),
                        ),
                      ],
                    ),
                    MenuGroup(
                      header: 'menu_chat_layout'.tr(),
                      items: [
                        ChatLayoutCards(
                          current: preset.chatLayout,
                          onSelect: (layout) => _update(
                            ref,
                            (p) => p.copyWith(chatLayout: layout),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Text(
                        'chat_customize_scope'.tr(),
                        style: TextStyle(
                          fontSize: 13,
                          color: context.cs.onSurfaceVariant,
                        ),
                      ),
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

  static void _update(
    WidgetRef ref,
    ThemePreset Function(ThemePreset p) change,
  ) => unawaited(
    ref
        .read(themeProvider.notifier)
        .updatePreset(change(ref.read(themeProvider).activePreset)),
  );

  Future<void> _setMode(
    BuildContext context,
    WidgetRef ref,
    String mode,
  ) async {
    final preset = ref.read(themeProvider).activePreset;
    if (mode == 'custom' && !preset.hasChatBgImage) {
      await _pickPhoto(context, ref);
      return;
    }
    _update(
      ref,
      (p) => p.copyWith(
        chatBgMode: mode,
        chatBgColor: mode == 'color'
            ? p.chatBgColor ?? colorToHex(context.cs.surface)
            : p.chatBgColor,
      ),
    );
  }

  void _pickColor(BuildContext context, WidgetRef ref, ThemePreset preset) {
    showThemeColorPicker(
      context,
      label: 'theme_chat_bg_color'.tr(),
      showPreviewOverlay: false,
      current: preset.chatBgColor,
      palette: [..._backgroundTints, ...kStarterAccents.keys],
      allowNull: false,
      nullLabel: 'theme_default_value'.tr(),
      onChanged: (hex) {
        if (hex == null || hex.isEmpty) return;
        _update(ref, (p) => p.copyWith(chatBgColor: hex));
      },
    );
  }

  Future<void> _pickPhoto(BuildContext context, WidgetRef ref) async {
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      withData: true,
    );
    final bytes = result?.files.firstOrNull?.bytes;
    if (bytes == null) return;
    final stored = await compute(encodeChatBackground, bytes);
    if (!context.mounted) return;
    if (stored == null) {
      GlazeToast.show(context, 'chat_bg_failed'.tr(), isWarning: true);
      return;
    }
    _update(ref, (p) => p.copyWith(chatBgMode: 'custom', chatBgImage: stored));
  }
}

/// [bytes] as the data URI a theme stores: upright, at most [_maxPhotoSide] on
/// its long side. Null when it is not a picture.
@visibleForTesting
String? encodeChatBackground(Uint8List bytes) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    var image = img.bakeOrientation(decoded);
    if (image.width > _maxPhotoSide || image.height > _maxPhotoSide) {
      image = image.width >= image.height
          ? img.copyResize(image, width: _maxPhotoSide)
          : img.copyResize(image, height: _maxPhotoSide);
    }
    final jpeg = img.encodeJpg(image, quality: 86);
    return 'data:image/jpeg;base64,${base64Encode(jpeg)}';
  } catch (_) {
    return null;
  }
}

class _BackgroundModes extends StatelessWidget {
  const _BackgroundModes({
    required this.mode,
    required this.inheritsImage,
    required this.onSelect,
  });

  final String mode;

  /// The theme has an app-wide picture, which `inherit` shows in chats too.
  final bool inheritsImage;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final options = [
      (
        'inherit',
        inheritsImage ? Icons.wallpaper_rounded : Icons.block_rounded,
        inheritsImage ? 'theme_chat_bg_inherit' : 'chat_bg_none',
      ),
      ('color', Icons.format_color_fill_rounded, 'theme_chat_bg_color'),
      ('custom', Icons.image_outlined, 'chat_bg_photo'),
      ('avatar', Icons.person_outline_rounded, 'chat_bg_character'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (value, icon, label) in options)
            Expanded(
              child: Semantics(
                button: true,
                selected: mode == value,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onSelect(value),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Column(
                      children: [
                        Container(
                          height: 52,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: mode == value
                                ? cs.primaryContainer
                                : cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              width: 2,
                              color: mode == value
                                  ? cs.primary
                                  : Colors.transparent,
                            ),
                          ),
                          child: Icon(
                            icon,
                            color: mode == value
                                ? cs.onPrimaryContainer
                                : cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          label.tr(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: mode == value ? cs.primary : cs.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
