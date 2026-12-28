import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:shared_preferences/shared_preferences.dart';

/// The `read` of a widget's ref and of a provider's, for what both have to
/// load.
typedef ReadProvider = T Function<T>(ProviderListenable<T> provider);

final sharedPreferencesProvider = FutureProvider<SharedPreferences>((ref) {
  return SharedPreferences.getInstance();
});
