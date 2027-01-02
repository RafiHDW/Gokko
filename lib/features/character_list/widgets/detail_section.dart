import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';

/// The title row of one section of a character's profile.
///
/// [onTap] makes the whole row the way to the rest of the section, with an
/// arrow to say so; [expanded] turns that arrow into a disclosure chevron.
class DetailSectionHeader extends StatelessWidget {
  final String title;
  final int? count;
  final VoidCallback? onTap;
  final String? tapHint;
  final bool? expanded;

  const DetailSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.onTap,
    this.tapHint,
    this.expanded,
  });

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onTap == null)
          Semantics(header: true, child: _buildRow(context))
        else
          Semantics(
            button: true,
            expanded: expanded,
            hint: tapHint,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                mouseCursor: SystemMouseCursors.click,
                onTap: onTap,
                child: _buildRow(context),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRow(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: title,
                  children: [
                    if (count case final count?)
                      TextSpan(
                        text: '  $count',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: context.cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: context.cs.primary,
                ),
              ),
            ),
            if (onTap != null)
              AnimatedRotation(
                turns: expanded == true ? 0.5 : 0,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: Icon(
                  expanded == null
                      ? Icons.arrow_forward_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 20,
                  color: context.cs.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A section that opens in place. [builder] first runs when it is opened, so a
/// section that loads something does not load it for a profile just passed by.
class DetailExpandableSection extends StatefulWidget {
  final String title;
  final WidgetBuilder builder;

  const DetailExpandableSection({
    super.key,
    required this.title,
    required this.builder,
  });

  @override
  State<DetailExpandableSection> createState() =>
      _DetailExpandableSectionState();
}

class _DetailExpandableSectionState extends State<DetailExpandableSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DetailSectionHeader(
          title: widget.title,
          expanded: _expanded,
          onTap: () => setState(() => _expanded = !_expanded),
        ),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _expanded
              ? widget.builder(context)
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
