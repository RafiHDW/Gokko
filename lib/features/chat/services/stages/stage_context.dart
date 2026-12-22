import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/llm/generation_phase.dart';
import '../../abort_handler.dart';
import '../../chat_state.dart';
import '../../state/generation_phase_provider.dart';

/// Shared dependencies passed to every pipeline stage. Encapsulates the
/// Ref, character id, abort handler, and state accessors that were
/// previously constructor params of [GenerationPipeline].
class StageContext {
  final Ref Function() _currentRef;
  final String charId;
  final AbortHandler abortHandler;
  final void Function(AsyncValue<ChatState>) setState;
  final AsyncValue<ChatState> Function() getState;

  StageContext({
    required Ref ref,
    required this.charId,
    required this.abortHandler,
    required this.setState,
    required this.getState,
  }) : _currentRef = (() => ref);

  /// For a run that can outlive a rebuild of the chat provider: the Ref it
  /// started on is unmounted by then, and a finished reply would be dropped.
  StageContext.live({
    required Ref Function() currentRef,
    required this.charId,
    required this.abortHandler,
    required this.setState,
    required this.getState,
  }) : _currentRef = currentRef;

  Ref get ref => _currentRef();

  /// Publishes the live generation phase for the typing bubble. Scoped to
  /// [genId] so a stale stage settling late cannot relabel the run that
  /// replaced it.
  void setPhase(GenerationPhase phase, {required int genId}) {
    if (!ref.mounted || !abortHandler.isCurrentGen(genId)) return;
    setGenerationPhase(ref, charId, phase);
  }
}
