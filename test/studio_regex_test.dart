import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/models/studio_regex.dart';
import 'package:glaze_flutter/core/state/studio_regex_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PresetRegex script({
    String id = 'regex-1',
    String regex = 'cat',
    String replacement = 'fox',
    bool disabled = false,
    List<int> ephemerality = const [2],
  }) => PresetRegex(
    id: id,
    name: id,
    regex: regex,
    replacement: replacement,
    placement: const [1, 2],
    ephemerality: ephemerality,
    disabled: disabled,
  );

  test('codec preserves canonical stages and ignores unknown stages', () {
    final decoded = StudioRegex.fromJson({
      'script': script().toJson(),
      'stages': ['ledger', 'unknown', 'final'],
    });

    expect(decoded.stages, {'final', 'ledger'});
    expect(decoded.toJson()['stages'], ['final', 'ledger']);
  });

  test('provider persists separately with stage selections', () async {
    SharedPreferences.setMockInitialValues({
      'gz_global_regex_scripts': jsonEncode([script(id: 'global').toJson()]),
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(await container.read(studioRegexProvider.future), isEmpty);
    final entry = StudioRegex(
      script: script(),
      stages: const {'pregen', 'cleaner'},
    );
    await container.read(studioRegexProvider.notifier).addRegex(entry);

    final prefs = await SharedPreferences.getInstance();
    final stored = jsonDecode(prefs.getString(studioRegexStorageKey)!) as List;
    expect(stored.single['stages'], ['pregen', 'cleaner']);
    expect(prefs.getString('gz_global_regex_scripts'), isNotNull);

    final updated = entry.copyWith(stages: const {'ledger'});
    await container.read(studioRegexProvider.notifier).updateRegex(updated);
    expect(container.read(studioRegexProvider).value!.single.stages, {
      'ledger',
    });

    await container
        .read(studioRegexProvider.notifier)
        .removeRegex(entry.script.id);
    expect(container.read(studioRegexProvider).value, isEmpty);
  });
}
