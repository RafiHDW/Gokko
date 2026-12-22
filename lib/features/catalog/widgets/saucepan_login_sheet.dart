import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/error_format.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_text_field.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../saucepan_account_provider.dart';
import '../../../shared/widgets/glaze_expansion_tile.dart';

/// Menu entry point for the "Saucepan Account" item. When already logged in it
/// offers a log-out sheet; otherwise it opens the login form.
Future<void> openSaucepanAccountSheet(
  BuildContext context,
  WidgetRef ref,
) async {
  if (!ref.read(saucepanAccountProvider).isLoggedIn) {
    await showSaucepanLoginSheet(context);
    return;
  }
  await GlazeBottomSheet.show<void>(
    context,
    title: 'saucepan_account_title'.tr(),
    items: [
      BottomSheetItem(
        label: 'saucepan_logout'.tr(),
        icon: Icons.logout_rounded,
        isDestructive: true,
        onTap: () async {
          Navigator.of(context, rootNavigator: true).pop();
          await ref.read(saucepanAccountProvider.notifier).logout();
        },
      ),
      BottomSheetItem(
        label: 'btn_cancel'.tr(),
        icon: Icons.close_rounded,
        onTap: () => Navigator.of(context, rootNavigator: true).pop(),
      ),
    ],
  );
}

/// Prompts for a Saucepan login before a URL import can run. The companion
/// definition is pulled with the account's token, so there is nothing to import
/// without one. Returns true once the user is signed in, so the caller can go
/// ahead with the extraction.
Future<bool> showSaucepanLoginRequiredSheet(
  BuildContext context,
  WidgetRef ref,
) async {
  var wantsLogin = false;
  await GlazeBottomSheet.show<void>(
    context,
    title: 'Saucepan',
    bigInfo: BottomSheetBigInfo(
      icon: Icons.ramen_dining_outlined,
      description: 'saucepan_login_required_desc'.tr(),
      buttonText: 'saucepan_login_btn'.tr(),
      onButtonTap: () {
        wantsLogin = true;
        Navigator.of(context, rootNavigator: true).pop();
      },
    ),
  );
  if (!wantsLogin || !context.mounted) return false;
  await showSaucepanLoginSheet(context);
  return ref.read(saucepanAccountProvider).isLoggedIn;
}

/// Opens the Saucepan login form as a modal sheet.
Future<void> showSaucepanLoginSheet(BuildContext context) {
  return GlazeBottomSheet.show<void>(
    context,
    title: 'saucepan_login_title'.tr(),
    child: const _SaucepanLoginForm(),
  );
}

/// Username and password, with a token as the other way in under Advanced.
/// Once a token is stored, pasting a `saucepan.ai/companion/…` URL into Import
/// extracts the companion locally on-device (see `import_url_dialog`).
class _SaucepanLoginForm extends ConsumerStatefulWidget {
  const _SaucepanLoginForm();

  @override
  ConsumerState<_SaucepanLoginForm> createState() => _SaucepanLoginFormState();
}

class _SaucepanLoginFormState extends ConsumerState<_SaucepanLoginForm> {
  final _handle = TextEditingController();
  final _password = TextEditingController();
  final _token = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _handle.dispose();
    _password.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        GlazeToast.show(context, 'saucepan_signed_in_toast'.tr());
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = formatError(e);
        });
      }
    }
  }

  void _login() {
    final handle = _handle.text.trim();
    final password = _password.text;
    if (handle.isEmpty || password.isEmpty) {
      setState(() => _error = 'error_handle_password_required'.tr());
      return;
    }
    _run(
      () => ref.read(saucepanAccountProvider.notifier).login(handle, password),
    );
  }

  void _saveToken() {
    final token = _token.text.trim();
    if (token.isEmpty) {
      setState(() => _error = 'error_token_required'.tr());
      return;
    }
    _run(() => ref.read(saucepanAccountProvider.notifier).setToken(token));
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'saucepan_login_hint'.tr(),
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          _field(_handle, 'saucepan_field_handle'.tr(), enabled: !_busy),
          const SizedBox(height: 10),
          _field(
            _password,
            'saucepan_field_password'.tr(),
            obscure: true,
            enabled: !_busy,
          ),
          const SizedBox(height: 16),
          GlazeActionButton(
            icon: Icons.login_rounded,
            label: 'saucepan_login_btn'.tr(),
            tone: GlazeActionTone.primary,
            expand: true,
            busy: _busy,
            onTap: _login,
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 13,
              ),
            ),
          ],
          const SizedBox(height: 8),
          GlazeExpansionTile(
            title: Text('section_advanced'.tr()),
            children: [
              _field(_token, 'saucepan_field_token'.tr(), enabled: !_busy),
              const SizedBox(height: 10),
              GlazeActionButton(
                icon: Icons.key_rounded,
                label: 'saucepan_use_token'.tr(),
                expand: true,
                onTap: _busy ? null : _saveToken,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String hint, {
    bool obscure = false,
    bool enabled = true,
  }) {
    return GlazeTextField(
      controller: controller,
      obscureText: obscure,
      enabled: enabled,
      hint: hint,
    );
  }
}
