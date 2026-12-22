import 'dart:typed_data';

import '../../plugins/services/plugin_snapshot.dart';
import '../../plugins/services/plugin_store.dart';
import '../sync_repo_interfaces.dart';

/// Cloud-sync adapter for the installed plugins.
class PluginSyncStore implements SyncPluginStore {
  PluginSyncStore(PluginStore store) : _snapshot = PluginSnapshot(store);

  final PluginSnapshot _snapshot;

  @override
  Future<Map<String, dynamic>> readPackages() => _snapshot.packagesPayload();

  @override
  Future<Map<String, dynamic>> readData() => _snapshot.dataPayload();

  @override
  Future<Uint8List> pack(String id, {required bool data}) =>
      data ? _snapshot.packData(id) : _snapshot.packPackage(id);

  @override
  Future<void> applyPackages(
    Map<String, dynamic> payload,
    Future<Uint8List> Function(String id) download, {
    required bool withData,
  }) => _snapshot.applyPackages(payload, download, withData: withData);

  @override
  Future<void> applyData(
    Map<String, dynamic> payload,
    Future<Uint8List> Function(String id) download,
  ) => _snapshot.applyData(payload, download);
}
