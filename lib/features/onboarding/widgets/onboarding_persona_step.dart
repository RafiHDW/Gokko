import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/persona.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_error_dialog.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../personas/persona_list_provider.dart';
import '../../personas/persona_list_screen.dart';
import '../onboarding_setup_service.dart';
import 'onboarding_page.dart';

/// "What should characters call you?" Makes the persona of a new user.
/// Someone who already has personas sees the one in use and keeps it.
class OnboardingPersonaStep extends ConsumerStatefulWidget {
  const OnboardingPersonaStep({
    super.key,
    required this.onDone,
    this.skippable = true,
  });

  final VoidCallback onDone;
  final bool skippable;

  @override
  ConsumerState<OnboardingPersonaStep> createState() =>
      _OnboardingPersonaStepState();
}

class _OnboardingPersonaStepState extends ConsumerState<OnboardingPersonaStep> {
  final _name = TextEditingController();
  final _about = TextEditingController();

  /// The persona an earlier visit to this step made.
  Persona? _created;
  bool _loaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final created = await ref.read(onboardingSetupProvider).createdPersona();
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _created = created;
      if (created == null) return;
      _name.text = created.name;
      _about.text = created.prompt ?? '';
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _save(Future<void> Function(OnboardingSetupService) save) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await save(ref.read(onboardingSetupProvider));
      if (mounted) widget.onDone();
    } catch (error) {
      if (mounted) GlazeErrorDialog.show(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String get _defaultName => 'onboarding_persona_default_name'.tr();

  void _next() => _save(
    (setup) => setup.savePersona(
      name: _name.text.trim().isEmpty ? _defaultName : _name.text,
      about: _about.text,
    ),
  );

  void _keepOrDefault() => _save((setup) => setup.ensurePersona(_defaultName));

  void _openPersonas() => showGlazeSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const PersonaListScreen(),
  );

  @override
  Widget build(BuildContext context) {
    final personas = ref.watch(personaListProvider).value;
    final ready = _loaded && personas != null;
    final current = _created != null || personas == null || personas.isEmpty
        ? null
        : getEffectivePersona(
            personas,
            null,
            null,
            ref.watch(activePersonaIdProvider),
            const PersonaConnections(),
          );
    final existing = current != null;
    return OnboardingPage(
      title: 'onboarding_persona_title'.tr(),
      description: 'onboarding_persona_desc'.tr(),
      icon: Icons.badge_outlined,
      primary: OnboardingAction(
        label: (widget.skippable ? 'onboarding_btn_next' : 'btn_save').tr(),
        icon: widget.skippable
            ? Icons.arrow_forward_rounded
            : Icons.check_rounded,
        busy: _saving,
        onTap: !ready
            ? null
            : existing
            ? _keepOrDefault
            : _next,
      ),
      onSkip: widget.skippable && ready && !existing && !_saving
          ? _keepOrDefault
          : null,
      body: QuietMenuGroups(
        child: !ready
            ? const SizedBox.shrink()
            : MenuGroup(
                items: existing
                    ? [
                        MenuItem(
                          icon: Icons.person_outline_rounded,
                          label: current.name,
                          subtitle: 'onboarding_persona_current'.tr(),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: context.cs.onSurfaceVariant,
                          ),
                          onTap: _openPersonas,
                        ),
                      ]
                    : [
                        MenuFieldItem(
                          fieldKey: const ValueKey('setup-name'),
                          label: 'onboarding_label_name'.tr(),
                          controller: _name,
                          placeholder: _defaultName,
                        ),
                        MenuFieldItem(
                          fieldKey: const ValueKey('setup-about'),
                          label: 'onboarding_persona_about'.tr(),
                          controller: _about,
                          placeholder: 'onboarding_persona_about_hint'.tr(),
                          helper: 'onboarding_persona_about_help'.tr(),
                          minLines: 3,
                          maxLines: 6,
                        ),
                      ],
              ),
      ),
    );
  }
}
