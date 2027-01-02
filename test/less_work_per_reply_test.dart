import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/persona_repo.dart';
import 'package:glaze_flutter/core/db/repositories/preset_repo.dart';
import 'package:glaze_flutter/core/llm/history_assembler.dart';
import 'package:glaze_flutter/core/llm/macro_engine.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/active_regex_provider.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/persona_resolution.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_message_mapper.dart';
import 'package:glaze_flutter/features/chat/services/last_request_cache.dart';

import 'helpers/live_chat.dart';

class _Presets extends PresetRepo {
  _Presets(super.db);
  int libraryReads = 0;

  @override
  Future<List<Preset>> getAll() {
    libraryReads++;
    return super.getAll();
  }
}

class _Personas extends PersonaRepo {
  _Personas(super.db);
  int libraryReads = 0;

  @override
  Future<List<Persona>> getAll() {
    libraryReads++;
    return super.getAll();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('dice in an old message', () {
    const context = MacroContext(
      charName: 'Mirelle',
      charId: 'c',
      sessionId: 's',
    );
    ChatMessage message(String id, {int swipe = 0}) => ChatMessage(
      id: id,
      role: 'user',
      swipeId: swipe,
      content:
          '{{roll::1d1000000}} {{roll::1d1000000}} '
          '{{random::a,b,c,d,e,f,g,h,i,j}}',
    );
    String sent(ChatMessage m) =>
        HistoryAssembler(context).assemble([m]).single.content;

    test('keep what they showed', () {
      final first = sent(message('m'));
      expect(first, isNot(contains('{{')));
      expect([for (var i = 0; i < 20; i++) sent(message('m'))].toSet(), {
        first,
      });
    });

    test('are thrown for each macro, message and variation', () {
      final rolls = sent(message('m')).split(' ');
      expect(rolls[0], isNot(rolls[1]));
      expect(sent(message('n')), isNot(sent(message('m'))));
      expect(sent(message('m', swipe: 1)), isNot(sent(message('m'))));
    });

    test('show the reader what the model gets', () {
      const mirelle = Character(id: 'c', name: 'Mirelle');
      for (final m in [message('m'), message('m', swipe: 1), message('n')]) {
        expect(ChatMessageMapper.displaySource(m, character: mirelle), sent(m));
      }
    });
  });

  test('only the prompts of the latest chats are kept', () {
    final cache = LastRequestCache(maxChats: 2);
    List<Map<String, dynamic>> prompt(String text) => [
      {'role': 'user', 'content': text},
    ];
    expect(cache.replace('a', prompt('a1')), isNull);
    cache.replace('b', prompt('b1'));
    // Using a chat keeps it: the one left longest ago goes first.
    expect(cache.replace('a', prompt('a2')), prompt('a1'));
    cache.replace('c', prompt('c1'));
    expect(cache.length, 2);
    expect(cache.replace('a', prompt('a3')), prompt('a2'));
    expect(cache.replace('b', prompt('b2')), isNull);
  });

  group('the preset and persona of a chat', () {
    late AppDatabase db;
    late _Presets presets;
    late _Personas personas;
    late ProviderContainer container;
    final preset = FutureProvider(
      (ref) => loadEffectivePreset(ref, charId: 'c', sessionId: 's'),
    );
    final persona = FutureProvider(
      (ref) => loadEffectivePersona(ref, charId: 'c', sessionId: 's'),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'presetOrder': '["p3","p1","p2"]',
      });
      db = AppDatabase.forTesting(NativeDatabase.memory());
      presets = _Presets(db);
      personas = _Personas(db);
      container = ProviderContainer(
        overrides: [
          appDbProvider.overrideWithValue(db),
          presetRepoProvider.overrideWithValue(presets),
          personaRepoProvider.overrideWithValue(personas),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
      for (var i = 1; i <= 3; i++) {
        await presets.put(
          Preset(
            id: 'p$i',
            name: 'p$i',
            regexes: [PresetRegex(id: 'r$i', name: 'r$i', regex: 'x')],
          ),
        );
        await personas.put(Persona(id: 'u$i', name: 'u$i', createdAt: i));
      }
    });

    test('are read by id', () async {
      container.read(activePresetIdProvider.notifier).state = 'p2';
      container.read(activePersonaIdProvider.notifier).state = 'u2';
      expect((await container.read(preset.future))!.id, 'p2');
      expect((await container.read(persona.future))!.id, 'u2');
      final regexes = await container.read(
        activeRegexesProvider((charId: 'c', sessionId: 's')).future,
      );
      expect(regexes.map((r) => r.id), ['r2']);
      expect(presets.libraryReads, 0);
      expect(personas.libraryReads, 0);
    });

    test('follow the chat link first, and skip a link to nothing', () async {
      container.read(activePresetIdProvider.notifier).state = 'p2';
      container
          .read(presetConnectionsProvider.notifier)
          .state = const PresetConnections(
        chat: {'s': 'deleted'},
        character: {'c': 'p3'},
      );
      expect((await container.read(preset.future))!.id, 'p3');
      container.read(presetConnectionsProvider.notifier).state =
          const PresetConnections(chat: {'s': 'p1'}, character: {'c': 'p3'});
      container.invalidate(preset);
      expect((await container.read(preset.future))!.id, 'p1');
    });

    test('fall back to the first of the list', () async {
      container.read(activePresetIdProvider.notifier).state = 'deleted';
      container.read(activePersonaIdProvider.notifier).state = 'deleted';
      expect((await container.read(preset.future))!.id, 'p3');
      expect((await container.read(persona.future))!.id, 'u3');
    });
  });

  test('a reply writes nothing for the disabled memory graph', () async {
    final chat = await LiveChat.open(const [
      ChatMessage(id: 'm0', role: 'assistant', content: 'Hello.'),
    ]);
    addTearDown(chat.close);
    final reply = await chat.replying(() => chat.notifier.sendMessage('Hi.'));
    await chat.model.finish();
    await reply.run;
    await chat.until(() => chat.idle);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final rows = await chat.db
        .customSelect('SELECT * FROM memory_cadence_rows')
        .get();
    expect(rows, isEmpty);
  });
}
