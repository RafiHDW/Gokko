import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/shell/nav_retap_provider.dart';
import '../../shared/shell/shell_header_provider.dart';
import '../../shared/shell/title_bar_header.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/glaze_tab_bar.dart';
import '../presets/preset_list_screen.dart';
import 'api_settings_screen.dart';

enum SetupSection {
  presets('tab_presets'),
  api('tab_api'),
  agents('studio_agents');

  const SetupSection(this.labelKey);
  final String labelKey;

  /// `section=models` is the retired Models tab; its model picker lives in API.
  static SetupSection fromUri(Uri uri) {
    final name = uri.queryParameters['section'];
    if (name == 'models') return api;
    return values.asNameMap()[name] ?? presets;
  }

  String location([Uri? source]) => (source ?? Uri())
      .replace(
        path: '/setup',
        queryParameters: {...?source?.queryParametersAll, 'section': name},
      )
      .toString();
}

/// Pseudo-branches the two kept-alive screens publish their headers under, so
/// the one behind never reaches the app bar. Between the title bar's (-800)
/// and the glossary's (-900).
const int _presetsHeaderBranch = -801;
const int _apiHeaderBranch = -802;

/// The section is part of the branch URL, so a restored branch and a legacy
/// link both select the correct view.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key, required this.section});
  final SetupSection section;

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen>
    with ShellHeaderMixin {
  bool _visitedPresets = false;
  bool _visitedApi = false;

  bool get _showPresets => widget.section == SetupSection.presets;

  /// Kept while Presets is on, so the form behind it stays as it was left.
  bool _showAgents = false;

  void _go(SetupSection section) {
    if (section == widget.section) return;
    context.go(section.location(GoRouterState.of(context).uri));
  }

  int get _sectionBranch =>
      _showPresets ? _presetsHeaderBranch : _apiHeaderBranch;

  @override
  int get headerBranchIndex => kSetupBranchIndex;

  /// The section's own title, back step and actions, drawn as Setup's app bar.
  @override
  ShellHeaderConfig buildShellHeader() {
    final section = resolveShellHeader(
      ref.read(shellHeaderProvider),
      _sectionBranch,
    )?.config;
    return ShellHeaderConfig(
      flat: true,
      title: section?.title ?? 'tab_setup'.tr(),
      titleWidget: section?.titleWidget,
      actions: section?.actions,
      showBack: section?.showBack ?? false,
      onBack: section?.onBack,
      innerBack: section?.innerBack,
    );
  }

  /// Deferred: this is asked for while the header registry is notifying.
  void _refreshHeaderLater() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => refreshShellHeader());

  void _visit() {
    _visitedPresets |= _showPresets;
    _visitedApi |= !_showPresets;
    if (!_showPresets) _showAgents = widget.section == SetupSection.agents;
  }

  @override
  void initState() {
    super.initState();
    _visit();
  }

  @override
  void didUpdateWidget(SetupScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visit();
    if (oldWidget.section != widget.section) _refreshHeaderLater();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      shellHeaderProvider.select(
        (entries) => resolveShellHeader(entries, _sectionBranch)?.config,
      ),
      (_, _) => _refreshHeaderLater(),
    );
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The shell paints the app bar over this strip.
          SizedBox(
            height:
                MediaQuery.paddingOf(context).top + kTitleBarHiddenHeaderHeight,
          ),
          GlazeTabBar(
            style: GlazeTabBarStyle.underline,
            scrollable: true,
            tabs: [
              for (final section in SetupSection.values)
                GlazeTabItem(label: section.labelKey.tr()),
            ],
            activeIndex: widget.section.index,
            onChanged: (next) => _go(SetupSection.values[next]),
          ),
          Divider(height: 1, color: context.cs.outlineVariant),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: IndexedStack(
                index: _showPresets ? 0 : 1,
                children: [
                  DetachedShellHost(
                    hasChrome: true,
                    headerBranch: _presetsHeaderBranch,
                    child: _visitedPresets
                        ? PresetListScreen(
                            startExpanded: true,
                            inSetup: true,
                            active: _showPresets,
                          )
                        : const SizedBox.shrink(),
                  ),
                  DetachedShellHost(
                    hasChrome: true,
                    headerBranch: _apiHeaderBranch,
                    child: _visitedApi
                        ? ApiSettingsScreen(
                            startExpanded: true,
                            inSetup: true,
                            showAgents: _showAgents,
                            onShowAgents: (on) => _go(
                              on ? SetupSection.agents : SetupSection.api,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
