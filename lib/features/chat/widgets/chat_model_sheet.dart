import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/api_config.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_error_block.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/option_sheet.dart';
import '../../../shared/widgets/picker_search_field.dart';
import '../../../shared/widgets/sheet_view.dart';
import '../../settings/api/api_connection_rows.dart';
import '../../settings/api/connection_models_provider.dart';
import '../../settings/api/recent_models_provider.dart';
import '../../settings/api_list_provider.dart';

/// Opens [ChatModelSheet]. [onEditConnection] opens the API screen, once the
/// sheet is closed.
Future<void> showChatModelSheet(
  BuildContext context, {
  required VoidCallback onEditConnection,
}) async {
  var edit = false;
  await showGlazeSheet<void>(
    context: context,
    windowDialog: true,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (sheet) => ChatModelSheet(
      onEditConnection: () {
        edit = true;
        Navigator.of(sheet).pop();
      },
    ),
  );
  if (edit) onEditConnection();
}

/// Which model answers: the connection in use, the models used lately and
/// everything the connection's provider offers. One tap switches.
///
/// The model is saved on its connection, as it is on the API screen, so it
/// holds for every chat.
class ChatModelSheet extends ConsumerStatefulWidget {
  const ChatModelSheet({super.key, required this.onEditConnection});

  final VoidCallback onEditConnection;

  @override
  ConsumerState<ChatModelSheet> createState() => _ChatModelSheetState();
}

class _ChatModelSheetState extends ConsumerState<ChatModelSheet> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _use(ApiConfig config, String model) async {
    final list = ref.read(apiListProvider.notifier);
    final recent = ref.read(recentModelsProvider.notifier);
    final before = ref.read(activeApiConfigProvider);
    if (before?.id != config.id) unawaited(setActiveApiConfig(ref, config.id));
    Navigator.of(context).pop();
    if (config.model != model) await list.put(config.copyWith(model: model));
    await recent.add([
      if (before != null) (connectionId: before.id, model: before.model),
      (connectionId: config.id, model: model),
    ]);
  }

  Future<void> _pickConnection(ApiConfig current, List<ApiConfig> all) =>
      showOptionSheet<String>(
        context,
        title: 'chat_model_connection'.tr(),
        current: current.id,
        options: [
          for (final config in all)
            GlazeOption(
              config.id,
              apiConfigLabel(config),
              hint: [
                if (config.model.isNotEmpty) config.model,
                if (_host(config) case final host?) host,
              ].join(' • '),
            ),
        ],
        onSelect: (id) => unawaited(setActiveApiConfig(ref, id)),
      );

  @override
  Widget build(BuildContext context) => SheetView(
    title: 'chat_menu_api'.tr(),
    startExpanded: true,
    actions: [
      SheetViewAction(
        icon: const Icon(Icons.tune_rounded, size: 20),
        tooltip: 'chat_model_edit_connection'.tr(),
        onPressed: widget.onEditConnection,
      ),
    ],
    headerBottom: Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: PickerSearchField(
        controller: _search,
        hint: 'settings_search_models'.tr(),
        onChanged: (text) => setState(() => _query = text.trim()),
      ),
    ),
    body: QuietMenuGroups(child: Builder(builder: _buildList)),
  );

  Widget _buildList(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    final all = ref.watch(apiListProvider).value ?? const <ApiConfig>[];
    final config = ref.watch(activeApiConfigProvider);
    if (config == null) return const SizedBox.shrink();
    final models = ref.watch(connectionModelsProvider(config.id));
    final query = _query.toLowerCase();
    final found = [
      for (final model in models.value ?? const <String>[])
        if (model.toLowerCase().contains(query)) model,
    ];
    final typed =
        query.isNotEmpty && !found.any((m) => m.toLowerCase() == query);

    return CustomScrollView(
      slivers: [
        SliverPadding(padding: EdgeInsets.only(top: insets.top + 8)),
        if (query.isEmpty)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _connectionGroup(config, all),
                ?_recentGroup(config, all),
              ],
            ),
          ),
        if (typed)
          SliverToBoxAdapter(
            child: MenuGroup(
              items: [
                MenuItem(
                  icon: Icons.add_rounded,
                  label: 'chat_model_use_typed'.tr(
                    namedArgs: {'model': _query},
                  ),
                  onTap: () => _use(config, _query),
                ),
              ],
            ),
          ),
        SliverToBoxAdapter(
          child: MenuGroup(
            header: 'chat_model_all'.tr(),
            description: models.hasValue && found.isEmpty
                ? (query.isEmpty ? 'settings_err_no_models' : 'no_results').tr()
                : null,
            items: [
              if (models.isLoading)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 22,
                      child: GlazeSpinner(),
                    ),
                  ),
                )
              else if (models.hasError)
                _failed(config, models.error!),
            ],
          ),
        ),
        // Hundreds of rows on OpenRouter, so only those in view are built.
        if (!models.isLoading && found.isNotEmpty)
          SliverQuietRows(
            itemCount: found.length,
            itemBuilder: (_, i) => _modelRow(config, found[i], config),
          ),
        SliverPadding(padding: EdgeInsets.only(top: insets.bottom + 24)),
      ],
    );
  }

  Widget _connectionGroup(ApiConfig config, List<ApiConfig> all) => MenuGroup(
    items: [
      MenuItem(
        icon: Icons.cloud_outlined,
        label: apiConfigLabel(config),
        subtitle: 'chat_model_connection'.tr(),
        trailing: Icon(
          Icons.keyboard_arrow_right_rounded,
          color: context.cs.onSurfaceVariant,
        ),
        onTap: all.length > 1
            ? () => _pickConnection(config, all)
            : widget.onEditConnection,
      ),
    ],
  );

  /// The model in use and those used before it. Null with nothing to show.
  Widget? _recentGroup(ApiConfig active, List<ApiConfig> all) {
    final byId = {for (final config in all) config.id: config};
    final recent = {
      if (active.model.isNotEmpty)
        (connectionId: active.id, model: active.model),
      ...ref.watch(recentModelsProvider).value ?? const <RecentModel>[],
    };
    final rows = [
      for (final (:connectionId, :model) in recent)
        if (byId[connectionId] case final config?)
          _modelRow(config, model, active, named: all.length > 1),
    ];
    if (rows.isEmpty) return null;
    return MenuGroup(header: 'chat_model_recent'.tr(), items: rows);
  }

  /// [named] says which connection the model is on.
  Widget _modelRow(
    ApiConfig config,
    String model,
    ApiConfig active, {
    bool named = false,
  }) {
    final inUse = config.id == active.id && model == active.model;
    return MenuItem(
      label: model,
      subtitle: named ? apiConfigLabel(config) : null,
      trailing: inUse
          ? Icon(
              Icons.check_rounded,
              color: context.cs.primary,
              semanticLabel: 'chat_model_in_use'.tr(),
            )
          : null,
      onTap: () => _use(config, model),
    );
  }

  Widget _failed(ApiConfig config, Object error) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlazeErrorBlock.fromError(error),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            GlazeActionButton(
              icon: Icons.refresh_rounded,
              label: 'btn_retry'.tr(),
              onTap: () => ref.invalidate(connectionModelsProvider(config.id)),
            ),
            GlazeActionButton(
              icon: Icons.tune_rounded,
              label: 'chat_model_edit_connection'.tr(),
              onTap: widget.onEditConnection,
            ),
          ],
        ),
      ],
    ),
  );
}

String? _host(ApiConfig config) {
  final host = Uri.tryParse(config.endpoint)?.host ?? '';
  return host.isEmpty ? null : host;
}
