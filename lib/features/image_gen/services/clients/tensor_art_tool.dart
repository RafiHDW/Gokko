import 'image_client.dart';

/// One of the tools Tensor Art offers instead of models. Each takes a list of
/// inputs in an order of its own, told apart only by their descriptions.
class TensorArtTool {
  TensorArtTool._(this.name, this.description, this._inputs);

  final String name;
  final String description;
  final List<Object Function(ImageRequest request)> _inputs;

  /// Null unless [json] turns words, and nothing else, into a picture.
  static TensorArtTool? read(Object? json) {
    if (json case {
      'name': final String name,
      'inputs': final List<dynamic> inputs,
      'outputs': [{'format': 'image'}, ...],
    }) {
      final fillers = [for (final input in inputs) ?_filler(input)];
      if (fillers.length == inputs.length && fillers.contains(_prompt)) {
        return TensorArtTool._(name, '${json['description'] ?? ''}', fillers);
      }
    }
    return null;
  }

  List<Object> inputsFor(ImageRequest request) => [
    for (final fill in _inputs) fill(request),
  ];

  static Object Function(ImageRequest)? _filler(Object? input) {
    if (input is! Map) return null;
    final about = '${input['description']}'.toLowerCase();
    bool says(List<String> words) => words.any(about.contains);
    // One refuses less than a megapixel, which the oblong shapes just miss.
    final least = int.parse(_leastArea.firstMatch(about)?[1] ?? '0');
    int side(ImageShape shape, int side) =>
        shape.width * shape.height < least ? side + 64 : side;
    return switch (input['type']) {
      'STRING' when says(['prompt', '提示词']) => _prompt,
      'STRING' when says(['ratio', '比例']) => (request) => request.shape.ratio,
      'STRING' when says(['size', 'resolution', '尺寸']) => (_) => '1K',
      'INTEGER' when says(['width']) => (request) => side(
        request.shape,
        request.shape.width,
      ),
      'INTEGER' when says(['height']) => (request) => side(
        request.shape,
        request.shape.height,
      ),
      'INTEGER' when says(['count', 'number']) => (_) => 1,
      'OBJECT' when says(['optional']) => _options(input['schema']),
      _ => null,
    };
  }

  static final _leastArea = RegExp(r'area: (\d+) to');

  static Object _prompt(ImageRequest request) => request.prompt;

  static Object Function(ImageRequest) _options(Object? schema) {
    final takesNegative = switch (schema) {
      {'properties': final Map<dynamic, dynamic> options} =>
        options.containsKey('negativePrompt'),
      _ => false,
    };
    return (request) => {
      if (takesNegative && request.negativePrompt.isNotEmpty)
        'negativePrompt': request.negativePrompt,
    };
  }
}
