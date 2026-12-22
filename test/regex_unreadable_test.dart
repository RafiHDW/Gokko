import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/models/studio_regex.dart';
import 'package:glaze_flutter/core/state/global_regex_provider.dart';
import 'package:glaze_flutter/core/state/studio_regex_provider.dart';

const _globalKey = 'gz_global_regex_scripts';
const _good = PresetRegex(id: 'good', name: 'Good', regex: 'a');

/// A script from a newer version, with a field this one reads as text.
final _newer = {
  'id': 'newer',
  'name': {'en': 'Newer'},
  'regex': 'b',
};

void main() {
  Future<(ProviderContainer, SharedPreferences)> open(
    String key,
    String stored,
  ) async {
    SharedPreferences.setMockInitialValues({key: stored});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return (container, await SharedPreferences.getInstance());
  }

  test('one unreadable global script does not empty the list', () async {
    final (app, prefs) = await open(
      _globalKey,
      jsonEncode([_newer, _good.toJson()]),
    );
    expect(await app.read(globalRegexProvider.future), [_good]);
    await app
        .read(globalRegexProvider.notifier)
        .updateRegex(_good.copyWith(name: 'Better'));
    final saved = jsonDecode(prefs.getString(_globalKey)!) as List;
    expect(saved, hasLength(2));
    expect(saved, contains(equals(_newer)));
  });

  test('the same for Studio scripts', () async {
    final newer = {'script': _newer, 'stages': <String>[]};
    const good = StudioRegex(script: _good, stages: {'final'});
    final (app, prefs) = await open(
      studioRegexStorageKey,
      jsonEncode([newer, good.toJson()]),
    );
    // Written before anything has read the list.
    await app
        .read(studioRegexProvider.notifier)
        .addRegex(StudioRegex(script: _good.copyWith(id: 'added')));
    final saved = jsonDecode(prefs.getString(studioRegexStorageKey)!) as List;
    expect(saved, hasLength(3));
    expect(saved, contains(equals(newer)));
  });

  test('a value that is no list is set aside before it is replaced', () async {
    final (app, prefs) = await open(_globalKey, '{"broken');
    expect(await app.read(globalRegexProvider.future), isEmpty);
    await app.read(globalRegexProvider.notifier).addRegex(_good);
    expect(prefs.getString('${_globalKey}_unreadable'), '{"broken');
  });
}
