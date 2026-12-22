import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:glaze_flutter/core/utils/platform_paths.dart';

/// Holds for every test file: `flutter_test_config.dart` sets it up.
void main() {
  test('tests stay out of the data folder of an installed app', () async {
    final temp = p.canonicalize(Directory.systemTemp.path);
    expect(p.isWithin(temp, p.canonicalize(await getAppDataDir())), isTrue);
  }, skip: !(Platform.isWindows || Platform.isLinux || Platform.isMacOS));
}
