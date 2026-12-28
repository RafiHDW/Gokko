import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/glaze_matcher.dart';

void main() {
  test('tavern matcher keeps regular expression compatibility', () {
    expect(
      glazeCheckMatch(r'cat|dog', 'a dog appears', false, WholeWordMode.no),
      isTrue,
    );
  });

  test('pathological regular expression falls back to literal matching', () {
    const unsafeKey = r'(a+)+$';

    expect(
      glazeCheckMatch(
        unsafeKey,
        'the literal key is (a+)+\$',
        false,
        WholeWordMode.no,
      ),
      isTrue,
    );
    expect(
      glazeCheckMatch(
        unsafeKey,
        '${List.filled(20000, 'a').join()}!',
        false,
        WholeWordMode.no,
      ),
      isFalse,
    );
  });

  for (final mode in [WholeWordMode.yes, WholeWordMode.glaze]) {
    group('whole words, ${mode.name}', () {
      void check(String key, String text, bool found) => expect(
        glazeCheckMatch(key, text, false, mode),
        found,
        reason: '"$key" in "$text"',
      );

      test('scripts without spaces match inside a sentence', () {
        check('魔法', '他学会了魔法吗', true);
        check('魔法', '魔法', true);
        check('魔法', '他学会了法术', false);
        check('王', '国王来了', true);
        check('\u{20BB7}野家', '去\u{20BB7}野家吃饭', true);
        check('スター', '大スターだ', true);
        check('さくら', '桜のさくらちゃん', true);
        check('แมว', 'ฉันรักแมวมาก', true);
      });

      test('Latin words are bounded by Chinese text and punctuation', () {
        check('Alice', '我看到Alice了', true);
        check('Alice', '“你好，Alice！”', true);
        check('Alice', '【Alice】', true);
        check('Alice', '我看到Alicent了', false);
        check('Вера', '你好，Вера。', true);
      });

      test('a mixed key keeps the boundary on its Latin side', () {
        check('Alice酱', '是Alice酱呀', true);
        check('T恤', '一件T恤衫', true);
        check('T恤', 'ShirT恤衫', false);
        check('魔法A', '用魔法A攻击', true);
        check('魔法A', '用魔法Alpha攻击', false);
      });

      test('English, Russian and Korean still need a boundary', () {
        check('art', 'my heart', false);
        check('art', 'the art, again', true);
        check('кот', 'который час', false);
        check('кот', 'чёрный кот!', true);
        check('마법', '그마법은', false);
        check('마법', '그 마법 책', true);
        check('Alice', 'Alice는', false);
      });
    });
  }

  test('a bare regex key is bounded by what it matched', () {
    bool found(String key, String text) =>
        glazeCheckMatch(key, text, false, WholeWordMode.yes);

    expect(found('猫|dog', '一只猫咪'), isTrue);
    expect(found('猫|dog', 'a dog'), isTrue);
    expect(found('猫|dog', 'hotdogs'), isFalse);
    expect(found(r'第\d+章', '这是第12章的内容'), isTrue);
  });

  test('comma lists split on Chinese commas too', () {
    expect(splitCommaList('Alice, 小明，小红、 ,Вера'), [
      'Alice',
      '小明',
      '小红',
      'Вера',
    ]);
  });
}
