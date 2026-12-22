import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_colors.dart';
import '../widgets/header_title.dart';
import '../widgets/glass_surface.dart';
import '../widgets/glaze_logo.dart';
import '../widgets/glaze_scaffold.dart' show tappableHeaderTitle;
import 'shell_header_provider.dart';

class ShellBrandMark extends StatelessWidget {
  const ShellBrandMark({super.key});

  @override
  Widget build(BuildContext context) => SvgPicture.string(
    glazeFilledLogoSvg,
    width: 17,
    height: 17,
    colorFilter: ColorFilter.mode(context.cs.primary, BlendMode.srcIn),
  );
}

/// Renders the tab's existing header claim without changing its reserved height.
class ShellHeaderPills extends StatelessWidget {
  const ShellHeaderPills({
    super.key,
    required this.config,
    this.showBrandMark = true,
  });

  final ShellHeaderConfig config;
  final bool showBrandMark;

  @override
  Widget build(BuildContext context) {
    if (config.flat) return _FlatHeader(config: config);
    const pill = BorderRadius.all(Radius.circular(999));
    final title =
        config.titleWidget ??
        (config.title == null
            ? null
            : tappableHeaderTitle(
                onTap: config.onTitleTap,
                child: Text(
                  config.title!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ));
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassSurface(
                style: GlassSurfaceStyle.pill,
                borderRadius: pill,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Row(
                    mainAxisSize: config.titleWidget == null
                        ? MainAxisSize.min
                        : MainAxisSize.max,
                    children: [
                      if (config.showBack)
                        IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          iconSize: 20,
                          constraints: const BoxConstraints.tightFor(
                            width: 44,
                            height: 44,
                          ),
                          onPressed:
                              config.onBack ??
                              () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.arrow_back_rounded),
                        )
                      else if (config.leading != null || showBrandMark)
                        SizedBox(
                          width: 40,
                          child: Center(
                            child: config.leading ?? const ShellBrandMark(),
                          ),
                        )
                      else
                        const SizedBox(width: 14),
                      if (title != null)
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(end: 14),
                            child: title,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          for (final action in config.actions ?? const <Widget>[])
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 6),
              child: GlassSurface(
                style: GlassSurfaceStyle.pill,
                borderRadius: pill,
                child: ConstrainedBox(
                  constraints:
                      action is IconButton ||
                          (action is SizedBox && action.child is IconButton)
                      ? const BoxConstraints.tightFor(width: 44, height: 44)
                      : const BoxConstraints(minWidth: 44, minHeight: 44),
                  child: Center(widthFactor: 1, child: action),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// [ShellHeaderConfig.flat]: a plain app bar of the same height.
class _FlatHeader extends StatelessWidget {
  const _FlatHeader({required this.config});

  final ShellHeaderConfig config;

  @override
  Widget build(BuildContext context) {
    final title = config.title;
    return HeaderTitleSize(
      size: HeaderTitleSize.page,
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            if (config.showBack)
              IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed:
                    config.onBack ?? () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            Expanded(
              child:
                  config.titleWidget ??
                  (title == null
                      ? const SizedBox.shrink()
                      : tappableHeaderTitle(
                          onTap: config.onTitleTap,
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: context.cs.onSurface,
                              fontSize: 22,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        )),
            ),
            ...?config.actions,
          ],
        ),
      ),
    );
  }
}
