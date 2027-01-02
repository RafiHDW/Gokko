import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';

/// Holds a description of any length to a few lines until it is opened.
///
/// Text that already fits is shown as it is, with nothing to press.
class DetailDescription extends StatefulWidget {
  final Widget child;

  /// How much shows before it is opened.
  final int collapsedLines;

  const DetailDescription({
    super.key,
    this.collapsedLines = 4,
    required this.child,
  });

  @override
  State<DetailDescription> createState() => _DetailDescriptionState();
}

class _DetailDescriptionState extends State<DetailDescription> {
  static const _lineHeight = 21.0;

  bool _expanded = false;
  bool _overflows = false;

  void _toggle() => setState(() => _expanded = !_expanded);

  bool _onMetrics(ScrollMetricsNotification notification) {
    if (notification.depth == 0 && !_expanded) {
      final overflows = notification.metrics.maxScrollExtent > 1;
      if (overflows != _overflows) setState(() => _overflows = overflows);
    }
    // Not the profile's own scrolling.
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final collapsed = _overflows && !_expanded;
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: collapsed ? _toggle : null,
            excludeFromSemantics: true,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _buildText(context, collapsed: collapsed),
            ),
          ),
          if (_overflows) _buildToggle(context),
        ],
      ),
    );
  }

  Widget _buildText(BuildContext context, {required bool collapsed}) {
    final limit =
        MediaQuery.textScalerOf(context).scale(_lineHeight) *
        widget.collapsedLines;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white,
          collapsed ? const Color(0x1AFFFFFF) : Colors.white,
        ],
        stops: const [0.45, 1],
      ).createShader(bounds),
      // Closed, a tap opens the text instead of following a link in it.
      child: AbsorbPointer(
        absorbing: collapsed,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: _expanded ? double.infinity : limit,
          ),
          // Lays the text out in full and reports what does not fit.
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _onMetrics,
            child: SingleChildScrollView(
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToggle(BuildContext context) {
    return Semantics(
      button: true,
      expanded: _expanded,
      label: 'label_description'.tr(),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: _toggle,
          child: SizedBox(
            height: 48,
            child: Icon(
              _expanded
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              color: context.cs.primary,
            ),
          ),
        ),
      ),
    );
  }
}
