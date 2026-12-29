import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/clipboard_images.dart';
import '../../core/state/db_provider.dart';

/// The folder of everything drawn, inside the data folder.
const pictureFolder = 'generated';

/// Stores a drawn picture under a new name that starts with [kind], and
/// returns its path relative to the data folder.
Future<String> storePicture(Ref ref, Uint8List bytes, String kind) async {
  final images = await ref.read(imageStorageProvider.future);
  final name = '${kind}_${DateTime.now().microsecondsSinceEpoch}';
  // Services answer with whatever format they like.
  final extension = switch (sniffImageMimeType(bytes)) {
    'image/jpeg' => 'jpg',
    'image/webp' => 'webp',
    'image/gif' => 'gif',
    _ => 'png',
  };
  await images.saveBytes(bytes, pictureFolder, name, extension);
  return '$pictureFolder/$name.$extension';
}
