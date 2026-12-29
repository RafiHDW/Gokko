import 'dart:io';

import 'package:collection/collection.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../core/models/chat_message.dart';
import '../chat/widgets/triggered_items_sheet.dart';
import '../diagnostics/crash_prompt.dart';
import '../../core/diagnostics/app_log.dart';
import '../../core/diagnostics/crash_detector.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../core/services/generation_notification_service.dart';
import '../../core/state/dev_mode_provider.dart';
import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../shared/shell/desktop/workspace/new_layout_provider.dart';
import '../../shared/shell/nav_height_provider.dart';
import '../../shared/shell/nav_retap_provider.dart';
import '../../shared/shell/shell_header_provider.dart';
import '../../shared/theme/theme_preset.dart';
import '../../shared/theme/theme_provider.dart';
import '../../shared/widgets/menu_group.dart';
import '../catalog/widgets/janitor_extract_sheet.dart';
import '../lorebooks/lorebook_connections_sheet.dart';
import '../personas/persona_connections_sheet.dart';
import '../personas/persona_list_provider.dart';
import '../presets/preset_connections_sheet.dart';
import '../presets/preset_list_provider.dart';
import '../../core/state/lorebook_provider.dart';
import '../../shared/shell/scroll_to_top.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../settings/app_settings_provider.dart';
import '../settings/widgets/settings_content.dart';
import '../tools/tools_screen.dart';
import '../tools/tools_workspace.dart';
import '../../shared/widgets/glaze_text_field.dart';
import 'search/menu_search_entry.dart';
import 'search/menu_search_index.dart';
import 'search/menu_search_results.dart';
import 'update_dialog.dart';
import 'more_groups.dart';
import 'settings_list_pane.dart';
import '../../core/services/update_check_service.dart';

class MenuScreen extends ConsumerStatefulWidget {
  const MenuScreen({super.key});

  @override
  ConsumerState<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends ConsumerState<MenuScreen> with ShellHeaderMixin {
  final ScrollController _scrollController = ScrollController();
  final _search = TextEditingController();

  /// Keeps the field, and the keyboard with it, as it moves between the list
  /// and its place above the results.
  final _searchKey = GlobalKey();

  void _clear() {
    _search.clear();
    FocusScope.of(context).unfocus();
    setState(() {});
  }

  @override
  int get headerBranchIndex => kSettingsBranchIndex;

  @override
  ShellHeaderConfig buildShellHeader() => ShellHeaderConfig(
    flat: true,
    title: (_isListPane ? 'title_settings' : 'tab_more').tr(),
  );

  /// In the rebuilt desktop layout this page is the list column, and what it
  /// opens is docked beside it.
  bool get _isListPane =>
      ref.read(newDesktopLayoutProvider) && isDesktopLayout(context);

  @override
  void dispose() {
    _search.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final navHeight = ref.watch(navHeightProvider);
    // No shell header above us inside the desktop floating window, so nothing
    // to reserve room for.
    final topPad = DetachedShellHost.of(context)
        ? 0.0
        : MediaQuery.of(context).padding.top + 66.0;
    // `.tr()` does not listen for locale changes; this keeps labels current.
    ref.watch(appSettingsProvider.select((state) => state.value?.language));

    // Re-tap on the active Settings tab → scroll to top (sub-routes are
    // already popped by the shell's goBranch(initialLocation: true)).
    ref.listen(navReTapProvider, (_, next) {
      if (next.branchIndex != kSettingsBranchIndex) return;
      if (_search.text.isNotEmpty) {
        _clear();
        return;
      }
      _scrollController.scrollToTop(context);
    });

    final developer = ref.watch(devModeProvider);
    final themeName = ref.watch(
      themeProvider.select(
        (s) => s.activePreset.id == kGlazeDefault.id
            ? 'Gokko'
            : s.activePreset.name,
      ),
    );
    final searching = _search.text.trim().isNotEmpty;
    return PopScope(
      canPop: !searching,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && searching) _clear();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: ToolsScreen(
          moreBuilder: (roleplay, backups, data, glossary) {
            final groups = moreGroups(
              context,
              roleplay: roleplay,
              appearance: ToolTile(
                icon: Icons.palette_outlined,
                label: 'section_appearance'.tr(),
                subtitle: themeName,
                showSummary: true,
                view: 'theme-settings',
                onTap: () => goOrFloat(context, 'theme-settings', push: true),
              ),
              backups: backups,
              data: data,
              glossary: glossary,
            );
            // On a phone the search scrolls away with the list. While there is
            // a query it stays, so the results never lose their field.
            final pinSearch = searching || isDesktopLayout(context);
            final padding = EdgeInsets.only(top: 8, bottom: navHeight + 20);
            final searchBar = _MoreSearchField(
              key: _searchKey,
              controller: _search,
              gutter: _isListPane ? 12 : 24,
              onChanged: () => setState(() {}),
              onClear: _clear,
            );
            return SettingsContent(
              maxWidth: 1152,
              child: Column(
                children: [
                  if (pinSearch)
                    Padding(
                      padding: EdgeInsets.only(top: topPad),
                      child: searchBar,
                    ),
                  Expanded(
                    child: Stack(
                      children: [
                        Offstage(
                          offstage: searching,
                          child: _isListPane
                              ? SettingsListPane(
                                  groups: groups,
                                  controller: _scrollController,
                                  footer: developer
                                      ? const _DevelopmentSettings()
                                      : null,
                                )
                              : SettingsSections(
                                  controller: _scrollController,
                                  leading: pinSearch
                                      ? null
                                      : Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 8,
                                          ),
                                          child: searchBar,
                                        ),
                                  padding: pinSearch
                                      ? padding
                                      : padding.copyWith(top: topPad),
                                  sections: [
                                    for (final group in groups)
                                      (
                                        label:
                                            group.title ??
                                            group.rows.first.label,
                                        icon: group.icon,
                                        child: MenuGroup(
                                          header: group.title,
                                          items: [
                                            for (final row in group.rows)
                                              MenuItem(
                                                icon: row.icon,
                                                iconWidget: row.iconWidget,
                                                label: row.label,
                                                subtitle: row.showSummary
                                                    ? row.subtitle
                                                    : null,
                                                onTap: row.onTap,
                                              ),
                                          ],
                                        ),
                                      ),
                                    if (developer)
                                      (
                                        label: 'menu_dev_header'.tr(),
                                        icon: Icons.developer_mode_rounded,
                                        child: const _DevelopmentSettings(),
                                      ),
                                  ],
                                ),
                        ),
                        if (searching)
                          Builder(
                            builder: (_) {
                              final settingsIndex = buildSettingsSearchIndex();
                              final indexedTitles = {
                                for (final entry in settingsIndex) entry.title,
                              };
                              return MenuSearchResults(
                                padding: padding,
                                results: filterMenuSearchEntries([
                                  for (final group in groups)
                                    for (final row in group.rows)
                                      if (!indexedTitles.contains(row.label))
                                        MenuSearchEntry(
                                          title: row.label,
                                          description: row.subtitle,
                                          breadcrumb: [
                                            group.title ?? 'tab_more'.tr(),
                                          ],
                                          icon: row.icon,
                                          open: (_) => row.onTap(),
                                        ),
                                  ...settingsIndex,
                                ], _search.text),
                                onTap: (entry) {
                                  FocusScope.of(context).unfocus();
                                  entry.open(context);
                                },
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MoreSearchField extends StatelessWidget {
  const _MoreSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.onClear,
    this.gutter = 24,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;
  final VoidCallback onClear;
  final double gutter;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 4),
    child: CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClear},
      child: Row(
        children: [
          // As tall as the clear button, so the row keeps its height when that
          // appears.
          const SizedBox(
            height: kMinInteractiveDimension,
            child: Icon(Icons.search_rounded),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GlazeTextField(
              controller: controller,
              hint: 'more_search'.tr(),
              textInputAction: TextInputAction.search,
              isDense: true,
              onChanged: (_) => onChanged(),
            ),
          ),
          if (controller.text.isNotEmpty)
            IconButton(
              tooltip: 'btn_close'.tr(),
              onPressed: onClear,
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
    ),
  );
}

class _DevelopmentSettings extends ConsumerWidget {
  const _DevelopmentSettings();

  /// Dev-only: opens a connections sheet for the first available entity so the
  /// shared connection-sheet widgets can be eyeballed. Toasts when the list is
  /// empty (nothing to bind against yet).
  void _openConnectionsTest({
    required BuildContext context,
    required String? id,
    required String emptyMsg,
    required void Function(String id) open,
  }) {
    if (id == null) {
      GlazeToast.show(context, emptyMsg);
      return;
    }
    open(id);
  }

  /// Posts a message notification on demand and reports what the OS did with
  /// it. Delivery depends on platform state the app cannot read back — a
  /// revoked permission, a drawable the notification plugin cannot resolve, a
  /// channel the user silenced — and every one of those failures is otherwise
  /// invisible: the reply simply arrives with no notification and no error.
  Future<void> _sendTestNotification(BuildContext context) async {
    final service = GenerationNotificationService.instance;
    if (!service.notificationsSupported) {
      GlazeToast.show(context, 'notification_test_unsupported'.tr());
      return;
    }

    final enabled = await service.areNotificationsEnabled();
    if (!context.mounted) return;
    if (enabled == false) {
      GlazeToast.show(
        context,
        'notification_test_blocked'.tr(),
        isError: true,
        duration: 5000,
      );
      return;
    }

    final sent = await service.sendTestNotification(
      'Gokko',
      'menu_notifications_test'.tr(),
    );
    if (!context.mounted) return;
    if (sent) {
      GlazeToast.show(
        context,
        'notification_test_sent'.tr(
          args: [service.lastDeliveredNotificationForm ?? '—'],
        ),
      );
    } else {
      GlazeToast.show(
        context,
        'notification_test_failed'.tr(
          args: [service.lastNotificationError ?? '—'],
        ),
        isError: true,
        duration: 8000,
        showCopyButton: true,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => MenuGroup(
    header: 'menu_dev_header'.tr(),
    headerIcon: Icons.developer_mode_rounded,
    items: [
      MenuItem(
        icon: Icons.notifications_active_outlined,
        label: 'menu_notifications_test'.tr(),
        onTap: () => _sendTestNotification(context),
      ),
      const MenuSubHeader('Connections sheets'),
      MenuItem(
        icon: Icons.person_outline,
        label: 'Persona connections',
        onTap: () => _openConnectionsTest(
          context: context,
          id: ref.read(personaListProvider).value?.firstOrNull?.id,
          emptyMsg: 'No personas to preview',
          open: (id) => showPersonaConnections(context, id),
        ),
      ),
      MenuItem(
        icon: Icons.tune,
        label: 'Preset connections',
        onTap: () => _openConnectionsTest(
          context: context,
          id: ref.read(presetListProvider).value?.firstOrNull?.id,
          emptyMsg: 'No presets to preview',
          open: (id) => showPresetConnections(context, id),
        ),
      ),
      MenuItem(
        icon: Icons.menu_book_outlined,
        label: 'Lorebook connections',
        onTap: () => _openConnectionsTest(
          context: context,
          id: ref.read(lorebooksProvider).value?.firstOrNull?.id,
          emptyMsg: 'No lorebooks to preview',
          open: (id) => showLorebookConnections(context, id),
        ),
      ),
      MenuItem(
        icon: Icons.auto_stories_outlined,
        label: 'Janitor: extract card + lorebook',
        onTap: () => showJanitorExtractSheet(context),
      ),
      MenuItem(
        icon: Icons.bookmarks_outlined,
        label: 'Triggered Items Sheet',
        onTap: () => showTriggeredItemsSheet(
          context,
          lorebooks: const [
            TriggeredEntry(
              id: 'lb1',
              name: 'Kingdom of Eldoria',
              lorebookName: 'World Lore',
              source: 'keyword',
            ),
            TriggeredEntry(
              id: 'lb2',
              name: 'Ancient Prophecy',
              lorebookName: 'World Lore',
              source: 'vector',
            ),
          ],
          memories: const [
            TriggeredEntry(
              id: 'mem1',
              name: 'First meeting at the tavern',
              source: 'memory',
            ),
          ],
          regexes: const [
            TriggeredEntry(
              id: 'rx1',
              name: 'Strip OOC blocks',
              source: 'regex',
              pattern: r'\(\(.*?\)\)',
            ),
            TriggeredEntry(
              id: 'rx2',
              name: 'Trim trailing whitespace',
              source: 'regex',
            ),
          ],
        ),
      ),
      MenuItem(
        icon: Icons.warning_amber_rounded,
        label: 'menu_test_error_dialog'.tr(),
        onTap: () => GlazeErrorDialog.show(
          context,
          Exception(
            'HTTP 401: Invalid API key\n\n'
            'The request was rejected by the remote server. '
            'Please verify that your API key is correct and has '
            'not expired. Keys can be revoked from the provider '
            'dashboard at any time without notice.\n\n'
            'Endpoint:  https://api.openai.com/v1/chat/completions\n'
            'Model:     gpt-4o\n'
            'Status:    401 Unauthorized\n'
            'Request:   POST /v1/chat/completions\n'
            'Trace-ID:  req_abc123def456ghi789\n\n'
            '{"error":{"message":"Incorrect API key provided: '
            'sk-proj-...xXxX. You can find your API key at '
            'https://platform.openai.com/account/api-keys.",'
            '"type":"invalid_request_error","param":null,'
            '"code":"invalid_api_key"}}',
          ),
        ),
      ),
      MenuItem(
        icon: Icons.bug_report_outlined,
        label: 'Crash report prompt',
        onTap: () {
          final log = AppLog.sessionPath;
          if (log == null) return;
          showCrashReportSheet(
            context,
            DetectedCrash(reportPath: log, kind: 'CRASH_NATIVE'),
          );
        },
      ),
      MenuItem(
        icon: Icons.dangerous_outlined,
        label: 'Simulate crash (kill process)',
        subtitle: 'Release/profile builds report it on next launch',
        onTap: () {
          AppLog.warn('Simulated crash from the dev menu');
          AppLog.flush();
          Process.killPid(pid, ProcessSignal.sigkill);
        },
      ),
      MenuItem(
        icon: Icons.system_update_alt_rounded,
        label: 'menu_test_update_dialog'.tr(),
        onTap: () => showUpdateDialog(
          context,
          UpdateInfo(
            source: UpdateSource.ciBuild,
            dismissId: 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef',
            label: '#123',
            createdAt: DateTime.now().toUtc(),
            url: '${UpdateCheckService.repositoryUrl}/actions',
            notes: const [
              'folders ux/ui',
              'fix random character button',
              'Fix extblock image generation races',
              'tools screen expansion, chat list fix',
              'Update Lucy pick card',
            ],
            totalNotes: 13,
          ),
        ),
      ),
      MenuItem(
        icon: Icons.new_releases_outlined,
        label: 'menu_test_update_dialog_release'.tr(),
        onTap: () => showUpdateDialog(
          context,
          UpdateInfo(
            source: UpdateSource.release,
            dismissId: 'v0.8.0',
            label: 'v0.8.0',
            createdAt: DateTime.now().toUtc(),
            url: '${UpdateCheckService.repositoryUrl}/releases/latest',
            notes: const [
              'Memory book rework',
              'Cloud sync conflict resolution',
              'Studio agent presets',
            ],
            totalNotes: 3,
            article: const {
              'en':
                  '## memory\n\n'
                  '- the memory book is **reworked**\n'
                  '- cloud sync resolves conflicts — thanks to '
                  '[@someone](https://github.com/hydall)\n\n'
                  '## studio\n\n'
                  '- agent presets',
              'ru':
                  '## память\n\n'
                  '- книга памяти **переработана**\n'
                  '- облачная синхронизация разрешает '
                  'конфликты\n\n'
                  '## студия\n\n'
                  '- пресеты агентов',
            },
          ),
        ),
      ),
    ],
  );
}
