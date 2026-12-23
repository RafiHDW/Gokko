import 'dart:convert';

import 'package:flutter/material.dart';
// The plugin does not export the platform classes a fake has to extend.
// ignore: depend_on_referenced_packages
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

/// Stands in for the chat page, so the whole chat screen can be pumped.
///
/// It answers the start-up handshake, records every call the app makes into
/// the page ([calls]), and plays back what the page would report ([emit]). It
/// renders no messages: in an image its area only says where they would be.
class FakeChatPage extends InAppWebViewPlatform {
  FakeChatPage._();

  static FakeChatPage install() {
    final page = FakeChatPage._();
    InAppWebViewPlatform.instance = page;
    return page;
  }

  static int _loads = 0;

  final List<String> sources = [];

  /// What a script run in the page returns, by its exact source. For pages
  /// that are not the chat, such as a site's login.
  final Map<String, Object?> answers = {};

  /// The address every view was opened at, oldest first.
  final List<String?> opened = [];
  final List<_FakeController> _controllers = [];

  /// The views on screen, by the pop-up they show; null is an ordinary page.
  final Map<int?, PlatformInAppWebViewWidgetCreationParams> _shown = {};

  /// The pop-ups on screen now.
  List<int> get popups => _shown.keys.nonNulls.toList();

  /// The page opens a pop-up. Answers whether the app took it.
  Future<bool?> openPopup(int id) async {
    final params = _shown[null]!;
    if (params.initialSettings?.supportMultipleWindows != true) return false;
    return params.onCreateWindow?.call(
      params.controllerFromPlatform!(_controllers.first),
      CreateWindowAction(
        windowId: id,
        isForMainFrame: true,
        request: URLRequest(url: WebUri('https://accounts.example/signin')),
      ),
    );
  }

  /// The pop-up closes itself, as Google's does when it is done.
  void closePopup(int id) {
    final params = _shown[id]!;
    params.onCloseWindow?.call(
      params.controllerFromPlatform!(_controllers.last),
    );
  }

  /// How many native views were created. One per chat visit; a second one while
  /// the chat stays open means the page was thrown away.
  int get views => _controllers.length;

  /// The `window.bridge` methods called so far, oldest first.
  List<String> get calls => [
    for (final source in sources)
      for (final match in RegExp(
        r'window\.bridge\?*\.(\w+)',
      ).allMatches(source))
        match.group(1)!,
  ];

  int count(String method) => calls.where((call) => call == method).length;

  /// The messages handed over by the last full list.
  List<String> get lastFullListIds {
    final source = sources.lastWhere((s) => s.contains('.setMessages('));
    return [
      for (final match in RegExp(
        r'\\*"id\\*":\\*"([^"\\]+)',
      ).allMatches(source))
        match.group(1)!,
    ];
  }

  /// Fires a page event at the app, as the page's own script would.
  Future<Object?> emit(String handler, List<Object?> args) async {
    final callback = _controllers.last.handlers[handler];
    if (callback == null) throw StateError('no handler for $handler');
    return Function.apply(callback, [
      JavaScriptHandlerFunctionData(
        args: args,
        isMainFrame: true,
        origin: WebUri('https://chat.test'),
        requestUrl: WebUri('https://chat.test/index.html'),
      ),
    ]);
  }

  /// An event of the page's own controls (scroll buttons, context card).
  Future<Object?> intent(String type, [Map<String, Object?> data = const {}]) =>
      emit('onChromeIntent', [
        _controllers.last.keyOut,
        jsonEncode({'t': type, 'd': data}),
      ]);

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _FakeView(this, params);

  @override
  PlatformWebViewFeature createPlatformWebViewFeatureStatic() =>
      throw UnimplementedError();

  @override
  PlatformInAppWebViewController createPlatformInAppWebViewControllerStatic() =>
      _FakeController(this);

  @override
  PlatformAssetsPathHandler createPlatformAssetsPathHandler(
    PlatformAssetsPathHandlerCreationParams params,
  ) => _FakePathHandler(params);
}

class _FakePathHandler extends PlatformAssetsPathHandler {
  _FakePathHandler(super.params) : super.implementation();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeView extends PlatformInAppWebViewWidget {
  _FakeView(this.page, PlatformInAppWebViewWidgetCreationParams params)
    : super.implementation(params);

  final FakeChatPage page;

  @override
  Widget build(BuildContext context) => _FakeViewHost(page, params);

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;

  @override
  void dispose() {}
}

class _FakeViewHost extends StatefulWidget {
  const _FakeViewHost(this.page, this.params);

  final FakeChatPage page;
  final PlatformInAppWebViewWidgetCreationParams params;

  @override
  State<_FakeViewHost> createState() => _FakeViewHostState();
}

class _FakeViewHostState extends State<_FakeViewHost> {
  @override
  void initState() {
    super.initState();
    final controller = _FakeController(widget.page);
    widget.page._controllers.add(controller);
    widget.page._shown[widget.params.windowId] = widget.params;
    widget.page.opened.add(widget.params.initialUrlRequest?.url?.toString());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.params.onWebViewCreated?.call(
        widget.params.controllerFromPlatform!(controller),
      );
    });
  }

  @override
  void dispose() {
    if (identical(widget.page._shown[widget.params.windowId], widget.params)) {
      widget.page._shown.remove(widget.params.windowId);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Center(
    child: Text(
      'messages are drawn by the web page',
      style: TextStyle(color: Color(0xFF777777), fontSize: 11),
    ),
  );
}

class _FakeController extends PlatformInAppWebViewController {
  _FakeController(this.page)
    : pageId = 'page-${FakeChatPage._loads++}',
      super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 0),
      );

  final FakeChatPage page;
  final String pageId;
  final Map<String, Function> handlers = {};
  String get keyOut => 'out';

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    page.sources.add(source);
    if (page.answers.containsKey(source)) return page.answers[source];
    if (source.startsWith('typeof window.bridge')) return true;
    if (source.contains('__glazeChrome.pageId')) return pageId;
    if (source.contains('__glazeChrome.handshake')) return 'in:$keyOut';
    return null;
  }

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const <String, dynamic>{},
    ContentWorld? contentWorld,
  }) async {
    page.sources.add(functionBody);
    return null;
  }

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required Function callback,
  }) => handlers[handlerName] = callback;

  @override
  Future<bool> isLoading() async => false;

  @override
  Future<void> disposeKeepAlive(InAppWebViewKeepAlive keepAlive) async {}

  @override
  void dispose({bool isKeepAlive = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
