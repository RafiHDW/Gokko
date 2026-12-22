import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../core/llm/transport/chat_transport.dart';
import '../../../core/models/api_config.dart';
import 'ai_provider_preset.dart';
import 'provider_key_check.dart';
import 'setup_model.dart';

/// The fields of one provider's page and what is known about them.
///
/// The key is checked a moment after typing stops. Any edit drops the answer
/// of a check still running, since it described another key.
class ProviderConnectController extends ChangeNotifier {
  ProviderConnectController({
    required this.preset,
    required this._keyCheck,
    required this._pickTransport,
    ApiConfig? previous,
  }) {
    if (previous != null && preset.matches(previous)) {
      if (preset.needsKey) {
        credential.text = previous.apiKey;
      } else {
        credential.text = previous.endpoint;
      }
      model = previous.model;
    }
    _checked = credential.text;
    credential.addListener(_onEdited);
    if (_checked.trim().isNotEmpty) unawaited(check());
  }

  static const _typingPause = Duration(milliseconds: 700);

  final AiProviderPreset preset;
  final ProviderKeyCheck _keyCheck;
  final ChatTransport Function(String protocol) _pickTransport;

  /// The key, or the address of a local server.
  final credential = TextEditingController();

  /// Null until something was checked.
  KeyCheckOutcome? outcome;
  bool checking = false;
  List<SetupModel> models = const [];
  String model = '';

  late String _checked;
  Timer? _timer;
  int _run = 0;
  bool _disposed = false;

  bool get hasCredential => credential.text.trim().isNotEmpty;

  /// The credential was accepted, but there is no list to pick from.
  bool get listIsEmpty =>
      outcome == KeyCheckOutcome.works && !checking && models.isEmpty;

  /// A known bad key stops here. An unreachable provider does not: the model
  /// can be typed and the connection saved for later.
  bool get canConnect =>
      hasCredential &&
      model.trim().isNotEmpty &&
      !checking &&
      outcome != null &&
      outcome != KeyCheckOutcome.rejected &&
      outcome != KeyCheckOutcome.badAddress;

  void pickModel(String id) {
    model = id;
    notifyListeners();
  }

  void _onEdited() {
    // Also called when only the caret moves.
    if (credential.text == _checked) return;
    _checked = credential.text;
    _run++;
    _timer?.cancel();
    checking = false;
    outcome = null;
    models = const [];
    notifyListeners();
    if (hasCredential) {
      _timer = Timer(_typingPause, () => unawaited(check()));
    }
  }

  Future<void> check() async {
    _timer?.cancel();
    if (!hasCredential) return;
    final run = ++_run;
    final text = credential.text.trim();
    checking = true;
    outcome = null;
    notifyListeners();

    final result = await _keyCheck.check(
      preset,
      key: preset.needsKey ? text : '',
      address: preset.needsKey ? '' : text,
    );
    if (_disposed || run != _run) return;

    var found = const <SetupModel>[];
    if (result.outcome == KeyCheckOutcome.works) {
      found = await _fetchModels(text);
      if (_disposed || run != _run) return;
    }
    checking = false;
    outcome = result.outcome;
    models = found;
    if (model.isEmpty) {
      model = suggestedModel(preset, found, freeTier: result.freeTier) ?? '';
    }
    notifyListeners();
  }

  Future<List<SetupModel>> _fetchModels(String text) async {
    try {
      final rows = await _pickTransport(preset.protocol).fetchModels(
        endpoint: preset.needsKey ? preset.endpoint : text,
        apiKey: preset.needsKey ? text : AiProviderPreset.localKey,
      );
      return chatModels(preset, rows);
    } catch (_) {
      // The key was accepted already; the page says the list is missing.
      return const [];
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    credential.dispose();
    super.dispose();
  }
}
