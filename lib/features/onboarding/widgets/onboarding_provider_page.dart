import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_error_dialog.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../settings/api/api_connection_probe.dart';
import '../connect/ai_provider_preset.dart';
import '../connect/provider_connect_controller.dart';
import '../connect/provider_key_check.dart';
import '../onboarding_setup_service.dart';
import 'key_check_status.dart';
import 'onboarding_connect_step.dart';
import 'onboarding_page.dart';
import 'setup_model_picker.dart';

/// One provider: paste the key, or type the address, and pick a model.
class OnboardingProviderPage extends ConsumerStatefulWidget {
  const OnboardingProviderPage({
    super.key,
    required this.preset,
    required this.onConnected,
  });

  final AiProviderPreset preset;
  final VoidCallback onConnected;

  @override
  ConsumerState<OnboardingProviderPage> createState() =>
      _OnboardingProviderPageState();
}

class _OnboardingProviderPageState
    extends ConsumerState<OnboardingProviderPage> {
  ProviderConnectController? _form;
  bool _showKey = false;
  bool _saving = false;

  AiProviderPreset get _preset => widget.preset;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final previous = await ref
        .read(onboardingSetupProvider)
        .createdConnection();
    if (!mounted) return;
    setState(
      () => _form = ProviderConnectController(
        preset: _preset,
        keyCheck: ref.read(providerKeyCheckProvider),
        pickTransport: ref.read(apiTransportPickerProvider),
        previous: previous,
      ),
    );
  }

  @override
  void dispose() {
    _form?.dispose();
    super.dispose();
  }

  Future<void> _connect(ProviderConnectController form) async {
    if (_saving) return;
    setState(() => _saving = true);
    final credential = form.credential.text;
    final model = form.model;
    try {
      await ref
          .read(onboardingSetupProvider)
          .saveConnection(
            (id, previous) => _preset.buildConfig(
              id: id,
              name: aiProviderLabel(_preset),
              key: credential,
              address: credential,
              model: model,
              previous: previous,
            ),
          );
      if (mounted) widget.onConnected();
    } catch (_) {
      // A database error can quote the row, key included.
      if (mounted) {
        GlazeErrorDialog.show(context, 'onboarding_connect_save_failed'.tr());
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final form = _form;
    if (form == null) return _page(context, null, const SizedBox.shrink());
    return ListenableBuilder(
      listenable: form,
      builder: (context, _) => _page(
        context,
        form,
        QuietMenuGroups(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MenuGroup(items: [_credentialField(form), ..._keyLink()]),
              if (form.outcome != null &&
                  form.outcome != KeyCheckOutcome.rejected &&
                  form.outcome != KeyCheckOutcome.badAddress) ...[
                const SizedBox(height: 4),
                SetupModelPicker(
                  models: form.models,
                  selected: form.model,
                  onPicked: form.pickModel,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _page(
    BuildContext context,
    ProviderConnectController? form,
    Widget body,
  ) => OnboardingPage(
    title: aiProviderLabel(_preset),
    description:
        (_preset.needsKey ? 'onboarding_key_desc' : 'onboarding_local_desc')
            .tr(),
    icon: _preset.icon,
    primary: OnboardingAction(
      label: 'onboarding_btn_connect'.tr(),
      icon: Icons.link_rounded,
      busy: _saving,
      onTap: form != null && form.canConnect ? () => _connect(form) : null,
    ),
    body: body,
  );

  Widget _credentialField(ProviderConnectController form) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      MenuFieldItem(
        fieldKey: const ValueKey('setup-credential'),
        label: (_preset.needsKey ? 'onboarding_key' : 'onboarding_address')
            .tr(),
        controller: form.credential,
        placeholder: _preset.needsKey
            ? 'onboarding_key_hint'.tr()
            : 'http://localhost:11434',
        keyboardType: _preset.needsKey
            // Keeps the keyboard from learning the key while it is shown.
            ? TextInputType.visiblePassword
            : TextInputType.url,
        obscure: _preset.needsKey && !_showKey,
        helper: _preset.needsKey ? null : 'onboarding_address_help'.tr(),
        suffix: _preset.needsKey
            ? IconButton(
                icon: Icon(
                  _showKey
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 20,
                  color: context.cs.onSurfaceVariant,
                ),
                tooltip:
                    (_showKey ? 'onboarding_key_hide' : 'onboarding_key_show')
                        .tr(),
                onPressed: () => setState(() => _showKey = !_showKey),
              )
            : null,
      ),
      KeyCheckStatus(
        preset: _preset,
        checking: form.checking,
        outcome: form.outcome,
        listIsEmpty: form.listIsEmpty,
        onRetry: form.check,
      ),
    ],
  );

  List<Widget> _keyLink() => [
    if (_preset.needsKey)
      MenuItem(
        icon: Icons.open_in_new_rounded,
        label: 'onboarding_get_key'.tr(namedArgs: {'provider': _preset.label}),
        onTap: () => unawaited(
          launchUrl(
            Uri.parse(_preset.keyPage),
            mode: LaunchMode.externalApplication,
          ),
        ),
      ),
  ];
}
