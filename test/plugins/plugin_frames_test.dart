import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_frame_documents.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_frames.dart';

Map<String, Object?> _plugin(
  String id, {
  String? main = 'go()',
  List<Map<String, Object?>> panels = const [],
  Object network = false,
  bool onePage = false,
}) => {
  'pluginId': id,
  'package': 'http://127.0.0.1:1/plugins/$id/',
  'main': main,
  'mainPath': 'main.js',
  'onePage': onePage,
  'panels': panels,
  'network': network,
  'storage': {'saved': 'private'},
  'config': {'key': 'private'},
  'events': <String>[],
};

const _panel = {
  'id': 'side',
  'src': 'side.html',
  'placement': 'chat',
  'order': 10,
  'html': '<p>panel source</p>',
};
const _below = {
  'id': 'below',
  'src': 'below.html',
  'placement': 'message',
  'order': 10,
  'html': '<p>message source</p>',
};

void main() {
  late List<Map<String, dynamic>> calls;
  late List<String> documents;
  late List<String> emits;
  late List<Map<String, dynamic>> network;
  late List<Map<String, dynamic>> requests;
  late bool served;
  late PluginFrames frames;

  setUp(() {
    calls = [];
    documents = [];
    emits = [];
    network = [];
    requests = [];
    served = true;
    frames = PluginFrames(
      serve: (id, path, document) async {
        if (!served) return null;
        documents.add(document);
        return 'http://127.0.0.1:1/plugins/$id/$path?glaze-frame=1';
      },
      dispatch: (request) async {
        calls.add(request);
        return {'ok': true, 'result': 'done'};
      },
      fileScripts: (id, handler) async => handler == 'csv'
          ? [
              {'name': 'csv.js', 'source': 'csv()'},
            ]
          : null,
      onEmit: (from, emit) => emits.add('${from.name}:${jsonEncode(emit)}'),
      onNetwork: network.add,
      onHttpRequest: requests.add,
    );
    frames.start({
      'sdk': 'sdk()',
      'rtcToken': 'rtc-token',
      'plugins': [
        _plugin('a', panels: [_panel, _below]),
        _plugin('b', network: true),
      ],
    }, relay: true);
  });

  Future<Map<String, dynamic>> open(
    String plugin,
    String kind, {
    PluginPage page = PluginPage.chat,
    Map<String, Object?> more = const {},
  }) => frames.handle(page, {
    'op': 'open',
    'pluginId': plugin,
    'kind': kind,
    'channel': 'p0a:',
    'insets': {'topSafe': 3},
    ...more,
  });

  /// The frame's side: what its document told it.
  ({String frame, List<int> key}) bootOf(String document) {
    final json = RegExp(
      r'window\.__pluginBoot=(\{.*?\});</script>',
    ).firstMatch(document)!.group(1)!;
    final boot = jsonDecode(json) as Map<String, dynamic>;
    final hex = boot['key'] as String;
    return (
      frame: boot['frame'] as String,
      key: [
        for (var i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ],
    );
  }

  Map<String, dynamic> sign(
    ({String frame, List<int> key}) as,
    int seq,
    Map<String, Object?> body,
  ) {
    final text = jsonEncode(body);
    return {
      'frame': as.frame,
      'seq': seq,
      'body': text,
      'mac': signPluginMessage(as.key, seq, text),
    };
  }

  Map<String, Object?> toast(String text) => {
    'kind': 'call',
    'method': 'ui.toast',
    'params': [text],
  };

  Future<({String frame, List<int> key})> running(
    String plugin, [
    String kind = 'main',
    PluginPage page = PluginPage.chat,
    Map<String, Object?> more = const {},
  ]) async {
    final answer = await open(plugin, kind, page: page, more: more);
    expect(answer['ok'], true, reason: '$answer');
    return bootOf(documents.last);
  }

  test('a signed call runs for the plugin the frame was made for', () async {
    final a = await running('a');
    final result = await frames.handle(PluginPage.chat, {
      ...sign(a, 1, {...toast('hi'), 'pluginId': 'b', 'messageId': 'm9'}),
      'pluginId': 'b',
      'messageId': 'm9',
    });
    expect(result, {'ok': true, 'result': 'done'});
    expect(calls, [
      {
        'pluginId': 'a',
        'messageId': null,
        'method': 'ui.toast',
        'params': ['hi'],
      },
    ]);
  });

  test('a message panel speaks for its message', () async {
    final a = await running('a', 'message', PluginPage.chat, {
      'panelId': 'below',
      'messageId': 'm1',
    });
    await frames.handle(PluginPage.chat, sign(a, 1, toast('x')));
    expect(calls.single['messageId'], 'm1');
  });

  test('nothing unsigned, altered or repeated is taken', () async {
    final a = await running('a');
    final b = await running('b');
    final good = sign(a, 1, toast('hi'));
    final refused = <Map<String, dynamic>>[
      {'pluginId': 'a', 'method': 'ui.toast', 'params': <Object?>[]},
      {...good, 'mac': ''},
      {...good, 'mac': '0' * 64},
      {...good, 'mac': null},
      {...good, 'seq': 2},
      {...good, 'seq': '1'},
      {...good, 'body': jsonEncode(toast('other'))},
      // Another frame's key does not fit.
      {...good, 'frame': b.frame},
      {...sign(b, 1, toast('hi')), 'frame': a.frame},
      {...good, 'frame': 'nope'},
      sign(a, 0, toast('hi')),
      sign(a, 7, {'kind': 'other'}),
    ];
    for (final message in refused) {
      final answer = await frames.handle(PluginPage.chat, message);
      expect(answer['ok'], false, reason: '$message');
    }
    expect(calls, isEmpty);
    expect((await frames.handle(PluginPage.chat, good))['ok'], true);
    expect((await frames.handle(PluginPage.chat, good))['ok'], false);
    expect(calls, hasLength(1));
  });

  test('messages may arrive out of order, each once', () async {
    final a = await running('a');
    for (final seq in [3, 1, 2, 3000, 2999]) {
      final answer = await frames.handle(
        PluginPage.chat,
        sign(a, seq, toast('$seq')),
      );
      expect(answer['ok'], true, reason: '$seq');
    }
    for (final seq in [2, 4, 1000, 2999, 3000]) {
      final answer = await frames.handle(
        PluginPage.chat,
        sign(a, seq, toast('$seq')),
      );
      expect(answer['ok'], false, reason: '$seq');
    }
    expect(calls, hasLength(5));
  });

  test('a long message is checked like any other', () async {
    final a = await running('a');
    final long = sign(a, 1, toast('é' * 300000));
    final answers = await Future.wait([
      frames.handle(PluginPage.chat, long),
      frames.handle(PluginPage.chat, long),
    ]);
    expect(answers.where((x) => x['ok'] == true), hasLength(1));
    expect(calls, hasLength(1));
  });

  test('a closed frame, and every frame after a restart, is refused', () async {
    final a = await running('a');
    final long = frames.handle(
      PluginPage.chat,
      sign(a, 1, toast('é' * 300000)),
    );
    await frames.handle(PluginPage.chat, {'op': 'close', 'frame': a.frame});
    expect((await long)['ok'], false);
    expect(
      (await frames.handle(PluginPage.chat, sign(a, 2, toast('x'))))['ok'],
      false,
    );
    final again = await running('a');
    frames.stop();
    expect(
      (await frames.handle(PluginPage.chat, sign(again, 1, toast('x'))))['ok'],
      false,
    );
    expect(calls, isEmpty);
    expect((await open('a', 'main'))['ok'], false);
  });

  test('a frame counts only in the page it was made in', () async {
    final a = await running('a', 'panel', PluginPage.layer, {
      'panelId': 'side',
    });
    final message = sign(a, 1, toast('x'));
    expect((await frames.handle(PluginPage.chat, message))['ok'], false);
    await frames.handle(PluginPage.chat, {'op': 'close', 'frame': a.frame});
    expect((await frames.handle(PluginPage.layer, message))['ok'], true);
  });

  test('only frames the running plugins declare are made', () async {
    final refused = [
      await open('c', 'main'),
      await open('a', 'other'),
      await open('b', 'panel', more: {'panelId': 'side'}),
      await open('a', 'panel', more: {'panelId': 'below'}),
      await open('a', 'message', more: {'panelId': 'below'}),
      await open('a', 'file', more: {'handlerId': 'pdf'}),
      await open('a', 'main', more: {'channel': '"</script>'}),
    ];
    expect(refused.every((x) => x['ok'] == false), true);
    expect(documents, isEmpty);
    expect((await open('a', 'file', more: {'handlerId': 'csv'}))['ok'], true);
    expect(documents.single, contains('csv()'));
  });

  test('the page is told nothing a frame keeps to itself', () async {
    final setup = jsonEncode(frames.pageSetup('chat'));
    final answer = jsonEncode(
      await open('a', 'panel', more: {'panelId': 'side'}),
    );
    final boot = bootOf(documents.last);
    final key = boot.key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    for (final hidden in ['private', 'source', 'go()', 'rtc-token', key]) {
      expect(setup, isNot(contains(hidden)));
      expect(answer, isNot(contains(hidden)));
    }
    expect(documents.last, contains(key));
    expect(documents.last, contains('panel source'));
    // Only a plugin that may reach any host gets WebRTC back.
    expect(documents.last, isNot(contains('rtc-token')));
    await open('b', 'main');
    expect(documents.last, contains('rtc-token'));
  });

  test('keys and ids are new for every frame', () async {
    final seen = <String>{};
    for (var i = 0; i < 20; i++) {
      final boot = await running('a');
      seen
        ..add(boot.frame)
        ..add('${boot.key}');
      expect(boot.key, hasLength(32));
    }
    expect(seen, hasLength(40));
  });

  test('emits and network reports carry the frame\'s plugin', () async {
    final a = await running('a');
    await frames.handle(
      PluginPage.chat,
      sign(a, 1, {'kind': 'emit', 'event': 'ping', 'detail': 1}),
    );
    await frames.handle(
      PluginPage.chat,
      sign(a, 2, {
        'kind': 'net',
        'host': 'x.example',
        'blocked': true,
        'pluginId': 'b',
      }),
    );
    await frames.handle(
      PluginPage.chat,
      sign(a, 3, {'kind': 'req', 'phase': 'start', 'id': '1', 'pluginId': 'b'}),
    );
    expect(emits, ['chat:{"pluginId":"a","event":"ping","detail":1}']);
    expect(network.single, {
      'pluginId': 'a',
      'host': 'x.example',
      'blocked': true,
    });
    expect(requests.single['pluginId'], 'a');
  });

  test('a frame that left its document is closed and logged', () async {
    final a = await running('a');
    await frames.handle(PluginPage.chat, {'op': 'gone', 'frame': a.frame});
    expect(network.single['host'], 'navigation');
    expect(
      (await frames.handle(PluginPage.chat, sign(a, 1, toast('x'))))['ok'],
      false,
    );
    // Any host is allowed to this one: leaving is not a block.
    final b = await running('b');
    await frames.handle(PluginPage.chat, {'op': 'gone', 'frame': b.frame});
    expect(network, hasLength(1));
  });

  test('an unanswered subscription is asked for once', () async {
    final a = await running('a');
    for (var i = 1; i <= 3; i++) {
      await frames.handle(
        PluginPage.chat,
        sign(a, i, {
          'kind': 'call',
          'method': 'events.subscribe',
          'params': ['send'],
        }),
      );
    }
    expect(calls, hasLength(1));
  });

  test('no frame without a place to serve it from', () async {
    served = false;
    expect(
      (await open('a', 'main'))['error'],
      containsPair('code', 'unavailable'),
    );
  });

  test('new frames start with the variables as they are now', () async {
    frames
      ..updateVars('a', 'chat', {'mood': 'calm'})
      ..update('a', {
        'i18n': {'locale': 'ru'},
      });
    await open('a', 'main');
    expect(documents.last, contains('"chat":{"mood":"calm"}'));
    expect(documents.last, contains('"locale":"ru"'));
  });

  group('documents', () {
    final corpus =
        jsonDecode(
              File(
                'test/webview_js/corpus/plugin_documents.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final payload = corpus['payload'] as Map<String, dynamic>;
    final given = corpus['given'] as Map<String, dynamic>;
    final builder = PluginFrameDocuments(
      sdk: payload['sdk'] as String,
      compat: payload['compat'] as Map<String, dynamic>,
      rtcToken: payload['rtcToken'] as String,
    );
    for (final raw in corpus['cases'] as List) {
      final c = raw as Map<String, dynamic>;
      test(c['name'] as String, () {
        final plugin = c['plugin'] as Map<String, dynamic>;
        final ask = c['ask'] as Map<String, dynamic>? ?? const {};
        final kind = c['kind'] as String;
        Map<String, Object?> boot([Map<String, Object?> extra = const {}]) =>
            builder.boot(
              plugin,
              kind,
              channel: given['channel'] as String,
              insets: given['insets'] as Map<String, dynamic>,
              frame: given['frame'] as String,
              key: given['key'] as String,
              relay: given['relay'] as bool,
              extra: extra,
            );
        final panel = PluginFrameDocuments.panelsOf(
          plugin,
        ).where((p) => p['id'] == ask['panelId']).firstOrNull;
        final document = switch (kind) {
          'main' => builder.main(plugin, boot()),
          'file' => builder.scripts(plugin, boot(), [
            for (final s in ask['scripts'] as List)
              Map<String, String>.from(s as Map),
          ]),
          _ when PluginFrameDocuments.isOnePage(plugin) => builder.onePage(
            plugin,
            boot({'panelId': 'one', 'main': true}),
          ),
          _ => builder.panel(
            plugin,
            boot({'panelId': ask['panelId'], 'messageId': ?ask['messageId']}),
            '${panel!['html']}',
          ),
        };
        final expected = c['expect'] as Map<String, dynamic>;
        expect(PluginFrameDocuments.policyFor(plugin), expected['policy']);
        expect(document, expected['doc']);
      });
    }
  });
}
