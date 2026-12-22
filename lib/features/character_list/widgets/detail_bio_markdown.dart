import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../../../core/utils/html_to_markdown.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/utils/external_link.dart';
import '../../../shared/utils/sized_picture.dart';
import '../../../shared/widgets/colored_markdown.dart';
import '../../../shared/widgets/nsfw_blur.dart';

/// Renders a character bio (JanitorAI `creatorNotes`, which is HTML) as
/// selectable markdown. HTML is converted to markdown, then split into
/// alignment runs ([splitBioAlignment]) so each `<p style="text-align:…">` gets
/// its own `GptMarkdown` with the matching `textAlign` — unaligned text stays
/// left, exactly as before. gpt_markdown has no block-alignment of its own, so
/// this keeps alignment out of its parser (worst case: a run isn't centred).
class BioMarkdown extends StatelessWidget {
  final String notes;
  final bool blurImages;
  const BioMarkdown(this.notes, {super.key, this.blurImages = false});

  TextAlign? _mapAlign(String a) {
    switch (a) {
      case 'center':
        return TextAlign.center;
      case 'right':
        return TextAlign.right;
      case 'justify':
        return TextAlign.justify;
      default:
        return null;
    }
  }

  Widget _segment(BuildContext context, BioSegment seg) {
    return GptMarkdown(
      seg.text,
      textAlign: _mapAlign(seg.align),
      style: TextStyle(
        fontSize: 14,
        height: 1.5,
        color: context.cs.onSurfaceVariant,
      ),
      onLinkTap: (url, title) => openExternalLink(url),
      imageBuilder: (context, url, width, height) =>
          _bioImageBuilder(context, url, width, height, blur: blurImages),
      // A custom inlineComponents list replaces gpt_markdown's built-in inline
      // set, so emphasis parsers are listed explicitly. LinkedImageMd MUST come
      // before LinkMd (see its doc). Colours are left null so emphasis inherits
      // the bio text colour.
      inlineComponents: [
        HtmlColorMd(),
        GlowTextMd(),
        ColorGlowTextMd(),
        GradientTextMd(),
        BackgroundTextMd(),
        ColoredBoldMd(),
        ColoredUnderscoreBoldMd(),
        ColoredItalicMd(),
        ColoredUnderscoreItalicMd(),
        LinkedImageMd(),
        LinkMd(),
        ImageMd(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final md = hasHtmlTags(notes) ? htmlToMarkdown(notes) : notes;
    final segments = splitBioAlignment(md);
    // The bio is selectable so its text can be copied; gpt_markdown's rich
    // text only joins a selection when a [SelectionArea] is above it.
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _segment(context, segments[i]),
          ],
        ],
      ),
    );
  }
}

/// Shared image renderer for bio markdown: network (`http`/`https`), `data:`
/// URIs, and local files. Used by every bio segment's `GptMarkdown`. When
/// [blur] is set (an adult catalog preview with the blur setting on), the image
/// is drawn through [NsfwBlur] before it is clipped.
Widget _bioImageBuilder(
  BuildContext context,
  String url,
  double? width,
  double? height, {
  bool blur = false,
}) {
  if (url.startsWith('http://') || url.startsWith('https://')) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: NsfwBlur(
        enabled: blur,
        child: CachedNetworkImage(
          imageUrl: url,
          width: width,
          height: height,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
  if (url.startsWith('data:')) {
    final commaIdx = url.indexOf(',');
    if (commaIdx > 0) {
      try {
        final bytes = Uri.parse(url).data!.contentAsBytes();
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: NsfwBlur(
            enabled: blur,
            child: Image.memory(
              bytes,
              width: width,
              height: height,
              fit: BoxFit.contain,
            ),
          ),
        );
      } catch (_) {}
    }
  }
  final file = File(url);
  if (file.existsSync()) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: NsfwBlur(
        enabled: blur,
        child: Image(
          image: sizedPicture(
            context,
            file.path,
            math.min(width ?? double.infinity, MediaQuery.sizeOf(context).width),
          ),
          width: width,
          height: height,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
  return const SizedBox.shrink();
}
