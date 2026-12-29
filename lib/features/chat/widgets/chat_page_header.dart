import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/surface_colors.dart';
import '../../../shared/widgets/glass_surface.dart';
import 'chat_blur_region_tracker.dart';

/// The live chat's header: back, the character, and the chat's actions.
///
/// It stays put while the chat scrolls.
///
/// On desktop the page's own header shows all this instead.
///
/// A flat bar with the built-in themes. With an
/// imported theme ([flat] false) it floats over the messages as glass pills,
/// which is what such a theme's wallpaper was made for.
class ChatPageHeader extends StatelessWidget {
  const ChatPageHeader({
    super.key,
    required this.blurViaWebView,
    required this.onBack,
    required this.title,
    required this.actions,
    this.flat = true,
  });

  final bool blurViaWebView;
  final VoidCallback onBack;
  final Widget title;
  final List<Widget> actions;
  final bool flat;

  /// The height of the flat bar, at the default text size.
  static const double barHeight = 56;

  Widget _pill(String id, {VoidCallback? onTap, required Widget child}) {
    const radius = 20.0;
    final surface = GlassSurface(
      borderRadius: BorderRadius.circular(radius),
      style: GlassSurfaceStyle.pill,
      onTap: onTap,
      child: child,
    );
    return blurViaWebView
        ? BlurRegionTracker(id: id, radius: radius, child: surface)
        : surface;
  }

  Widget _bar(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.surfaces.canvas,
        border: Border(
          bottom: BorderSide(color: context.surfaces.hairlineBorder),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          bottom: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: barHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    onPressed: onBack,
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    color: context.cs.onSurface,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  Expanded(child: title),
                  ...actions,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pills(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Row(
          children: [
            Tooltip(
              message: MaterialLocalizations.of(context).backButtonTooltip,
              child: _pill(
                'chat-back',
                onTap: onBack,
                child: const SizedBox.square(
                  dimension: 40,
                  child: Icon(Icons.arrow_back_ios_new_rounded, size: 16),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _pill(
                'chat-header',
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 5),
                  child: Row(
                    children: [
                      Expanded(child: title),
                      ...actions,
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => flat ? _bar(context) : _pills(context);
}
