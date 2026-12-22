import 'dart:convert';

import 'package:drift/drift.dart';

import '../app_db.dart';
import '../tables.dart';
import '../../llm/vector_math.dart';
import '../../utils/time_helpers.dart';
import '../../application/sync_repo_interfaces.dart';

part 'embedding_repo.g.dart';

@DriftAccessor(tables: [Embeddings])
class EmbeddingRepo extends DatabaseAccessor<AppDatabase>
    with _$EmbeddingRepoMixin
    implements SyncEmbeddingStore {
  EmbeddingRepo(super.db);

  Future<EmbeddingRow?> getByEntryId(String entryId) {
    return (select(
      embeddings,
    )..where((e) => e.entryId.equals(entryId))).getSingleOrNull();
  }

  Future<List<EmbeddingRow>> getBySourceId(String sourceId) {
    return (select(
      embeddings,
    )..where((e) => e.sourceId.equals(sourceId))).get();
  }

  Future<List<EmbeddingRow>> getBySource(String sourceType, String sourceId) {
    return (select(embeddings)
          ..where((e) => e.sourceType.equals(sourceType))
          ..where((e) => e.sourceId.equals(sourceId)))
        .get();
  }

  Future<List<EmbeddingRow>> getBySourceIds(
    String sourceType,
    Iterable<String> sourceIds,
  ) {
    final ids = sourceIds.toSet();
    if (ids.isEmpty) return Future.value(const []);
    return (select(embeddings)
          ..where((e) => e.sourceType.equals(sourceType))
          ..where((e) => e.sourceId.isIn(ids)))
        .get();
  }

  Future<void> put(EmbeddingsCompanion entry) {
    return into(embeddings).insertOnConflictUpdate(entry);
  }

  Future<void> deleteByEntryId(String entryId) {
    return (delete(embeddings)..where((e) => e.entryId.equals(entryId))).go();
  }

  @override
  Future<void> deleteBySourceId(String sourceId) {
    return (delete(embeddings)..where((e) => e.sourceId.equals(sourceId))).go();
  }

  Future<void> deleteBySource(String sourceType, String sourceId) {
    return (delete(embeddings)
          ..where((e) => e.sourceType.equals(sourceType))
          ..where((e) => e.sourceId.equals(sourceId)))
        .go();
  }

  Future<void> deleteBySourceAndEntryIds(
    String sourceType,
    String sourceId,
    Iterable<String> entryIds,
  ) {
    final ids = entryIds.toSet();
    if (ids.isEmpty) return Future.value();
    return (delete(embeddings)
          ..where((e) => e.sourceType.equals(sourceType))
          ..where((e) => e.sourceId.equals(sourceId))
          ..where((e) => e.entryId.isIn(ids)))
        .go();
  }

  Future<void> putEmbeddingVector({
    required String entryId,
    required String sourceType,
    String? sourceId,
    required List<List<double>> vectors,
    required String textHash,
    List<String>? retrievalHints,
    Map<String, dynamic>? retrievalMetadata,
  }) async {
    final vectorsBlob = vectorListToBytes(vectors);
    final hintsJson = retrievalMetadata != null
        ? jsonEncode(retrievalMetadata)
        : retrievalHints != null
        ? jsonEncode(retrievalHints)
        : null;

    await put(
      EmbeddingsCompanion.insert(
        entryId: entryId,
        sourceType: Value(sourceType),
        sourceId: Value(sourceId),
        vectorsBlob: Value(vectorsBlob),
        textHash: Value(textHash),
        retrievalHintsJson: Value(hintsJson),
        errorJson: const Value(null),
        updatedAt: Value(currentTimestampSeconds()),
      ),
    );
  }

  List<List<double>>? decodeVectors(EmbeddingRow row) {
    if (row.vectorsBlob == null) return null;
    return bytesToVectorList(row.vectorsBlob!);
  }
}
