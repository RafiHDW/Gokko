import '../../../core/llm/prompt/runtime_prompt_block.dart';
import '../image_gen_settings.dart';

/// How a prompt describes people. Shared by the chat model, which marks its
/// pictures, and the request for one the reader asks for.
const pictureRule =
    'Start with who is visible (1girl, 1boy, solo...), then hair, eyes, build '
    'and clothes as they are at that moment, worded the same way every time, '
    'then pose, expression, place and light. Use a name only for a character '
    'from a published series, with the series. Anyone who is or looks under 18 '
    'is fully clothed and shown in a non-sexual way.';

/// Added for a model that takes everyone in the picture apart from the scene
/// (`splitNovelAiPrompt`).
const charactersRule =
    'With two or more people in the picture, write the scene first: how many '
    'they are, place, light and what they do together. Then describe each of '
    'them, starting with girl, boy or other, with a | before each: 1girl, '
    '1boy, old library, night | girl, long silver hair, black coat | boy, '
    'short brown hair, glasses. With one person write no |.';

/// What the chat request says about pictures while they are switched on, so
/// no preset has to.
List<RuntimePromptBlock> pictureMarkerBlocks(ImageGenSettings settings) => [
  if (settings.isReady && settings.replyPictures)
    RuntimePromptBlock(
      id: 'pictures',
      depth: 0,
      role: 'system',
      content:
          'Illustrate your reply with one picture. At its most visual moment, '
          'on a line of its own between two paragraphs, write a marker in '
          'exactly this form:\n'
          '[IMG:GEN:1girl, solo, long silver hair, green eyes, black coat, '
          'reading by candlelight, soft smile, old library, night]\n'
          'Replace the example with a prompt for an anime image model: '
          'Danbooru tags and short phrases separated by commas, in English '
          'whatever language the story is in, without square brackets or line '
          'breaks. $pictureRule '
          '${settings.connection.takesCharacters ? '$charactersRule ' : ''}'
          'The marker is not part of the story: never '
          'mention or explain it.',
    ),
];
