import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../chat/bridge/chat_webview_environment.dart';

/// Opens [sheet], a [WebLoginFrame], as a tall sheet. On desktop its [title]
/// is the window's own, so there is one bar.
Future<void> showWebLogin(
  BuildContext context, {
  required String title,
  required Widget sheet,
}) => showGlazeSheet<void>(
  context: context,
  isScrollControlled: true,
  useRootNavigator: true,
  backgroundColor: Colors.transparent,
  windowTitle: title,
  builder: (_) => sheet,
);

/// The frame around a site's own login page: a title, a line on what logging
/// in is for, and the page.
class WebLoginFrame extends StatelessWidget {
  final String title;
  final String? why;

  /// Beside [why]: another way in, or the way out of a stale login.
  final Widget? action;

  /// Set while the frame shows something in place of the page.
  final VoidCallback? onBack;
  final Widget child;

  const WebLoginFrame({
    super.key,
    required this.title,
    this.why,
    this.action,
    this.onBack,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final inWindow = GlazeSheetWindowScope.of(context);
    final back = onBack;
    return Container(
      height: inWindow
          ? double.infinity
          : MediaQuery.sizeOf(context).height * 0.92,
      decoration: BoxDecoration(
        color: context.cs.surface,
        borderRadius: inWindow
            ? BorderRadius.circular(16)
            : const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      foregroundDecoration: inWindow
          ? null
          : BoxDecoration(
              border: glazeSheetBorder(context),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
            ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A window has a title and a close button already.
          if (!inWindow || back != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(
                      back != null
                          ? Icons.arrow_back_rounded
                          : Icons.close_rounded,
                    ),
                    tooltip: (back != null ? 'btn_back' : 'btn_close').tr(),
                    onPressed: back ?? () => Navigator.of(context).pop(),
                    color: context.cs.onSurface,
                  ),
                  if (!inWindow)
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: context.cs.onSurface,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (why != null || action != null)
            Padding(
              padding: EdgeInsets.fromLTRB(20, inWindow ? 14 : 4, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      why ?? '',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: context.cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (action != null) ...[const SizedBox(width: 12), action!],
                ],
              ),
            ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// A site's login page, set up so that signing in works in it: scripts,
/// storage and cookies on, and a user agent Google sign-in accepts.
class WebLoginPage extends StatelessWidget {
  final String url;
  final ValueChanged<InAppWebViewController> onCreated;

  /// After a page has loaded, and when the site moves on without loading one.
  final ValueChanged<WebUri?> onMoved;

  const WebLoginPage({
    super.key,
    required this.url,
    required this.onCreated,
    required this.onMoved,
  });

  @override
  Widget build(BuildContext context) => InAppWebView(
    initialUrlRequest: URLRequest(url: WebUri(url)),
    initialSettings: InAppWebViewSettings(
      javaScriptEnabled: true,
      domStorageEnabled: true,
      cacheEnabled: true,
      thirdPartyCookiesEnabled: true,
      isInspectable: false,
      useHybridComposition: true,
      // Drops WebView2's native `Edg/…` token (rejected by Google sign-in)
      // while keeping the Chrome version Cloudflare checks against the client
      // hints. Null on mobile: the native one is kept.
      userAgent: janitorWebViewUserAgent,
    ),
    webViewEnvironment: defaultTargetPlatform == TargetPlatform.windows
        ? chatWebViewEnvironment
        : null,
    // Claims drags, so the page scrolls instead of the sheet.
    gestureRecognizers: {
      Factory<VerticalDragGestureRecognizer>(
        () => VerticalDragGestureRecognizer(),
      ),
      Factory<HorizontalDragGestureRecognizer>(
        () => HorizontalDragGestureRecognizer(),
      ),
    },
    onWebViewCreated: onCreated,
    onLoadStop: (_, url) => onMoved(url),
    onUpdateVisitedHistory: (_, url, _) => onMoved(url),
  );
}
