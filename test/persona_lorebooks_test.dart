import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/llm/prompt_builder.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_connections_sheet.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_list_screen.dart';
import 'package:glaze_flutter/features/personas/persona_list_provider.dart';
import 'package:glaze_flutter/shared/widgets/used_by_sheet.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Lorebooks that belong to a persona: picked in its editor or from the
/// lorebook, and following the persona when it is copied or deleted.
void main() {
  setUpAll(initLocalizationOnce);

  Future<LibraryFixture> seed(WidgetTester tester) async {
    final library = LibraryFixture.create(tester);
    await tester.runAsync(() async {
      final personas = library.container.read(personaRepoProvider);
      await personas.put(const Persona(id: 'juno', name: 'Juno', createdAt: 1));
      await personas.put(const Persona(id: 'ilya', name: 'Ilya', createdAt: 2));
      await library.container.read(lorebookRepoProvider).putAll(const [
        Lorebook(id: 'harbour', name: 'Harbour', enabled: false),
        Lorebook(id: 'magic', name: 'Magic', enabled: false),
      ]);
    });
    return library;
  }

  Map<String, List<String>> links(LibraryFixture library) =>
      library.container.read(lorebookActivationsProvider).persona;

  Finder row(String id) => find.byKey(ValueKey('persona_lorebook_$id'));

  testWidgets('the persona editor adds and removes lorebooks', (tester) async {
    final library = await seed(tester);
    await library.open(
      size: const Size(540, 1400),
      location: '/settings/personas',
    );
    await library.tap(find.byIcon(Icons.more_vert_rounded).first);
    await library.tap(find.text('Edit'));
    await library.tap(find.byKey(const Key('persona_lorebooks_choose')));
    await library.tap(find.byKey(const ValueKey('pick_lorebook_harbour')));
    await library.tap(find.byKey(const ValueKey('pick_lorebook_magic')));
    await library.back();

    final id = links(library).keys.single;
    expect(links(library)[id], ['harbour', 'magic']);
    expect(row('harbour'), findsOneWidget);

    await library.tap(
      find.descendant(of: row('harbour'), matching: find.byIcon(Icons.close)),
    );
    expect(row('harbour'), findsNothing);
    expect(links(library), {
      id: ['magic'],
    });
    await library.finish();
  });

  testWidgets('a lorebook is linked to a persona from its own sheet', (
    tester,
  ) async {
    final library = await seed(tester);
    await library.open(
      size: const Size(540, 1400),
      location: '/settings/lorebooks',
    );
    showLorebookConnections(
      tester.element(find.byType(LorebookListScreen)),
      'harbour',
    );
    await library.settle();
    await library.tap(find.byKey(const Key('used_by_add_persona')));
    await library.tap(find.byKey(const ValueKey('ilya')));
    expect(links(library), {
      'ilya': ['harbour'],
    });
    expect(
      find.textContaining('Personas: 1', skipOffstage: false),
      findsOneWidget,
    );

    await library.tap(
      find.descendant(
        of: find.byType(UsedByRow),
        matching: find.byIcon(Icons.close),
      ),
    );
    expect(links(library), isEmpty);
    await library.finish();
  });

  test('the request carries the lore of the persona being played', () {
    String requestAs(String personaId) => buildPrompt(
      PromptPayload(
        character: const Character(id: 'c', name: 'Ada'),
        persona: Persona(id: personaId, name: 'Me'),
        preset: const Preset(
          id: 'p',
          name: 'P',
          blocks: [
            PresetBlock(
              id: 'lore',
              name: 'Lore',
              role: 'system',
              content: 'Lore: {{lorebooks}}',
            ),
            PresetBlock(
              id: 'chat_history',
              name: 'History',
              role: 'system',
              content: '',
            ),
          ],
        ),
        history: const [
          ChatMessage(id: 'm', role: 'user', content: 'Back to the harbour'),
        ],
        apiConfig: const ApiConfig(
          id: 'a',
          name: 'A',
          model: 'm',
          contextSize: 100000,
        ),
        sessionVars: const {},
        globalVars: const {},
        lorebooks: const [
          Lorebook(
            id: 'harbour',
            name: 'Harbour',
            enabled: false,
            entries: [
              LorebookEntry(
                id: 'e',
                keys: ['harbour'],
                content: 'Juno owes the harbourmaster money.',
                position: 'lorebooksMacro',
              ),
            ],
          ),
        ],
        lorebookActivations: const LorebookActivations(
          persona: {
            'juno': ['harbour'],
          },
        ),
      ),
    ).messages.map((m) => m.content).join('\n');

    const lore = 'Juno owes the harbourmaster money.';
    expect(requestAs('juno'), contains(lore));
    expect(requestAs('ilya'), isNot(contains(lore)));
  });

  testWidgets('links follow a copied, deleted and restarted persona', (
    tester,
  ) async {
    final library = await seed(tester);
    await library.open(location: '/settings/personas');
    await tester.runAsync(() async {
      final c = library.container;
      final books = c.read(lorebooksProvider.notifier);
      final personas = c.read(personaListProvider.notifier);
      await c.read(lorebooksProvider.future);
      await books.linkToPersona('harbour', 'juno');
      await books.linkToPersona('magic', 'juno');
      final copy = await personas.clone(
        const Persona(id: 'juno', name: 'Juno'),
      );
      expect(links(library)[copy.id], ['harbour', 'magic']);

      await personas.remove('juno');
      await books.deleteLorebook('magic');
      final left = {
        copy.id: ['harbour'],
      };
      expect(links(library), left);

      // What the next start reads back.
      c.read(lorebookActivationsProvider.notifier).state =
          const LorebookActivations();
      await loadLorebookActivations(c.read);
      expect(links(library), left);
    });
    await library.finish();
  });
}
