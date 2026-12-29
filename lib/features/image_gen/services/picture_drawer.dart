import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../image_gen_settings.dart';
import '../picture_file.dart';
import 'avatar_reference.dart';
import 'clients/image_client.dart';

/// Has the chosen service draw the pictures of one job.
class PictureDrawer {
  PictureDrawer(this._ref, this._settings, this._charId, this._token)
    : _client = _ref.read(imageClientProvider)(_settings.connection);

  final Ref _ref;
  final ImageGenSettings _settings;
  final String _charId;
  final CancelToken _token;
  final ImageClient _client;

  late final Future<ImageReference?> _avatar =
      _settings.sendAvatar && _settings.connection.takesReference
      ? avatarReference(_ref, _charId)
      : Future.value();

  static const _sceneTags = 'scenery, no humans';
  static const _sceneNegative = 'people, 1girl, 1boy, character, text, logo';

  /// Throws when the service would not draw. Asked before a model is paid to
  /// word a picture.
  Future<void> check() => _client.check(cancelToken: _token);

  /// The empty place [scene], shaped like the screen.
  Future<Uint8List> background(String scene) => _client.draw(
    ImageRequest(
      prompt: _joined([_settings.style, scene, _sceneTags]),
      negativePrompt: _joined([_settings.negativePrompt, _sceneNegative]),
      shape: Platform.isAndroid || Platform.isIOS
          ? ImageShape.portrait
          : ImageShape.landscape,
    ),
    cancelToken: _token,
  );

  /// A picture of the story, stored in the data folder. Returns its path
  /// there, or null when the job was cancelled.
  Future<String?> picture(String prompt) async {
    final bytes = await _client.draw(
      ImageRequest(
        prompt: _joined([_settings.style, prompt]),
        negativePrompt: _settings.negativePrompt.trim(),
        reference: await _avatar,
      ),
      cancelToken: _token,
    );
    if (_token.isCancelled) return null;
    return storePicture(_ref, bytes, 'drawn');
  }

  static String _joined(List<String> parts) => [
    for (final part in parts)
      if (part.trim().isNotEmpty) part.trim(),
  ].join(', ');
}
