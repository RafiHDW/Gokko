import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../image_connection.dart';
import '../../image_service.dart';
import 'a1111_client.dart';
import 'chat_client.dart';
import 'comfy_client.dart';
import 'custom_client.dart';
import 'electron_hub_client.dart';
import 'gemini_client.dart';
import 'naistera_client.dart';
import 'novel_ai_client.dart';
import 'openai_client.dart';
import 'open_router_client.dart';
import 'rout_my_client.dart';
import 'swarm_client.dart';
import 'tensor_art_client.dart';
import 'xai_client.dart';

/// Makes the client of a connection. Every job gets its own.
final imageClientProvider = Provider<ImageClient Function(ImageConnection)>(
  (ref) => ImageClient.new,
);

/// One service that draws, as set up in an [ImageConnection].
///
/// Everything here throws what the service said when it said no.
abstract interface class ImageClient {
  factory ImageClient(ImageConnection connection) => switch (connection.api) {
    ImageApi.swarm => SwarmClient(connection),
    ImageApi.comfy => ComfyClient(connection),
    ImageApi.a1111 => A1111Client(connection),
    ImageApi.openai when connection.service == ImageService.custom =>
      CustomClient(connection),
    ImageApi.openai => OpenAiClient(connection),
    ImageApi.gemini => GeminiClient(connection),
    ImageApi.novelAi => NovelAiClient(connection),
    ImageApi.xai => XaiClient(connection),
    ImageApi.openRouter => OpenRouterClient(connection),
    ImageApi.chat => ChatClient(connection),
    ImageApi.electronHub => ElectronHubClient(connection),
    ImageApi.routMy => RoutMyClient(connection),
    ImageApi.naistera => NaisteraClient(connection),
    ImageApi.tensorArt => TensorArtClient(connection),
  };

  /// Whether the service is there and takes the key, without drawing anything
  /// or paying for it.
  Future<void> check({CancelToken? cancelToken});

  Future<List<ImageModel>> listModels();

  /// Draws one picture. Cancelling hangs up, and stops the drawing where the
  /// service has a way to.
  Future<Uint8List> draw(ImageRequest request, {CancelToken? cancelToken});
}

/// A model to choose from.
@immutable
class ImageModel {
  final String id;

  /// What people call it.
  final String? name;

  /// Whether it can be shown a picture to draw from, if the list says.
  final bool? takesReference;

  const ImageModel(this.id, {this.name, this.takesReference});
}

/// With the size models of a megapixel are at their best with.
enum ImageShape {
  square('1:1', 1024, 1024),
  landscape('3:2', 1216, 832),
  portrait('2:3', 832, 1216);

  const ImageShape(this.ratio, this.width, this.height);

  final String ratio;
  final int width;
  final int height;

  /// This shape in about [pixels], in sides a model can draw.
  (int, int) withArea(int pixels) {
    int side(int one, int other) =>
        max(1, (sqrt(pixels * one / other) / 64).round()) * 64;
    return (side(width, height), side(height, width));
  }
}

@immutable
class ImageRequest {
  final String prompt;

  /// Only for services that know what one is.
  final String negativePrompt;
  final ImageShape shape;

  /// Null where nobody has to be recognised, or the model takes none.
  final ImageReference? reference;

  const ImageRequest({
    required this.prompt,
    this.negativePrompt = '',
    this.shape = ImageShape.square,
    this.reference,
  });

  /// [prompt] with what the reference is for.
  String get instructions => switch (reference) {
    null => prompt,
    ImageReference(:final name) =>
      'The attached picture shows what $name looks like. If $name is in the '
          'new picture, keep their face, hair, colors and build, and take '
          'everything else from this description: $prompt',
  };
}

/// The character [name], as a JPEG small enough to send.
@immutable
class ImageReference {
  final String name;
  final Uint8List jpeg;

  const ImageReference({required this.name, required this.jpeg});

  String get dataUrl => 'data:image/jpeg;base64,${base64Encode(jpeg)}';
}

/// What a service answered instead of a picture, in its own words.
class ImageServiceException implements Exception {
  final String message;

  const ImageServiceException(this.message);

  @override
  String toString() => message;
}

/// An answer that is no JSON, such as the web page of a site that has nothing
/// at this address.
class ImageNotAService extends ImageServiceException {
  const ImageNotAService()
    : super('This address does not answer like an image service');
}
