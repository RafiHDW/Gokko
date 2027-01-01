import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../import/import_file.dart';

const _channel = MethodChannel('app.glaze.flutter/shared_files');

/// Hands every file shared with the app to [onFiles], beginning with those it
/// was started by. Android only; the other side is `SharedFiles.kt`.
Future<void> listenForSharedFiles(
  void Function(List<ImportFile> files) onFiles,
) async {
  if (!Platform.isAndroid) return;
  await takeSharedFiles(onFiles);
}

@visibleForTesting
Future<void> takeSharedFiles(
  void Function(List<ImportFile> files) onFiles,
) async {
  Future<void> take() async {
    final files = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'take',
    );
    if (files == null || files.isEmpty) return;
    onFiles([
      for (final file in files)
        ImportFile.path(file['path']! as String, name: file['name'] as String?),
    ]);
  }

  // The listener first, so that nothing arriving in between is missed.
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'received') await take();
  });
  await take();
}
