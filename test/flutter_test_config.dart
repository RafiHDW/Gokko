import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/utils/platform_paths.dart';

/// Runs around every test file. Gives each one a data folder of its own: a test
/// that starts the app must never write into the one of an installed app.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final root = Directory.systemTemp.createTempSync('gokko_test_data_');
  debugDesktopDataRoot = root.path;
  tearDownAll(() {
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // Still open in this process; the system clears its temp folder.
    }
  });
  await testMain();
}
