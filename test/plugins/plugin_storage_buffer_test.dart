import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_file_store.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_frame_documents.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_storage_buffer.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_store.dart';

void main() {
  late Directory temp;
  late PluginFileStore store;
  late File file;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('plugin_storage_test');
    store = PluginFileStore(dataDir: '${temp.path}/plugin_data/x.a');
    file = File('${store.dataDir}/storage.json');
  });
  tearDown(() => temp.delete(recursive: true));

  test('writes that come close together become one', () async {
    var writes = 0;
    await Directory(store.dataDir).create(recursive: true);
    final watch = Directory(store.dataDir).watch().listen((e) {
      if (e.path.endsWith('storage.json') ||
          (e is FileSystemMoveEvent &&
              '${e.destination}'.endsWith('storage.json'))) {
        writes++;
      }
    });
    await Future.wait([
      for (var i = 0; i < 50; i++) store.updateStorage((s) => s['k$i'] = '$i'),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await watch.cancel();
    expect(jsonDecode(await file.readAsString()), hasLength(50));
    // A few events for the one file, not fifty.
    expect(writes, lessThan(10));
  });

  test('whoever reads sees what is not on disk yet', () async {
    final pending = store.updateStorage((s) => s['k'] = 'new');
    final other = PluginFileStore(dataDir: store.dataDir);
    expect(await other.readStorage(), {'k': 'new'});
    expect(await file.exists(), isFalse);
    await store.flushStorage();
    expect(jsonDecode(await file.readAsString()), {'k': 'new'});
    await pending;
    expect(PluginStorageBuffer.pending(store.dataDir), isNull);
  });

  test('changes made in turn keep their order across a write', () async {
    final all = <Future<void>>[];
    for (var i = 0; i < 5; i++) {
      all.add(store.updateStorage((s) => s['log'] = '${s['log'] ?? ''}$i'));
      if (i == 2) await store.flushStorage();
    }
    await Future.wait(all);
    expect(await store.readStorage(), {'log': '01234'});
  });

  test('a write over the cap is refused at once and alone', () async {
    final kept = store.updateStorage((s) => s['a'] = 'x');
    final watch = Stopwatch()..start();
    await expectLater(
      store.updateStorage(
        (s) => s['b'] = 'x' * PluginFileStore.maxStorageBytes,
      ),
      throwsStateError,
    );
    expect(watch.elapsed, lessThan(PluginStorageBuffer.delay));
    await kept;
    expect(await store.readStorage(), {'a': 'x'});
    // The count follows what is kept.
    final almost = 'x' * (PluginFileStore.maxStorageBytes - 1);
    await store.updateStorage(
      (s) => s
        ..clear()
        ..['a'] = almost,
    );
    await expectLater(
      store.updateStorage((s) => s['b'] = ''),
      throwsStateError,
    );
  });

  test('an uninstalled plugin\'s folder does not come back', () async {
    final plugins = PluginStore.inAppData(temp.path);
    final late = store.updateStorage((s) => s['k'] = 'v');
    await store.readStorage();
    await plugins.uninstall('x.a');
    await late;
    await Future<void>.delayed(PluginStorageBuffer.delay * 2);
    expect(await Directory(store.dataDir).exists(), isFalse);
  });

  test('saved values are encoded once for all frames', () {
    const documents = PluginFrameDocuments(sdk: '');
    var reads = 0;
    final storage = _Counted({'k': '</script>'}, () => reads++);
    final plugin = {'pluginId': 'x.a', 'main': 'go()', 'storage': storage};
    String frame() => documents.main(
      plugin,
      documents.boot(
        plugin,
        'main',
        channel: 'p0:',
        insets: const {},
        frame: 'f',
        key: 'k',
        relay: false,
      ),
    );
    final first = frame();
    expect(first, contains(r'"storage":{"k":"\u003c/script>"}'));
    final once = reads;
    expect(once, greaterThan(0));
    expect(frame(), first);
    expect(reads, once);
  });
}

class _Counted extends MapBase<String, String> {
  _Counted(this._map, this._onRead);
  final Map<String, String> _map;
  final void Function() _onRead;

  @override
  String? operator [](Object? key) {
    _onRead();
    return _map[key];
  }

  @override
  void operator []=(String key, String value) => _map[key] = value;
  @override
  void clear() => _map.clear();
  @override
  Iterable<String> get keys => _map.keys;
  @override
  String? remove(Object? key) => _map.remove(key);
}
