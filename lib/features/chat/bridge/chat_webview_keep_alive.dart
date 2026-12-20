import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Tracks the last theme, layout, font and background payloads pushed to the
/// shared keep-alive WebView so reopening a chat skips re-sending unchanged
/// values (including multi-megabyte embedded font data URLs).
class ChatWebViewThemeCache {
  final Map<String, Object> _entries = {};

  bool matches(String slot, Object key) => _entries[slot] == key;

  void put(String slot, Object key) => _entries[slot] = key;

  void invalidate(String slot, Object key) {
    if (_entries[slot] == key) _entries.remove(slot);
  }

  void clear() => _entries.clear();
}

final chatWebViewKeepAlive = InAppWebViewKeepAlive();
final chatWebViewThemeCache = ChatWebViewThemeCache();

/// Drops cached theme/font/background keys so the next chat init re-sends them
/// after a page reload or WebView process restart.
void clearChatWebViewThemeCache() {
  chatWebViewThemeCache.clear();
}

/// Mobile preloads the chat WebView at app startup and reuses it when a chat
/// opens. Desktop creates the WebView when the chat opens, so there is no
/// preloaded instance to attach to. Enabling keep-alive on Windows was
/// attempted but caused silent crashes, so it remains disabled. On Linux the
/// WPE plugin names the view's method channel after its numeric id while the
/// Dart side listens on the keep-alive id, so a keep-alive view never gets its
/// load or JS handler callbacks.
InAppWebViewKeepAlive? chatWebViewKeepAliveForPlatform() {
  if (defaultTargetPlatform == TargetPlatform.windows) return null;
  if (defaultTargetPlatform == TargetPlatform.linux) return null;
  return chatWebViewKeepAlive;
}
