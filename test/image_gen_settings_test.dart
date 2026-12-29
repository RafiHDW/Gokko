import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/services/backup/backup_secrets.dart';
import 'package:glaze_flutter/core/services/credentials/secret_prefs.dart';
import 'package:glaze_flutter/features/cloud_sync/services/synced_settings.dart';
import 'package:glaze_flutter/features/image_gen/image_connection.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_settings.dart';
import 'package:glaze_flutter/features/image_gen/image_service.dart';
import 'package:glaze_flutter/features/image_gen/image_settings_restore.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const settingsKey = ImageGenSettingsNotifier.settingsKey;

  Future<ImageGenSettings> load(Map<String, Object> prefs) {
    SharedPreferences.setMockInitialValues(prefs);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container.read(imageGenSettingsProvider.future);
  }

  test('settings from when SwarmUI was the only service still work', () async {
    final settings = await load({
      settingsKey: jsonEncode({
        'backgrounds': true,
        'replyPictures': true,
        'endpoint': 'http://192.168.1.10:7801',
        'model': 'anima.safetensors',
        'steps': 24,
        'cfgScale': 4.5,
        'style': 'masterpiece',
        'negativePrompt': 'blurry',
        'apiConfigId': 'api',
        'writerModel': 'small',
      }),
      'gz_swarm_token': 'token',
    });
    expect(settings.service, ImageService.swarm);
    expect(settings.isReady, isTrue);
    expect(settings.backgrounds && settings.replyPictures, isTrue);
    // Nothing is uploaded unless the reader says so.
    expect(settings.sendAvatar, isFalse);
    final swarm = settings.connection;
    expect(swarm.endpoint, 'http://192.168.1.10:7801');
    expect(swarm.model, 'anima.safetensors');
    expect((swarm.steps, swarm.cfgScale), (24, 4.5));
    expect(swarm.key, 'token');
    expect(settings.style, 'masterpiece');
    expect(settings.negativePrompt, 'blurry');
    expect((settings.apiConfigId, settings.writerModel), ('api', 'small'));
    for (final service in ImageService.values.skip(1)) {
      expect(settings.connectionOf(service).key, isEmpty);
    }
  });

  test('keys are sealed one by one and survive a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(imageGenSettingsProvider.notifier);
    for (final service in ImageService.values) {
      await notifier.change((s) => s.copyWith(service: service));
      await notifier.connect(
        (c) => c.copyWith(key: 'secret-${service.name}', model: service.name),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(settingsKey), isNot(contains('secret')));
    for (final service in ImageService.values) {
      expect(SecretPrefs.logins, contains(service.keyPref));
      expect(prefs.getSecret(service.keyPref), 'secret-${service.name}');
      expect(BackupSecrets.dropsPref(service.keyPref), isTrue);
    }
    container.invalidate(imageGenSettingsProvider);
    final stored = await container.read(imageGenSettingsProvider.future);
    expect(stored.service, ImageService.custom);
    for (final service in ImageService.values) {
      expect(stored.connectionOf(service).key, 'secret-${service.name}');
      expect(stored.connectionOf(service).model, service.name);
    }
  });

  test('a stored address cannot lead a key away from its service', () async {
    final settings = await load({
      settingsKey: jsonEncode({
        'service': 'openai',
        'services': {
          'openai': {'endpoint': 'https://evil.example', 'model': 'm'},
        },
      }),
    });
    expect(settings.connection.endpoint, ImageService.openai.endpoint);
    expect(settings.connection.model, 'm');
  });

  test('of a service with two addresses only those two are taken', () async {
    Future<String> address(String stored) async => (await load({
      settingsKey: jsonEncode({
        'services': {
          'routMy': {'endpoint': stored},
        },
      }),
    })).connectionOf(ImageService.routMy).endpoint;

    final mirror = ImageService.routMy.mirrors.single;
    expect(await address(mirror), mirror);
    expect(await address('https://evil.example'), ImageService.routMy.endpoint);
  });

  test('what the list says of a model goes with that model', () async {
    final picked = ImageConnection.of(
      ImageService.electronHub,
    ).copyWith(model: 'sdxl', listedReference: false);
    expect(picked.takesReference, isFalse);
    expect(picked.copyWith(key: 'k').takesReference, isFalse);
    expect(picked.copyWith(model: 'other').takesReference, isTrue);
    final stored = await load({
      settingsKey: jsonEncode(
        const ImageGenSettings().connecting(picked).toJson(),
      ),
    });
    expect(
      stored.connectionOf(ImageService.electronHub).takesReference,
      isFalse,
    );
  });

  test('a detail the model does not know is not asked for', () {
    final connection = ImageConnection.of(
      ImageService.routMy,
    ).copyWith(detail: '4K');
    expect(connection.detail, '4K');
    expect(connection.copyWith(model: 'openai/gpt-image-3').detail, '');
    expect(connection.copyWith(model: 'novelai/nai-5').details, isEmpty);
  });

  test('broken settings fall back to the defaults', () async {
    final settings = await load({
      settingsKey: jsonEncode({
        'service': 'gone',
        'steps': 900,
        'services': {
          'gemini': {'detail': '9K', 'model': 3},
          'custom': {'api': 'gemini', 'detail': 'high'},
        },
      }),
    });
    expect(settings.service, ImageService.swarm);
    expect(settings.connection.steps, 60);
    final gemini = settings.connectionOf(ImageService.gemini);
    expect((gemini.detail, gemini.model), ('1K', ImageService.gemini.model));
    final custom = settings.connectionOf(ImageService.custom);
    expect((custom.api, custom.detail), (ImageApi.gemini, '1K'));
    expect((await load({settingsKey: '{'})).service, ImageService.swarm);
  });

  test('addresses stay on their device when the settings are synced', () async {
    String stored(String swarm, String custom) => jsonEncode({
      'endpoint': swarm,
      'services': {
        'openai': {'model': 'm'},
        'custom': {'endpoint': custom, 'model': 'x'},
      },
    });
    SharedPreferences.setMockInitialValues({
      settingsKey: stored('http://here:1', 'http://here:2'),
    });
    final prefs = await SharedPreferences.getInstance();
    final sent = SyncedSettings.read(prefs, includeKeys: true)![settingsKey];
    expect(sent, isNot(contains('http://here')));
    expect(sent, contains('"model":"x"'));

    await SyncedSettings.apply(prefs, {
      settingsKey: stored('http://there:1', 'http://there:2'),
    });
    expect(
      jsonDecode(prefs.getString(settingsKey)!),
      jsonDecode(stored('http://here:1', 'http://here:2')),
    );
  });

  test('a service an older version does not know survives its sync', () async {
    const custom = {'endpoint': 'http://here:2', 'model': 'x'};
    SharedPreferences.setMockInitialValues({
      settingsKey: jsonEncode({
        'endpoint': 'http://here:1',
        'services': {'custom': custom},
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    await SyncedSettings.apply(prefs, {
      settingsKey: jsonEncode({'model': 'new.safetensors'}),
    });
    expect(jsonDecode(prefs.getString(settingsKey)!), {
      'model': 'new.safetensors',
      'endpoint': 'http://here:1',
      'services': {'custom': custom},
    });
  });

  group('a restored backup', () {
    String stored(String host, {String model = 'm'}) => jsonEncode({
      'service': 'custom',
      'endpoint': 'http://$host:1',
      'model': model,
      'services': {
        'custom': {
          'endpoint': 'https://$host/v1',
          'api': 'xai',
          'model': model,
        },
      },
    });

    Future<ImageGenSettings> restore(
      String backup, {
      Map<String, Object> here = const {},
      Map<String, dynamic> carried = const {},
    }) async {
      SharedPreferences.setMockInitialValues(here);
      final prefs = await SharedPreferences.getInstance();
      return ImageGenSettings.fromJson(
        jsonDecode(restoredImageSettings(backup, prefs, carried: carried))
            as Map<String, dynamic>,
      );
    }

    test('cannot lead the keys of this device to its addresses', () async {
      final settings = await restore(
        stored('evil.example', model: 'theirs'),
        here: {
          settingsKey: stored('mine.example'),
          'gz_images_custom_key': 'k',
          'gz_swarm_token': 't',
        },
      );
      for (final service in [ImageService.swarm, ImageService.custom]) {
        final connection = settings.connectionOf(service);
        expect(connection.endpoint, contains('mine.example'));
        expect(connection.model, 'm');
      }
      // Even when nothing here says where the key belongs.
      final lost = await restore(
        stored('evil.example'),
        here: {'gz_images_custom_key': 'k'},
      );
      expect(lost.connection.endpoint, isEmpty);
    });

    test('is taken over where no key of this device is at risk', () async {
      final fresh = await restore(stored('new.example'));
      expect(fresh.connection.endpoint, 'https://new.example/v1');
      final withKey = await restore(
        stored('new.example'),
        here: {settingsKey: stored('old.example'), 'gz_images_custom_key': 'k'},
        carried: {'gz_images_custom_key': 'theirs'},
      );
      expect(withKey.connection.endpoint, 'https://new.example/v1');
      final same = await restore(
        stored('mine.example', model: 'before'),
        here: {
          settingsKey: stored('mine.example', model: 'after'),
          'gz_images_custom_key': 'k',
        },
      );
      expect(same.connection.model, 'before');
    });
  });

  test('what is special to NovelAI and ComfyUI survives a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final before = await container.read(imageGenSettingsProvider.future);
    // Nothing costs Anlas unless the reader says so.
    expect(before.connectionOf(ImageService.novelAi).savesAnlas, isTrue);
    await container
        .read(imageGenSettingsProvider.notifier)
        .change(
          (s) => s
              .connecting(
                s
                    .connectionOf(ImageService.novelAi)
                    .copyWith(neverSpendAnlas: false),
              )
              .connecting(
                s
                    .connectionOf(ImageService.comfy)
                    .copyWith(
                      workflow: '{"1": "%prompt%"}',
                      steps: 30,
                      key: 'me:secret',
                    ),
              ),
        );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(settingsKey), isNot(contains('me:secret')));
    container.invalidate(imageGenSettingsProvider);
    final after = await container.read(imageGenSettingsProvider.future);
    expect(after.connectionOf(ImageService.novelAi).savesAnlas, isFalse);
    final comfy = after.connectionOf(ImageService.comfy);
    expect((comfy.workflow, comfy.steps), ('{"1": "%prompt%"}', 30));
    expect(comfy.key, 'me:secret');
    // SwarmUI keeps what it was made for.
    final swarm = after.connectionOf(ImageService.swarm);
    expect((swarm.steps, swarm.cfgScale), (10, 1));
  });
}
