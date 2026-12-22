@Tags(['k9-stale-sync'])
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_queue.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import 'stale_sync_harness.dart';

/// An item that did not arrive must not be recorded as synced: the next push
/// would replace the cloud version, or unlist it as deleted here.
void main() {
  final charX = entryKey('character', 'X');
  final books = entryKey('lorebooks', 'lorebooks');

  Matcher incomplete(List<String> keys) => throwsA(
    isA<SyncPullIncompleteException>().having(
      (e) => [for (final entry in e.errors.keys) entry.key],
      'errors',
      unorderedEquals(keys),
    ),
  );

  test('a new item that failed to download is not unlisted', () async {
    final cloud = SharedFakeCloud();
    final a = await seededDevice(cloud);
    final b = Device('B', cloud);
    cloud.downloadFailures.add(cloudPath('character', 'X'));

    await expectLater(b.pull(), incomplete([charX]));
    expect(b.characterIds, isEmpty);
    expect(b.lorebookIds, ['L1', 'L2'], reason: 'the rest arrived');
    expect((await b.localManifest()).entries, contains(books));
    expect((await b.localManifest()).entries, isNot(contains(charX)));

    cloud.downloadFailures.clear();
    await b.push();
    expect(cloud.manifest!.entries[charX]?.deleted, isFalse);
    expect(await b.pull(), isEmpty);
    expect(b.characterIds, ['X']);
    expect(await a.pull(), isEmpty);
    expect(a.characterIds, ['X']);
  });

  test('a newer version that failed to download is not replaced', () async {
    final cloud = SharedFakeCloud();
    final a = await seededDevice(cloud);
    final b = await syncedPeer('B', cloud);
    a.characters.data['X'] = character('X', name: 'Edited', updatedAt: nowMs());
    await a.push();
    cloud.downloadFailures.add(cloudPath('character', 'X'));

    await expectLater(b.pull(), incomplete([charX]));
    cloud.downloadFailures.clear();
    await b.push();
    expect(cloud.read('character', 'X')!['name'], 'Edited');
    await b.pull();
    expect(b.characters.data['X']!.name, 'Edited');
  });

  for (final (damage, payload) in [
    ('cut off', '{"id":"X","na'),
    ('of another shape', '{"id":"X","name":{"first":"X"}}'),
    ('missing', null),
  ]) {
    test('a file that is $damage is fetched again', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final path = cloudPath('character', 'X');
      final intact = cloud.files[path]!;
      payload == null ? cloud.files.remove(path) : cloud.files[path] = payload;

      final b = Device('B', cloud);
      await expectLater(b.pull(), incomplete([charX]));
      expect(b.lorebookIds, ['L1', 'L2']);
      cloud.files[path] = intact;
      expect(await b.pull(), isEmpty);
      expect(b.characterIds, ['X']);
    });
  }

  test('conflicts of an incomplete pull can still be resolved', () async {
    final cloud = SharedFakeCloud();
    final a = await seededDevice(cloud);
    final b = await syncedPeer('B', cloud);
    a.lorebooks.data['L1'] = lorebook('L1', 'by A');
    a.characters.data['X'] = character('X', name: 'Edited', updatedAt: nowMs());
    await a.push();
    b.lorebooks.data['L1'] = lorebook('L1', 'by B');
    cloud.downloadFailures.add(cloudPath('character', 'X'));

    await expectLater(b.pull(), incomplete([charX]));
    expect(keys(b.conflicts), ['$books/items/L1']);
    cloud.downloadFailures.clear();
    await b.resolveEach('cloud');
    expect(b.lorebooks.data['L1']!.name, 'by A');
    await b.pull();
    expect(b.characters.data['X']!.name, 'Edited');
  });

  test('an unreadable lorebook entry survives the trip through a device that '
      'cannot read it', () async {
    const future = {
      'id': 'future',
      'order': {'from': 'a newer app'},
    };
    final cloud = SharedFakeCloud();
    await seededDevice(cloud);
    final path = cloudPath('lorebooks', 'lorebooks');
    final data = jsonDecode(cloud.files[path]!) as Map<String, dynamic>;
    ((data['items'] as List).first as Map)['entries'] = [
      {'id': 'good'},
      future,
    ];
    cloud.files[path] = jsonEncode(data);

    final b = await syncedPeer('B', cloud);
    final book = b.lorebooks.data['L1']!;
    expect(book.entries.map((e) => e.id), ['good']);
    b.lorebooks.data['L1'] = book.copyWith(name: 'Renamed');
    await b.push();
    final item = (cloud.read('lorebooks', 'lorebooks')!['items'] as List).first;
    expect(item, containsPair('name', 'Renamed'));
    expect((item as Map)['entries'], [containsPair('id', 'good'), future]);
  });

  test('a damaged lorebook here does not replace the cloud copy', () async {
    final cloud = SharedFakeCloud();
    final a = await seededDevice(cloud);
    final before = cloud.files[cloudPath('lorebooks', 'lorebooks')];
    a.lorebooks.data['L1'] = const Lorebook(
      id: 'L1',
      name: 'L1',
      unreadableEntries: ['[{"id":"cut o'],
    );
    await a.push();
    expect(cloud.files[cloudPath('lorebooks', 'lorebooks')], before);
  });
}
