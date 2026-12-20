import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../src/config.dart';
import '../src/controller.dart';
import 'gokko_mark.dart';
import 'setup_window.dart';
import 'strings.dart';
import 'theme.dart';

/// Frameless window title bar with drag region, Gokko mark, channel pill, and
/// a keyboard-accessible close button.
class SetupTitleBar extends StatelessWidget {
  final SetupController controller;
  final WindowHooks hooks;

  const SetupTitleBar({
    super.key,
    required this.controller,
    required this.hooks,
  });

  @override
  Widget build(BuildContext context) {
    final canClose = controller.phase != SetupPhase.working;
    final channel = Channel.current;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: hooks.onDrag,
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            const SizedBox(width: 20),
            const GokkoIconTile(size: 18),
            const SizedBox(width: 9),
            Text(
              S.of.windowTitle,
              style: setupText(
                size: 12.5,
                weight: FontWeight.w500,
                color: SetupColors.text.withValues(alpha: 0.88),
              ),
            ),
            const SizedBox(width: 8),
            SetupChannelBadge(
              label: S.of.channelLabel(channel.id),
              accent: !channel.isStable,
            ),
            const Spacer(),
            _CloseButton(onTap: canClose ? hooks.onClose : null),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

class SetupChannelBadge extends StatelessWidget {
  final String label;
  final bool accent;

  const SetupChannelBadge({
    super.key,
    required this.label,
    this.accent = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: accent
          ? SetupColors.accent.withValues(alpha: 0.14)
          : Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(SetupRadii.pill),
      border: Border.all(
        color: accent
            ? SetupColors.accent.withValues(alpha: 0.32)
            : SetupColors.hairlineQuiet,
      ),
    ),
    child: Text(
      label,
      style: setupText(
        size: 11,
        weight: FontWeight.w600,
        color: accent ? SetupColors.accent : SetupColors.muted,
      ),
    ),
  );
}

class _CloseButton extends StatefulWidget {
  final VoidCallback? onTap;

  const _CloseButton({this.onTap});

  @override
  State<_CloseButton> createState() => _CloseButtonState();
}

class _CloseButtonState extends State<_CloseButton> {
  bool _hover = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final label = S.of.closeWindowTooltip;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Tooltip(
        message: label,
        child: FocusableActionDetector(
          enabled: enabled,
          mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap?.call();
                return null;
              },
            ),
          },
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: reduced ? Duration.zero : SetupMotion.fast,
              width: 32,
              height: 28,
              decoration: BoxDecoration(
                color: _hover && enabled
                    ? SetupColors.closeHover
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                border: _focused
                    ? Border.all(color: SetupColors.accent, width: 1.5)
                    : null,
              ),
              child: Icon(
                Icons.close_rounded,
                size: 16,
                color: !enabled
                    ? SetupColors.muted.withValues(alpha: 0.35)
                    : _hover
                    ? Colors.white
                    : SetupColors.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Quiet elevated surface with a hairline border and soft radial wash, shared
/// by the split pane's visual column and the centered completion screen.
class SetupWashCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color washColor;
  final Alignment washCenter;
  final double washRadius;
  final double washAlpha;

  const SetupWashCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
    this.washColor = SetupColors.accent,
    this.washCenter = const Alignment(0, -0.22),
    this.washRadius = 0.92,
    this.washAlpha = 0.11,
  });

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: SetupColors.elevated,
      borderRadius: BorderRadius.circular(SetupRadii.card),
    ),
    foregroundDecoration: BoxDecoration(
      borderRadius: BorderRadius.circular(SetupRadii.card),
      border: Border.all(color: SetupColors.hairlineQuiet),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(SetupRadii.card),
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: washCenter,
                  radius: washRadius,
                  colors: [
                    washColor.withValues(alpha: washAlpha),
                    washColor.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    ),
  );
}

/// Split layout matching Gokko's desktop onboarding wizard: a quiet elevated
/// visual pane on the left and the action pane on the open canvas.
class SetupSplitPane extends StatelessWidget {
  final Widget left;
  final Widget right;
  final Color washColor;

  const SetupSplitPane({
    super.key,
    required this.left,
    required this.right,
    this.washColor = SetupColors.accent,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 9,
          child: SetupWashCard(washColor: washColor, child: left),
        ),
        const SizedBox(width: 24),
        Expanded(
          flex: 12,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 8, 4, 2),
            child: right,
          ),
        ),
      ],
    ),
  );
}

/// Brand lockup shown inside the left visual pane on welcome and uninstall.
class SetupBrandPane extends StatelessWidget {
  final String? note;

  const SetupBrandPane({super.key, this.note});

  @override
  Widget build(BuildContext context) {
    final channel = Channel.current;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const GokkoIconTile(size: 72, elevated: true),
          const SizedBox(height: 22),
          const GokkoWordmark(height: 26),
          if (!channel.isStable) ...[
            const SizedBox(height: 8),
            SetupChannelBadge(
              label: S.of.channelLabel(channel.id),
              accent: true,
            ),
          ],
          const SizedBox(height: 8),
          Text(
            channel.versionLabel,
            style: setupText(
              size: 12,
              weight: FontWeight.w500,
              color: SetupColors.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            note ?? S.of.tagline,
            textAlign: TextAlign.center,
            style: setupText(
              size: 12.5,
              height: 1.5,
              color: SetupColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

/// Soft entrance for elements that mount with a page, respecting reduced motion.
class SetupEntrance extends StatelessWidget {
  final Widget child;
  final double beginScale;
  final double offsetY;

  const SetupEntrance({
    super.key,
    required this.child,
    this.beginScale = 0.96,
    this.offsetY = 8,
  });

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: SetupMotion.page,
      curve: SetupMotion.easeOut,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, offsetY * (1 - t)),
          child: Transform.scale(
            scale: beginScale + (1 - beginScale) * t,
            child: child,
          ),
        ),
      ),
      child: child,
    );
  }
}
