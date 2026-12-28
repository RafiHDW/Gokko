import 'dart:typed_data';

import '../cloud_adapter.dart';
import '../cloud_versions.dart';
import 'cloud_retry_policy.dart';

/// The login an adapter uses.
abstract interface class CloudCredentials {
  String? get accessToken;

  /// Replaces [rejected], which the service refused although its recorded
  /// expiry has not passed. Does nothing when it was replaced meanwhile.
  Future<void> refreshRejected(String? rejected);
}

/// Repeats a cloud operation that failed for a passing reason, for every
/// caller: entity files, pictures, manifests, notices and listings alike.
///
/// It repeats whole operations, never a single request. That is what makes it
/// safe: writing a file replaces it, and an adapter looks a file or folder up
/// by name before it creates one, so a create whose answer got lost is found
/// by the next try instead of being made twice.
class RetryingCloudAdapter
    implements CloudAdapter, CloudAdapterWrapper, CloudVersions {
  RetryingCloudAdapter(this.inner, this._credentials, {this._sleep});

  @override
  final CloudAdapter inner;
  final CloudCredentials _credentials;
  final Future<void> Function(Duration)? _sleep;

  /// Set while the service wants less traffic; uploads run side by side.
  Future<void>? _slowDown;

  Future<void> _wait(Duration duration) =>
      _sleep?.call(duration) ?? Future<void>.delayed(duration);

  Future<T> _run<T>(Future<T> Function() operation) async {
    var refreshed = false;
    var attempt = 1;
    while (true) {
      await _slowDown;
      final token = _credentials.accessToken;
      try {
        return await operation();
      } catch (e) {
        if (CloudRetryPolicy.isUnauthorized(e) && !refreshed) {
          refreshed = true;
          await _refresh(token);
          continue;
        }
        final delay = CloudRetryPolicy.delay(e, attempt);
        if (delay == null) rethrow;
        attempt++;
        final wait = _wait(delay);
        if (CloudRetryPolicy.isRateLimit(e)) _slowDown = wait;
        await wait;
        if (identical(_slowDown, wait)) _slowDown = null;
      }
    }
  }

  Future<void> _refresh(String? rejected) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await _credentials.refreshRejected(rejected);
      } catch (e) {
        final delay = CloudRetryPolicy.delay(e, attempt);
        if (delay == null) rethrow;
        await _wait(delay);
      }
    }
  }

  /// A removal whose answer got lost finds nothing the second time: done.
  Future<void> _remove(Future<void> Function() operation) {
    var tries = 0;
    return _run(() async {
      tries++;
      try {
        await operation();
      } on CloudFileNotFoundException {
        if (tries == 1) rethrow;
      }
    });
  }

  @override
  Future<void> ensureFolder(String path) =>
      _run(() => inner.ensureFolder(path));

  @override
  Future<void> upload(String path, String data) =>
      _run(() => inner.upload(path, data));

  @override
  Future<void> uploadBinary(String path, Uint8List data) =>
      _run(() => inner.uploadBinary(path, data));

  @override
  Future<String> download(String path) => _run(() => inner.download(path));

  @override
  Future<Uint8List> downloadBinary(String path) =>
      _run(() => inner.downloadBinary(path));

  @override
  Future<void> deleteFile(String path) => _remove(() => inner.deleteFile(path));

  @override
  Future<void> deleteFolder(String path) =>
      _remove(() => inner.deleteFolder(path));

  @override
  Future<void> trash(String path) => _remove(() => inner.trash(path));

  @override
  Future<List<CloudFileInfo>> listFolder(String path) =>
      _run(() => inner.listFolder(path));

  // Only reached through [cloudVersionsOf], which looks at [inner] first.
  CloudVersions get _versions => inner as CloudVersions;

  @override
  Future<String?> versionOf(String path) =>
      _run(() => _versions.versionOf(path));

  /// A write whose answer got lost is refused the second time, as if another
  /// device had been first. That costs one more round and loses nothing.
  @override
  Future<String?> uploadOver(
    String path,
    String data, {
    required String? expected,
  }) => _run(() => _versions.uploadOver(path, data, expected: expected));

  @override
  Future<Map<String, dynamic>?> getAccountInfo() => inner.getAccountInfo();

  @override
  Future<void> invalidateFolderCache() => inner.invalidateFolderCache();
}
