import 'image_service.dart';

/// What can be told of a model from its name, for services that say no more.

const _sizes = ['1K', '2K', '4K'];
const _qualities = ['', 'low', 'medium', 'high'];

/// How fine a picture can be asked for, starting with what is asked for
/// unless the reader chose. Empty leaves it to the service.
List<String> imageDetails(ImageApi api, String model) => switch (api) {
  ImageApi.swarm ||
  ImageApi.novelAi ||
  ImageApi.electronHub ||
  ImageApi.naistera ||
  ImageApi.tensorArt => const [],
  ImageApi.comfy || ImageApi.a1111 => const ['1024', '768', '512'],
  ImageApi.openai => _qualities,
  ImageApi.gemini => _bananaSizes(model),
  ImageApi.xai => const ['1K', '2K'],
  ImageApi.openRouter || ImageApi.chat => const ['', ..._sizes],
  ImageApi.routMy when isGptImage(model) => _qualities,
  ImageApi.routMy when isNovelAi(model) => const [],
  ImageApi.routMy when model.contains('seedream') => const ['1K', '2K'],
  ImageApi.routMy => _bananaSizes(model),
};

/// The oldest of Google's models knows no sizes, and the light ones only one.
List<String> _bananaSizes(String model) =>
    model.contains('gemini-2.5') || model.contains('flash-lite')
    ? const []
    : _sizes;

/// Whether [model] can be shown a picture of somebody to draw. OpenRouter and
/// Electron Hub list that for every model, so there it is only a guess.
bool imageTakesReference(ImageApi api, String model) => switch (api) {
  ImageApi.swarm ||
  ImageApi.comfy ||
  ImageApi.a1111 ||
  ImageApi.tensorArt => false,
  ImageApi.openai => !model.toLowerCase().contains('dall-e-3'),
  ImageApi.gemini ||
  ImageApi.openRouter ||
  ImageApi.chat ||
  ImageApi.electronHub => true,
  ImageApi.novelAi => isNovelAi5(model) || model.contains('diffusion-4-5'),
  ImageApi.xai => model.contains('grok-imagine'),
  // NovelAI's models would paint over the picture instead of learning from it.
  ImageApi.routMy => isGptImage(model) || isGemini(model),
  ImageApi.naistera => !isNovelAi(model),
};

/// Whether [model] can be told what to leave out.
bool imageTakesNegative(ImageApi api, String model) => switch (api) {
  ImageApi.swarm ||
  ImageApi.comfy ||
  ImageApi.a1111 ||
  ImageApi.novelAi ||
  ImageApi.tensorArt => true,
  ImageApi.naistera => isNovelAi(model) && !model.contains('medium'),
  _ => false,
};

bool isGptImage(String model) => model.toLowerCase().contains('gpt-image');

bool isGemini(String model) =>
    model.contains('gemini') || model.contains('banana');

/// NovelAI's models as others name them that offer more than those.
bool isNovelAi(String model) => model.startsWith('novelai');

/// From the fourth on, NovelAI's models read a prompt in parts.
bool isNovelAi4(String model) =>
    model.contains('diffusion-4') || isNovelAi5(model);

bool isNovelAi5(String model) => model.contains('diffusion-5');
