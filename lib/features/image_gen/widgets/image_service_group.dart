import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/list_controls.dart';
import '../../../shared/widgets/menu_group.dart';
import '../image_connection.dart';
import '../image_gen_settings.dart';
import '../image_service.dart';
import 'image_gen_field.dart';
import 'image_model_row.dart';

/// Who draws, and what that service needs to be reached.
class ImageServiceGroup extends ConsumerWidget {
  const ImageServiceGroup({super.key, required this.settings});

  final ImageGenSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = settings.connection;
    final service = connection.service;
    final change = ref.read(imageGenSettingsProvider.notifier).change;
    return MenuGroup(
      header: 'images_service'.tr(),
      description: switch (service) {
        ImageService.swarm || ImageService.comfy => 'images_server_desc',
        ImageService.a1111 => 'images_a1111_desc',
        ImageService.custom => 'images_custom_desc',
        _ => 'images_online_desc',
      }.tr(namedArgs: {'service': service.label}),
      items: [
        MenuSelectorItem(
          label: 'images_drawn_by'.tr(),
          currentValue: service.label,
          onTap: () => showGlazePickerSheet(
            context,
            title: 'images_drawn_by'.tr(),
            items: [
              for (final other in ImageService.values)
                GlazePickerItem(
                  label: other.label,
                  hint: other.onOwnComputer
                      ? 'images_service_own'.tr()
                      : other == ImageService.custom
                      ? 'images_service_custom'.tr()
                      : 'images_service_online'.tr(),
                  value: other,
                  isActive: other == service,
                ),
            ],
            onSelect: (other) =>
                change((s) => s.copyWith(service: other as ImageService)),
          ),
        ),
        if (service == ImageService.custom)
          MenuSelectorItem(
            label: 'images_works_like'.tr(),
            currentValue: connection.api.label,
            onTap: () => showGlazePickerSheet(
              context,
              title: 'images_works_like'.tr(),
              items: [
                for (final api in ImageService.customApis)
                  GlazePickerItem(
                    label: api.label,
                    value: api,
                    isActive: api == connection.api,
                  ),
              ],
              onSelect: (api) => change(
                (s) => s.connecting(
                  s.connectionOf(service).copyWith(api: api as ImageApi),
                ),
              ),
            ),
          ),
        if (service.hasAddress)
          ImageGenField.of(
            connection,
            label: 'images_address'.tr(),
            initial: connection.endpoint,
            placeholder: service.endpoint.isEmpty
                ? 'https://your-endpoint.example'
                : service.endpoint,
            keyboardType: TextInputType.url,
            helper: service.onOwnComputer ? _onPhone(service) : null,
            update: (c, text) => c.copyWith(endpoint: text),
          ),
        if (service.mirrors.isNotEmpty)
          MenuSelectorItem(
            label: 'images_address'.tr(),
            description: 'images_mirror_hint'.tr(),
            currentValue: Uri.parse(connection.endpoint).host,
            onTap: () => showGlazePickerSheet(
              context,
              title: 'images_address'.tr(),
              items: [
                for (final address in [service.endpoint, ...service.mirrors])
                  GlazePickerItem(
                    label: Uri.parse(address).host,
                    value: address,
                    isActive: address == connection.endpoint,
                  ),
              ],
              onSelect: (address) => change(
                (s) => s.connecting(
                  s.connectionOf(service).copyWith(endpoint: '$address'),
                ),
              ),
            ),
          ),
        if (!service.onOwnComputer) _key(connection),
        if (connection.takesModel)
          ImageModelRow(key: ValueKey(service), connection: connection),
        if (connection.isNovelAiItself)
          MenuSwitchItem(
            label: 'images_anlas'.tr(),
            description: 'images_anlas_desc'.tr(),
            value: connection.neverSpendAnlas,
            onChanged: (on) => change(
              (s) => s.connecting(
                s.connectionOf(service).copyWith(neverSpendAnlas: on),
              ),
            ),
          ),
      ],
    );
  }

  /// SwarmUI lets other devices in unless told not to, the others only when
  /// told to.
  static String _onPhone(ImageService service) =>
      (service == ImageService.swarm
              ? 'images_address_hint'
              : 'images_address_hint_listen')
          .tr(
            namedArgs: {
              'service': service.label,
              'address': service.endpoint.replaceFirst(
                '127.0.0.1',
                '192.168.1.10',
              ),
            },
          );

  Widget _key(ImageConnection connection) {
    final page = connection.service.keyPage;
    // Something is switched on that cannot work.
    final waiting =
        page != null &&
        !connection.hasKey &&
        (settings.backgrounds || settings.replyPictures);
    return ImageGenField.of(
      connection,
      label: 'onboarding_label_key'.tr(),
      helpTerm: 'apikey',
      initial: connection.key,
      obscure: true,
      helper: page == null
          ? (connection.api.takesLogin
                    ? 'images_login_optional'
                    : 'images_key_optional')
                .tr()
          : (waiting ? 'images_key_needed' : 'images_key_hint').tr(
              namedArgs: {'page': page},
            ),
      helperIsError: waiting,
      update: (c, text) => c.copyWith(key: text),
    );
  }
}
