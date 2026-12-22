import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/transport/llm_protocol.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/features/onboarding/connect/ai_provider_preset.dart';
import 'package:glaze_flutter/features/onboarding/connect/provider_connect_controller.dart';
import 'package:glaze_flutter/features/onboarding/connect/provider_key_check.dart';
import 'package:glaze_flutter/features/onboarding/connect/setup_model.dart';

import 'helpers/fake_providers.dart';

const _key = 'made-up-key';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('presets', () {
    // Name, protocol, address, where the key is checked, the header it is in.
    const expected = {
      AiProviderPreset.openRouter: (
        LlmProtocol.openrouter,
        'https://openrouter.ai/api/v1',
        'https://openrouter.ai/api/v1/key',
        ('Authorization', 'Bearer $_key'),
      ),
      AiProviderPreset.deepSeek: (
        LlmProtocol.customChatCompletion,
        'https://api.deepseek.com',
        'https://api.deepseek.com/models',
        ('Authorization', 'Bearer $_key'),
      ),
      AiProviderPreset.gemini: (
        LlmProtocol.gemini,
        'https://generativelanguage.googleapis.com',
        'https://generativelanguage.googleapis.com/v1beta/models',
        ('x-goog-api-key', _key),
      ),
      AiProviderPreset.anthropic: (
        LlmProtocol.anthropic,
        'https://api.anthropic.com',
        'https://api.anthropic.com/v1/models',
        ('x-api-key', _key),
      ),
      AiProviderPreset.openAi: (
        LlmProtocol.openai,
        'https://api.openai.com/v1',
        'https://api.openai.com/v1/models',
        ('Authorization', 'Bearer $_key'),
      ),
    };

    test('cover every provider that takes a key', () {
      expect(
        expected.keys,
        unorderedEquals(AiProviderPreset.values.where((p) => p.needsKey)),
      );
    });

    for (final MapEntry(key: preset, value: (protocol, address, check, header))
        in expected.entries) {
      test('${preset.name}: connection and check', () async {
        final config = preset.buildConfig(
          id: 'x',
          name: preset.label,
          key: ' $_key ',
          address: 'ignored',
          model: 'm',
        );
        expect(config.protocol, protocol);
        expect(config.endpoint, startsWith(address));
        expect(config.apiKey, _key);
        expect(config.model, 'm');
        expect(config.name, preset.label);
        expect(config.stream, isTrue);
        expect(preset.matches(config), isTrue);
        for (final other in expected.keys.where((p) => p != preset)) {
          expect(other.matches(config), isFalse, reason: other.name);
        }
        expect(Uri.parse(preset.keyPage).scheme, 'https');

        final providers = FakeProviders();
        await providers.keyCheck.check(preset, key: _key);
        final request = providers.requests.single;
        expect(request.method, 'GET');
        expect(request.uri.toString(), check);
        expect(request.headers[header.$1], header.$2);
        expect(request.followRedirects, isFalse);
      });
    }

    test('a local server is saved with its address and no key asked', () {
      final config = AiProviderPreset.local.buildConfig(
        id: 'x',
        name: 'On my computer',
        key: 'ignored',
        address: ' http://localhost:11434 ',
        model: 'llama',
      );
      expect(config.endpoint, startsWith('http://localhost:11434'));
      expect(config.apiKey, AiProviderPreset.localKey);
      expect(config.stream, isTrue);
    });

    test('a second provider in one run takes nothing from the first', () {
      final first = AiProviderPreset.openRouter
          .buildConfig(
            id: 'x',
            name: 'OpenRouter',
            key: 'first-key',
            address: '',
            model: 'a',
          )
          .copyWith(temperature: 0.123);
      final second = AiProviderPreset.anthropic.buildConfig(
        id: 'x',
        name: 'Anthropic Claude',
        key: 'second-key',
        address: '',
        model: 'b',
        previous: first,
      );
      expect(second.id, 'x');
      expect(second.apiKey, 'second-key');
      expect(second.temperature, isNot(0.123));
    });
  });

  group('key check', () {
    late FakeProviders providers;
    setUp(() => providers = FakeProviders());

    Future<KeyCheckOutcome> check([
      AiProviderPreset preset = AiProviderPreset.deepSeek,
    ]) async => (await providers.keyCheck.check(preset, key: _key)).outcome;

    test('tells the answers apart', () async {
      expect(await check(), KeyCheckOutcome.works);
      for (final (status, outcome) in const [
        (401, KeyCheckOutcome.rejected),
        (403, KeyCheckOutcome.forbidden),
        (302, KeyCheckOutcome.unavailable),
        (400, KeyCheckOutcome.unavailable),
        (429, KeyCheckOutcome.unavailable),
        (500, KeyCheckOutcome.unavailable),
      ]) {
        providers.status = status;
        expect(await check(), outcome, reason: '$status');
      }
      providers.offline = true;
      expect(await check(), KeyCheckOutcome.unreachable);
    });

    test('knows how Gemini rejects a key', () async {
      providers
        ..status = 400
        ..body = {
          'error': {
            'details': [
              {'reason': 'API_KEY_INVALID'},
            ],
          },
        };
      expect(await check(AiProviderPreset.gemini), KeyCheckOutcome.rejected);
    });

    test('rejects a pasted key no request can carry', () async {
      for (final key in ['line\nbreak', 'ключ', 'two words']) {
        final result = await providers.keyCheck.check(
          AiProviderPreset.deepSeek,
          key: key,
        );
        expect(result.outcome, KeyCheckOutcome.rejected);
      }
      expect(providers.requests, isEmpty);
    });

    test('an address that is not one is never contacted', () async {
      final result = await providers.keyCheck.check(
        AiProviderPreset.local,
        address: '   ',
      );
      expect(result.outcome, KeyCheckOutcome.badAddress);
      expect(providers.requests, isEmpty);
    });

    test('a local server gets no key', () async {
      await providers.keyCheck.check(
        AiProviderPreset.local,
        address: 'http://localhost:11434',
      );
      final request = providers.requests.single;
      expect(request.uri.host, 'localhost');
      expect(request.uri.path, endsWith('/models'));
      expect(request.headers.keys, isNot(contains('Authorization')));
    });
  });

  group('models', () {
    List<SetupModel> ids(List<String> ids) => [
      for (final id in ids) SetupModel(id: id, name: id),
    ];

    test('leaves out what cannot chat', () {
      final models = chatModels(AiProviderPreset.gemini, [
        {
          'id': 'gemini-3-flash',
          'displayName': 'Gemini 3 Flash',
          'supportedGenerationMethods': ['generateContent'],
        },
        {
          'id': 'text-embedding',
          'supportedGenerationMethods': ['embedContent'],
        },
        {'id': ''},
        {'id': 3},
      ]);
      expect(models.map((m) => (m.id, m.name)), [
        ('gemini-3-flash', 'Gemini 3 Flash'),
      ]);
    });

    test('suggests one per provider', () {
      final router = ids(['a/b', 'openrouter/auto', 'openrouter/free']);
      expect(
        suggestedModel(AiProviderPreset.openRouter, router),
        'openrouter/auto',
      );
      expect(
        suggestedModel(AiProviderPreset.openRouter, router, freeTier: true),
        'openrouter/free',
      );
      expect(
        suggestedModel(
          AiProviderPreset.openAi,
          ids(['gpt-4.1-mini', 'gpt-5', 'gpt-5-mini', 'gpt-5-mini-2025']),
        ),
        'gpt-5-mini',
      );
      expect(
        suggestedModel(
          AiProviderPreset.anthropic,
          ids(['claude-opus-9', 'claude-sonnet-9', 'claude-sonnet-8']),
        ),
        'claude-sonnet-9',
      );
      expect(
        suggestedModel(AiProviderPreset.openAi, ids(['something-new'])),
        isNull,
      );
      for (final preset in AiProviderPreset.values) {
        expect(suggestedModel(preset, const []), isNull, reason: preset.name);
      }
    });
  });

  group('provider page', () {
    late FakeProviders providers;
    setUp(() => providers = FakeProviders());

    ProviderConnectController open({ApiConfig? previous}) {
      final form = ProviderConnectController(
        preset: AiProviderPreset.deepSeek,
        keyCheck: providers.keyCheck,
        pickTransport: (_) => providers.transport,
        previous: previous,
      );
      addTearDown(form.dispose);
      return form;
    }

    test('a working key lists models and is ready to connect', () async {
      providers.transport.models = ['deepseek-flash', 'other'];
      final form = open()..credential.text = _key;
      expect(form.canConnect, isFalse);
      await form.check();
      expect(form.outcome, KeyCheckOutcome.works);
      expect(form.model, 'deepseek-flash');
      expect(form.canConnect, isTrue);
    });

    test('a rejected key asks for no models and cannot connect', () async {
      providers.status = 401;
      final form = open()..credential.text = _key;
      form.pickModel('typed');
      await form.check();
      expect(providers.transport.endpoints, isEmpty);
      expect(form.canConnect, isFalse);
    });

    test('an empty list takes a typed model', () async {
      providers.transport.models = [];
      final form = open()..credential.text = _key;
      await form.check();
      expect(form.listIsEmpty, isTrue);
      expect(form.canConnect, isFalse);
      form.pickModel('typed');
      expect(form.canConnect, isTrue);
    });

    test('the answer for an older key is dropped', () async {
      final gate = providers.gate = Completer<void>();
      final form = open()..credential.text = 'old';
      final old = form.check();
      await Future<void>.delayed(Duration.zero);
      form.credential.text = 'new';
      gate.complete();
      await old;
      expect(form.outcome, isNull);
      expect(form.canConnect, isFalse);
    });

    test('coming back keeps the key only for the same provider', () {
      ApiConfig saved(AiProviderPreset preset) => preset.buildConfig(
        id: 'x',
        name: '',
        key: _key,
        address: '',
        model: 'kept',
      );
      expect(open(previous: saved(.deepSeek)).credential.text, _key);
      final other = open(previous: saved(.anthropic));
      expect(other.credential.text, isEmpty);
      expect(other.model, isEmpty);
    });
  });
}
