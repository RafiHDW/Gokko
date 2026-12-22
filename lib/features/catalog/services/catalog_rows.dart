import 'package:flutter/foundation.dart';

import '../catalog_models.dart';

/// Reads each of [rows] with [read] and leaves out the ones that cannot be
/// read, so one odd result does not take the whole page with it. When none can
/// be read the site has changed, and that is reported.
List<CatalogItem> readCatalogRows(
  Iterable<dynamic> rows,
  CatalogItem Function(Map<String, dynamic> row) read,
) {
  final items = <CatalogItem>[];
  Object? firstError;
  StackTrace? firstStack;
  for (final row in rows) {
    try {
      items.add(read((row as Map).cast<String, dynamic>()));
    } catch (error, stack) {
      debugPrint('[catalog] skipped a result: $error');
      firstError ??= error;
      firstStack ??= stack;
    }
  }
  if (items.isEmpty && firstError != null) {
    Error.throwWithStackTrace(firstError, firstStack!);
  }
  return items;
}
