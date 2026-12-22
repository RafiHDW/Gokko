import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/features/character_list/widgets/variation_row.dart';

void main() {
  const original = Character(
    id: 'a',
    name: 'Ada',
    description: 'A clockmaker.',
    firstMes: 'Tick.',
    tags: ['steam'],
  );

  test('a fresh copy differs in nothing the model reads', () {
    expect(
      variationDifferences(
        original,
        original.copyWith(
          id: 'b',
          variantName: 'Copy',
          avatarPath: 'b.png',
          personality: '',
          tags: const [],
        ),
      ),
      isEmpty,
    );
  });

  test('names the changed parts in the order of the editor', () {
    expect(
      variationDifferences(
        original,
        original.copyWith(
          description: 'A thief.',
          alternateGreetings: const ['Tock.'],
          systemPrompt: 'Be brief.',
          world: 'City',
        ),
      ),
      [
        'label_description',
        'label_first_mes',
        'menu_lorebooks',
        'variation_diff_instructions',
      ],
    );
  });
}
