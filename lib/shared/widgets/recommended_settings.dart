import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/ui_scale.dart';
import 'glaze_bottom_sheet.dart';
import 'glaze_toast.dart';
import 'menu_group.dart';

/// The author's note on a page that starts out on the values they recommend,
/// so nobody feels they have to understand every row before they can play.
///
/// The accent is in the card, the icon and the title; the text keeps the
/// page's own colour to stay readable on every theme.
class RecommendedSettingsNote extends StatelessWidget {
  const RecommendedSettingsNote(this.text, {super.key, this.footnote});

  final String text;

  /// A fact about the page rather than advice, in small print.
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.12),
          borderRadius: context.glazeBorderRadius(kGlazeCardRadius),
          border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.recommend_rounded, size: 22, color: cs.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'recommended_note_title'.tr(),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      text,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '— Rafi',
                      style: TextStyle(
                        fontSize: 14,
                        fontStyle: FontStyle.italic,
                        color: cs.onSurface,
                      ),
                    ),
                    if (footnote case final footnote?) ...[
                      const SizedBox(height: 8),
                      Text(
                        footnote,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The row that puts a page back on its recommended values, after asking.
///
/// It stays in place whether or not there is anything to reset: a row that
/// came and went would move the slider being dragged above it.
class ResetToRecommendedRow extends StatelessWidget {
  const ResetToRecommendedRow({
    super.key,
    required this.description,
    required this.isRecommended,
    required this.onReset,
  });

  /// What the reset changes and what it leaves alone.
  final String description;

  final bool isRecommended;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) => MenuGroup(
    items: [
      MenuItem(
        icon: Icons.restart_alt_rounded,
        label: 'recommended_reset'.tr(),
        subtitle: description,
        onTap: () => _confirm(context),
      ),
    ],
  );

  Future<void> _confirm(BuildContext context) async {
    if (isRecommended) {
      GlazeToast.show(context, 'recommended_already'.tr());
      return;
    }
    var confirmed = false;
    await GlazeBottomSheet.show<void>(
      context,
      title: 'recommended_reset'.tr(),
      bigInfo: BottomSheetBigInfo(
        icon: Icons.restart_alt_rounded,
        description: description,
        buttonText: 'btn_reset'.tr(),
        onButtonTap: () {
          confirmed = true;
          Navigator.of(context, rootNavigator: true).pop();
        },
      ),
    );
    if (!confirmed || !context.mounted) return;
    onReset();
    GlazeToast.show(context, 'recommended_reset_done'.tr());
  }
}
