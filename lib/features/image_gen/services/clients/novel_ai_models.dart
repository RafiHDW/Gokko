/// What NovelAI's site adds to a prompt for each of its models: the quality
/// tags behind it, and its "Light" list of what to leave out.
/// https://docs.novelai.net/en/image/qualitytags
/// https://docs.novelai.net/en/image/undesiredcontent
class NovelAiModel {
  const NovelAiModel(this.name, {required this.quality, required this.avoid});

  final String name;
  final String quality;
  final String avoid;

  /// Best first. NovelAI has no list to ask for.
  static const all = {
    'nai-diffusion-5-full': NovelAiModel(
      'NovelAI Diffusion V5 Full',
      quality: _aesthetic,
      avoid: 'nsfw, $_avoid5',
    ),
    'nai-diffusion-5-curated': NovelAiModel(
      'NovelAI Diffusion V5 Curated',
      quality: _aesthetic,
      avoid: _avoid5,
    ),
    'nai-diffusion-4-5-full': NovelAiModel(
      'NovelAI Diffusion V4.5 Full',
      quality: _aesthetic,
      avoid:
          'nsfw, lowres, artistic error, scan artifacts, worst quality, bad '
          'quality, jpeg artifacts, multiple views, very displeasing, too many '
          'watermarks, negative space, blank page',
    ),
    'nai-diffusion-4-5-curated': NovelAiModel(
      'NovelAI Diffusion V4.5 Curated',
      quality: '$_aesthetic, -0.8::feet::, rating:general',
      avoid:
          'blurry, lowres, upscaled, artistic error, scan artifacts, jpeg '
          'artifacts, logo, too many watermarks, negative space, blank page',
    ),
    'nai-diffusion-4-full': NovelAiModel(
      'NovelAI Diffusion V4 Full',
      quality: 'no text, best quality, very aesthetic, absurdres',
      avoid:
          'nsfw, blurry, lowres, error, worst quality, bad quality, jpeg '
          'artifacts, very displeasing, white blank page, blank page',
    ),
    'nai-diffusion-4-curated-preview': NovelAiModel(
      'NovelAI Diffusion V4 Curated',
      quality: 'rating:general, best quality, very aesthetic, absurdres',
      avoid:
          'blurry, lowres, error, worst quality, bad quality, jpeg artifacts, '
          'very displeasing, logo, dated, signature, white blank page, blank '
          'page',
    ),
    'nai-diffusion-3': NovelAiModel(
      'NovelAI Diffusion Anime V3',
      quality: 'best quality, amazing quality, very aesthetic, absurdres',
      avoid:
          'nsfw, lowres, jpeg artifacts, worst quality, watermark, blurry, '
          'very displeasing',
    ),
    'nai-diffusion-furry-3': NovelAiModel(
      'NovelAI Diffusion Furry V3',
      quality: '{best quality}, {amazing quality}',
      avoid:
          'nsfw, {worst quality}, guide lines, unfinished, bad, url, tall '
          'image, widescreen, compression artifacts, unknown text',
    ),
  };

  static const _aesthetic = 'very aesthetic, masterpiece, no text';
  static const _avoid5 =
      'lowres, bad hands, bad anatomy, artistic error, sepia, white haze, '
      'worst quality, very displeasing, jpeg artifacts, 0::ai-generated::';

  /// The one called [id]; a newer one gets what the newest known gets.
  static NovelAiModel of(String id) => all[id] ?? all.values.first;
}
