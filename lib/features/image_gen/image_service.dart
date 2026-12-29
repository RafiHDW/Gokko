import 'package:easy_localization/easy_localization.dart';

/// How a service is talked to.
enum ImageApi {
  swarm('SwarmUI', runsModels: true),
  comfy('ComfyUI', runsModels: true),
  a1111('AUTOMATIC1111', runsModels: true),
  openai('OpenAI'),
  gemini('Gemini'),
  novelAi('NovelAI'),
  xai('xAI'),
  openRouter('OpenRouter'),

  /// A chat that answers with a picture, which is what OpenRouter was before
  /// it had an images API, and what others copied from it.
  chat('OpenRouter'),
  electronHub('Electron Hub'),
  routMy('rout.my'),
  naistera('Naistera'),
  tensorArt('Tensor Art');

  const ImageApi(this.label, {this.runsModels = false});

  final String label;

  /// Runs whatever model it is given, and has to be told how: in how many
  /// steps, and how large.
  final bool runsModels;

  /// Whether its key is `user:password`.
  bool get takesLogin => this == comfy || this == a1111;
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
    steps: 10,
    cfgScale: 1,
    onOwnComputer: true,
  ),
  comfy(
    'ComfyUI',
    ImageApi.comfy,
    keyPref: 'gz_images_comfy_login',
    endpoint: 'http://127.0.0.1:8188',
    onOwnComputer: true,
  ),
  a1111(
    'AUTOMATIC1111 / Forge',
    ImageApi.a1111,
    keyPref: 'gz_images_a1111_login',
    endpoint: 'http://127.0.0.1:7860',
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
    keyPage: 'aistudio.google.com/apikey',
  ),
  novelAi(
    'NovelAI',
    ImageApi.novelAi,
    keyPref: 'gz_images_novelai_key',
    endpoint: 'https://image.novelai.net',
    model: 'nai-diffusion-4-5-full',
    keyPage: 'novelai.net (Account, Persistent API Token)',
  ),
  xai(
    'xAI',
    ImageApi.xai,
    keyPref: 'gz_images_xai_key',
    endpoint: 'https://api.x.ai/v1',
    model: 'grok-imagine-image-2.0',
    keyPage: 'console.x.ai',
  ),
  openRouter(
    'OpenRouter',
    ImageApi.openRouter,
    keyPref: 'gz_images_openrouter_key',
    endpoint: 'https://openrouter.ai/api/v1',
    model: 'google/gemini-nano-banana-3',
    keyPage: 'openrouter.ai/settings/keys',
  ),
  electronHub(
    'Electron Hub',
    ImageApi.electronHub,
    keyPref: 'gz_images_electronhub_key',
    endpoint: 'https://api.electronhub.ai/v1',
    model: 'nano-banana-2.1',
    keyPage: 'app.electronhub.ai',
  ),
  routMy(
    'rout.my',
    ImageApi.routMy,
    keyPref: 'gz_images_routmy_key',
    endpoint: 'https://api.rout.my',
    mirrors: ['https://ru-api.rout.my'],
    model: 'google/nano-banana-3',
    keyPage: 'rout.my/dashboard/keys',
  ),
  naistera(
    'Naistera',
    ImageApi.naistera,
    keyPref: 'gz_images_naistera_key',
    endpoint: 'https://naistera.org',
    model: 'nano-banana-2',
    keyPage: 'account.naistera.org',
  ),
  tensorArt(
    'Tensor Art',
    ImageApi.tensorArt,
    keyPref: 'gz_images_tensorart_key',
    endpoint: 'https://openapi.tensor.art/openworks/v1',
    model: 'anime_lab_wai_illustrious',
    keyPage: 'tensor.art/settings/access-key',
  ),

  /// Any address that answers like one of [customApis].
  custom(null, ImageApi.openai, keyPref: 'gz_images_custom_key');

  const ImageService(
    this._brand,
    this.api, {
    required this.keyPref,
    this.endpoint = '',
    this.mirrors = const [],
    this.model = '',
    this.detail = '',
    this.steps = 20,
    this.cfgScale = 5,
    this.keyPage,
    this.onOwnComputer = false,
  });

  static const customApis = [
    ImageApi.openai,
    ImageApi.gemini,
    ImageApi.novelAi,
    ImageApi.xai,
    ImageApi.chat,
    ImageApi.comfy,
    ImageApi.a1111,
  ];

  final String? _brand;

  /// For [custom], only what a new one starts with.
  final ImageApi api;

  /// The preference its key is sealed under (`SecretPrefs.logins`).
  final String keyPref;

  final String endpoint;

  /// More addresses of the same service, for where the first is blocked.
  final List<String> mirrors;

  /// What a new connection starts with.
  final String model;
  final String detail;
  final int steps;
  final double cfgScale;

  /// Where its keys are made.
  final String? keyPage;

  /// Drawing costs nothing but time there. Everything else may charge for
  /// each picture.
  final bool onOwnComputer;

  String get label => _brand ?? 'images_custom'.tr();

  /// Whether the reader says where it is. The others only ever get their key
  /// at the addresses above, whatever the stored settings say.
  bool get hasAddress => onOwnComputer || this == custom;

  /// Whether nothing works without a key.
  bool get needsKey => !hasAddress;
}
