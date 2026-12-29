import 'package:easy_localization/easy_localization.dart';

/// How a service is talked to.
enum ImageApi {
  swarm('SwarmUI'),
  openai('OpenAI', details: ['', 'low', 'medium', 'high']),
  gemini('Gemini', details: ['1K', '2K', '4K']);

  const ImageApi(this.label, {this.details = const []});

  final String label;

  /// How fine a picture can be asked for, starting with what an unknown
  /// service gets. Empty leaves it to the service.
  final List<String> details;
}

/// Who draws the pictures.
///
/// Each has its own address, key and model (`ImageConnection`), so switching
/// never hands one of them the key of another.
enum ImageService {
  swarm(
    'SwarmUI',
    ImageApi.swarm,
    keyPref: 'gz_swarm_token',
    endpoint: 'http://127.0.0.1:7801',
    onOwnComputer: true,
  ),
  openai(
    'OpenAI',
    ImageApi.openai,
    keyPref: 'gz_images_openai_key',
    endpoint: 'https://api.openai.com/v1',
    model: 'gpt-image-2.6-flare',
    detail: 'medium',
    keyPage: 'platform.openai.com/api-keys',
  ),
  gemini(
    'Google AI Studio',
    ImageApi.gemini,
    keyPref: 'gz_images_gemini_key',
    endpoint: 'https://generativelanguage.googleapis.com',
    model: 'gemini-nano-banana-3',
    detail: '1K',
    keyPage: 'aistudio.google.com/apikey',
  ),

  /// Any address that answers like one of [customApis].
  custom(null, ImageApi.openai, keyPref: 'gz_images_custom_key');

  const ImageService(
    this._brand,
    this.api, {
    required this.keyPref,
    this.endpoint = '',
    this.model = '',
    this.detail = '',
    this.keyPage,
    this.onOwnComputer = false,
  });

  static const customApis = [ImageApi.openai, ImageApi.gemini];

  final String? _brand;

  /// For [custom], only what a new one starts with.
  final ImageApi api;

  /// The preference its key is sealed under (`SecretPrefs.logins`).
  final String keyPref;

  final String endpoint;

  /// What a new connection starts with.
  final String model;
  final String detail;

  /// Where its keys are made.
  final String? keyPage;

  /// Drawing costs nothing but time there. Everything else may charge for
  /// each picture.
  final bool onOwnComputer;

  String get label => _brand ?? 'images_custom'.tr();

  /// Whether the reader says where it is. The others only ever get their key
  /// at the address above, whatever the stored settings say.
  bool get hasAddress => onOwnComputer || this == custom;

  /// Whether nothing works without a key.
  bool get needsKey => !hasAddress;
}
