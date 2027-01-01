import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/llm/transport/llm_protocol.dart';
import '../../core/models/api_config.dart';
import '../../core/platform/battery_limit.dart';
import '../../core/services/notifications/keep_writing_ask.dart';
import '../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../backup/backup_screen.dart';
import '../catalog/widgets/import_url_dialog.dart';
import '../character_list/character_chat_routes.dart';
import '../character_list/character_file_import_helper.dart';
import '../character_list/character_gallery_import.dart';
import '../settings/api_config_draft.dart';
import '../settings/api_settings_screen.dart';
import 'connect/ai_provider_preset.dart';
import 'onboarding_models.dart';
import 'onboarding_setup_service.dart';
import 'widgets/onboarding_battery_step.dart';
import 'widgets/onboarding_catalog_page.dart';
import 'widgets/onboarding_character_step.dart';
import 'widgets/onboarding_connect_step.dart';
import 'widgets/onboarding_look_step.dart';
import 'widgets/onboarding_page.dart';
import 'widgets/onboarding_persona_step.dart';
import 'widgets/onboarding_provider_page.dart';
import 'widgets/onboarding_welcome_step.dart';

/// First-run setup, pushed on the root navigator above the shell.
class OnboardingScreen extends StatelessWidget {
  /// Opens a single step on its own and closes once it is done. The checklist
  /// in a chat uses it for what setup skipped.
  final OnboardingStep? only;

  const OnboardingScreen({super.key, this.only});

  static Future<void> openStep(BuildContext context, OnboardingStep step) =>
      Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          fullscreenDialog: true,
          transitionDuration: const Duration(milliseconds: 200),
          reverseTransitionDuration: const Duration(milliseconds: 200),
          pageBuilder: (_, _, _) => OnboardingScreen(only: step),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );

  @override
  Widget build(BuildContext context) =>
      AppDesktopScope(child: _OnboardingFlow(only: only));
}

class _OnboardingFlow extends ConsumerStatefulWidget {
  const _OnboardingFlow({this.only});

  final OnboardingStep? only;

  @override
  ConsumerState<_OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends ConsumerState<_OnboardingFlow> {
  late final List<OnboardingStep> _steps = widget.only == null
      ? [
          for (final step in OnboardingStep.values)
            if (step != OnboardingStep.battery || _batteryLimit.exists) step,
        ]
      : [widget.only!];

  late final BatteryLimit _batteryLimit = ref.read(batteryLimitProvider);

  int _index = 0;

  /// The provider whose page is open inside the connect step.
  AiProviderPreset? _provider;
  bool _greeted = false;
  bool _finishing = false;

  bool get _alone => widget.only != null;
  bool get _hasPrevious => _index > 0 || _provider != null;

  DateTime? _lastBackAtStart;

  @override
  void initState() {
    super.initState();
    if (_steps.length > 1 && _steps.contains(OnboardingStep.battery)) {
      unawaited(_dropBatteryStepIfLifted());
    }
  }

  /// Someone replaying setup may have lifted the limit already.
  Future<void> _dropBatteryStepIfLifted() async {
    try {
      if (!await _batteryLimit.isLifted()) return;
    } catch (_) {
      return;
    }
    if (!mounted || _index >= _steps.indexOf(OnboardingStep.battery)) return;
    setState(() => _steps.remove(OnboardingStep.battery));
  }

  /// Moves on without waiting: Android's popup opens over the next page.
  void _answerBattery({required bool yes}) {
    unawaited(KeepWritingAsk(_batteryLimit).markAsked());
    if (yes) unawaited(_batteryLimit.askToLift());
    _next();
  }

  void _next() {
    if (_index == _steps.length - 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _greeted = true;
      _provider = null;
      _index++;
    });
  }

  void _back() {
    if (_finishing) return;
    if (!_hasPrevious) {
      _alone ? Navigator.of(context).pop() : _backAtStart();
      return;
    }
    setState(() {
      if (_provider != null) {
        _provider = null;
      } else {
        _index--;
      }
    });
  }

  /// Back on the first page has nowhere to go: the app behind it is not set up.
  /// It leaves the app the way the main screens do, on a second press, and
  /// setup is there again at the next start.
  void _backAtStart() {
    // Apps do not close themselves on Apple systems.
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      return;
    }
    final now = DateTime.now();
    final last = _lastBackAtStart;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      unawaited(SystemNavigator.pop());
      return;
    }
    _lastBackAtStart = now;
    GlazeToast.show(context, 'nav_press_again_to_exit'.tr());
  }

  /// Leaves setup for the chat with [characterId], or for the library.
  Future<void> _finish({String? characterId}) async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      await ref
          .read(onboardingSetupProvider)
          .finish(defaultPersonaName: 'onboarding_persona_default_name'.tr());
      final route = characterId == null
          ? '/characters'
          : await resumeChatRoute(ref, characterId) ?? '/chat/$characterId';
      if (!mounted) return;
      final router = GoRouter.maybeOf(context);
      Navigator.of(context).pop();
      router?.go(route);
    } catch (error) {
      if (mounted) GlazeErrorDialog.show(context, error);
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  void _openSheet(Widget sheet) => unawaited(
    showGlazeSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      useRootNavigator: true,
      builder: (_) => sheet,
    ),
  );

  /// The full form edits the active connection, so there has to be one.
  Future<void> _openFullForm() async {
    try {
      await ref
          .read(onboardingSetupProvider)
          .saveConnection(
            (id, previous) =>
                previous ??
                ApiConfigDraft.normalizeValues(
                  ApiConfig(
                    id: id,
                    name: 'onboarding_other_name'.tr(),
                    protocol: LlmProtocol.customChatCompletion,
                    stream: true,
                  ),
                ),
          );
      if (mounted) _openSheet(const ApiSettingsScreen(startExpanded: true));
    } catch (_) {
      // A database error can quote the row, key included.
      if (mounted) {
        GlazeErrorDialog.show(context, 'onboarding_connect_save_failed'.tr());
      }
    }
  }

  void _importLink() => unawaited(
    GlazeBottomSheet.show<void>(
      context,
      title: 'onboarding_character_link'.tr(),
      child: const ImportUrlDialog(openImported: false),
    ),
  );

  Widget _buildStep() => switch (_steps[_index]) {
    OnboardingStep.welcome => OnboardingWelcomeStep(
      animate: !_greeted,
      onNext: _next,
      onSkipAll: () => unawaited(_finish()),
      onRestore: () => _openSheet(const BackupScreen(fromOnboarding: true)),
      busy: _finishing,
    ),
    OnboardingStep.look => OnboardingPage(
      title: 'onboarding_look_title'.tr(),
      description: 'onboarding_look_desc'.tr(),
      icon: Icons.palette_outlined,
      visual: const OnboardingMessengerPreview(),
      primary: OnboardingAction(
        label: 'onboarding_btn_next'.tr(),
        icon: Icons.arrow_forward_rounded,
        onTap: _next,
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: OnboardingLookStep(showPreview: !isDesktopLayout(context)),
      ),
    ),
    OnboardingStep.persona => OnboardingPersonaStep(
      onDone: _next,
      skippable: !_alone,
    ),
    OnboardingStep.connect => switch (_provider) {
      null => OnboardingConnectStep(
        onPick: (preset) => setState(() => _provider = preset),
        onOther: () => unawaited(_openFullForm()),
        onNext: _next,
        nextLabel: _alone ? 'setup_checklist_back'.tr() : null,
        onSkip: _alone ? null : _next,
      ),
      final preset => OnboardingProviderPage(
        preset: preset,
        onConnected: _next,
      ),
    },
    OnboardingStep.battery => OnboardingBatteryStep(
      onYes: () => _answerBattery(yes: true),
      onNo: () => _answerBattery(yes: false),
    ),
    OnboardingStep.character => OnboardingCharacterStep(
      onImportFile: () => unawaited(pickAndImportCharacterFiles(context, ref)),
      onImportGallery: canImportFromGallery
          ? () => unawaited(importCharactersFromGallery(context, ref))
          : null,
      onImportLink: _importLink,
      onBrowse: () => unawaited(OnboardingCatalogPage.open(context)),
      onStartChat: (id) => unawaited(_finish(characterId: id)),
      onSkip: () => unawaited(_finish()),
      busy: _finishing,
    ),
  };

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _alone && !_hasPrevious && !_finishing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _back();
        } else if (_alone) {
          unawaited(ref.read(onboardingSetupProvider).forgetRun());
        }
      },
      // Not a GlazeScaffold: its own back handling would answer the same press
      // a second time.
      child: Scaffold(
        backgroundColor: context.cs.surface,
        body: SizedBox.expand(
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: OnboardingFrame(
              key: ValueKey((_index, _provider)),
              current: _index,
              total: _steps.length,
              onBack: _hasPrevious || _alone ? _back : null,
              child: _buildStep(),
            ),
          ),
        ),
      ),
    );
  }
}
