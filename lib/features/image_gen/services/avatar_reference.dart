import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;

import '../../../core/services/image_storage_service.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/db_provider.dart';
import 'clients/image_client.dart';

/// The avatar of [charId] for an image service to draw from; null without one.
Future<ImageReference?> avatarReference(Ref ref, String charId) async {
  final character = ref.read(characterByIdProvider(charId));
  final avatar = character?.avatarPath ?? '';
  if (character == null || avatar.isEmpty) return null;
  final images = await ref.read(imageStorageProvider.future);
  final Uint8List bytes;
  try {
    bytes = await File(images.absolutePath(avatar) ?? avatar).readAsBytes();
  } on FileSystemException {
    return null;
  }
  final jpeg = await compute(encodeReference, bytes);
  return jpeg == null ? null : ImageReference(name: character.name, jpeg: jpeg);
}

const _longSide = 1024;

/// [bytes] as a new JPEG: small, and without what a character card hides in
/// its picture. Null when it is not a picture.
@visibleForTesting
Uint8List? encodeReference(Uint8List bytes) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    var image = img.bakeOrientation(decoded);
    if (image.width > _longSide || image.height > _longSide) {
      image = image.width >= image.height
          ? img.copyResize(image, width: _longSide)
          : img.copyResize(image, height: _longSide);
    }
    if (hasTransparentPixel(image)) {
      final paper = img.Image(width: image.width, height: image.height)
        ..clear(img.ColorRgb8(255, 255, 255));
      image = img.compositeImage(paper, image);
    }
    image.exif = img.ExifData();
    return img.encodeJpg(image, quality: 90);
  } catch (_) {
    return null;
  }
}
