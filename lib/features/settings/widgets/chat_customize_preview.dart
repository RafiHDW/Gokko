import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/active_selection_provider.dart';
import '../../../core/state/character_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/theme_font_provider.dart';
import '../../../shared/theme/theme_preset.dart';
import '../../../shared/theme/theme_provider.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../chat/widgets/chat_background.dart';

/// Two messages on the chat's own background, in its font, colors and layout.
class ChatCustomizePreview extends ConsumerWidget {
  const ChatCustomizePreview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preset = ref.watch(themeProvider.select((s) => s.activePreset));
    final dialogueOff = preset.dialogueColorOff ?? false;
    final font = ref.watch(chatFontStyleProvider);
    final colors = context.colors;
    final cs = context.cs;
    final charId = ref.watch(lastOpenChatProvider)?.charId;
    final avatarPath = charId == null
        ? null
        : ref.watch(characterByIdProvider(charId))?.avatarPath;
    final bubbles = preset.chatLayout == 'bubble';
    final janitor = preset.chatLayout == 'janitor';

    Widget text(List<(String, Color?, bool)> parts) => Text.rich(
      TextSpan(
        style: TextStyle(
          fontFamily: font.fontFamily,
          fontSize: font.fontSize,
          letterSpacing: font.letterSpacing,
          height: 1.55,
        ),
        children: [
          for (final (value, color, italic) in parts)
            TextSpan(
              text: value,
              style: TextStyle(
                color: color ?? cs.onSurface,
                fontStyle: italic ? FontStyle.italic : null,
              ),
            ),
        ],
      ),
    );

    Widget message({required bool user, required Widget body}) {
      if (bubbles) {
        return Align(
          alignment: user
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: user ? colors.userBubble : colors.charBubble,
              borderRadius: BorderRadius.circular(18),
            ),
            child: body,
          ),
        );
      }
      final avatar = Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: user ? cs.primary : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          Icons.person_rounded,
          size: 18,
          color: user ? cs.onPrimary : cs.onSurfaceVariant,
        ),
      );
      final name = Container(
        width: 64,
        height: 8,
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(4),
        ),
      );
      return Container(
        width: double.infinity,
        color: user && !janitor ? cs.primary.withValues(alpha: 0.09) : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: janitor
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  avatar,
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        name,
                        const SizedBox(height: 6),
                        body,
                      ],
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [avatar, const SizedBox(width: 10), name]),
                  const SizedBox(height: 6),
                  body,
                ],
              ),
      );
    }

    final radius = context.glazeBorderRadius(kGlazeCardRadius);
    return Container(
      width: double.infinity,
      height: MediaQuery.sizeOf(context).height * 0.3,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ChatBackground(
              mode: preset.chatBgMode,
              color: preset.chatBgColorParsed,
              avatarPath: avatarPath,
              imageBytes: preset.chatBgMode == 'custom'
                  ? ref.watch(chatBgImageBytesProvider)
                  : ref.watch(bgImageBytesProvider),
              blur: preset.bgBlur,
              dim: preset.bgDim.clamp(0.0, 1.0),
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  message(
                    user: false,
                    body: text([
                      (
                        '${'chat_customize_preview_line'.tr()} ',
                        colors.charItalic,
                        true,
                      ),
                      (
                        'chat_customize_preview_quote'.tr(),
                        dialogueOff ? colors.charText : colors.charQuote,
                        false,
                      ),
                    ]),
                  ),
                  message(
                    user: true,
                    body: text([
                      (
                        'chat_customize_preview_reply'.tr(),
                        dialogueOff ? colors.userText : colors.userQuote,
                        false,
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
