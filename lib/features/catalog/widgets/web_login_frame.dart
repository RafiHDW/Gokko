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
class WebLoginFrame extends StatefulWidget {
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
  State<WebLoginFrame> createState() => _WebLoginFrameState();
}

class _WebLoginFrameState extends State<WebLoginFrame> {
  VoidCallback? _closePopup;

  /// While the page shows a pop-up, the back arrow closes it and the line
  /// above the page makes room.
  void showPopup(VoidCallback? close) => setState(() => _closePopup = close);

  @override
  Widget build(BuildContext context) {
    final inWindow = GlazeSheetWindowScope.of(context);
    final back = _closePopup ?? widget.onBack;
    final action = widget.action;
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
                        widget.title,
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
          if (_closePopup == null && (widget.why != null || action != null))
            Padding(
              padding: EdgeInsets.fromLTRB(20, inWindow ? 14 : 4, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.why ?? '',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: context.cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (action != null) ...[const SizedBox(width: 12), action],
                ],
              ),
            ),
          Expanded(child: widget.child),
        ],
      ),
    );
  }
}

/// A site's login page, set up so that signing in works in it: scripts,
/// storage and cookies on, and a user agent Google sign-in accepts.
///
/// "Sign in with Google" opens a pop-up that hands the login to the page behind
/// it. The pop-up is shown over the page, which stays loaded: opened in its
/// place instead, Google has nothing to answer and waits forever.
class WebLoginPage extends StatefulWidget {
  final String url;
  final ValueChanged<InAppWebViewController> onCreated;

  /// After a page has loaded, and when the site moves on without loading one.
  /// Not called for a pop-up.
  final ValueChanged<WebUri?> onMoved;

  const WebLoginPage({
    super.key,
    required this.url,
    required this.onCreated,
    required this.onMoved,
  });

  @override
  State<WebLoginPage> createState() => _WebLoginPageState();
}

class _WebLoginPageState extends State<WebLoginPage> {
  /// The native window waiting to be shown, or shown now.
  int? _popup;

  void _setPopup(int? id) {
    if (!mounted) return;
    setState(() => _popup = id);
    context.findAncestorStateOfType<_WebLoginFrameState>()?.showPopup(
      id == null ? null : () => _closePopup(id),
    );
  }

  /// A late close from a pop-up already replaced leaves the new one open.
  void _closePopup(int id) {
    if (_popup == id) _setPopup(null);
  }

  InAppWebViewSettings _settings({required bool opensPopups}) =>
      InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        cacheEnabled: true,
        thirdPartyCookiesEnabled: true,
        supportMultipleWindows: opensPopups,
        isInspectable: false,
        useHybridComposition: true,
        // Drops WebView2's native `Edg/…` token (rejected by Google sign-in)
        // while keeping the Chrome version Cloudflare checks against the client
        // hints. Null on mobile: the native one is kept.
        userAgent: janitorWebViewUserAgent,
      );

  WebViewEnvironment? get _environment =>
      defaultTargetPlatform == TargetPlatform.windows
      ? chatWebViewEnvironment
      : null;

  /// Claims drags, so the page scrolls instead of the sheet.
  static final _drags = {
    Factory<VerticalDragGestureRecognizer>(VerticalDragGestureRecognizer.new),
    Factory<HorizontalDragGestureRecognizer>(
      HorizontalDragGestureRecognizer.new,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final popup = _popup;
    return PopScope(
      canPop: popup == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && popup != null) _closePopup(popup);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          InAppWebView(
            initialUrlRequest: URLRequest(url: WebUri(widget.url)),
            initialSettings: _settings(opensPopups: true),
            webViewEnvironment: _environment,
            gestureRecognizers: _drags,
            onWebViewCreated: widget.onCreated,
            onLoadStop: (_, url) => widget.onMoved(url),
            onUpdateVisitedHistory: (_, url, _) => widget.onMoved(url),
            onCreateWindow: (_, action) async {
              if (!mounted) return false;
              _setPopup(action.windowId);
              return true;
            },
          ),
          if (popup != null)
            BlockSemantics(
              child: InAppWebView(
                key: ValueKey(popup),
                windowId: popup,
                initialSettings: _settings(opensPopups: false),
                webViewEnvironment: _environment,
                gestureRecognizers: _drags,
                onCloseWindow: (_) => _closePopup(popup),
              ),
            ),
        ],
      ),
    );
  }
}
