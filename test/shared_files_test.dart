import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/services/shared_files.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('app.glaze.flutter/shared_files');

  test('takes the files the app was started by, then later ones', () async {
    var waiting = [
      {'path': '/cache/1/juno.json', 'name': 'juno.json'},
    ];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'take');
      final files = waiting;
      waiting = [];
      return files;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final received = <String>[];
    await takeSharedFiles(
      (files) =>
          received.addAll([for (final f in files) '${f.name} ${f.path}']),
    );
    expect(received, ['juno.json /cache/1/juno.json']);

    Future<void> notify() => messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('received')),
      (_) {},
    );
    await notify();
    expect(received, hasLength(1));
    waiting = [
      {'path': '/cache/2/a.zip', 'name': 'a.zip'},
      {'path': '/cache/3/b.png', 'name': 'b.png'},
    ];
    await notify();
    expect(received, hasLength(3));
  });
}
