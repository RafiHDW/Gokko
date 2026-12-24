import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/theme_font_provider.dart';
import '../../../shared/theme/theme_provider.dart';
import '../../../shared/theme/ui_scale.dart';

/// One message with every kind of text in it, in the font and colors the chat
/// will use. With bubbles on, the reader's own side is shown too.
class ChatTextPreview extends ConsumerWidget {
  const ChatTextPreview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final font = ref.watch(chatFontStyleProvider);
    final bubbles = ref.watch(
      themeProvider.select((s) => s.activePreset.chatLayout == 'bubble'),
    );
    final dialogueOff = ref.watch(
      themeProvider.select((s) => s.activePreset.dialogueColorOff ?? false),
    );
    final colors = context.colors;
    final cs = context.cs;

    Widget message({
      required Color text,
      required Color? italic,
      required Color? bold,
      required Color? code,
      required Color? quote,
    }) => Text.rich(
      TextSpan(
        style: TextStyle(
          color: text,
          fontFamily: font.fontFamily,
          fontSize: font.fontSize,
          letterSpacing: font.letterSpacing,
          height: 1.6,
        ),
        children: [
          TextSpan(text: '${'chat_text_regular'.tr()} '),
          TextSpan(
            text: '${'chat_text_italic'.tr()} ',
            style: TextStyle(color: italic, fontStyle: FontStyle.italic),
          ),
          TextSpan(
            text: '${'chat_text_bold'.tr()} ',
            style: TextStyle(color: bold, fontWeight: FontWeight.w700),
          ),
          TextSpan(
            text: '${'chat_text_code'.tr()} ',
            style: TextStyle(
              color: code,
              fontFamily: 'Consolas',
              fontFamilyFallback: const ['monospace'],
              fontSize: font.fontSize * 0.9,
            ),
          ),
          TextSpan(
            text: 'chat_text_dialogue'.tr(),
            style: TextStyle(color: dialogueOff ? null : quote),
          ),
        ],
      ),
    );

    Widget bubble(Widget child, Color fill, AlignmentGeometry side) => Align(
      alignment: side,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(18),
        ),
        child: child,
      ),
    );

    final character = message(
      text: colors.charText ?? cs.onSurface,
      italic: colors.charItalic,
      bold: colors.charBold,
      code: colors.charCode,
      quote: colors.charQuote,
    );

    return Container(
      width: double.infinity,
      // A large font must not push the settings off a small screen.
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.34,
      ),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: context.glazeBorderRadius(kGlazeCardRadius),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: bubbles
            ? Column(
                children: [
                  bubble(
                    character,
                    colors.charBubble,
                    AlignmentDirectional.centerStart,
                  ),
                  const SizedBox(height: 8),
                  bubble(
                    message(
                      text: colors.userText ?? cs.onSurface,
                      italic: colors.userItalic,
                      bold: colors.userBold,
                      code: colors.userCode,
                      quote: colors.userQuote,
                    ),
                    colors.userBubble,
                    AlignmentDirectional.centerEnd,
                  ),
                ],
              )
            : character,
      ),
    );
  }
}
