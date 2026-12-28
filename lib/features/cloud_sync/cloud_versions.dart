import 'cloud_adapter.dart';

/// A service that can tell which version of a file it holds without sending
/// the file.
///
/// The manifest changes with every sync, so its version alone says whether
/// another device has been here, and writing it only over the version that was
/// read keeps two devices from publishing over each other.
abstract interface class CloudVersions {
  /// The version of the file at [path]; null when there is none.
  Future<String?> versionOf(String path);

  /// Writes the file at [path] while it is still at [expected] (null: not
  /// there yet) and returns its new version. Throws [CloudMovedException] when
  /// another device was first.
  Future<String?> uploadOver(
    String path,
    String data, {
    required String? expected,
  });
}

/// Another device published while this one was syncing. Nothing is lost: what
/// this device uploaded is announced, and the next round builds on both.
class CloudMovedException implements Exception {
  const CloudMovedException();

  @override
  String toString() =>
      'Another device synced at the same moment. Sync again to combine both.';
}

/// [adapter] as [CloudVersions], or null when it cannot tell versions.
CloudVersions? cloudVersionsOf(CloudAdapter adapter) => switch (adapter) {
  CloudAdapterWrapper(:final inner) when inner is! CloudVersions => null,
  final CloudVersions versions => versions,
  _ => null,
};

/// An adapter around another one.
abstract interface class CloudAdapterWrapper {
  CloudAdapter get inner;
}
