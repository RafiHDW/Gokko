import 'dart:convert';

import 'chat_bridge_controller.dart';
import 'chat_webview_keep_alive.dart';

/// Outgoing theme-related commands: applyTheme, font, background
/// image/noise, performance mode. These all touch the WebView's CSS
/// variables and rendering pipeline.
class ThemeBridgeCommands {
  final ChatBridgeController _host;

  ThemeBridgeCommands(this._host);

  ChatWebViewThemeCache? get _cache =>
      chatWebViewKeepAliveForPlatform() != null ? chatWebViewThemeCache : null;

  Future<void> _sendCached(
    String slot,
    Object key,
    Future<void> Function() send,
  ) {
    final cache = _cache;
    if (cache != null && cache.matches(slot, key)) {
      return Future.value();
    }
    cache?.put(slot, key);
    return send().catchError((Object e, StackTrace st) {
      cache?.invalidate(slot, key);
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<void> setBackgroundNoise(double opacity, double intensity) {
    final op = opacity.toStringAsFixed(3);
    final inten = intensity.toStringAsFixed(3);
    return _sendCached(
      'bgNoise',
      (op, inten),
      () => _host.evalJs('window.bridge?.setBackgroundNoise($op, $inten)'),
    );
  }

  /// Background darkening is not passed here — it rides on the `bg-dim`
  /// theme variable ([applyTheme]), which paints a black overlay over the
  /// in-WebView background copy instead of making it translucent.
  Future<void> setBackgroundImage(String? src, int blur) {
    final url = (src == null || src.isEmpty)
        ? null
        : _host.resolveLocalFileUrl(src);
    final effectiveBlur = url == null ? 0 : blur;
    final encoded = url == null ? 'null' : jsonEncode(url);
    return _sendCached(
      'bgImage',
      (url, effectiveBlur),
      () => _host.evalJs(
        'window.bridge?.setBackgroundImage($encoded, $effectiveBlur)',
      ),
    );
  }

  Future<void> setChatFont({
    String? fontName,
    String? fontDataUrl,
    required double fontSize,
    required double letterSpacing,
  }) {
    final size = fontSize.toStringAsFixed(1);
    final spacing = letterSpacing.toStringAsFixed(2);
    return _sendCached('chatFont', (fontName, fontDataUrl, size, spacing), () {
      final name = jsonEncode(fontName);
      final url = jsonEncode(fontDataUrl);
      return _host.evalJs(
        'window.bridge?.setChatFont($name, $url, $size, $spacing)',
      );
    });
  }

  Future<void> applyTheme(Map<String, String> theme) {
    final normalizedTheme = Map<String, String>.from(theme);
    if (normalizedTheme.containsKey('chat-layout')) {
      normalizedTheme['chat-layout'] = _host.normalizeLayout(
        normalizedTheme['chat-layout'],
      );
    }
    final json = jsonEncode(normalizedTheme);
    return _sendCached('theme', json, () => _host.callJs('applyTheme', json));
  }

  /// The theme's own message layout: its template and page stylesheet, as
  /// JSON (`renderer/theme_layout.js`). An empty string takes it away and puts
  /// every message back to the built-in layout.
  Future<void> setThemeLayout(String? layoutJson) {
    final value = layoutJson ?? '';
    return _sendCached(
      'themeLayout',
      value,
      () => _host.callJs('setThemeLayout', value),
    );
  }

  Future<void> setPerformanceMode(bool enabled) {
    return _host.evalJs('window.bridge?.setPerformanceMode($enabled)');
  }
}
