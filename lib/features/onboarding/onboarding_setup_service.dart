import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/api_config.dart';
import '../../core/models/persona.dart';
import '../../core/services/onboarding_service.dart';
import '../../core/state/active_selection_provider.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/shared_prefs_provider.dart';
import '../../core/utils/id_generator.dart';
import '../../core/utils/time_helpers.dart';
import '../personas/persona_list_provider.dart';
import '../settings/api_list_provider.dart';
import 'setup_checklist_provider.dart';

const _personaIdKey = 'onboarding_persona_id';
const _connectionIdKey = 'onboarding_connection_id';
const _replacedConnectionIdKey = 'onboarding_replaced_connection_id';

final onboardingSetupProvider = Provider<OnboardingSetupService>(
  OnboardingSetupService.new,
);

/// Saves what setup collects.
///
/// The ids of the persona and the connection a run creates are remembered
/// until setup finishes, so going back, or closing the app halfway, edits the
/// same rows instead of adding more. Anything setup did not create is never
/// changed.
class OnboardingSetupService {
  OnboardingSetupService(this._ref);

  final Ref _ref;
  Future<void> _last = Future.value();

  /// One write at a time, so a double tap cannot create two rows.
  Future<T> _inOrder<T>(Future<T> Function() action) {
    final result = _last.then((_) => action());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<String?> _rememberedId(String key) async =>
      (await _ref.read(sharedPreferencesProvider.future)).getString(key);

  Future<String> _rememberNewId(String key) async {
    final id = generateId();
    // Before the row exists: a crash in between then leaves nothing behind.
    await (await _ref.read(
      sharedPreferencesProvider.future,
    )).setString(key, id);
    return id;
  }

  // ── Persona ──

  Future<Persona?> createdPersona() async {
    final id = await _rememberedId(_personaIdKey);
    if (id == null) return null;
    return _ref.read(personaRepoProvider).getById(id);
  }

  Future<void> savePersona({required String name, required String about}) =>
      _inOrder(() async {
        await _putPersona(await createdPersona(), name.trim(), about.trim());
      });

  /// Makes sure a message can be sent: a plain persona called [name] when
  /// there is none, and one selected.
  Future<void> ensurePersona(String name) => _inOrder(() async {
    final personas = await _ref.read(personaRepoProvider).getAll();
    if (personas.isEmpty) return _putPersona(null, name, '');
    final active = _ref.read(activePersonaIdProvider);
    if (personas.any((p) => p.id == active)) return;
    // The one chats already fall back to.
    await _selectPersona(personas.first.id);
  });

  Future<void> _putPersona(Persona? existing, String name, String about) async {
    final prompt = about.isEmpty ? null : about;
    final persona =
        existing?.copyWith(name: name, prompt: prompt) ??
        Persona(
          id: await _rememberNewId(_personaIdKey),
          name: name,
          prompt: prompt,
          createdAt: currentTimestampSeconds(),
        );
    await _ref.read(personaListProvider.notifier).add(persona);
    await _ref.read(personaListProvider.future);
    await _selectPersona(persona.id);
  }

  Future<void> _selectPersona(String id) async {
    _ref.read(activePersonaIdProvider.notifier).state = id;
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    await prefs.setString('activePersonaId', id);
  }

  // ── Connection ──

  Future<ApiConfig?> createdConnection() async {
    final id = await _rememberedId(_connectionIdKey);
    return id == null ? null : _ref.read(apiConfigRepoProvider).getById(id);
  }

  /// Saves the connection [build] makes and switches to it. [build] gets the
  /// one this run already made, if any, and the id to use.
  Future<void> saveConnection(
    ApiConfig Function(String id, ApiConfig? previous) build,
  ) => _inOrder(() async {
    final previous = await createdConnection();
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    final replaced = _ref.read(activeApiConfigProvider)?.id;
    if (previous == null && replaced != null) {
      await prefs.setString(_replacedConnectionIdKey, replaced);
    }
    final id = previous?.id ?? await _rememberNewId(_connectionIdKey);
    await _ref.read(apiListProvider.notifier).put(build(id, previous));
    await _ref.read(apiListProvider.future);
    await _selectConnection(id);
  });

  Future<void> _selectConnection(String? id) async {
    _ref.read(activeApiPresetIdProvider.notifier).state = id;
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    if (id == null) {
      await prefs.remove('activeApiConfigId');
    } else {
      await prefs.setString('activeApiConfigId', id);
    }
  }

  /// Drops a connection opened under "Other" and left empty, and goes back to
  /// the one used before it.
  Future<void> _dropEmptyConnection() async {
    final created = await createdConnection();
    if (created == null ||
        created.endpoint.isNotEmpty ||
        created.apiKey.isNotEmpty ||
        created.model.isNotEmpty) {
      return;
    }
    await _ref.read(apiListProvider.notifier).remove(created.id);
    await _ref.read(apiListProvider.future);
    if (_ref.read(activeApiPresetIdProvider) != created.id) return;
    await _selectConnection(await _rememberedId(_replacedConnectionIdKey));
  }

  // ── Leaving ──

  Future<void> finish({required String defaultPersonaName}) async {
    await ensurePersona(defaultPersonaName);
    await forgetRun();
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    final connection = _ref.read(activeApiConfigProvider);
    if (connection != null && isConnectionReady(connection)) {
      await prefs.remove(kSetupChecklistKey);
    }
    await markOnboardingComplete(prefs);
    _ref.invalidate(setupChecklistProvider);
  }

  /// What this run created belongs to the user now: replaying setup will not
  /// edit it.
  Future<void> forgetRun() => _inOrder(() async {
    await _dropEmptyConnection();
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    await prefs.remove(_personaIdKey);
    await prefs.remove(_connectionIdKey);
    await prefs.remove(_replacedConnectionIdKey);
  });
}
