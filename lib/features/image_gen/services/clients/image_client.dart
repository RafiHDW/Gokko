import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../image_connection.dart';
import '../../image_service.dart';
import 'gemini_client.dart';
import 'openai_client.dart';
import 'swarm_client.dart';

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
    ImageApi.openai => OpenAiClient(connection),
    ImageApi.gemini => GeminiClient(connection),
  };

  /// Whether the service is there and takes the key, without drawing anything
  /// or paying for it.
  Future<void> check({CancelToken? cancelToken});

  Future<List<ImageModel>> listModels();

  /// Draws one picture. Cancelling hangs up, and stops the drawing where the
  /// service has a way to.
  Future<Uint8List> draw(ImageRequest request, {CancelToken? cancelToken});
}

/// A model to choose from; [name] is what people call it.
typedef ImageModel = ({String id, String? name});

enum ImageShape { square, landscape, portrait }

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
}

/// What a service answered instead of a picture, in its own words.
class ImageServiceException implements Exception {
  final String message;

  const ImageServiceException(this.message);

  @override
  String toString() => message;
}
