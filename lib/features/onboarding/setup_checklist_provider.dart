import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/api_config.dart';
import '../../core/services/onboarding_service.dart';
import '../../core/state/active_selection_provider.dart';
import '../../core/state/shared_prefs_provider.dart';
import '../personas/persona_list_provider.dart';
import '../settings/api_list_provider.dart';

/// Whether chats may still show the setup checklist. Only a first run turns
/// it on; it goes off for good once nothing is missing or it is closed.
final setupChecklistProvider = NotifierProvider<SetupChecklistNotifier, bool>(
  SetupChecklistNotifier.new,
);

class SetupChecklistNotifier extends Notifier<bool> {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).value?.getBool(kSetupChecklistKey) ??
      false;

  Future<void> close() async {
    if (!state) return;
    state = false;
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.remove(kSetupChecklistKey);
  }
}

typedef SetupGaps = ({bool persona, bool connection});

/// What a chat still needs before it can answer, or null while loading.
final setupGapsProvider = Provider.family<SetupGaps?, EffectivePersonaChatKey>((
  ref,
  key,
) {
  final personas = ref.watch(personaListProvider).value;
  if (personas == null || !ref.watch(apiListProvider).hasValue) return null;
  final config = ref.watch(activeApiConfigProvider);
  return (
    // The same rule the "persona required" sheet uses.
    persona:
        ref.watch(activePersonaIdProvider) == null &&
        !hasPersonaBinding(
          personas,
          ref.watch(personaConnectionsProvider),
          key,
        ),
    connection: config == null || !isConnectionReady(config),
  );
});

/// Whether [config] has enough to send a message with.
bool isConnectionReady(ApiConfig config) =>
    config.endpoint.trim().isNotEmpty &&
    config.apiKey.trim().isNotEmpty &&
    config.model.trim().isNotEmpty;
