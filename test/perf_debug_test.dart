import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/debug/perf_debug.dart';

void main() {
  test('Chat WebView profiling is inert without its compile-time define', () {
    PerfDebug.resetChatWebViewSnapshot();
    PerfDebug.chatScreenBuilt();
    PerfDebug.chatWebViewWidgetInitialized();
    PerfDebug.chatWebViewInitAttempted();
    PerfDebug.chatWebViewSyncResult(
      runMessageSync: true,
      sessionSwitched: true,
    );

    final snapshot = PerfDebug.chatWebViewSnapshot();
    if (!PerfDebug.logChatWebView) {
      expect(snapshot.chatScreenBuilds, 0);
      expect(snapshot.widgetInits, 0);
      expect(snapshot.initAttempts, 0);
      expect(snapshot.syncUpdates, 0);
    }
  });

  test('frameBudgetMsForRefreshRate scales for high-refresh displays', () {
    expect(
      PerfDebug.frameBudgetMsForRefreshRate(120),
      closeTo(1000 / 120, 0.01),
    );
    expect(PerfDebug.frameBudgetMsForRefreshRate(90), closeTo(1000 / 90, 0.01));
    expect(PerfDebug.frameBudgetMsForRefreshRate(60), closeTo(1000 / 60, 0.01));
    expect(
      PerfDebug.frameBudgetMsForRefreshRate(null),
      closeTo(1000 / 60, 0.01),
    );
    expect(PerfDebug.frameBudgetMsForRefreshRate(0), closeTo(1000 / 60, 0.01));
    expect(
      PerfDebug.frameBudgetMsForRefreshRate(double.nan),
      closeTo(1000 / 60, 0.01),
    );
    expect(PerfDebug.frameBudgetMsForRefreshRate(30), 17.0);
  });
}
