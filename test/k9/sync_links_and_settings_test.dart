@Tags(['k9-stale-sync'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_lorebook_links.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import 'stale_sync_harness.dart';
import 'sync_parts_fixture.dart';

/// Findings D8 and D13 of `docs/audits/bugs-data.md`.
void main() {
  late SharedFakeCloud cloud;
  late Device a;

  setUp(() async {
    cloud = SharedFakeCloud();
    a = await seededDevice(cloud);
    a.characters.data['Y'] = character('Y', updatedAt: nowMs());
    a.chats.data['S'] = chat('S', 'X', updatedAt: nowMs());
  });

  group('D8 · lorebook links', () {
    const all = {'character X L1', 'character Y L1', 'chat S L1', 'chat S L2'};
    const links = LorebookActivations(
      character: {
        'X': ['L1'],
        'Y': ['L1'],
      },
      chat: {
        'S': ['L1', 'L2'],
      },
    );

    test('reach the other device, also when only they changed', () async {
      await a.push();
      final b = await syncedPeer('B', cloud);
      a.links = links;
      await a.push();
      expect(await b.pull(), isEmpty);
      expect(linkSet(b.links), all);
    });

    test('survive a pull of changed lorebooks', () async {
      a.links = links;
      await a.push();
      final b = await syncedPeer('B', cloud);
      b.lorebooks.data['L1'] = lorebook('L1', 'Edited');
      await b.push();
      expect(await a.pull(), isEmpty);
      expect(a.lorebooks.data['L1']!.name, 'Edited');
      expect(linkSet(a.links), all);
    });

    test('of both sides merge, and a removed one stays removed', () async {
      a.links = links;
      await a.push();
      final b = await syncedPeer('B', cloud);
      a.links = links.copyWith(chat: const {});
      b.links = links.copyWith(
        character: {
          ...links.character,
          'Y': ['L1', 'L2'],
        },
      );
      for (final device in [a, b, b, a]) {
        expect(await device.fullSync(), isEmpty);
      }
      const left = {'character X L1', 'character Y L1', 'character Y L2'};
      expect(linkSet(a.links), left);
      expect(linkSet(b.links), left);
    });

    test('of a persona reach the other device and stay removed', () async {
      const played = LorebookActivations(
        persona: {
          'P': ['L1', 'L2'],
        },
      );
      a.links = played;
      await a.push();
      final b = await syncedPeer('B', cloud);
      expect(b.links.persona, played.persona);
      b.links = const LorebookActivations(
        persona: {
          'P': ['L2'],
        },
      );
      for (final device in [b, a, b]) {
        expect(await device.fullSync(), isEmpty);
      }
      expect(a.links.persona, {
        'P': ['L2'],
      });
      expect(b.links.persona, a.links.persona);
    });

    test('of a persona survive a file from a version without them', () {
      const played = LorebookActivations(
        character: {
          'gone': ['L1'],
        },
        persona: {
          'P': ['L1'],
        },
      );
      final columns = LorebookLinks.mergeColumns(
        local: played,
        base: played,
        books: [lorebook('L1')],
        targetExists: (_, _) => false,
      );
      expect(columns.character, isEmpty);
      expect(columns.persona, played.persona);
      final merged = LorebookLinks.merge(
        local: played,
        cloud: played.copyWith(persona: const {}),
        gone: const LorebookActivations(),
        base: played,
      );
      expect(merged.persona, played.persona);
    });

    test('a removed link can be set again', () async {
      a.links = links;
      await a.push();
      final b = await syncedPeer('B', cloud);
      a.links = links.copyWith(chat: const {});
      await a.push();
      await b.pull();
      b.links = links;
      await b.push();
      await a.pull();
      expect(linkSet(a.links), all);
    });

    test('merge while the books are in conflict', () async {
      await a.push();
      final b = await syncedPeer('B', cloud);
      a.links = links;
      a.lorebooks.data['L1'] = lorebook('L1', 'A');
      await a.push();
      b.lorebooks.data['L1'] = lorebook('L1', 'B');
      expect(keys(await b.pull()), ['lorebooks:lorebooks/items/L1']);
      expect(linkSet(b.links), all);
      await b.resolveEach('local');
      await b.push();
      await a.pull();
      expect(a.lorebooks.data['L1']!.name, 'B');
      expect(linkSet(a.links), all);
    });

    /// The books as a version before 18 uploads them, `L1` linked to [target].
    void oldVersionPushesBooks(String name, {String? target}) {
      final items = [
        lorebook('L1', name).copyWith(
          activationScope: target == null ? 'global' : 'character',
          activationTargetId: target,
        ),
        lorebook('L2'),
      ].map((b) => b.toJson()).toList();
      oldVersionPushes(
        cloud,
        'lorebooks',
        'lorebooks',
        {'__singleton': true, 'items': items},
        hash: SyncSerialization.computeSyncHash(items),
      );
    }

    test('a file of an older version adds its link and wipes none', () async {
      a.links = links.copyWith(
        character: const {
          'X': ['L1'],
        },
      );
      await a.push();
      final b = await syncedPeer('B', cloud);
      oldVersionPushesBooks('Old', target: 'Y');

      expect(await a.pull(), isEmpty);
      expect(a.lorebooks.data['L1']!.name, 'Old');
      expect(linkSet(a.links), all);
      await a.push();
      expect(await b.pull(), isEmpty);
      expect(linkSet(b.links), all);
    });

    test('a link whose target is gone does not outlive an old file', () async {
      a.links = links.copyWith(
        character: {
          ...links.character,
          'gone': ['L1'],
        },
      );
      await a.push();
      oldVersionPushesBooks('Old');
      await a.pull();
      expect(linkSet(a.links), all);
    });

    test('a new device that saw only an old file removes none', () async {
      a.links = links;
      await a.push();
      final b = await syncedPeer('B', cloud);
      oldVersionPushesBooks('Old', target: 'X');
      // Knows one link, and is the first to upload the map again.
      final c = await syncedPeer('C', cloud);
      expect(linkSet(c.links), {'character X L1'});
      await c.push();

      for (final device in [a, b, c, a, b, c]) {
        expect(await device.fullSync(), isEmpty);
      }
      for (final device in [a, b, c]) {
        expect(linkSet(device.links), all, reason: device.name);
      }
    });
  });

  group('D13 · memory book settings', () {
    const changed = MemoryBookSettings(maxInjectedEntries: 3, enabled: false);

    test('a change of only the settings reaches the other device', () async {
      a.memoryBooks.data['S'] = memoryBook('S');
      await a.push();
      final b = await syncedPeer('B', cloud);
      a.memoryBooks.data['S'] = memoryBook(
        'S',
        settings: changed,
        updatedAt: nowMs(),
      );
      await a.push();
      expect(await b.pull(), isEmpty);
      expect(b.memoryBooks.data['S']!.settings, changed);
    });

    test('every setting counts', () {
      final before = SyncSerialization.memorySettingsHash(
        const MemoryBookSettings(),
      );
      expect(before, isEmpty);
      for (final e in const MemoryBookSettings().toJson().entries) {
        final other = switch (e.value) {
          final bool v => !v,
          final int v => v + 1,
          final double v => v + 1,
          final String v => '$v-other',
          _ => 1,
        };
        expect(
          SyncSerialization.memorySettingsHash({
            ...const MemoryBookSettings().toJson(),
            e.key: other,
          }),
          isNotEmpty,
          reason: e.key,
        );
      }
    });

    test('changed on both sides they are a conflict', () async {
      a.memoryBooks.data['S'] = memoryBook('S');
      await a.push();
      final b = await syncedPeer('B', cloud);
      a.memoryBooks.data['S'] = memoryBook(
        'S',
        settings: changed,
        updatedAt: nowMs(),
      );
      await a.push();
      b.memoryBooks.data['S'] = memoryBook(
        'S',
        settings: const MemoryBookSettings(maxInjectedEntries: 9),
        updatedAt: nowMs(),
      );
      expect(keys(await b.pull()), [entryKey('memory_book', 'S')]);
      await b.resolveEach('cloud');
      expect(b.memoryBooks.data['S']!.settings, changed);
      expect(await b.fullSync(), isEmpty);
    });
  });
}
