import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/shared_prefs_provider.dart';

/// Whether the All tab leaves out characters that are in a folder. Off by
/// default. Kept across launches, unlike the favorites filter: it is a way to
/// keep the library tidy, not a passing look at part of it.
final hideFolderedCharactersProvider =
    NotifierProvider<HideFolderedCharactersNotifier, bool>(
      HideFolderedCharactersNotifier.new,
    );

class HideFolderedCharactersNotifier extends Notifier<bool> {
  static const _prefsKey = 'library_hide_foldered';

  @override
  bool build() {
    final prefs = ref.watch(sharedPreferencesProvider).value;
    return prefs?.getBool(_prefsKey) ?? false;
  }

  Future<void> set(bool value) async {
    state = value;
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setBool(_prefsKey, value);
  }
}
