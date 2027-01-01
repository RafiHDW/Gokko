import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';

import '../../../core/models/character.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/lorebook_codec.dart';
import '../../../core/models/memory_book.dart';
import '../../../core/models/memory_book_codec.dart';
import '../../../core/models/persona.dart';
import '../../../core/models/preset.dart';
import '../../../core/models/studio_preset_codec.dart';
import '../../../core/models/studio_preset_parts.dart';
import '../../../shared/theme/theme_preset.dart';
import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_binary_asset_syncer.dart';
import 'sync_chat_compare.dart';
import 'sync_conflict.dart';
import 'sync_gallery_merge.dart';
import 'sync_item_group.dart';
import 'sync_memory_books.dart';
import 'sync_serialization.dart';

/// What [SyncAutoResolver] decided.
class AutoResolution {
  /// Keys of the conflicts the cloud's version won; the others stay as they
  /// are on this device.
  final Set<String> cloudKeys;

  /// Names of what was kept as a copy.
  final List<String> copies;

  /// Keys of the entries that were written here to settle it.
  final Set<String> written;

  const AutoResolution(this.cloudKeys, this.copies, this.written);
}

/// Answers the questions of a sync nobody is watching.
///
/// An edit beats a deletion, and the version changed last stays. When that
/// would lose something the user wrote, the other version is kept next to it
/// as a copy. Copies get an id made of their content, so doing it again after
/// an interruption adds no second one.
class SyncAutoResolver {
  final CloudAdapter _adapter;
  final SyncChatStore _chats;
  final SyncCharacterStore _characters;
  final SyncPersonaStore _personas;
  final SyncMemoryBookStore _memoryBooks;
  final SyncLorebookStore _lorebooks;
  final SyncPresetStore _presets;
  final SyncThemePresetStore _themes;
  final SyncStudioPresetStore? _studioPresets;
  final SyncPluginStore? _plugins;
  final SyncBinaryAssetSyncer _binaries;
  final SyncImageStore _images;
  final Future<Map<String, dynamic>?> Function(String type, String id)
  _readLocal;

  /// The chat a cloud file holds, with its pictures.
  final Future<ChatSession> Function(Map<String, dynamic> cloud) _chatOf;

  SyncAutoResolver({
    required this._adapter,
    required this._chats,
    required this._characters,
    required this._personas,
    required this._memoryBooks,
    required this._lorebooks,
    required this._presets,
    required this._themes,
    required this._studioPresets,
    required this._plugins,
    required this._binaries,
    required this._images,
    required this._readLocal,
    required this._chatOf,
  });

  final _cloudKeys = <String>{};
  final _copies = <String>[];
  final _written = <String>{};

  /// Chats settled here: whether the cloud's version won, and whether the
  /// other one lives on as a copy.
  final _chatOutcome = <String, ({bool cloud, bool copied})>{};
  final _payloads = <String, Map<String, dynamic>>{};

  /// Types whose data goes with the chat it belongs to.
  static const ofChat = {
    'memory_book',
    'tracker_snapshot',
    'tracker_value',
    'studio_config',
    'chat_summary',
    'memory_graph',
    'character_knowledge',
    'session_lorebook_overlays',
  };

  Future<AutoResolution> settle(List<SyncConflict> conflicts) async {
    // What belongs to a chat goes where the chat goes.
    final ordered = [
      ...conflicts.where((c) => c.type == 'chat'),
      ...conflicts.where((c) => c.type != 'chat'),
    ];
    for (final conflict in ordered) {
      if (await _cloudWins(conflict)) _cloudKeys.add(conflict.key);
    }
    return AutoResolution(_cloudKeys, _copies, _written);
  }

  Future<bool> _cloudWins(SyncConflict c) async {
    if (c.type == 'chat') return _settleChat(c);
    if (c.cloudEntry.deleted) return false;
    if (c.localEntry.deleted) return true;
    if (c.item case final item?) return _settleItem(c, item);
    if (ofChat.contains(c.type)) {
      final chat = _chatOutcome[c.id];
      if (c.type == 'memory_book' && chat?.copied != true) {
        await _joinMemories(c, cloudFirst: chat?.cloud ?? false);
        return false;
      }
      return chat?.cloud ?? false;
    }
    return switch (c.type) {
      'character' => _settleCharacter(c),
      'persona' => _settlePersona(c),
      'studio_preset' => _settleStudioPreset(c),
      'plugins' => _joinPlugins(c),
      _ => false,
    };
  }

  Future<Map<String, dynamic>> _cloudOf(SyncConflict c) async =>
      _payloads[c.cloudEntry.path] ??=
          await SyncSerialization.readRequiredCloudEntity(
            _adapter,
            c.cloudEntry,
          );

  void _copied(String type, String id, String name) {
    _written.add(entryKey(type, id));
    _copies.add(name);
  }

  static String _copyName(String name) => 'sync_copy_name'.tr(args: [name]);

  static String _copyId(String id, Object? content) =>
      '${id}_${SyncSerialization.computeSyncHash(content).substring(0, 10)}';

  // ── Chats ──

  Future<bool> _settleChat(SyncConflict c) async {
    bool outcome(bool cloud, {bool copied = false}) {
      _chatOutcome[c.id] = (cloud: cloud, copied: copied);
      return cloud;
    }

    if (c.cloudEntry.deleted) return outcome(false);
    final local = await _chats.getById(c.id);
    if (local == null) return outcome(true);
    final json = await _cloudOf(c);
    final cloud = ChatSession.fromJson(json);
    final cloudWins = SyncChatCompare.cloudWins(local, cloud);
    final (winner, loser) = cloudWins ? (cloud, local) : (local, cloud);
    if (SyncChatCompare.holds(winner, loser) &&
        !SyncChatCompare.losesNote(winner, loser)) {
      return outcome(cloudWins);
    }

    final full = cloudWins ? local : await _chatOf(json);
    final others = [
      for (final m in await _chats.getAllSessionMetadata())
        if (m.characterId == full.characterId) m,
    ];
    final last = full.messages.lastOrNull;
    final mark = _copyId(c.id, [
      full.updatedAt,
      full.messages.length,
      last?.id,
      last?.content,
    ]);
    for (final other in others) {
      if (other.messageCount != full.messages.length) continue;
      final stored = await _chats.getById(other.sessionId);
      if (stored?.sessionVars[_copyMark] == mark) {
        return outcome(cloudWins, copied: true);
      }
    }
    final index =
        others.fold(
          full.sessionIndex,
          (max, m) => m.sessionIndex > max ? m.sessionIndex : max,
        ) +
        1;
    final id = '${full.characterId}_$index';
    final title = full.sessionVars['sessionName']?.trim() ?? '';
    final name = _copyName(
      title.isNotEmpty
          ? title
          : 'sync_item_chat'.tr(args: ['#${full.sessionIndex}']),
    );
    await _chats.put(
      full.copyWith(
        id: id,
        sessionIndex: index,
        sessionVars: {
          ...full.sessionVars,
          'sessionName': name,
          _copyMark: mark,
        },
      ),
    );
    await _copyMemories(c, id, fromCloud: !cloudWins);
    _copied('chat', id, name);
    return outcome(cloudWins, copied: true);
  }

  static const _copyMark = '__syncCopy';

  // ── Memories ──

  Future<MemoryBook?> _cloudMemories(String sessionId) async {
    final path = cloudPath('memory_book', sessionId);
    try {
      return MemoryBookCodec.decodeBook(
        await SyncSerialization.readRequiredCloudEntity(
          _adapter,
          SyncManifestEntry(
            type: 'memory_book',
            id: sessionId,
            path: path,
            updatedAt: 0,
            hash: '',
          ),
        ),
      );
    } on CloudFileNotFoundException {
      return null;
    }
  }

  Future<void> _copyMemories(
    SyncConflict c,
    String copyId, {
    required bool fromCloud,
  }) async {
    final book = fromCloud
        ? await _cloudMemories(c.id)
        : await _memoryBooks.getBySessionId(c.id);
    if (book == null) return;
    // What is derived from a memory is stored under its id.
    await _memoryBooks.put(
      book.copyWith(
        id: 'memorybook_$copyId',
        sessionId: copyId,
        entries: [
          for (final e in book.entries) e.copyWith(id: '${e.id}@$copyId'),
        ],
        pendingDrafts: [
          for (final d in book.pendingDrafts) d.copyWith(id: '${d.id}@$copyId'),
        ],
      ),
    );
  }

  /// Both devices wrote memories of the same chat: it keeps all of them.
  Future<void> _joinMemories(SyncConflict c, {required bool cloudFirst}) async {
    final local = await _memoryBooks.getBySessionId(c.id);
    final cloud = MemoryBookCodec.decodeBook(await _cloudOf(c));
    await SyncMemoryBooks.replace(_memoryBooks, switch (local) {
      null => cloud,
      _ when cloudFirst => SyncMemoryBooks.join(cloud, local),
      _ => SyncMemoryBooks.join(local, cloud),
    });
    _written.add(c.key);
  }

  // ── Characters and personas ──

  static List<Object?> _writtenIn(Character c) => [
    c.description,
    c.personality,
    c.scenario,
    c.appearance,
    c.firstMes,
    c.mesExample,
    c.systemPrompt,
    c.postHistoryInstructions,
    c.creatorNotes,
    c.depthPrompt,
    ...c.alternateGreetings,
  ];

  /// Whether [loser] says something [winner] does not.
  static bool _losesText(List<Object?> winner, List<Object?> loser) {
    final kept = {for (final text in winner) '${text ?? ''}'.trim()};
    return loser.any((text) {
      final written = '${text ?? ''}'.trim();
      return written.isNotEmpty && !kept.contains(written);
    });
  }

  Future<bool> _settleCharacter(SyncConflict c) async {
    final local = await _characters.getById(c.id);
    if (local == null) return true;
    final cloud = Character.fromJson(
      {...await _cloudOf(c)}
        ..remove('avatarPath')
        ..remove('gallery')
        ..remove(galleryRemovedKey),
    );
    final cloudWins = cloud.updatedAt >= local.updatedAt;
    final (winner, loser) = cloudWins ? (cloud, local) : (local, cloud);
    if (!_losesText(_writtenIn(winner), _writtenIn(loser))) return cloudWins;
    final id = _copyId(c.id, _writtenIn(loser));
    if (await _characters.getById(id) == null) {
      final name = _copyName(characterDisplayName(loser));
      await _characters.put(
        loser.copyWith(
          id: id,
          displayName: name,
          avatarPath: await _copyAvatar(local.avatarPath, id),
          gallery: const [],
          currentSessionIndex: 0,
        ),
      );
      _copied('character', id, name);
    }
    return cloudWins;
  }

  Future<bool> _settlePersona(SyncConflict c) async {
    final local = await _personas.getById(c.id);
    if (local == null) return true;
    final cloud = Persona.fromJson(
      {...await _cloudOf(c)}..remove('avatarPath'),
    );
    // Personas carry no time of their last change: what is here stays.
    if (_losesText([local.prompt], [cloud.prompt])) {
      final id = _copyId(c.id, cloud.prompt);
      if (await _personas.getById(id) == null) {
        final name = _copyName(cloud.displayName ?? cloud.name);
        await _personas.put(
          cloud.copyWith(
            id: id,
            displayName: name,
            avatarPath: await _copyAvatar(local.avatarPath, id),
          ),
        );
        _copied('persona', id, name);
      }
    }
    return false;
  }

  /// A file of its own: deleting the copy must not take the original's.
  Future<String?> _copyAvatar(String? path, String id) async {
    final absolute = _images.absolutePath(path);
    if (path == null || absolute == null) return null;
    try {
      final file = File(absolute);
      if (!await file.exists()) return null;
      final dot = path.lastIndexOf('.');
      return await _binaries.saveAvatar(id, (
        bytes: await file.readAsBytes(),
        ext: dot < 0 ? 'png' : path.substring(dot + 1),
      ));
    } on FileSystemException catch (e) {
      debugPrint('[sync] avatar of a copy: ${e.runtimeType}');
      return null;
    }
  }

  // ── Items of a collection ──

  Future<Map<String, dynamic>?> _itemIn(
    SyncConflict c,
    String item,
    Map<String, dynamic>? payload,
  ) async =>
      payload == null ? null : SyncItemGroup.rowsOf(c.type, payload)[item];

  Future<bool> _settleItem(SyncConflict c, String item) async {
    // Connections and folders hold nothing written: what is here stays.
    if (c.type == 'api_presets' || SyncItemGroup.isFolders(c.type)) {
      return false;
    }
    final here = await _readLocal(c.type, c.type);
    final local = await _itemIn(
      c,
      item,
      here == null ? null : SyncSerialization.plain(here),
    );
    final cloud = await _itemIn(c, item, await _cloudOf(c));
    if (cloud == null) return false;
    if (local == null) return true;
    int time(Map<String, dynamic> json) => switch (json['updatedAt']) {
      final int t => t,
      _ => 0,
    };
    final cloudWins = time(cloud) > time(local);
    final loser = cloudWins ? local : cloud;
    final id = _copyId(SyncItemGroup.idOf(item), loser);
    final name = _copyName('${loser['name'] ?? ''}');
    if (await _putItemCopy(c.type, {...loser, 'id': id, 'name': name})) {
      _copied(c.type, c.type, name);
    }
    return cloudWins;
  }

  /// False when that copy is there already.
  Future<bool> _putItemCopy(String type, Map<String, dynamic> json) async {
    final id = json['id'];
    switch (type) {
      case 'lorebooks':
        if ((await _lorebooks.getAll()).any((b) => b.id == id)) return false;
        // Switched off: on, its entries would go into the prompt twice.
        await _lorebooks.putAll([
          LorebookCodec.decodeBook({...json, 'enabled': false}),
        ]);
      case 'theme_presets':
        if (await _presets.getById('$id') != null) return false;
        await _presets.put(Preset.fromJson({...json, 'imagePath': null}));
      case 'ui_themes':
        final themes = await _themes.getAll();
        if (themes.any((t) => t.id == id)) return false;
        await _themes.putAll([...themes, ThemePreset.fromJson(json)]);
      default:
        return false;
    }
    return true;
  }

  Future<bool> _settleStudioPreset(SyncConflict c) async {
    final store = _studioPresets;
    final local = await store?.getById(c.id);
    if (store == null || local == null) return true;
    final cloudJson = StudioPresetParts.inPlace(await _cloudOf(c));
    final cloud = StudioPresetCodec.decodePreset(cloudJson).preset;
    final cloudWins = cloud.updatedAt > local.updatedAt;
    final loser = cloudWins ? local : cloud;
    final id = _copyId(c.id, loser.toJson());
    if (await store.getById(id) == null) {
      final name = _copyName(loser.name);
      await store.put(loser.copyWith(id: id, name: name));
      _copied(c.type, id, name);
    }
    return cloudWins;
  }

  // ── Plugins ──

  /// Both devices installed or removed something: every plugin stays.
  Future<bool> _joinPlugins(SyncConflict c) async {
    final store = _plugins;
    if (store == null) return false;
    final local = await store.readPackages();
    final mine = local['plugins'];
    final theirs = (await _cloudOf(c))['plugins'];
    if (mine is! List || theirs is! List) return false;
    String? idOf(Object? item) => switch (item) {
      {'record': {'id': final String id}} => id,
      _ => null,
    };
    final here = {for (final item in mine) idOf(item)};
    final missing = [
      for (final item in theirs)
        if (idOf(item) case final id? when !here.contains(id)) item,
    ];
    if (missing.isEmpty) return false;
    await store.applyPackages(
      {
        ...local,
        'plugins': [...mine, ...missing],
      },
      (id) => _adapter.downloadBinary(pluginFilesCloudPath(id)),
      withData: false,
    );
    _written.add(c.key);
    return false;
  }
}
