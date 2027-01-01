import 'dart:convert';
import 'dart:typed_data';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/services/credentials/secret_prefs.dart';
import 'package:glaze_flutter/features/cloud_sync/cloud_versions.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_publication.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_service.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_repo_interfaces.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../k9/stale_sync_harness.dart';

/// A cloud that knows versions, like Dropbox and Google Drive.
class _Cloud extends SharedFakeCloud implements CloudVersions {
  final _versions = <String, int>{};
  var _next = 0;
  int looks = 0;
  final downloads = <String>[];

  /// Called once, right before the manifest is written over.
  Future<void> Function()? beforePublish;

  /// Called once, right before a push announces what it will change.
  Future<void> Function()? beforeNotice;

  /// A file that arrives after the others.
  String? slow;

  @override
  Future<void> upload(String path, String data) async {
    if (path.startsWith(SyncPublication.folder)) {
      final first = beforeNotice;
      beforeNotice = null;
      await first?.call();
    }
    await super.upload(path, data);
    _versions[path] = ++_next;
  }

  /// What happens on a device while the file at a path is on its way to it.
  final whileDownloading = <String, void Function()>{};

  @override
  Future<String> download(String path) async {
    downloads.add(path);
    if (path == slow) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final data = await super.download(path);
    whileDownloading.remove(path)?.call();
    return data;
  }

  @override
  Future<String?> versionOf(String path) async {
    looks++;
    return files.containsKey(path) ? '${_versions[path]}' : null;
  }

  @override
  Future<String?> uploadOver(
    String path,
    String data, {
    required String? expected,
  }) async {
    final first = beforePublish;
    beforePublish = null;
    await first?.call();
    final now = files.containsKey(path) ? '${_versions[path]}' : null;
    if (now != expected) throw const CloudMovedException();
    await upload(path, data);
    return '${_versions[path]}';
  }
}

/// Installed plugins, by id, with what their package holds.
class _Plugins extends Fake implements SyncPluginStore {
  final packages = <String, String>{};

  @override
  Future<Map<String, dynamic>> readPackages() async => {
    'plugins': [
      for (final id in packages.keys.toList()..sort())
        {
          'record': {'id': id},
          'hash': packages[id],
        },
    ],
  };

  @override
  Future<Uint8List> pack(String id, {required bool data}) async =>
      Uint8List.fromList(packages[id]!.codeUnits);

  @override
  Future<void> applyPackages(
    Map<String, dynamic> payload,
    Future<Uint8List> Function(String id) download, {
    required bool withData,
  }) async {
    final next = <String, String>{};
    for (final item in payload['plugins'] as List) {
      final id = ((item as Map)['record'] as Map)['id'] as String;
      next[id] = packages[id] == item['hash']
          ? packages[id]!
          : String.fromCharCodes(await download(id));
    }
    packages
      ..clear()
      ..addAll(next);
  }
}

/// A device with Automatic on.
class _Auto {
  final Device d;
  late final SyncService service;

  /// Chats a reply is being written in.
  final Set<String> replying;
  final _Plugins plugins;

  /// Called for every chat that a pull stored.
  void Function(String id)? onChat;

  _Auto._(this.d, this.replying, this.plugins);

  static Future<_Auto> on(String name, SharedFakeCloud cloud) async {
    final d = Device(name, cloud);
    d.prefs['gz_sync_tokens'] = jsonEncode({
      'dropbox': {'access_token': 'a', 'refresh_token': 'r'},
    });
    final replying = <String>{};
    final plugins = _Plugins();
    final auto = _Auto._(d, replying, plugins);
    auto.service = SyncService(
      characterRepo: d.characters,
      chatRepo: d.chats,
      personaRepo: d.personas,
      presetRepo: d.presets,
      apiRepo: d.apiConfigs,
      memoryBookRepo: d.memoryBooks,
      lorebookRepo: d.lorebooks,
      embeddingRepo: EmbeddingStore(),
      imageStorage: d.images,
      themePresetRepo: d.themes,
      trackerSnapshotStore: d.trackerSnapshots,
      trackerValueStore: d.trackerValues,
      studioConfigStore: d.studioConfigs,
      sessionDeletionStore: SessionDeletions(d.chats),
      characterDeletionStore: CharacterDeletions(d.characters, d.chats),
      saveLorebookActivations: (_) async {},
      pluginStore: plugins,
      chatInUse: replying.contains,
      chatStored: (id) async => auto.onChat?.call(id),
      adapterFor: (_) => cloud,
    );
    await d.run(auto.service.init);
    return auto;
  }

  Future<AutoSyncResult> sync({bool changes = true, bool startOver = false}) =>
      d.run(
        () async => (await service.autoSync(
          localChanges: changes,
          startOver: startOver,
        ))!,
      );
}

ChatMessage _said(String id, String text, {String role = 'user'}) =>
    ChatMessage(id: id, role: role, content: text);

ChatSession _chat(List<ChatMessage> messages, {int? at, int index = 0}) =>
    ChatSession(
      id: 'X_$index',
      characterId: 'X',
      sessionIndex: index,
      messages: messages,
      updatedAt: at ?? nowMs(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations({
        'sync_copy_name': '{} (other version)',
        'sync_item_chat': 'Chat {}',
      }),
    );
  });

  late _Cloud cloud;
  late _Auto a;
  late _Auto b;

  /// Both devices hold character X and a chat with one message.
  setUp(() async {
    cloud = _Cloud();
    a = await _Auto.on('A', cloud);
    b = await _Auto.on('B', cloud);
    a.d.characters.data['X'] = character('X', updatedAt: nowMs());
    a.d.chats.data['X_0'] = _chat([_said('m1', 'hello')]);
    await a.sync();
    await b.sync();
  });

  test('it is on until someone turns it off', () async {
    expect(a.service.autoSyncEnabled, isTrue);
    await a.d.run(() => a.service.setAutoSync(false));
    await a.d.run(a.service.init);
    expect(a.service.autoSyncEnabled, isFalse);
  });

  test('what one device does arrives on the other, both ways', () async {
    expect(b.d.chats.data['X_0']!.messages.single.content, 'hello');
    b.d.chats.data['X_0'] = _chat([
      _said('m1', 'hello'),
      _said('m2', 'from the phone'),
    ]);
    await b.sync();
    final result = await a.sync(changes: false);
    expect(result.changed, contains('chat:X_0'));
    expect(a.d.chats.data['X_0']!.messages.last.content, 'from the phone');

    await a.d.deleteChat('X_0');
    await a.d.deleteCharacter('X');
    await a.sync();
    await b.sync(changes: false);
    expect(b.d.characterIds, isEmpty);
    expect(b.d.chats.data, isEmpty);
  });

  test('a chat is announced while the rest is still on its way', () async {
    a.d.chats.data['X_0'] = _chat([
      _said('m1', 'hello'),
      _said('m2', 'on the laptop'),
    ]);
    a.d.characters.data['Y'] = character('Y', updatedAt: nowMs());
    await a.sync();
    final path = cloud.files.keys.firstWhere((p) => p.contains('Y'));
    cloud.slow = path;

    final seen = <String, (String, bool)>{};
    b.onChat = (id) => seen[id] = (
      b.d.chats.data[id]!.messages.last.content,
      b.d.characterIds.contains('Y'),
    );
    await b.sync(changes: false);
    expect(seen, {'X_0': ('on the laptop', false)});
    expect(b.d.characterIds, contains('Y'));
  });

  test('looking costs one request, and writes nothing', () async {
    await a.sync();
    await b.sync();
    await a.sync();
    cloud
      ..looks = 0
      ..uploads.clear()
      ..downloads.clear();
    final idle = await a.sync(changes: false);
    expect(idle.changed, isEmpty);
    expect(cloud.looks, 1);
    expect(cloud.downloads, isEmpty);
    expect(cloud.uploads, isEmpty);

    // Nothing differs although something may have been written.
    await a.sync();
    expect(cloud.uploads, isEmpty);
    // Which is why the other device has nothing to fetch either.
    cloud.downloads.clear();
    await b.sync(changes: false);
    expect(cloud.downloads, isEmpty);
  });

  test('two devices publishing at the same moment lose nothing', () async {
    a.d.characters.data['A1'] = character('A1', updatedAt: nowMs());
    b.d.characters.data['B1'] = character('B1', updatedAt: nowMs());
    // B gets in between A's reading and writing. Preferences are one per
    // process here, so A's are put back afterwards.
    cloud.beforePublish = () async {
      final prefs = await SharedPreferences.getInstance();
      final kept = {for (final k in prefs.getKeys()) k: prefs.get(k)!};
      await b.sync();
      SharedPreferences.setMockInitialValues(kept);
    };
    await a.sync();
    await b.sync(changes: false);
    expect(cloud.manifest!.entries.keys, contains('character:A1'));
    expect(cloud.manifest!.entries.keys, contains('character:B1'));
    expect(a.d.characterIds, ['A1', 'B1', 'X']);
    expect(b.d.characterIds, ['A1', 'B1', 'X']);
  });

  test('a chat continued on both devices is kept twice', () async {
    a.d.chats.data['X_0'] = _chat([
      _said('m1', 'hello'),
      _said('m2', 'on the laptop'),
    ], at: nowMs());
    b.d.chats.data['X_0'] = _chat([
      _said('m1', 'hello'),
      _said('m3', 'on the phone'),
    ], at: nowMs() + 1000);
    b.d.memoryBooks.data['X_0'] = const MemoryBook(
      id: 'memorybook_X_0',
      sessionId: 'X_0',
    );
    await b.sync();
    final result = await a.sync();
    expect(result.copies, ['Chat #0 (other version)']);
    await b.sync(changes: false);
    for (final device in [a, b]) {
      expect(device.d.chats.data['X_0']!.messages.last.content, 'on the phone');
      expect(
        device.d.chats.data['X_1']!.messages.last.content,
        'on the laptop',
      );
    }
    // Settled for good.
    cloud.uploads.clear();
    expect((await a.sync()).copies, isEmpty);
    expect((await b.sync()).copies, isEmpty);
    expect(cloud.uploads, isEmpty);
  });

  test('a chat that only went on is not a conflict to copy', () async {
    // B replied to what A wrote, after both had changed it.
    a.d.chats.data['X_0'] = _chat([_said('m1', 'hello'), _said('m2', 'two')]);
    b.d.chats.data['X_0'] = _chat([
      _said('m1', 'hello'),
      _said('m2', 'two'),
      _said('m3', 'three'),
    ], at: nowMs() - 5000);
    await b.sync();
    final result = await a.sync();
    expect(result.copies, isEmpty);
    expect(a.d.chats.data['X_0']!.messages, hasLength(3));
    expect(a.d.chats.data.keys, ['X_0']);
  });

  test('a greeting each device wrote itself makes no copy', () async {
    a.d.chats.data['X_1'] = _chat([
      _said('ga', 'Welcome', role: 'assistant'),
      _said('m9', 'I say something'),
    ], index: 1);
    b.d.chats.data['X_1'] = _chat(
      [_said('gb', 'Welcome', role: 'assistant')],
      index: 1,
      at: nowMs() + 5000,
    );
    await b.sync();
    expect((await a.sync()).copies, isEmpty);
    await b.sync(changes: false);
    for (final device in [a, b]) {
      expect(device.d.chats.data['X_1']!.messages, hasLength(2));
      expect(device.d.chats.data, hasLength(2));
    }
  });

  test('an edit beats a deletion', () async {
    await a.d.deleteCharacter('X');
    await a.sync();
    b.d.characters.data['X'] = character(
      'X',
      updatedAt: nowMs(),
    ).copyWith(description: 'rewritten');
    await b.sync();
    await a.sync(changes: false);
    expect(a.d.characters.data['X']?.description, 'rewritten');
    expect(b.d.characters.data['X']?.description, 'rewritten');
  });

  test('a character rewritten on both devices is kept twice', () async {
    a.d.characters.data['X'] = character(
      'X',
      updatedAt: nowMs(),
    ).copyWith(description: 'older');
    b.d.characters.data['X'] = character(
      'X',
      updatedAt: nowMs() + 1000,
    ).copyWith(description: 'newer');
    await b.sync();
    expect((await a.sync()).copies, ['X (other version)']);
    await b.sync(changes: false);
    for (final device in [a, b]) {
      expect(device.d.characters.data['X']!.description, 'newer');
      expect(
        {for (final c in device.d.characters.data.values) c.description},
        {'newer', 'older'},
      );
    }
  });

  test('settings changed on both devices are combined', () async {
    a.d.prefs['presetListSortMode'] = 'name';
    b.d.prefs['globalVars'] = '{"mood":"calm"}';
    await b.sync();
    expect((await a.sync()).changed, contains('local_storage:local_storage'));
    await b.sync(changes: false);
    for (final device in [a, b]) {
      expect(device.d.prefs['presetListSortMode'], 'name');
      expect(device.d.prefs['globalVars'], '{"mood":"calm"}');
    }
    b.d.prefs['presetListSortMode'] = 'recent';
    await b.sync();
    await a.sync(changes: false);
    expect(a.d.prefs['presetListSortMode'], 'recent');
  });

  test('two libraries that never met are put together', () async {
    final fresh = _Cloud();
    final phone = await _Auto.on('phone', fresh);
    final laptop = await _Auto.on('laptop', fresh);
    phone.d
      ..characters.data['P'] = character('P', updatedAt: nowMs())
      ..lorebooks.data['L1'] = lorebook('L1')
      ..presets.data['R1'] = preset('R1');
    laptop.d
      ..characters.data['Q'] = character('Q', updatedAt: nowMs())
      ..lorebooks.data['L2'] = lorebook('L2')
      ..presets.data['R2'] = preset('R2');
    await phone.sync();
    expect((await laptop.sync()).copies, isEmpty);
    await phone.sync(changes: false);
    for (final device in [phone, laptop]) {
      expect(device.d.characterIds, ['P', 'Q']);
      expect(device.d.lorebookIds, ['L1', 'L2']);
      expect(device.d.presetIds, ['R1', 'R2']);
    }
  });

  test('a deleted cloud copy is not filled again unasked', () async {
    cloud.files.clear();
    await expectLater(a.sync(), throwsA(isA<CloudCopyGoneException>()));
    expect(cloud.files, isEmpty);
    expect(a.d.characterIds, ['X']);

    final result = await a.sync(startOver: true);
    expect(result.unfinished, isFalse);
    expect(cloud.manifest!.entries.keys, contains('character:X'));
    expect(cloud.manifest!.entries.keys, contains('chat:X_0'));
    // The other one joins in again without a word.
    expect((await b.sync()).copies, isEmpty);
    expect(b.d.characterIds, ['X']);
  });

  test('an interrupted upload goes on where it stopped', () async {
    a.d.characters.data['A1'] = character('A1', updatedAt: nowMs());
    a.d.characters.data['A2'] = character('A2', updatedAt: nowMs());
    cloud.uploadFailures.add(cloudPath('character', 'A2'));
    await expectLater(a.sync(), throwsA(anything));
    cloud.uploadFailures.clear();
    await a.sync();
    await b.sync(changes: false);
    expect(b.d.characterIds, ['A1', 'A2', 'X']);
  });

  test('a cloud that cannot tell versions still works', () async {
    final plain = SharedFakeCloud();
    final one = await _Auto.on('one', plain);
    final two = await _Auto.on('two', plain);
    one.d.characters.data['X'] = character('X', updatedAt: nowMs());
    await one.sync();
    await two.sync(changes: false);
    expect(two.d.characterIds, ['X']);
  });

  test('what is written during a sync is not lost', () async {
    a.d.personas.data['P'] = const Persona(id: 'P', name: 'P', prompt: 'old');
    await a.sync();
    await b.sync();
    b.d.characters.data['C'] = character('C', updatedAt: nowMs());
    await b.sync();
    // Neither of these has anything to do with what arrives.
    cloud.whileDownloading[cloudPath('character', 'C')] = () {
      a.d.personas.data['P'] = const Persona(id: 'P', name: 'P', prompt: 'new');
      a.d.chats.data['X_0'] = _chat([
        _said('m1', 'hello'),
        _said('m2', 'meanwhile'),
      ]);
    };
    await a.sync(changes: false);
    expect(a.d.characterIds, ['C', 'X']);
    expect((await a.sync()).copies, isEmpty);
    expect((await b.sync(changes: false)).copies, isEmpty);
    for (final device in [a, b]) {
      expect(device.d.personas.data.values.single.prompt, 'new');
      expect(device.d.chats.data.values.single.messages, hasLength(2));
    }
  });

  test('what is written right after an entry arrived goes up', () async {
    a.d.personas.data['P'] = const Persona(id: 'P', name: 'P', prompt: 'one');
    await a.sync();
    await b.sync();
    b.d
      ..personas.data['P'] = const Persona(id: 'P', name: 'P', prompt: 'two')
      ..trackerValues.data['X_0'] = [
        {'sessionId': 'X_0', 'name': 'mood', 'value': 'calm'},
      ];
    await b.sync();
    // The persona is stored by the time the slow file is here.
    cloud.slow = cloudPath('tracker_value', 'X_0');
    cloud.whileDownloading[cloud.slow!] = () {
      expect(a.d.personas.data['P']!.prompt, 'two');
      a.d.personas.data['P'] = const Persona(
        id: 'P',
        name: 'P',
        prompt: 'three',
      );
    };
    await a.sync(changes: false);
    await a.sync();
    await b.sync(changes: false);
    for (final device in [a, b]) {
      expect(device.d.personas.data.values.single.prompt, 'three');
    }
  });

  test('what is written while a conflict is settled is not lost', () async {
    a.d.chats.data['X_0'] = _chat([_said('m1', 'hello'), _said('m2', 'here')]);
    b.d.chats.data['X_0'] = _chat([
      _said('m1', 'hello'),
      _said('m3', 'there'),
    ], at: nowMs() + 60000);
    await b.sync();
    // The first thing stored is the copy of what was here.
    a.d.chats.onPut = () {
      a.d.chats.onPut = null;
      expect(a.d.chats.data.keys, contains('X_1'));
      a.d.chats.data['X_0'] = _chat([
        _said('m1', 'hello'),
        _said('m2', 'here'),
        _said('m4', 'and one more'),
      ]);
    };
    await a.sync();
    await a.sync();
    await b.sync(changes: false);
    for (final device in [a, b]) {
      final said = {
        for (final chat in device.d.chats.data.values)
          for (final m in chat.messages) m.content,
      };
      expect(said, containsAll(['here', 'there', 'and one more']));
    }
  });

  test('a lorebook edited while its conflict is settled is kept', () async {
    Lorebook book(String name, int at) =>
        Lorebook(id: 'L', name: name, updatedAt: at);
    a.d.lorebooks.data['L'] = book('start', 1);
    await a.sync();
    await b.sync();
    a.d.lorebooks.data['L'] = book('here', 2);
    b.d.lorebooks.data['L'] = book('there', 3);
    await b.sync();
    // The file is read to combine the lorebooks, and again to settle this one.
    final path = cloudPath('lorebooks', 'lorebooks');
    cloud.whileDownloading[path] = () {
      cloud.whileDownloading[path] = () =>
          a.d.lorebooks.data['L'] = book('here, longer', 4);
    };
    await a.sync();
    await a.sync();
    await b.sync(changes: false);
    for (final device in [a, b]) {
      expect(device.d.lorebooks.data['L']!.name, 'here, longer');
      expect([
        for (final l in device.d.lorebooks.data.values) l.name,
      ], contains('there (other version)'));
    }
  });

  test('a chat a reply is being written in is left alone', () async {
    b.d.chats.data['X_0'] = _chat([_said('m1', 'hello'), _said('m2', 'more')]);
    await b.sync();
    a.replying.add('X_0');
    final during = await a.sync(changes: false);
    expect(during.unfinished, isTrue);
    expect(a.d.chats.data['X_0']!.messages, hasLength(1));
    a.replying.clear();
    await a.sync(changes: false);
    expect(a.d.chats.data['X_0']!.messages, hasLength(2));
  });

  test("an author's note is not lost with its version of the chat", () async {
    a.d.chats.data['X_0'] = _chat(
      [_said('m1', 'hello')],
      at: nowMs() + 1000,
    ).copyWith(authorsNote: const AuthorsNote(content: 'Keep it dark'));
    b.d.chats.data['X_0'] = _chat([
      _said('m1', 'hello'),
      _said('m2', 'went on'),
    ]);
    await b.sync();
    expect((await a.sync()).copies, hasLength(1));
    expect(a.d.chats.data['X_0']!.messages, hasLength(2));
    expect([
      for (final chat in a.d.chats.data.values) chat.authorsNote?.content,
    ], contains('Keep it dark'));
  });

  test('a memory rewritten on both devices keeps both texts', () async {
    Future<void> write(_Auto device, String shared, {String? own}) =>
        device.d.memoryBooks.put(
          MemoryBook(
            id: 'memorybook_X_0',
            sessionId: 'X_0',
            entries: [
              MemoryEntry(id: 'e1', content: shared),
              if (own != null) MemoryEntry(id: own, content: own),
            ],
          ),
        );
    Set<String> texts(_Auto device) => {
      for (final e in device.d.memoryBooks.data['X_0']!.entries) e.content,
    };
    await write(a, 'first');
    await a.sync();
    await b.sync();
    // Rewritten on one device only: the newer text is the one.
    await write(a, 'first', own: 'laptop');
    await write(b, 'second', own: 'phone');
    await b.sync();
    await a.sync();
    await b.sync(changes: false);
    expect(texts(a), {'second', 'laptop', 'phone'});
    expect(texts(b), {'second', 'laptop', 'phone'});

    await write(a, 'by a');
    await write(b, 'by b');
    await b.sync();
    await a.sync();
    await b.sync(changes: false);
    expect(texts(a), {'by a', 'by b'});
    expect(texts(b), {'by a', 'by b'});
  });

  test('a push that comes second replaces no file', () async {
    a.d.characters.data['X'] = character(
      'X',
      updatedAt: nowMs(),
    ).copyWith(description: 'from a');
    b.d.characters.data['X'] = character(
      'X',
      updatedAt: nowMs() + 1000,
    ).copyWith(description: 'from b');
    // B publishes after A read the cloud and before A sends anything.
    cloud.beforeNotice = () async {
      final prefs = await SharedPreferences.getInstance();
      final kept = {for (final k in prefs.getKeys()) k: prefs.get(k)!};
      await b.sync();
      SharedPreferences.setMockInitialValues(kept);
    };
    await a.sync();
    await b.sync(changes: false);
    for (final device in [a, b]) {
      expect(
        {for (final c in device.d.characters.data.values) c.description},
        {'from a', 'from b'},
      );
    }
  });

  test('plugins installed on two devices end up on both', () async {
    a.plugins.packages['one'] = 'package one';
    b.plugins.packages['two'] = 'package two';
    await b.sync();
    final result = await a.sync();
    expect(result.changed, contains('plugins:plugins'));
    await b.sync(changes: false);
    for (final device in [a, b]) {
      expect(device.plugins.packages, {
        'one': 'package one',
        'two': 'package two',
      });
    }
    // Removing one is no conflict, and it goes everywhere.
    a.plugins.packages.remove('two');
    await a.sync();
    await b.sync(changes: false);
    expect(b.plugins.packages.keys, ['one']);
  });

  test('keys and logins stay here while key sync is off', () async {
    for (final key in SecretPrefs.logins) {
      if (key != 'gz_sync_tokens') a.d.prefs[key] = 'PRIVATE';
    }
    a.d.prefs
      ..['memorySettings'] = '{"apiKey":"PRIVATE","enabled":true}'
      ..['gz_image_gen'] =
          '{"endpoint":"http://me:PRIVATE@host","model":"m","token":"PRIVATE"}'
      ..['lorebookSettings'] = '{"embeddingApiKey":"PRIVATE","depth":3}'
      ..['presetListSortMode'] = 'name';
    b.d.prefs['globalVars'] = '{"mood":"calm"}';
    await b.sync();
    await a.sync();
    expect(cloud.files.values.join(), contains('presetListSortMode'));
    for (final MapEntry(key: path, value: data) in cloud.files.entries) {
      expect(data, isNot(contains('PRIVATE')), reason: path);
    }
    // The other device's settings came in without emptying any.
    expect(a.d.prefs['globalVars'], '{"mood":"calm"}');
    expect(a.d.prefs['memorySettings'], contains('PRIVATE'));
    expect(a.d.prefs['gz_image_gen'], contains('me:PRIVATE@host'));
  });

  test('a copy that was kept is shown', () async {
    a.d.personas.data['P'] = const Persona(id: 'P', name: 'P', prompt: 'one');
    await a.sync();
    await b.sync();
    a.d.personas.data['P'] = const Persona(id: 'P', name: 'P', prompt: 'a');
    b.d.personas.data['P'] = const Persona(id: 'P', name: 'P', prompt: 'b');
    await b.sync();
    final result = await a.sync();
    expect(result.copies, ['P (other version)']);
    final copy = a.d.personas.data.values.singleWhere((p) => p.prompt == 'b');
    expect(result.changed, contains('persona:${copy.id}'));
  });

  test('what a pull combined goes up after a failed upload', () async {
    a.d.lorebooks.data['L1'] = lorebook('L1');
    b.d.lorebooks.data['L2'] = lorebook('L2');
    await b.sync();
    cloud.uploadFailures.add(cloudPath('lorebooks', 'lorebooks'));
    // Only a look at the cloud: nothing says that something changed here.
    await expectLater(a.sync(changes: false), throwsA(anything));
    cloud.uploadFailures.clear();
    await a.sync(changes: false);
    expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
  });

  // What a device reads from its own database holds objects, where the same
  // thing out of the cloud is plain JSON.
  group('settings of a lorebook and parts of a preset', () {
    Lorebook book(String name, int at) => Lorebook(
      id: 'L',
      name: name,
      entries: const [LorebookEntry(id: 'e', content: 'The sea is cold.')],
      settings: const LorebookSettings(scanDepth: 7),
      updatedAt: at,
    );
    // Without a time of its own, the one on the device that asks last stays.
    Preset preset(String name) => Preset(
      id: 'P',
      name: name,
      blocks: const [
        PresetBlock(id: 'main', name: 'Main', role: 'system', content: 'Hi'),
      ],
    );

    test('are fine when both devices have the same already', () async {
      for (final device in [a, b]) {
        device.d.lorebooks.data['L'] = book('Sea', 1);
        device.d.presets.data['P'] = preset('Short');
      }
      await a.sync();
      await b.sync();
      await a.sync();
      expect(cloud.singletonIds('lorebooks'), ['L']);
      for (final device in [a, b]) {
        expect(device.d.lorebooks.data, {'L': book('Sea', 1)});
        expect(device.d.presets.data, {'P': preset('Short')});
      }
    });

    for (final (title, here, there) in [('older', 2, 3), ('newer', 3, 2)]) {
      test('survive a conflict when the one here is $title', () async {
        a.d.lorebooks.data['L'] = book('start', 1);
        a.d.presets.data['P'] = preset('start');
        await a.sync();
        await b.sync();
        a.d.lorebooks.data['L'] = book('here', here);
        a.d.presets.data['P'] = preset('here');
        b.d.lorebooks.data['L'] = book('there', there);
        b.d.presets.data['P'] = preset('there');
        await b.sync();
        await a.sync();
        await b.sync();
        final (kept, copied) = here > there
            ? ('here', 'there')
            : ('there', 'here');
        for (final device in [a, b]) {
          final books = device.d.lorebooks.data;
          expect(books['L']!.name, kept);
          expect(
            {for (final l in books.values) l.name},
            {kept, '$copied (other version)'},
          );
          for (final l in books.values) {
            expect(l.settings, const LorebookSettings(scanDepth: 7));
            expect(l.entries.single.content, 'The sea is cold.');
          }
          final presets = device.d.presets.data;
          expect(
            {for (final p in presets.values) p.name},
            {'here', 'there (other version)'},
          );
          for (final p in presets.values) {
            expect(p.blocks.single.content, 'Hi');
          }
        }
      });
    }
  });
}
