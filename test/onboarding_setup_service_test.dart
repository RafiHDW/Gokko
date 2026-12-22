import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/services/onboarding_service.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/onboarding/onboarding_setup_service.dart';
import 'package:glaze_flutter/features/onboarding/setup_checklist_provider.dart';
import 'package:glaze_flutter/features/personas/persona_list_provider.dart';
import 'package:glaze_flutter/features/settings/api_list_provider.dart';

import 'helpers/setup_fixture.dart' show harbour;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer app;

  /// The app after a restart: the same data, none of the state in memory.
  void restart() {
    app = ProviderContainer(overrides: [appDbProvider.overrideWithValue(db)]);
    addTearDown(app.dispose);
    app.listen(personaListProvider, (_, _) {});
    app.listen(apiListProvider, (_, _) {});
  }

  OnboardingSetupService setup() => app.read(onboardingSetupProvider);
  Future<List<Persona>> personas() => app.read(personaRepoProvider).getAll();
  Future<List<ApiConfig>> connections() =>
      app.read(apiConfigRepoProvider).getAll();
  Future<void> connect(String key) => setup().saveConnection(
    (id, _) => harbour.copyWith(id: id, apiKey: key, stream: true),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    restart();
  });

  group('persona', () {
    test('is created and selected', () async {
      await setup().savePersona(name: ' Wren ', about: ' A sailor. ');
      final made = (await personas()).single;
      expect((made.name, made.prompt), ('Wren', 'A sailor.'));
      expect(app.read(activePersonaIdProvider), made.id);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('activePersonaId'), made.id);
    });

    test('is edited, not doubled, after going back or restarting', () async {
      await setup().savePersona(name: 'Wren', about: 'A sailor.');
      await setup().savePersona(name: 'Robin', about: '');
      restart();
      expect((await setup().createdPersona())?.name, 'Robin');
      await setup().savePersona(name: 'Finch', about: '');
      final made = (await personas()).single;
      expect(made.name, 'Finch');
      expect(made.prompt, anyOf(isNull, isEmpty));
    });

    test('two taps at once make one', () async {
      await Future.wait([
        setup().savePersona(name: 'Wren', about: ''),
        setup().savePersona(name: 'Wren', about: ''),
      ]);
      expect(await personas(), hasLength(1));
    });

    test('skipping makes a plain one, once', () async {
      await setup().ensurePersona('You');
      await setup().ensurePersona('You');
      final made = (await personas()).single;
      expect(made.name, 'You');
      expect(app.read(activePersonaIdProvider), made.id);
    });

    test('skipping keeps the one made earlier', () async {
      await setup().savePersona(name: 'Wren', about: '');
      await setup().ensurePersona('You');
      expect((await personas()).single.name, 'Wren');
    });
  });

  group('connection', () {
    test('is saved, active and edited in place', () async {
      await connect('one');
      restart();
      await connect('two');
      final made = (await connections()).single;
      expect((made.apiKey, made.stream), ('two', true));
      expect(app.read(activeApiPresetIdProvider), made.id);
    });

    test('an empty one is dropped for the one used before', () async {
      await app.read(apiListProvider.notifier).put(harbour);
      await app.read(apiListProvider.future);
      app.read(activeApiPresetIdProvider.notifier).state = harbour.id;
      await setup().saveConnection((id, _) => ApiConfig(id: id, name: 'Mine'));
      expect(await connections(), hasLength(2));
      await setup().finish(defaultPersonaName: 'You');
      expect((await connections()).single.id, harbour.id);
      expect(app.read(activeApiPresetIdProvider), harbour.id);
    });
  });

  group('existing users', () {
    const reader = Persona(id: 'reader', name: 'Reader', prompt: 'Mine.');
    final saved = harbour.copyWith(stream: false);

    setUp(() async {
      await app.read(personaRepoProvider).put(reader);
      await app.read(apiConfigRepoProvider).put(saved);
      await app.read(personaListProvider.future);
      await app.read(apiListProvider.future);
      app.read(activePersonaIdProvider.notifier).state = reader.id;
      app.read(activeApiPresetIdProvider.notifier).state = saved.id;
    });

    test('replaying and skipping everything changes nothing', () async {
      final before = (await personas(), await connections());
      await setup().finish(defaultPersonaName: 'You');
      expect(await personas(), before.$1);
      expect(await connections(), before.$2);
      expect(app.read(activePersonaIdProvider), reader.id);
      expect(app.read(activeApiPresetIdProvider), saved.id);
    });

    test('a new connection leaves the old one as it was', () async {
      final before = (await connections()).single;
      await connect('new');
      await setup().finish(defaultPersonaName: 'You');
      final all = await connections();
      expect(all, hasLength(2));
      expect(all.firstWhere((c) => c.id == saved.id), before);
    });

    test('a finished run is not edited by the next one', () async {
      await connect('first');
      await setup().finish(defaultPersonaName: 'You');
      await connect('second');
      expect((await connections()).map((c) => c.apiKey), [
        'fixture-a',
        'first',
        'second',
      ]);
    });
  });

  group('checklist after setup', () {
    Future<bool> shown() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kSetupChecklistKey, true);
      await setup().finish(defaultPersonaName: 'You');
      return prefs.getBool(kSetupChecklistKey) ?? false;
    }

    for (final named in [true, false]) {
      for (final connected in [true, false]) {
        test('name: $named, connection: $connected', () async {
          if (named) await setup().savePersona(name: 'Wren', about: '');
          if (connected) await connect('key');
          expect(await shown(), !connected);
          expect(await isOnboardingComplete(), isTrue);
          final gaps = app.read(
            setupGapsProvider((charId: 'c', sessionId: 's')),
          );
          expect(gaps, (persona: false, connection: !connected));
        });
      }
    }
  });
}
