import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/credentials/secret_prefs.dart';
import '../../core/state/shared_prefs_provider.dart';
import 'image_connection.dart';
import 'image_service.dart';

/// Who draws the pictures and how, and which of them are drawn by themselves.
@immutable
class ImageGenSettings {
  /// Redraw the chat's background when the scene of the story changes.
  final bool backgrounds;

  /// Have the chat's model mark a picture in every new reply, and draw it.
  final bool replyPictures;

  /// Show the service the character's avatar with pictures of the story.
  final bool sendAvatar;

  final ImageService service;

  /// The services the reader has set something for.
  final Map<ImageService, ImageConnection> connections;

  /// Tags put in front of every prompt.
  final String style;
  final String negativePrompt;

  /// The connection that writes the prompts. Empty means the chat's own.
  final String apiConfigId;

  /// Empty means the model of that connection.
  final String writerModel;

  const ImageGenSettings({
    this.backgrounds = false,
    this.replyPictures = false,
    this.sendAvatar = false,
    this.service = ImageService.swarm,
    this.connections = const {},
    this.style = '',
    this.negativePrompt = '',
    this.apiConfigId = '',
    this.writerModel = '',
  });

  /// The one of [service].
  ImageConnection get connection => connectionOf(service);

  ImageConnection connectionOf(ImageService service) =>
      connections[service] ?? ImageConnection.of(service);

  bool get isReady => connection.isReady;

  ImageGenSettings copyWith({
    bool? backgrounds,
    bool? replyPictures,
    bool? sendAvatar,
    ImageService? service,
    String? style,
    String? negativePrompt,
    String? apiConfigId,
    String? writerModel,
  }) => ImageGenSettings(
    backgrounds: backgrounds ?? this.backgrounds,
    replyPictures: replyPictures ?? this.replyPictures,
    sendAvatar: sendAvatar ?? this.sendAvatar,
    service: service ?? this.service,
    connections: connections,
    style: style ?? this.style,
    negativePrompt: negativePrompt ?? this.negativePrompt,
    apiConfigId: apiConfigId ?? this.apiConfigId,
    writerModel: writerModel ?? this.writerModel,
  );

  /// With [connection] in place of the one its service had.
  ImageGenSettings connecting(ImageConnection connection) => ImageGenSettings(
    backgrounds: backgrounds,
    replyPictures: replyPictures,
    sendAvatar: sendAvatar,
    service: service,
    connections: {...connections, connection.service: connection},
    style: style,
    negativePrompt: negativePrompt,
    apiConfigId: apiConfigId,
    writerModel: writerModel,
  );

  /// Everything but the keys, which are stored sealed on their own.
  ///
  /// SwarmUI keeps its fields at the top, where they were while it was the
  /// only service.
  Map<String, dynamic> toJson() => {
    'backgrounds': backgrounds,
    'replyPictures': replyPictures,
    'sendAvatar': sendAvatar,
    'service': service.name,
    ...connectionOf(ImageService.swarm).toJson(),
    'services': {
      for (final connection in connections.values)
        if (connection.service != ImageService.swarm)
          connection.service.name: connection.toJson(),
    },
    'style': style,
    'negativePrompt': negativePrompt,
    'apiConfigId': apiConfigId,
    'writerModel': writerModel,
  };

  factory ImageGenSettings.fromJson(
    Map<String, dynamic> json, {
    Map<ImageService, String> keys = const {},
  }) {
    String text(String key) => json[key] is String ? json[key] as String : '';
    final services = json['services'];
    return ImageGenSettings(
      backgrounds: json['backgrounds'] == true,
      replyPictures: json['replyPictures'] == true,
      sendAvatar: json['sendAvatar'] == true,
      service:
          ImageService.values.asNameMap()[json['service']] ??
          ImageService.swarm,
      connections: {
        for (final service in ImageService.values)
          service: ImageConnection.fromJson(service, switch (service ==
                  ImageService.swarm
              ? json
              : services is Map
              ? services[service.name]
              : null) {
            final Map<dynamic, dynamic> stored => stored,
            _ => const {},
          }, key: keys[service] ?? ''),
      },
      style: text('style'),
      negativePrompt: text('negativePrompt'),
      apiConfigId: text('apiConfigId'),
      writerModel: text('writerModel'),
    );
  }
}

final imageGenSettingsProvider =
    AsyncNotifierProvider<ImageGenSettingsNotifier, ImageGenSettings>(
      ImageGenSettingsNotifier.new,
    );

class ImageGenSettingsNotifier extends AsyncNotifier<ImageGenSettings> {
  static const settingsKey = 'gz_image_gen';

  @override
  Future<ImageGenSettings> build() async {
    final prefs = await ref.watch(sharedPreferencesProvider.future);
    final keys = {
      for (final service in ImageService.values)
        service: prefs.getSecret(service.keyPref) ?? '',
    };
    Object? json;
    try {
      json = jsonDecode(prefs.getString(settingsKey) ?? '{}');
    } on FormatException catch (e) {
      debugPrint('[image-gen] unreadable settings: $e');
    }
    return ImageGenSettings.fromJson(
      json is Map<String, dynamic> ? json : const {},
      keys: keys,
    );
  }

  Future<void> change(
    ImageGenSettings Function(ImageGenSettings settings) update,
  ) async {
    final loaded = await future;
    // Another change may have come in during the wait.
    final before = state.value ?? loaded;
    final after = update(before);
    state = AsyncData(after);
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setString(settingsKey, jsonEncode(after.toJson()));
    for (final service in ImageService.values) {
      final key = after.connectionOf(service).key;
      if (key != before.connectionOf(service).key) {
        await prefs.setSecret(service.keyPref, key);
      }
    }
  }

  /// Changes the connection of the chosen service.
  Future<void> connect(
    ImageConnection Function(ImageConnection connection) update,
  ) => change((s) => s.connecting(update(s.connection)));
}
