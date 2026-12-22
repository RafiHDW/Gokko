import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_logo.dart';
import 'onboarding_page.dart';

/// Back arrow and progress dots.
class OnboardingTopBar extends StatelessWidget {
  const OnboardingTopBar({super.key});

  @override
  Widget build(BuildContext context) {
    final frame = OnboardingFrame.of(context);
    return SizedBox(
      height: 56,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (frame.onBack != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 4),
                child: IconButton(
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  color: context.cs.onSurface,
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: frame.onBack,
                ),
              ),
            ),
          if (frame.total > 1)
            OnboardingDots(total: frame.total, current: frame.current),
        ],
      ),
    );
  }
}

class OnboardingDots extends StatelessWidget {
  const OnboardingDots({super.key, required this.total, required this.current});

  final int total;
  final int current;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'onboarding_step_of'.tr(
      namedArgs: {'step': '${current + 1}', 'total': '$total'},
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < total; i++)
          Container(
            margin: EdgeInsets.only(left: i == 0 ? 0 : 6),
            width: i == current ? 18 : 6,
            height: 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              color: i == current
                  ? context.cs.primary
                  : context.cs.onSurfaceVariant.withValues(alpha: 0.35),
            ),
          ),
      ],
    ),
  );
}

/// Accent-tinted circular icon bubble used on visual headers and desktop pane.
class OnboardingIconBubble extends StatelessWidget {
  final IconData icon;

  const OnboardingIconBubble({super.key, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 92,
      height: 92,
      decoration: BoxDecoration(
        color: context.cs.primary.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 44, color: context.cs.primary),
    );
  }
}

/// Welcome hero that picks up where `AppLaunchSplash` leaves off.
class OnboardingGreeter extends StatefulWidget {
  final String title;
  final String? subtitle;
  final Widget? footer;

  /// False shows the settled state, for coming back to a greeting already
  /// played.
  final bool animate;

  const OnboardingGreeter({
    super.key,
    required this.title,
    this.subtitle,
    this.footer,
    this.animate = true,
  });

  @override
  State<OnboardingGreeter> createState() => _OnboardingGreeterState();
}

class _OnboardingGreeterState extends State<OnboardingGreeter>
    with SingleTickerProviderStateMixin {
  static const double _logoSize = 176;
  static const double _settledScale = 0.6;
  static const double _settledLift = 110;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.animate || MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1.0;
      _started = true;
    } else if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final accent = cs.primary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final centerY = constraints.maxHeight / 2;
        return AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;
            final move = Curves.easeInOutCubic.transform(
              _interval(t, 0.42, 0.72),
            );
            final scale = 1 - (1 - _settledScale) * move;
            final logoCenter = centerY - _settledLift * move;
            final titleIn = Curves.easeOutCubic.transform(
              _interval(t, 0.60, 0.88),
            );
            final subtitleIn = Curves.easeOutCubic.transform(
              _interval(t, 0.70, 0.96),
            );
            final footerIn = Curves.easeOutCubic.transform(
              _interval(t, 0.78, 1.0),
            );
            final textTop =
                centerY - _settledLift + _logoSize * _settledScale / 2 + 24;

            return Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: logoCenter - 140,
                  height: 280,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: move,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            colors: [
                              accent.withValues(alpha: 0.16),
                              accent.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: logoCenter - _logoSize / 2,
                  child: Center(
                    child: Transform.scale(
                      scale: scale,
                      child: SvgPicture.string(
                        glazeFilledLogoSvg,
                        width: _logoSize,
                        height: _logoSize,
                        colorFilter: ColorFilter.mode(accent, BlendMode.srcIn),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 28,
                  right: 28,
                  top: textTop,
                  child: Column(
                    children: [
                      _riseIn(
                        titleIn,
                        // Large text shrinks rather than breaking a word.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            widget.title,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                              height: 1.15,
                            ),
                          ),
                        ),
                      ),
                      if (widget.subtitle != null) ...[
                        const SizedBox(height: 12),
                        _riseIn(
                          subtitleIn,
                          Text(
                            widget.subtitle!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 16,
                              color: cs.onSurfaceVariant,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                      if (widget.footer != null) ...[
                        const SizedBox(height: 24),
                        _riseIn(footerIn, widget.footer!),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _riseIn(double progress, Widget child) => Opacity(
    opacity: progress,
    child: Transform.translate(
      offset: Offset(0, 14 * (1 - progress)),
      child: child,
    ),
  );

  double _interval(double t, double start, double end) {
    if (t <= start) return 0;
    if (t >= end) return 1;
    return (t - start) / (end - start);
  }
}
