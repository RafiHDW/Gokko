import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../llm/memory_graph_builder.dart';
import 'db_provider.dart';

/// Provider for the entity graph builder.
final memoryGraphBuilderProvider = Provider<MemoryGraphBuilder>((ref) {
  return MemoryGraphBuilder(
    ref.watch(memoryEntityRepoProvider),
    ref.watch(memorySalienceRepoProvider),
  );
});
