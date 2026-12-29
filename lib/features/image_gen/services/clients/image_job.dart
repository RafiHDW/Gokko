import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import 'image_client.dart';

/// Asks [look] for the picture of a job until there is one. [look] returns
/// null while the service still draws.
///
/// The picture is paid for by now, so a connection that drops for a moment
/// does not lose it.
Future<Uint8List> waitForPicture(
  Future<Uint8List?> Function() look, {
  required Duration every,
  Duration limit = const Duration(minutes: 10),
  CancelToken? cancelToken,
}) async {
  final waited = Stopwatch()..start();
  var misses = 0;
  while (waited.elapsed < limit) {
    await Future.any([Future<void>.delayed(every), ?cancelToken?.whenCancel]);
    if (cancelToken?.cancelError case final cancelled?) throw cancelled;
    try {
      final picture = await look();
      if (picture != null) return picture;
      misses = 0;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final passing =
          !CancelToken.isCancel(e) &&
          (status == null || status == 429 || status >= 500);
      if (!passing || ++misses == 3) rethrow;
    }
  }
  throw ImageServiceException('images_none_returned'.tr());
}
