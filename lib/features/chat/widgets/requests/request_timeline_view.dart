import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/app_runtime.dart';
import '../../../../core/models/chat_message.dart';
import '../../../../shared/widgets/glaze_action_button.dart';
import '../../../../shared/widgets/glaze_error_block.dart';
import '../../../../shared/widgets/glaze_filter_chip_bar.dart';
import '../../../../shared/widgets/glaze_spinner.dart';
import '../../../../shared/widgets/menu_group.dart';
import '../../chat_provider.dart';
import '../../services/prompt_capture_view_service.dart';
import '../../state/request_timeline.dart';
import '../../state/session_requests_provider.dart';
import '../memory/memory_books_controls.dart';
import '../prompt_preview_screen.dart';
import 'inspector_insets.dart';
import 'request_detail_view.dart';
import 'request_rows.dart';
import 'request_stage_label.dart';

/// Everything this chat has sent to a model that the capture store still
/// keeps, across app runs, in one timeline: one row per request — a turn's
/// stages and the background jobs (card rewrite, reconciliation, summary,
/// embeddings, images) alike — each in its own place in time.
///
/// Folding lives in [buildRequestTimeline]; this widget only decides what is
/// open: the timeline, or the payload of one request. The inspector hides its
/// tab strip for the latter.
///
/// Coverage is not a view next to this one any more, and not a row either: a
/// past request's coverage is a block inside that request, and the next
/// request's is a block inside its preview. The timeline lists requests, and
/// there is exactly one row for the request that has not happened yet.
class RequestTimelineView extends ConsumerStatefulWidget {
  const RequestTimelineView({
    super.key,
    required this.charId,
    required this.onDetailChanged,
    this.initialCoverage = false,
  });

  final String charId;

  /// Fires whenever this tab enters or leaves a detail view, so the inspector
  /// can hide its tab strip for the drill-down.
  final ValueChanged<bool> onDetailChanged;

  /// Opens straight on the next request, with its coverage block unfolded —
  /// where the context card's lorebook layer deep-links to.
  final bool initialCoverage;

  @override
  ConsumerState<RequestTimelineView> createState() =>
      RequestTimelineViewState();
}

/// Public so the inspector that hosts it can close a drill-down it opened with
/// [RequestTimelineView.onDetailChanged] — the system back gesture reaches the
/// inspector, not the timeline, and the inspector must be able to unwind this
/// level the way the detail's own back button does.
class RequestTimelineViewState extends ConsumerState<RequestTimelineView> {
  PromptCaptureView? _openCapture;
  late bool _openPreview = widget.initialCoverage;

  /// Request type the timeline is narrowed to; null shows everything.
  RequestStageFamily? _familyFilter;

  bool get _inDetail => _openCapture != null || _openPreview;

  /// Leaves the open detail view, if any, and tells the inspector about it.
  void closeDetail() {
    if (_inDetail) _close();
  }

  @override
  void initState() {
    super.initState();
    // A deep link opens on a drill-down, so the inspector has to be told to
    // step its tab strip aside — after the frame that mounts us, never during
    // the parent's own build.
    if (_openPreview) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _openPreview) widget.onDetailChanged(true);
      });
    }
  }

  void _open({PromptCaptureView? capture, bool preview = false}) {
    setState(() {
      _openCapture = capture;
      _openPreview = preview;
    });
    widget.onDetailChanged(true);
  }

  void _close() {
    setState(() {
      _openCapture = null;
      _openPreview = false;
    });
    widget.onDetailChanged(false);
  }

  @override
  void dispose() {
    // Torn down with a detail open (sheet closed, chat left): leave the
    // inspector's own state consistent for the next open.
    if (_inDetail) widget.onDetailChanged(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sessionId =
        ref.watch(
          chatProvider(widget.charId).select((s) => s.value?.session?.id),
        ) ??
        '';

    // A finished generation is what adds rows, so refresh on the falling edge
    // of `isGenerating` instead of polling the table.
    ref.listen<bool>(
      chatProvider(widget.charId).select((s) => s.value?.isGenerating ?? false),
      (previous, next) {
        if (previous == true && next == false) {
          ref.invalidate(promptCaptureViewsProvider(sessionId));
        }
      },
    );

    final capture = _openCapture;
    if (capture != null) {
      return _inset(RequestDetailView(charId: widget.charId, capture: capture));
    }
    if (_openPreview) {
      return PromptPreviewScreen(
        charId: widget.charId,
        coverageExpanded: widget.initialCoverage,
      );
    }

    final timeline = ref.watch(requestTimelineProvider(sessionId));
    return _inset(
      timeline.when(
        loading: () => const Center(child: GlazeSpinner()),
        error: (error, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [GlazeErrorBlock.fromError(error)],
        ),
        data: (groups) => _timeline(context, sessionId, groups),
      ),
    );
  }

  /// The inspector hands its floating-header height down as the body's top
  /// inset; consume it once here so nothing below adds the gap again.
  Widget _inset(Widget child) => Builder(
    builder: (context) => Padding(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        child: child,
      ),
    ),
  );

  Widget _timeline(
    BuildContext context,
    String sessionId,
    List<RequestGroup> groups,
  ) {
    final messages =
        ref.watch(chatProvider(widget.charId)).value?.messages ??
        const <ChatMessage>[];

    // Only the types this session actually produced are offered, in enum
    // order so the chips do not reshuffle as new requests land.
    final present = {
      for (final group in groups)
        for (final entry in group.entries) entry.family,
    };
    final families = [
      for (final family in RequestStageFamily.values)
        if (present.contains(family)) family,
    ];
    // A filter whose type has dropped out of the list (refresh, new session)
    // falls back to everything instead of showing an empty timeline.
    final filter = present.contains(_familyFilter) ? _familyFilter : null;
    final shown = filter == null ? groups : _filterGroups(groups, filter);
    final restartAt = restartSeparatorIndex(shown, AppRuntime.startedAtMs);

    // The runs before and after the last start of the app.
    Widget run(int from, int to) => MenuGroup(
      items: [
        for (final group in shown.sublist(from, to))
          SentRequestRow(
            group: group,
            turnNumber: _turnNumber(messages, group),
            replyPreview: _replyPreview(messages, group),
            onOpen: (entry) => _open(capture: entry.capture),
          ),
      ],
    );

    return QuietMenuGroups(
      child: ListView(
        padding: withInspectorBottomInset(
          context,
          const EdgeInsets.only(bottom: 24),
        ),
        children: [
          MenuGroup(
            items: [RequestPreviewRow(onTap: () => _open(preview: true))],
          ),
          MemoryListHeading(
            'requests_sent'.tr(),
            trailing: GlazeActionButton.iconOnly(
              icon: Icons.refresh_rounded,
              label: 'action_refresh'.tr(),
              onTap: () =>
                  ref.invalidate(promptCaptureViewsProvider(sessionId)),
            ),
          ),
          if (families.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GlazeFilterChipBar<RequestStageFamily?>(
                current: filter,
                options: [null, ...families],
                labelBuilder: (f) =>
                    f == null ? 'filter_all'.tr() : requestFamilyLabel(f),
                onSelected: (f) => setState(() => _familyFilter = f),
              ),
            ),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
              child: MemoryRowPreview('requests_none_hint'.tr(), maxLines: 4),
            )
          else if (restartAt == null)
            run(0, shown.length)
          else ...[
            if (restartAt > 0) run(0, restartAt),
            MemoryListHeading('requests_before_restart'.tr()),
            run(restartAt, shown.length),
          ],
        ],
      ),
    );
  }

  /// Keeps only the steps of [family]. A turn that also ran other stages
  /// shows just the matching ones, and a group with none of them is dropped.
  List<RequestGroup> _filterGroups(
    List<RequestGroup> groups,
    RequestStageFamily family,
  ) => [
    for (final group in groups)
      if (group.entries.any((e) => e.family == family))
        RequestGroup(
          key: group.key,
          kind: group.kind,
          messageId: group.messageId,
          entries: [
            for (final entry in group.entries)
              if (entry.family == family) entry,
          ],
        ),
  ];

  /// Position of the turn's reply in the chat, so a row can be matched to a
  /// message on screen. Null when the message is gone (deleted, or scrolled out
  /// of the loaded window).
  int? _turnNumber(List<ChatMessage> messages, RequestGroup group) {
    final id = group.messageId;
    if (id == null || group.kind != RequestGroupKind.turn) return null;
    final index = messages.indexWhere((m) => m.id == id);
    return index < 0 ? null : index + 1;
  }

  String? _replyPreview(List<ChatMessage> messages, RequestGroup group) {
    final id = group.messageId;
    if (id == null) return null;
    final index = messages.indexWhere((m) => m.id == id);
    if (index < 0) return null;
    final text = messages[index].content.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) return null;
    return text.length <= 120 ? text : '${text.substring(0, 120)}…';
  }
}
