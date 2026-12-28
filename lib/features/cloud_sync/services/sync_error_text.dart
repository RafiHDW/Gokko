import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../sync_models.dart';
import 'cloud_retry_policy.dart';
import 'sync_queue.dart';
import 'sync_service.dart';

/// What went wrong with a sync, and what to do about it where that is known.
String syncErrorText(Object error, SyncProvider provider) {
  final name = provider == SyncProvider.dropbox ? 'Dropbox' : 'Google Drive';
  if (error is CloudCopyGoneException) return 'sync_error_gone'.tr();
  if (_signedOut(error)) return 'sync_error_sign_in'.tr(args: [name]);
  if (_full(error)) return 'sync_error_full'.tr(args: [name]);
  if (error is SyncPullIncompleteException) {
    return '${'sync_error_pull_incomplete'.plural(error.errors.length)}\n$error';
  }
  return '$error';
}

/// Also when the service no longer renews the sign-in, which it says with
/// `invalid_grant`.
bool _signedOut(Object error) =>
    CloudRetryPolicy.isUnauthorized(error) ||
    (error is DioException && _says(error, 'invalid_grant'));

bool _full(Object error) =>
    error is DioException &&
    (_says(error, 'insufficient_space') ||
        _says(error, 'storageQuotaExceeded'));

bool _says(DioException error, String word) =>
    '${error.response?.data}'.contains(word);
