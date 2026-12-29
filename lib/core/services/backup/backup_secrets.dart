import '../../db/app_db.dart';
import '../credentials/credential_filter.dart';
import '../credentials/secret_box.dart';
import '../credentials/secret_prefs.dart';

/// Everything a "To share" backup leaves out: provider keys, catalog and
/// cloud logins, credentials inside settings, and what plugins saved.
///
/// Such a file is what people attach to a bug report, so it must not hand
/// anyone access to their providers or their Dropbox / Google Drive. On
/// import the gaps are filled back from the device, so restoring one over an
/// existing install keeps the keys it already had.
abstract final class BackupSecrets {
  /// Manifest field telling the importer whether the archive carries keys.
  /// Absent in archives that predate the choice — those always had them.
  static const manifestFlag = 'apiKeysIncluded';

  /// Manifest field of a keyless archive: ids of the connections that had a
  /// key, so a restore can name the ones still missing theirs.
  static const connectionsField = 'connectionsWithKeys';

  /// Tables that hold what the user wrote or generated, not settings. Only
  /// this device's own keys are taken out of their text. Any table not named
  /// here, a future one included, is treated as settings and stripped.
  static const contentTables = {
    'characters',
    'character_revision_rows',
    'chat_sessions',
    'personas',
    'lorebooks',
    'lorebook_use_manifests',
    'lorebook_use_manifest_entries',
    'lorebook_use_acceptance_records',
    'chat_summaries',
    'memory_book_rows',
    'info_blocks',
    'tracker_rows',
    'tracker_snapshots',
    'character_folders',
    'character_folder_members',
    'folders',
    'folder_members',
    'preset_folders',
    'preset_folder_members',
    'memory_catalog_rows',
    'memory_entity_rows',
    'memory_salience_rows',
    'memory_cadence_rows',
    'memory_consolidation_rows',
    'character_knowledge_fact_rows',
    'character_session_baseline_rows',
    'reconciliation_successful_runs',
    'ledger_reconciliation_effects',
    'reconciliation_run_invalidations',
    'ledger_reconciliation_checkpoints',
    'ledger_reconciliation_cleanup_journals',
    'card_evolution_collector_runs',
    'card_evolution_observations',
    'ledger_reconciliation_cursors',
    'rewrite_jobs',
    'rewrite_operations',
    'rewrite_operation_revisions',
    'rewrite_evidence_rows',
    'card_evolution_claims',
    'card_evolution_writer_calls',
    'card_evolution_proposal_runs',
    'applied_canon_transition_rows',
    'canon_transition_fact_refs',
    'session_canon_checkpoint_rows',
    'session_lorebook_evolution_rows',
    'session_lorebook_revision_rows',
  };

  static const _dropPrefs = {
    'gz_chub_user_name',
    'gz_janitor_user_name',
    'gz_saucepan_handle',
    // Variables of plugins from before each had its own.
    'glaze.global_variables',
    // The remembered switch of older versions.
    'gz_backup_include_api_keys',
  };

  /// Cloud sync logins and switches, catalog logins and browser cookies. The
  /// sync switches are left out so that a file from someone else cannot turn
  /// on syncing of keys.
  static const _dropPrefixes = ['gz_sync_', 'gz_dc_', 'gz_cf_'];

  /// Whether the preference [key] is nothing but a login or a credential. It
  /// is absent from a keyless archive and ignored when one carries it, so
  /// the device's own value survives a restore.
  static bool dropsPref(String key) =>
      _dropPrefs.contains(key) ||
      _dropPrefixes.any(key.startsWith) ||
      SecretPrefs.logins.contains(key) ||
      CredentialFilter.isSecretField(key) ||
      RegExp(r'_(?:token|secret|cookie|password)s?$').hasMatch(key);

  /// [row] with its sealed keys in plain text: a file that carries them has
  /// to work on another device, and the filter has to see them.
  static Map<String, Object?> openRow(
    String tableName,
    Map<String, Object?> row,
  ) => tableName != 'api_configs'
      ? row
      : {
          for (final e in row.entries)
            e.key: switch (e.value) {
              final String text => SecretBox.instance.openText(text),
              final other => other,
            },
        };

  /// [row] of [tableName] without credentials.
  static Map<String, Object?> stripRow(
    String tableName,
    Map<String, Object?> row, {
    Set<String>? removed,
  }) {
    if (contentTables.contains(tableName)) return row;
    return {
      for (final e in row.entries)
        // What a provider answered may quote the request.
        e.key: tableName == 'embeddings'
            ? (e.key == 'error_json' ? null : e.value)
            : CredentialFilter.isSecretField(e.key)
            ? _dropColumn(e.key, e.value, removed)
            : CredentialFilter.strip(e.key, e.value, removed: removed),
    };
  }

  static Object? _dropColumn(String name, Object? value, Set<String>? removed) {
    CredentialFilter.strip(name, value, removed: removed);
    return null;
  }

  /// Whether [stripRow] takes anything out of [row].
  static bool holdsCredentials(String tableName, Map<String, Object?> row) {
    final removed = <String>{};
    stripRow(tableName, row, removed: removed);
    return removed.isNotEmpty;
  }

  /// [row] with the gaps [stripRow] left filled from [local].
  static Map<String, Object?> refillRow(
    Map<String, Object?> row,
    Map<String, Object?> local,
  ) => {
    for (final e in row.entries)
      e.key: CredentialFilter.refill(
        e.key,
        e.value,
        local[e.key],
        keepMissing: true,
      ),
  };

  /// Preferences without credentials: whole logins dropped (see
  /// [dropsPref]), and credentials taken out of settings documents.
  static Map<String, dynamic> stripPrefs(
    Map<String, dynamic> prefs, {
    Set<String>? removed,
  }) {
    final out = <String, dynamic>{};
    for (final e in prefs.entries) {
      if (dropsPref(e.key)) {
        CredentialFilter.strip('token', e.value, removed: removed);
        continue;
      }
      out[e.key] = CredentialFilter.strip(e.key, e.value, removed: removed);
    }
    return out;
  }

  /// The value a preference should take when a keyless backup is restored:
  /// [backup] with every gap filled from [local].
  static Object? refillPref(String key, Object? backup, Object? local) =>
      CredentialFilter.refill(key, backup, local, keepMissing: true);

  /// This device's own keys, to be taken out of text as well. Reads only
  /// the settings tables.
  static Future<KnownKeyRedactor> redactor(
    AppDatabase db,
    Iterable<String> tables,
    Map<String, dynamic> prefs,
  ) async {
    final removed = <String>{};
    stripPrefs(prefs, removed: removed);
    for (final table in tables) {
      if (contentTables.contains(table) || table == 'embeddings') continue;
      for (final row in await db.customSelect('SELECT * FROM $table').get()) {
        stripRow(table, openRow(table, row.data), removed: removed);
      }
    }
    return KnownKeyRedactor(removed);
  }
}
