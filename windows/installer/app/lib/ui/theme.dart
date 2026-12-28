import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'strings.dart';

/// Gokko's default dark palette (from `lib/shared/theme/messenger_palette.dart`
/// and `lib/shared/theme/ui_scale.dart`), trimmed to what setup draws.
abstract final class SetupColors {
  static const canvas = Color(0xFF040607);
  static const elevated = Color(0xFF0B0E11);
  static const card = Color(0xFF111519);
  static const inset = Color(0xFF0F1214);
  static const controlHover = Color(0xFF1B2127);

  static const iconTile = Color(0xFF141218);
  static const accent = Color(0xFFF2B544);
  static const accentHover = Color(0xFFF6C463);
  static const onAccent = Color(0xFF1A1300);

  static const text = Color(0xFFF4F4F5);
  static const muted = Color(0xFF98A2B3);
  static const hairline = Color(0x1AFFFFFF); // 10% white
  static const hairlineQuiet = Color(0x12FFFFFF); // 7% white
  static const hairlineActive = Color(0x33FFFFFF); // 20% white

  static const error = Color(0xFFFFB4AB);
  static const errorBg = Color(0x24FFB4AB);
  static const errorBorder = Color(0x47FFB4AB);
  static const destructiveFill = Color(0xFFD64545);
  static const destructiveHover = Color(0xFFC23A3A);
  static const success = Color(0xFF4ADE80);
  static const closeHover = Color(0xFFDC2626);
}

abstract final class SetupRadii {
  static const double control = 10;
  static const double card = 16;
  static const double pill = 999;
}

abstract final class SetupMotion {
  static const Curve easeOut = Cubic(0.23, 1, 0.32, 1);
  static const Curve easeInOut = Cubic(0.77, 0, 0.175, 1);
  static const Duration fast = Duration(milliseconds: 120);
  static const Duration control = Duration(milliseconds: 160);
  static const Duration page = Duration(milliseconds: 280);
}

/// Applies the Inter variable font weight cleanly on Windows.
TextStyle setupText({
  required double size,
  FontWeight weight = FontWeight.w400,
  Color color = SetupColors.text,
  double? height,
  double? letterSpacing,
  List<FontFeature>? fontFeatures,
  String? fontFamily,
  List<String>? fontFamilyFallback,
}) {
  final family = fontFamily ?? 'Inter';
  return TextStyle(
    fontFamily: family,
    fontFamilyFallback: fontFamilyFallback ?? S.of.fontFallback,
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
    fontFeatures: fontFeatures,
    fontVariations: family == 'Inter'
        ? [FontVariation('wght', weight.value.toDouble())]
        : null,
  );
}

ThemeData setupTheme() {
  const scheme = ColorScheme.dark(
    primary: SetupColors.accent,
    onPrimary: SetupColors.onAccent,
    secondary: SetupColors.muted,
    onSecondary: SetupColors.text,
    surface: SetupColors.canvas,
    surfaceContainerLowest: SetupColors.canvas,
    surfaceContainerLow: SetupColors.elevated,
    surfaceContainer: SetupColors.card,
    surfaceContainerHigh: SetupColors.elevated,
    surfaceContainerHighest: SetupColors.inset,
    onSurface: SetupColors.text,
    onSurfaceVariant: SetupColors.muted,
    outlineVariant: SetupColors.hairline,
    error: SetupColors.error,
    onError: Color(0xFF520806),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Inter',
    fontFamilyFallback: S.of.fontFallback,
    scaffoldBackgroundColor: SetupColors.canvas,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: SetupColors.accent,
      selectionColor: SetupColors.accent.withValues(alpha: 0.30),
      selectionHandleColor: SetupColors.accent,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 420),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      textStyle: setupText(size: 11.5, color: SetupColors.text),
      decoration: BoxDecoration(
        color: SetupColors.elevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: SetupColors.hairlineActive),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.16)),
      radius: const Radius.circular(SetupRadii.pill),
      thickness: const WidgetStatePropertyAll(5),
    ),
  );
}

/// Solid hairline-bordered surface matching Gokko's cards.
class SetupCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final Color borderColor;
  final double radius;

  const SetupCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = SetupColors.card,
    this.borderColor = SetupColors.hairline,
    this.radius = SetupRadii.card,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderColor),
    ),
    child: child,
  );
}

enum SetupButtonTone { primary, neutral, destructive }

/// Keyboard- and pointer-accessible action button with crisp press feedback.
class SetupButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final SetupButtonTone tone;
  final bool compact;
  final bool expand;

  const SetupButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.tone = SetupButtonTone.neutral,
    this.compact = false,
    this.expand = false,
  });

  @override
  State<SetupButton> createState() => _SetupButtonState();
}

class _SetupButtonState extends State<SetupButton> {
  bool _hover = false;
  bool _down = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final active = _hover && enabled;
    final (bg, fg, border) = switch (widget.tone) {
      SetupButtonTone.primary => (
        active ? SetupColors.accentHover : SetupColors.accent,
        SetupColors.onAccent,
        Colors.transparent,
      ),
      SetupButtonTone.destructive => (
        active ? SetupColors.destructiveHover : SetupColors.destructiveFill,
        Colors.white,
        Colors.transparent,
      ),
      SetupButtonTone.neutral => (
        active ? SetupColors.controlHover : SetupColors.card,
        SetupColors.text,
        active ? SetupColors.hairlineActive : SetupColors.hairline,
      ),
    };

    final content = AnimatedScale(
      scale: _down && enabled && !reduced ? 0.97 : 1.0,
      duration: reduced ? Duration.zero : SetupMotion.fast,
      curve: SetupMotion.easeOut,
      child: AnimatedOpacity(
        opacity: enabled ? 1.0 : 0.45,
        duration: reduced ? Duration.zero : SetupMotion.control,
        child: AnimatedContainer(
          duration: reduced ? Duration.zero : SetupMotion.control,
          curve: SetupMotion.easeOut,
          height: widget.compact ? 34 : 40,
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 12 : 18),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(SetupRadii.control),
            border: Border.all(
              color: _focused ? SetupColors.accent : border,
              width: _focused ? 1.5 : 1.0,
            ),
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color: SetupColors.accent.withValues(alpha: 0.25),
                      blurRadius: 0,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: widget.compact ? 15 : 16, color: fg),
                const SizedBox(width: 7),
              ],
              Text(
                widget.label,
                style: setupText(
                  size: widget.compact ? 12.5 : 13.5,
                  weight: widget.tone == SetupButtonTone.neutral
                      ? FontWeight.w500
                      : FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowHoverHighlight: (v) => setState(() {
          _hover = v;
          if (!v) _down = false;
        }),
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
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapCancel: () => setState(() => _down = false),
          onTapUp: enabled ? (_) => setState(() => _down = false) : null,
          onTap: widget.onTap,
          child: content,
        ),
      ),
    );
  }
}

/// Crisp Yamabuki pill switch with full keyboard and focus support.
class SetupSwitch extends StatefulWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final String semanticLabel;

  const SetupSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
  });

  @override
  State<SetupSwitch> createState() => _SetupSwitchState();
}

class _SetupSwitchState extends State<SetupSwitch> {
  bool _focused = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final on = widget.value;
    final track = on
        ? (_hover ? SetupColors.accentHover : SetupColors.accent)
        : (_hover ? const Color(0xFF333B44) : const Color(0xFF282F37));
    final thumb = on ? SetupColors.onAccent : SetupColors.text;
    return Semantics(
      toggled: on,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onChanged(!on);
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onChanged(!on),
          child: AnimatedContainer(
            duration: reduced ? Duration.zero : SetupMotion.control,
            curve: SetupMotion.easeOut,
            width: 42,
            height: 24,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: track,
              borderRadius: BorderRadius.circular(SetupRadii.pill),
              border: Border.all(
                color: _focused
                    ? SetupColors.accent
                    : on
                    ? Colors.transparent
                    : SetupColors.hairline,
                width: _focused ? 1.5 : 1.0,
              ),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: SetupColors.accent.withValues(alpha: 0.25),
                        spreadRadius: 2,
                      ),
                    ]
                  : null,
            ),
            child: AnimatedAlign(
              duration: reduced ? Duration.zero : SetupMotion.control,
              curve: SetupMotion.easeOut,
              alignment: on ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(color: thumb, shape: BoxShape.circle),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Crisp custom checkbox with keyboard focus and high-contrast checkmark.
class SetupCheckbox extends StatefulWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final String semanticLabel;

  const SetupCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
  });

  @override
  State<SetupCheckbox> createState() => _SetupCheckboxState();
}

class _SetupCheckboxState extends State<SetupCheckbox> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final checked = widget.value;
    return Semantics(
      checked: checked,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onChanged(!checked);
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onChanged(!checked),
          child: AnimatedContainer(
            duration: reduced ? Duration.zero : SetupMotion.fast,
            curve: SetupMotion.easeOut,
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: checked ? SetupColors.destructiveFill : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: _focused
                    ? SetupColors.accent
                    : checked
                    ? SetupColors.destructiveFill
                    : SetupColors.muted,
                width: 1.5,
              ),
            ),
            child: checked
                ? const Icon(Icons.check_rounded, size: 13, color: Colors.white)
                : null,
          ),
        ),
      ),
    );
  }
}

/// Shows the tail of a Windows path so the app folder (`Gokko` / `Gokko Dev`)
/// stays visible instead of clipping to `…\com.gla...`. Full path sits in a
/// tooltip.
class SetupPathText extends StatelessWidget {
  final String path;
  final TextStyle? style;

  const SetupPathText({super.key, required this.path, this.style});

  static String compactPath(String full, {int maxChars = 34}) {
    if (full.length <= maxChars) return full;
    final parts = full.split(RegExp(r'[\\/]'));
    if (parts.length < 3) return full;
    final tail = <String>[];
    var len = 2; // "…\"
    for (var i = parts.length - 1; i >= 1; i--) {
      final segment = parts[i];
      if (tail.isNotEmpty && len + segment.length + 1 > maxChars) break;
      tail.insert(0, segment);
      len += segment.length + 1;
    }
    return '…\\${tail.join('\\')}';
  }

  @override
  Widget build(BuildContext context) {
    final compact = compactPath(path);
    return Tooltip(
      message: path,
      child: Text(
        compact,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style:
            style ??
            setupText(
              size: 12.5,
              weight: FontWeight.w500,
              color: SetupColors.text,
            ),
      ),
    );
  }
}
