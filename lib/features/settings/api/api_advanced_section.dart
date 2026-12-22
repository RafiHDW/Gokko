import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/llm/converters/prompt_post_processing.dart';
import '../../../shared/widgets/extra_request_parameters_editor.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/recommended_settings.dart';
import 'api_choice_sheet.dart';
import 'api_context_group.dart';
import 'api_protocol_support.dart';
import 'api_settings_form.dart';

/// Troubleshooting and provider quirks, one tap away instead of in the way of
/// day-to-day tuning.
class ApiAdvancedSection extends StatelessWidget {
  const ApiAdvancedSection({super.key, required this.form});

  final ApiSettingsForm form;

  @override
  Widget build(BuildContext context) {
    final values = form.values;
    return MenuCollapsibleSection(
      label: 'section_advanced'.tr(),
      children: [
        RecommendedSettingsNote('api_recommended_note'.tr()),
        _timeouts(),
        ApiContextAdvancedGroup(form: form),
        if (values.supportsPromptPostProcessing) _postProcessing(context),
        _cache(context),
        _reasoningDelivery(),
        if (values.systemInstructionField case final field?) _other(field),
        ExtraRequestParametersEditor(
          key: ValueKey('api-extra-parameters-${form.revision}'),
          parameters: values.extraRequestParameters,
          title: 'extra_request_parameters'.tr(),
          description: 'extra_request_parameters_desc'.tr(),
          keyLabel: 'extra_request_parameter_key'.tr(),
          valueLabel: 'extra_request_parameter_value'.tr(),
          addLabel: 'extra_request_parameter_add'.tr(),
          onChanged: (parameters) =>
              form.edit((v) => v.copyWith(extraRequestParameters: parameters)),
        ),
        ListenableBuilder(
          listenable: Listenable.merge([
            form.firstChunkTimeout,
            form.reasoningHistoryCount,
          ]),
          builder: (context, _) => ResetToRecommendedRow(
            key: const Key('api_reset_recommended'),
            description: 'api_recommended_reset_hint'.tr(),
            isRecommended: form.advancedIsRecommended,
            onReset: form.resetAdvanced,
          ),
        ),
      ],
    );
  }

  Widget _timeouts() => MenuGroup(
    compact: true,
    items: [
      MenuFieldItem(
        label: 'label_first_chunk_timeout'.tr(),
        helpTerm: 'first-chunk-timeout',
        description: 'desc_first_chunk_timeout'.tr(),
        controller: form.firstChunkTimeout,
        placeholder: '${apiDefaults.firstChunkTimeoutMs ~/ 1000}',
        keyboardType: TextInputType.number,
      ),
      MenuSwitchItem(
        label: 'label_timeout_overrides_network'.tr(),
        description: 'desc_timeout_overrides_network'.tr(),
        value: form.values.firstChunkTimeoutOverridesNetwork,
        onChanged: (on) =>
            form.edit((v) => v.copyWith(firstChunkTimeoutOverridesNetwork: on)),
      ),
    ],
  );

  /// Reshapes the finished conversation to the message layout an endpoint
  /// insists on. A property of the API, which is why it lives here and not in
  /// the prompt preset.
  Widget _postProcessing(BuildContext context) {
    final current = PromptPostProcessing.baseOf(
      form.values.promptPostProcessing,
    );
    return MenuGroup(
      compact: true,
      header: 'section_prompt_post_processing'.tr(),
      helpTerm: 'prompt-post-processing',
      items: [
        MenuSelectorItem(
          label: 'label_prompt_post_processing'.tr(),
          description: 'desc_prompt_post_processing'.tr(),
          currentValue: 'prompt_post_processing_$current'.tr(),
          onTap: () => showApiChoiceSheet(
            context,
            title: 'label_prompt_post_processing'.tr(),
            current: current,
            choices: [
              // Each mode is a mechanical transformation; spelling out what it
              // does beats a name nobody can decode at a glance.
              for (final mode in PromptPostProcessing.uiModes)
                (
                  value: mode,
                  label: 'prompt_post_processing_$mode'.tr(),
                  hint: 'prompt_post_processing_hint_$mode'.tr(),
                ),
            ],
            onPicked: (mode) => form.edit(
              (v) => v.copyWith(
                promptPostProcessing: PromptPostProcessing.withTools(mode),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _ttlLabel(String ttl) => switch (ttl) {
    'auto' => 'prompt_cache_ttl_auto'.tr(),
    '5min' => 'prompt_cache_ttl_5min'.tr(),
    '1h' => 'prompt_cache_ttl_1h'.tr(),
    _ => 'prompt_cache_ttl_off'.tr(),
  };

  static String _breakpointLabel(String mode) => mode == 'stable_prefix'
      ? 'prompt_cache_breakpoint_stable'.tr()
      : 'prompt_cache_breakpoint_depth'.tr();

  /// `session_id` lives here rather than in Connection: its whole purpose is
  /// keeping the provider's prompt cache warm.
  Widget _cache(BuildContext context) {
    final values = form.values;
    return MenuGroup(
      compact: true,
      header: 'section_cache'.tr(),
      items: [
        if (values.supportsPromptCache) ...[
          MenuSelectorItem(
            label: 'label_prompt_cache_ttl'.tr(),
            currentValue: _ttlLabel(values.cacheControlTtl),
            onTap: () => showApiChoiceSheet(
              context,
              title: 'label_prompt_cache_ttl'.tr(),
              current: values.cacheControlTtl,
              choices: [
                for (final ttl in const ['auto', 'off', '5min', '1h'])
                  (
                    value: ttl,
                    label: _ttlLabel(ttl),
                    hint: ttl == 'auto'
                        ? 'prompt_cache_ttl_auto_hint'.tr()
                        : null,
                  ),
              ],
              onPicked: (ttl) =>
                  form.edit((v) => v.copyWith(cacheControlTtl: ttl)),
            ),
          ),
          MenuSelectorItem(
            label: 'label_prompt_cache_breakpoint'.tr(),
            currentValue: _breakpointLabel(values.cacheBreakpointMode),
            onTap: () => showApiChoiceSheet(
              context,
              title: 'label_prompt_cache_breakpoint'.tr(),
              current: values.cacheBreakpointMode,
              choices: [
                for (final mode in const ['stable_prefix', 'depth'])
                  (value: mode, label: _breakpointLabel(mode), hint: null),
              ],
              onPicked: (mode) =>
                  form.edit((v) => v.copyWith(cacheBreakpointMode: mode)),
            ),
          ),
        ],
        MenuSwitchItem(
          label: 'label_session_id_mode'.tr(),
          helpTerm: 'session-id',
          value: values.sessionIdMode == 'always',
          onChanged: (on) => form.edit(
            (v) => v.copyWith(sessionIdMode: on ? 'always' : 'off'),
          ),
        ),
      ],
    );
  }

  Widget _reasoningDelivery() => MenuGroup(
    compact: true,
    header: 'section_reasoning_delivery'.tr(),
    items: [
      MenuFieldItem(
        label: 'label_send_reasoning'.tr(),
        description: 'desc_send_reasoning'.tr(),
        controller: form.reasoningHistoryCount,
        placeholder: '0',
        keyboardType: const TextInputType.numberWithOptions(signed: true),
      ),
      MenuSwitchItem(
        label: 'label_exclude_reasoning_from_budget'.tr(),
        helpTerm: 'reasoning-budget',
        description: 'desc_exclude_reasoning_from_budget'.tr(),
        value: form.values.excludeReasoningFromContextBudget,
        onChanged: (on) =>
            form.edit((v) => v.copyWith(excludeReasoningFromContextBudget: on)),
      ),
    ],
  );

  Widget _other(String field) => MenuGroup(
    compact: true,
    header: 'section_other'.tr(),
    items: [
      MenuSwitchItem(
        label: 'label_use_system_instruction'.tr(namedArgs: {'field': field}),
        helpTerm: 'system-instruction',
        value: form.values.useSystemInstruction,
        onChanged: (on) =>
            form.edit((v) => v.copyWith(useSystemInstruction: on)),
      ),
    ],
  );
}
