import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/utils/html_to_markdown.dart';
import 'package:glaze_flutter/features/catalog/services/janitor_provider.dart';

void main() {
  const page =
      '<p style="text-align:center"><strong>Mira</strong></p>'
      '<p><img src="https://ella.janitorai.com/a.webp"></p>';

  // The local extraction of a closed card builds its notes from the same
  // function, so what it returns is what both imports save.
  test('the author\'s page text keeps its markup', () {
    expect(janitorCreatorNotes({'description': page}), page);
    expect(
      janitorCharacterFromMeta({
        'name': 'Mira',
        'description': page,
      }).charData.creatorNotes,
      page,
    );
    final shown = htmlToMarkdown(page);
    expect(shown, contains('**Mira**'));
    expect(shown, contains('![](https://ella.janitorai.com/a.webp)'));
  });

  test('a card without one has empty notes', () {
    expect(janitorCreatorNotes(null), '');
    expect(janitorCreatorNotes({'description': null}), '');
    expect(janitorCreatorNotes({'creator_notes': 'plain'}), 'plain');
  });
}
