import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';

/// The top of the preset editor: the picture, if there is one, with the name,
/// a quiet line under it and the menu. The name opens its rename.
class PresetIdentity extends StatelessWidget {
  final ImageProvider? cover;
  final VoidCallback onCoverTap;
  final String title;
  final String subtitle;
  final VoidCallback onRename;
  final VoidCallback onMenu;

  const PresetIdentity({
    super.key,
    this.cover,
    required this.onCoverTap,
    required this.title,
    required this.subtitle,
    required this.onRename,
    required this.onMenu,
  });

  static const double _coverHeight = 160;

  @override
  Widget build(BuildContext context) {
    final cover = this.cover;
    final onCover = cover != null;
    final text = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              mouseCursor: SystemMouseCursors.click,
              borderRadius: context.glazeBorderRadius(10),
              onTap: onRename,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                        color: onCover ? Colors.white : context.cs.onSurface,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12,
                            color: onCover
                                ? Colors.white.withValues(alpha: 0.85)
                                : context.cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'selection_more'.tr(),
            onPressed: onMenu,
            icon: Icon(
              Icons.more_vert_rounded,
              color: onCover ? Colors.white : context.cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    if (!onCover) return text;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: ClipRRect(
        borderRadius: context.glazeBorderRadius(kGlazeCardRadius),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _coverHeight),
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Positioned.fill(
                child: Image(
                  image: cover,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  // A missing or damaged file leaves the plain block.
                  errorBuilder: (_, _, _) =>
                      ColoredBox(color: context.cs.surfaceContainerHighest),
                ),
              ),
              // White text needs its own scrim, whatever the picture is.
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x00000000),
                        Color(0x66000000),
                        Color(0xD9000000),
                      ],
                      stops: [0.2, 0.5, 1],
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    mouseCursor: SystemMouseCursors.click,
                    onTap: onCoverTap,
                  ),
                ),
              ),
              Material(type: MaterialType.transparency, child: text),
            ],
          ),
        ),
      ),
    );
  }
}
