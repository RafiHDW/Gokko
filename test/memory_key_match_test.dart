import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/memory_selector.dart';

void main() {
  test('a memory key matches as a whole word, in any case', () {
    expect(memoryKeyMatchesGlaze('Scarf', 'the red SCARF.'), isTrue);
    expect(memoryKeyMatchesGlaze('scar', 'the red scarf.'), isFalse);
    expect(memoryKeyMatchesGlaze('ring', 'the red scarf.'), isFalse);
  });

  test('a /pattern/ key is matched as a pattern, not as text', () {
    expect(memoryKeyMatchesGlaze('/sc.rf/', 'the red scarf.'), isTrue);
    expect(memoryKeyMatchesGlaze('/r[io]ng/', 'the red scarf.'), isFalse);
  });
}
