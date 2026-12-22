// D15: chat pictures travel as cloud files of their own.
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/chat_repo.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/utils/missing_picture.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_message_mapper.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_chat_picture_codec.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_chat_picture_files.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_chat_picture_sweeper.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_chat_pictures.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_publication.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import '../k9/stale_sync_harness.dart';
import '../k9/sync_parts_fixture.dart';

List<int> bytes(int seed, [int length = 300]) => [
  for (var i = 0; i < length; i++) (seed * 31 + i) % 256,
];

String url(int seed, {int length = 300, String type = 'png'}) =>
    'data:image/$type;base64,${base64Encode(bytes(seed, length))}';

String cloudFile(int seed, {String type = 'png'}) =>
    SyncChatPictureFiles.pathOf(SyncChatPictureCodec.nameOf(bytes(seed), type));

ChatMessage message(
  String id, {
  String content = 'hi',
  List<String> pictures = const [],
}) {
  final split = splitAttachments(pictures);
  return ChatMessage(
    id: id,
    role: 'user',
    content: content,
    imagePath: split.imagePath,
    extraImagePaths: split.extraImagePaths,
  );
}

extension on Device {
  void setChat(List<ChatMessage> messages, {String id = 'S'}) {
    characters.data.putIfAbsent('X', () => character('X', updatedAt: nowMs()));
    chats.data[id] = chat(
      id,
      'X',
      updatedAt: nowMs(),
    ).copyWith(messages: messages);
  }

  List<ChatMessage> messages([String id = 'S']) => chats.data[id]!.messages;
}

/// The chat as a version before the references reads it from the cloud.
ChatSession readByOldVersion(SharedFakeCloud cloud, [String id = 'S']) =>
    ChatSession.fromJson(cloud.read('chat', id)!);

void oldVersionPushesChat(SharedFakeCloud cloud, ChatSession session) =>
    oldVersionPushes(
      cloud,
      'chat',
      session.id,
      jsonDecode(jsonEncode(session)) as Map<String, dynamic>,
      hash: hashOfChat(session),
      updatedAt: session.updatedAt,
    );

void main() {
  late SharedFakeCloud cloud;
  setUp(() => cloud = SharedFakeCloud());
  tearDown(() => SyncChatPictureSweeper.now = DateTime.now);

  Iterable<String> pictureUploads() =>
      cloud.uploads.where((p) => p.startsWith(SyncChatPictureFiles.folder));
  Iterable<String> pictureFiles() =>
      cloud.files.keys.where((p) => p.startsWith(SyncChatPictureFiles.folder));

  group('there and back', () {
    test('attachments go up once, before the chat, and come back', () async {
      final a = Device('A', cloud);
      a.setChat([
        message(
          '1',
          pictures: [
            url(1),
            url(2, type: 'jpeg'),
          ],
        ),
        message('2', pictures: [url(1)]),
      ]);
      a.setChat([
        message('9', pictures: [url(1)]),
      ], id: 'T');
      await a.push();

      expect(pictureUploads(), hasLength(2));
      expect(
        cloud.uploads.indexOf(cloudFile(1)),
        lessThan(cloud.uploads.indexOf(cloudPath('chat', 'S'))),
      );
      expect(cloud.files[cloudPath('chat', 'S')], isNot(contains(';base64,')));

      final b = await syncedPeer('B', cloud);
      expect(b.messages(), a.messages());
      expect(b.messages('T'), a.messages('T'));

      a.setChat([...a.messages(), message('3')]);
      await a.push();
      expect(pictureUploads(), hasLength(2), reason: 'never twice');
      cloud.pictureDownloads.clear();
      expect(await b.pull(), isEmpty);
      expect(b.messages(), a.messages());
      expect(cloud.pictureDownloads, isEmpty, reason: 'it has them');
    });

    test('pictures in text and versions come back as they were', () async {
      final a = Device('A', cloud);
      final block =
          '<img data-iig-instruction=\'{"prompt":"cat"}\' '
          'data-iig-variants=\'${url(1)};;${url(2)}\' data-iig-index=\'1\' '
          'src="${url(2)}"> and [IMG:RESULT:${url(3)}|{"prompt":"x"}]';
      a.setChat([
        message('1', content: block).copyWith(
          swipes: [
            block,
            'plain ${url(4, type: 'svg+xml')}.',
          ],
          agentSwipes: [AgentSwipe(content: 'blue ${url(5)}')],
          swipesMeta: [
            {
              'agentSwipes': [
                {'content': 'stored ${url(6)}'},
              ],
            },
          ],
        ),
      ]);
      await a.push();
      expect(cloud.files[cloudPath('chat', 'S')], isNot(contains('base64')));
      final b = await syncedPeer('B', cloud);
      expect(b.messages(), a.messages());
    });

    test('files of old image blocks travel along', () async {
      final a = deviceWithPictures('A', cloud);
      a.disk.write('generated/imggen_1.jpg', bytes(1));
      a.setChat([
        message('1', content: '[IMG:RESULT:generated/imggen_1.jpg|cat]'),
        message('2', content: r'[IMG:RESULT:C:\x\generated\gone.png|cat]'),
      ]);
      await a.push();
      final b = deviceWithPictures('B', cloud);
      await b.pull();
      expect(b.messages(), a.messages());
      expect(b.disk.file('generated/imggen_1.jpg').readAsBytesSync(), bytes(1));
      expect(b.disk.file('generated/gone.png').existsSync(), isFalse);
    });

    test('a file name from the cloud cannot leave the folder', () {
      expect(
        SyncChatPictureCodec.filesIn({
          SyncChatPictureCodec.filesKey: {
            '../x.png': SyncChatPictureCodec.nameOf(bytes(1), 'png'),
            r'..\x.png': SyncChatPictureCodec.nameOf(bytes(1), 'png'),
            'x.exe': SyncChatPictureCodec.nameOf(bytes(1), 'png'),
            'x.png': '../../manifest.json',
            'ok.png': SyncChatPictureCodec.nameOf(bytes(1), 'png'),
          },
        }).keys,
        ['ok.png'],
      );
    });

    test('a chat over the size limit syncs', () async {
      final a = Device('A', cloud);
      a.setChat([
        for (var i = 0; i < 4; i++)
          message('$i', pictures: [url(i, length: 6 * 1024 * 1024)]),
      ]);
      expect(
        jsonEncode(a.chats.data['S']).length,
        greaterThan(maxSyncPayloadBytes),
      );
      await a.push();
      final b = await syncedPeer('B', cloud);
      expect(b.messages(), a.messages());
    });

    test('a picture that fails to upload keeps the chat back', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1), url(2)]),
      ]);
      cloud.uploadFailures.add(cloudFile(1));
      await expectLater(a.push(), throwsA(anything));
      expect(cloud.read('chat', 'S'), isNull);
      cloud.uploadFailures.clear();
      await a.push();
      final b = await syncedPeer('B', cloud);
      expect(b.messages(), a.messages());
      expect(pictureUploads(), hasLength(2));
    });
  });

  group('missing', () {
    test('is noted, looked for again, and does not fail the chat', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1), url(2)]),
        message('2', content: 'see ${url(3)}'),
      ]);
      await a.push();
      final kept = {
        for (final seed in [1, 3])
          cloudFile(seed): cloud.files.remove(cloudFile(seed))!,
      };

      final b = await syncedPeer('B', cloud);
      expect(b.messages().first.attachments, [url(2)]);
      expect(b.messages().first.storedAttachments, hasLength(2));
      expect(MissingPicture.isIn(b.messages().last.content), isTrue);

      // A device without the picture passes the reference on.
      b.setChat([...b.messages(), message('3')]);
      await b.push();
      expect(await a.pull(), isEmpty);
      expect(a.messages().take(2), [
        message('1', pictures: [url(1), url(2)]),
        message('2', content: 'see ${url(3)}'),
      ]);

      cloud.files.addAll(kept);
      expect(await b.pull(), isEmpty);
      expect(b.messages(), a.messages());
      expect(await b.fullSync(), isEmpty);
    });

    test('a damaged file counts as missing', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1)]),
      ]);
      await a.push();
      cloud.files[cloudFile(1)] = 'half';
      final b = await syncedPeer('B', cloud);
      expect(b.messages().single.attachments, isEmpty);
    });

    test('a failed download is not a missing picture', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1)]),
      ]);
      await a.push();
      cloud.downloadFailures.add(cloudFile(1));
      final b = Device('B', cloud);
      await expectLater(b.pull(), throwsA(anything));
      expect(b.chats.data, isEmpty);
      cloud.downloadFailures.clear();
      await b.pull();
      expect(b.messages(), a.messages());
    });

    test('the page gets a note and hands the reference back', () {
      final ref = MissingPicture.reference(
        SyncChatPictureCodec.nameOf(bytes(1), 'svg+xml'),
      );
      final text = 'a <img src="$ref"> b';
      final shown = MissingPicture.showNotes(text, 'Not <here>');
      expect(shown, contains('data:image/svg+xml;'));
      expect(shown, isNot(contains(ref)));
      expect(MissingPicture.hideNotes(shown), text);

      final waiting = message('1', pictures: [ref, url(2)]);
      expect(waiting.attachments, [url(2)], reason: 'what a model gets');
      final map = ChatMessageMapper.toMap(
        waiting,
        const ChatMessageMapperContext(isGenerating: false),
        isLast: true,
      );
      expect(map['imagePaths'], [ref, url(2)]);
    });
  });

  group('older versions', () {
    test('updating a synced device asks nothing and uploads nothing', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1)]),
      ]);
      await a.push();
      final b = await syncedPeer('B', cloud);
      oldVersionPushesChat(cloud, a.chats.data['S']!);
      asBeforeVersion18(cloud, [a, b]);
      cloud.files.removeWhere(
        (p, _) => p.startsWith(SyncChatPictureFiles.folder),
      );
      cloud.uploads.clear();
      for (final d in [a, b, a, b]) {
        expect(await d.fullSync(), isEmpty);
      }
      expect(cloud.uploads.where((p) => p.contains('chat')), isEmpty);
      expect(a.messages().single.attachments, [url(1)]);
      expect(b.messages().single.attachments, [url(1)]);
    });

    test('see no picture and send no reference to a model', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1)]),
      ]);
      await a.push();
      final old = readByOldVersion(cloud).messages.single;
      expect(old.imagePath, isNull);
      expect(old.extraImagePaths, isEmpty);
    });

    test('cannot take pictures from an updated device', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1)]),
        message('2', content: 'see ${url(2)}'),
      ]);
      await a.push();
      final b = await syncedPeer('B', cloud);
      final late = Device('C', cloud);

      final old = readByOldVersion(cloud);
      oldVersionPushesChat(
        cloud,
        old.copyWith(
          updatedAt: nowMs() + 1000,
          messages: [
            ...old.messages,
            message('3', content: 'from old'),
          ],
        ),
      );
      // Never had the pictures, and edits what the old version left.
      await late.pull();
      expect(late.messages().first.attachments, isEmpty);
      expect(late.messages()[1].content, 'see ${url(2)}');

      expect(await a.pull(), isEmpty);
      expect(a.messages(), hasLength(3));
      expect(a.messages().first.attachments, [url(1)]);
      expect(a.messages()[1].content, 'see ${url(2)}');

      await a.push();
      for (final d in [b, late]) {
        expect(await d.fullSync(), isEmpty);
        expect(d.messages(), a.messages());
      }
      // It settles: nothing goes back and forth.
      cloud.uploads.clear();
      for (final d in [a, b, late, a]) {
        expect(await d.fullSync(), isEmpty);
      }
      expect(cloud.uploads.where((p) => p.contains('chats/')), isEmpty);
      expect(pictureUploads(), isEmpty);
    });

    test('a dropped record of the pictures comes back', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1)]),
      ]);
      await a.push();
      final b = await syncedPeer('B', cloud);
      // As a version left it that knows the record, but not this use of it.
      final path = cloudPath(manifestPartsType, manifestPartsType);
      final parts = jsonDecode(cloud.files[path]!) as Map<String, dynamic>;
      (parts['parts'] as Map).remove('chat:S');
      cloud.files[path] = jsonEncode(parts);
      final manifest = await b.localManifest();
      await b.run(
        () => b.writeManifest(
          manifest.copyWith(
            localState: {...manifest.localState}..remove('chatPictures'),
          ),
        ),
      );
      b.chats.data['S'] = readByOldVersion(cloud);

      expect(await a.fullSync(), isEmpty);
      expect(await b.fullSync(), isEmpty);
      expect(b.messages(), a.messages());
    });

    test('a device that never had them cannot pass the loss on', () async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1)]),
      ]);
      await a.push();
      oldVersionPushesChat(
        cloud,
        readByOldVersion(cloud).copyWith(updatedAt: nowMs() + 1000),
      );
      final c = await syncedPeer('C', cloud);
      c.chats.data['S'] = c.chats.data['S']!.copyWith(
        updatedAt: nowMs() + 2000,
        messages: [...c.messages(), message('2')],
      );
      await c.push();
      expect(await a.fullSync(), isEmpty);
      expect(a.messages().first.attachments, [url(1)]);
      await a.push();
      await c.fullSync();
      expect(c.messages(), a.messages());
    });

    test('files they never uploaded go up after the update', () async {
      final a = deviceWithPictures('A', cloud);
      a.setChat([message('1', content: '[IMG:RESULT:generated/a.jpg|cat]')]);
      await a.push();
      final b = deviceWithPictures('B', cloud);
      await b.pull();
      asBeforeVersion18(cloud, [a, b]);
      a.disk.write('generated/a.jpg', bytes(1));
      await a.push();
      expect(await b.pull(), isEmpty);
      expect(b.disk.file('generated/a.jpg').readAsBytesSync(), bytes(1));
      cloud.uploads.clear();
      await a.fullSync();
      await b.fullSync();
      expect(cloud.uploads.where((p) => p.contains('chats/')), isEmpty);
    });
  });

  test('the stored chat keeps its hash on the way through', () async {
    final repos = <ChatRepo>[];
    for (var i = 0; i < 2; i++) {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      repos.add(ChatRepo(db));
    }
    await repos[0].put(
      chat('S', 'X', updatedAt: 5).copyWith(
        messages: [
          message('1', pictures: [url(1)]),
          message('2', content: 'see ${url(2)}'),
        ],
      ),
    );
    Future<String> hash(ChatRepo repo) async =>
        SyncSerialization.computeChatMetadataHash(
          (await repo.getAllSessionMetadata()).single,
        );
    final entry = SyncManifestEntry(
      type: 'chat',
      id: 'S',
      path: cloudPath('chat', 'S'),
      updatedAt: 5,
      hash: await hash(repos[0]),
    );
    final from = SyncChatPictures(cloud, repos[0], ImageStore());
    final payload = await from.payloadOf((await repos[0].getById('S'))!);
    await from.upload(payload);
    final file = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;

    final late = cloud.files.remove(cloudFile(2))!;
    final to = SyncChatPictures(cloud, repos[1], ImageStore());
    await to.apply(entry, file);
    expect(await hash(repos[1]), isNot(entry.hash));
    cloud.files[cloudFile(2)] = late;
    await to.retryMissing();
    expect(await hash(repos[1]), entry.hash);
    expect(
      (await repos[1].getById('S'))!.messages,
      (await repos[0].getById('S'))!.messages,
    );
  });

  test('a conflict taken from the cloud keeps the pictures here', () async {
    final a = Device('A', cloud);
    a.setChat([
      message('1', pictures: [url(1)]),
    ]);
    await a.push();
    final b = await syncedPeer('B', cloud);
    a.setChat([...a.messages(), message('a')]);
    await a.push();
    b.setChat([...b.messages(), message('b')]);
    expect(keys(await b.pull()), ['chat:S']);
    await b.resolveAll('cloud');
    expect(b.messages(), a.messages());
  });

  group('clean-up', () {
    void later(Duration by) =>
        SyncChatPictureSweeper.now = () => DateTime.now().add(by);

    Future<Device> withUnused() async {
      final a = Device('A', cloud);
      a.setChat([
        message('1', pictures: [url(1)]),
      ]);
      a.setChat([
        message('2', pictures: [url(2)]),
      ], id: 'T');
      await a.push();
      await a.deleteChat('S');
      await a.push();
      expect(pictureFiles(), hasLength(2), reason: 'not at once');
      return a;
    }

    test('an unused picture goes to the trash after a day', () async {
      final a = await withUnused();
      later(const Duration(hours: 23));
      await a.push();
      expect(cloud.trashed, isEmpty);
      later(const Duration(hours: 25));
      await a.push();
      expect(cloud.trashed.keys, [cloudFile(1)]);
      expect(pictureFiles(), [cloudFile(2)]);
    });

    test('one that is used again stays', () async {
      final a = await withUnused();
      a.setChat([
        message('5', pictures: [url(1)]),
      ], id: 'U');
      later(const Duration(hours: 25));
      await a.push();
      expect(cloud.trashed, isEmpty);
      expect(pictureUploads(), hasLength(2));
    });

    test('nothing goes while a chat here is not what the cloud has', () async {
      final a = await withUnused();
      final b = await syncedPeer('B', cloud);
      b.setChat([
        message('7', pictures: [url(1)]),
      ], id: 'V');
      await b.push();
      later(const Duration(hours: 25));
      await a.push();
      expect(cloud.trashed, isEmpty);
    });

    test('nothing goes while another push is under way', () async {
      final a = await withUnused();
      cloud.files['${SyncPublication.folder}/B-1.json'] = jsonEncode(
        SyncPublication(
          deviceId: 'B',
          createdAt: nowMs(),
          changes: {
            'chat:V': SyncPublicationChange(
              SyncManifestEntry(
                type: 'chat',
                id: 'V',
                path: cloudPath('chat', 'V'),
                updatedAt: 1,
                hash: 'a' * 64,
              ),
              'b' * 32,
            ),
          },
        ).toJson(),
      );
      later(const Duration(hours: 25));
      await a.push();
      expect(cloud.trashed, isEmpty);
    });

    test('a push that starts meanwhile gets the file back', () async {
      final a = await withUnused();
      later(const Duration(hours: 25));
      cloud.afterTrash = (_) {
        final manifest = cloud.files[cloudPath('manifest', 'manifest')]!;
        final json = jsonDecode(manifest) as Map<String, dynamic>;
        (json['entries'] as Map<String, dynamic>)['chat:V'] = SyncManifestEntry(
          type: 'chat',
          id: 'V',
          path: cloudPath('chat', 'V'),
          updatedAt: 1,
          hash: 'a' * 64,
        ).toJson();
        cloud.files[cloudPath('manifest', 'manifest')] = jsonEncode(json);
      };
      await a.push();
      expect(cloud.trashed, isNotEmpty);
      expect(cloud.files, contains(cloudFile(1)));
    });

    test('a failed clean-up does not fail the push', () async {
      final a = await withUnused();
      later(const Duration(hours: 25));
      cloud.trashFailures.add(cloudFile(1));
      await a.push();
      cloud.trashFailures.clear();
      await a.push();
      expect(cloud.trashed.keys, [cloudFile(1)]);
    });

    test('files that are not chat pictures are never touched', () async {
      final a = await withUnused();
      final other = '${SyncChatPictureFiles.folder}/notes.txt';
      cloud.files[other] = 'mine';
      later(const Duration(hours: 25));
      await a.push();
      expect(cloud.files, contains(other));
    });
  });
}
