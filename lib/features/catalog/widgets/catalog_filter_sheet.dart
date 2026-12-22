import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/filter_sheet.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../catalog_models.dart';
import '../chub_account_provider.dart';
import '../janitor_account_provider.dart';
import '../services/chub_provider.dart';
import '../services/datacat/datacat_discovery.dart';
import '../services/janitor_provider.dart';
import 'catalog_controls.dart';
import 'janitor_blocked_content_section.dart';
import 'chub_login_sheet.dart';
import 'package:easy_localization/easy_localization.dart';

/// Card sizes in tokens, from the shortest. Between the bounds a source
/// accepts when nothing is set.
final List<(int, int)> kCatalogCardSizes = [
  (const CatalogFilters().minTokens, 1000),
  (1000, 3000),
  (3000, const CatalogFilters().maxTokens),
];

class CatalogFilterSheet extends ConsumerStatefulWidget {
  final CatalogFilters filters;
  final CatalogProvider provider;
  final ValueChanged<CatalogFilters> onApply;

  /// Chub's "Timeline" feed is served by its own endpoint that only consumes
  /// `nsfw` and `nsfl`; every other catalog filter is ignored. When set, the
  /// sheet hides those controls and shows a hint instead of leaving a wall of
  /// switches that would silently do nothing.
  final bool timelineMode;

  /// Called after the JanitorAI account block list is PATCHed (blocked tags or
  /// keywords changed), so the catalog list can be reloaded to reflect it.
  final VoidCallback? onBlockedTagsChanged;

  const CatalogFilterSheet({
    super.key,
    required this.filters,
    required this.provider,
    required this.onApply,
    this.timelineMode = false,
    this.onBlockedTagsChanged,
  });

  @override
  ConsumerState<CatalogFilterSheet> createState() => _CatalogFilterSheetState();
}

class _CatalogFilterSheetState extends ConsumerState<CatalogFilterSheet> {
  late bool _nsfw;
  late bool _nsfl;
  late int _minTokens;
  late int _maxTokens;

  // Chub-only content flags, mirrored 1:1 onto the API parameters.
  late bool _nsfwOnly;
  late bool _requireImages;
  late bool _requireLore;
  late bool _requireCustomPrompt;
  late bool _requireExampleDialogues;
  late bool _requireAlternateGreetings;
  late bool _recommendedVerified;
  late bool _excludeMine;
  late bool _inclusiveOr;
  late int _minAiRating;
  late int _minTags;

  Set<int> _selectedTagIds = {};
  Set<String> _selectedTagNames = {};

  List<CatalogTag> _allTags = [];
  bool _tagsLoading = true;

  /// Account-level blocked tags (JanitorAI only, when signed in). Loaded from
  /// the server on open and PATCHed back on dispose if changed. Null until the
  /// initial fetch lands (or when not applicable) so the section stays hidden.
  JanitorBlockList? _blockList;
  Set<int> _blockedTagIds = {};
  Set<String> _blockedKeywords = {};

  bool get _isJanitor => widget.provider == CatalogProvider.janitor;

  bool get _janitorBlockTagsEnabled =>
      _isJanitor && ref.read(janitorAccountProvider).isLoggedIn;

  @override
  void initState() {
    super.initState();
    _show(widget.filters);

    if (!widget.timelineMode) _loadTags();
    if (_janitorBlockTagsEnabled) _loadBlockedTags();
  }

  Future<void> _loadTags() async {
    List<CatalogTag> tags = [];
    if (widget.provider == CatalogProvider.chub) {
      tags = await fetchChubTags(apiKey: ref.read(chubAccountProvider).apiKey);
    } else if (widget.provider == CatalogProvider.datacat) {
      tags = await fetchDatacatTags();
    } else {
      tags = await fetchJanitorTags();
    }

    if (mounted) {
      setState(() {
        _allTags = tags;
        _tagsLoading = false;
      });
    }

    // Loaded second, so the sheet is usable with the curated tags while this
    // is still in flight.
    if (!_isJanitor) return;
    final popular = await fetchJanitorTopCustomTags();
    if (!mounted || popular.isEmpty) return;
    final merged = withPopularCustomTags(tags, popular);
    if (merged.length == tags.length) return;
    setState(() {
      _allTags = merged;
    });
  }

  Future<void> _loadBlockedTags() async {
    try {
      final list = await fetchJanitorBlockedContent();
      if (mounted) {
        setState(() {
          _blockList = list;
          _blockedTagIds = list.tags.toSet();
          _blockedKeywords = list.keywords.toSet();
        });
      }
    } catch (_) {
      // Not signed in / CF block / network — leave the section hidden.
    }
  }

  void _toggleBlockedTag(int id) {
    setState(() {
      if (!_blockedTagIds.remove(id)) _blockedTagIds.add(id);
    });
  }

  void _addBlockedKeyword(String keyword) {
    setState(() => _blockedKeywords.add(keyword));
  }

  void _removeBlockedKeyword(String keyword) {
    setState(() => _blockedKeywords.remove(keyword));
  }

  void _clearBlockedContent() {
    setState(() {
      _blockedTagIds.clear();
      _blockedKeywords.clear();
    });
  }

  /// What the sheet shows, as filters. Everything it does not show keeps its
  /// value, the time window among them.
  CatalogFilters get _filters => widget.filters.copyWith(
    nsfw: _nsfw,
    nsfl: _nsfl,
    tagIds: _selectedTagIds.toList()..sort(),
    tagNames: _selectedTagNames.toList()..sort(),
    minTokens: _minTokens,
    maxTokens: _maxTokens,
    nsfwOnly: _nsfwOnly,
    requireImages: _requireImages,
    requireLore: _requireLore,
    requireCustomPrompt: _requireCustomPrompt,
    requireExampleDialogues: _requireExampleDialogues,
    requireAlternateGreetings: _requireAlternateGreetings,
    recommendedVerified: _recommendedVerified,
    excludeMine: _excludeMine,
    inclusiveOr: _inclusiveOr,
    minAiRating: _minAiRating,
    minTags: _minTags,
  );

  void _show(CatalogFilters f) {
    _nsfw = f.nsfw;
    _nsfl = f.nsfl;
    _minTokens = f.minTokens;
    _maxTokens = f.maxTokens;
    _nsfwOnly = f.nsfwOnly;
    _requireImages = f.requireImages;
    _requireLore = f.requireLore;
    _requireCustomPrompt = f.requireCustomPrompt;
    _requireExampleDialogues = f.requireExampleDialogues;
    _requireAlternateGreetings = f.requireAlternateGreetings;
    _recommendedVerified = f.recommendedVerified;
    _excludeMine = f.excludeMine;
    _inclusiveOr = f.inclusiveOr;
    _minAiRating = f.minAiRating;
    _minTags = f.minTags;
    _selectedTagIds = Set.from(f.tagIds);
    _selectedTagNames = Set.from(f.tagNames);
  }

  /// Every filter off. The order of the results is not a filter, and the tags
  /// blocked on a JanitorAI account are the account's, not this search's.
  CatalogFilters get _none => CatalogFilters(
    sort: widget.filters.sort,
    window: widget.filters.window,
    excludeTagNames: widget.filters.excludeTagNames,
  );

  @override
  void dispose() {
    // Freezed's deep equality decides whether anything changed: comparing the
    // many fields by hand is how a new one silently stops applying.
    final newFilters = _filters;

    if (newFilters != widget.filters) {
      final apply = widget.onApply;
      Future.microtask(() => apply(newFilters));
    }

    _saveBlockedTagsIfChanged();
    super.dispose();
  }

  /// PATCHes the account block list if the blocked tags or keywords changed.
  /// Bots/creators are preserved from the fetched [_blockList]; only the tag id
  /// set and keyword list are replaced.
  void _saveBlockedTagsIfChanged() {
    final original = _blockList;
    if (original == null) return;
    final originalTags = original.tags.toSet();
    final originalKeywords = original.keywords.toSet();
    final tagsUnchanged =
        originalTags.length == _blockedTagIds.length &&
        originalTags.containsAll(_blockedTagIds);
    final keywordsUnchanged =
        originalKeywords.length == _blockedKeywords.length &&
        originalKeywords.containsAll(_blockedKeywords);
    if (tagsUnchanged && keywordsUnchanged) return;
    final updated = original.copyWith(
      tags: _blockedTagIds.toList()..sort(),
      keywords: _blockedKeywords.toList()..sort(),
    );
    final onChanged = widget.onBlockedTagsChanged;
    Future.microtask(() async {
      await saveJanitorBlockList(updated);
      // Reload the catalog so the server-side block list applies to results.
      onChanged?.call();
    });
  }

  void _toggleTag(FilterTag tag) {
    setState(() {
      if (tag.id != null) {
        if (!_selectedTagIds.remove(tag.id)) _selectedTagIds.add(tag.id!);
      } else {
        if (!_selectedTagNames.remove(tag.name))
          _selectedTagNames.add(tag.name);
      }
    });
  }

  void _clearTags() {
    setState(() {
      _selectedTagIds.clear();
      _selectedTagNames.clear();
    });
  }

  bool get _isChub => widget.provider == CatalogProvider.chub;

  /// The chosen card size, null when the range is none of them.
  int? get _size {
    final i = kCatalogCardSizes.indexOf((_minTokens, _maxTokens));
    return i < 0 ? null : i;
  }

  void _setSize(int? size) {
    const none = CatalogFilters();
    final (min, max) = size == null
        ? (none.minTokens, none.maxTokens)
        : kCatalogCardSizes[size];
    setState(() {
      _minTokens = min;
      _maxTokens = max;
    });
  }

  FilterToggleSection _toggle(
    String label,
    bool value,
    void Function(bool) set, {
    String? description,
  }) => FilterToggleSection(
    label: label.tr(),
    description: description?.tr(),
    value: value,
    onChanged: (v) => setState(() => set(v)),
  );

  /// NSFW, plus what only Chub can show or leave out. NSFL is tied to an
  /// account, see [_onNsflToggle].
  FilterGroupSection _contentGroup() {
    return FilterGroupSection(
      title: 'catalog_filter_group_content'.tr(),
      rows: [
        _toggle('catalog_filter_nsfw', _nsfw, (v) => _nsfw = v),
        if (_isChub) ...[
          FilterToggleSection(
            label: 'catalog_filter_nsfl'.tr(),
            description: 'catalog_filter_nsfl_desc'.tr(),
            value: _nsfl,
            onChanged: _onNsflToggle,
            isDanger: true,
          ),
          if (!widget.timelineMode) ...[
            _toggle(
              'catalog_filter_nsfw_only',
              _nsfwOnly,
              (v) => _nsfwOnly = v,
            ),
            _toggle(
              'catalog_filter_recommended_verified',
              _recommendedVerified,
              (v) => _recommendedVerified = v,
            ),
            _toggle(
              'catalog_filter_exclude_mine',
              _excludeMine,
              (v) => _excludeMine = v,
            ),
          ],
        ],
      ],
    );
  }

  /// Chub's "card must have …" switches: five of them, rarely all wanted.
  FilterGroupSection _requireGroup() => FilterGroupSection(
    title: 'catalog_filter_group_require'.tr(),
    collapsible: true,
    rows: [
      _toggle(
        'catalog_filter_require_images',
        _requireImages,
        (v) => _requireImages = v,
      ),
      _toggle(
        'catalog_filter_require_lore',
        _requireLore,
        (v) => _requireLore = v,
      ),
      _toggle(
        'catalog_filter_require_custom_prompt',
        _requireCustomPrompt,
        (v) => _requireCustomPrompt = v,
      ),
      _toggle(
        'catalog_filter_require_example_dialogues',
        _requireExampleDialogues,
        (v) => _requireExampleDialogues = v,
      ),
      _toggle(
        'catalog_filter_require_alternate_greetings',
        _requireAlternateGreetings,
        (v) => _requireAlternateGreetings = v,
      ),
    ],
  );

  /// Exact numbers. A size picked above is in use there, not here.
  FilterGroupSection _advancedGroup() {
    const none = CatalogFilters();
    final sized = _size != null;
    return FilterGroupSection(
      title: 'section_advanced'.tr(),
      collapsible: true,
      rows: [
        FilterRangeSection(
          title: 'catalog_token_range'.tr(),
          minLabel: 'catalog_min'.tr(),
          maxLabel: 'catalog_max'.tr(),
          min: _minTokens,
          max: _maxTokens,
          defaultMin: sized ? _minTokens : none.minTokens,
          defaultMax: sized ? _maxTokens : none.maxTokens,
          onMinChanged: (v) => setState(() => _minTokens = v),
          onMaxChanged: (v) => setState(() => _maxTokens = v),
        ),
        if (_isChub) ...[
          FilterNumberSection(
            title: 'catalog_filter_min_ai_rating'.tr(),
            label: 'catalog_min'.tr(),
            value: _minAiRating,
            onChanged: (v) => setState(() => _minAiRating = v),
          ),
          FilterNumberSection(
            title: 'catalog_filter_min_tags'.tr(),
            label: 'catalog_min'.tr(),
            value: _minTags,
            onChanged: (v) => setState(() => _minTags = v),
          ),
        ],
      ],
    );
  }

  /// Free-text tag search for the active source: JanitorAI's custom-tag
  /// autocomplete, or chub.ai's tag index (the grid only holds the most-used
  /// few hundred of its tags).
  Future<List<String>> Function(String)? get _tagSuggestions {
    if (_isJanitor) return fetchJanitorTagSuggestions;
    if (_isChub) {
      final apiKey = ref.read(chubAccountProvider).apiKey;
      return (q) => fetchChubTagSuggestions(q, apiKey: apiKey);
    }
    return null;
  }

  void _onNsflToggle(bool value) {
    if (!value) {
      // Disabling
      setState(() => _nsfl = false);
      return;
    }
    // chub.ai only serves NSFL to a signed-in account (and the public API
    // silently ignores the flag). Don't flip the switch — send them to log in,
    // then offer the warning again once there is an account behind it.
    if (!ref.read(chubAccountProvider).isLoggedIn) {
      _promptChubLoginForNsfl();
      return;
    }
    _confirmNsfl();
  }

  /// The site-side explanation shown when NSFL is switched on without an
  /// account, with a button into the Chub login sheet.
  void _promptChubLoginForNsfl() {
    GlazeBottomSheet.show<void>(
      context,
      title: 'catalog_filter_nsfl'.tr(),
      bigInfo: BottomSheetBigInfo(
        icon: Icons.lock_outline_rounded,
        description: 'chub_nsfl_login_desc'.tr(),
      ),
      items: [
        BottomSheetItem(
          label: 'chub_nsfl_login_btn'.tr(),
          centered: true,
          onTap: () async {
            Navigator.of(context, rootNavigator: true).pop();
            await showChubLoginSheet(context);
            if (!mounted) return;
            // Signed in via the WebView — carry the toggle through to the
            // warning instead of making them tap NSFL again.
            if (ref.read(chubAccountProvider).isLoggedIn) _confirmNsfl();
          },
        ),
      ],
    );
  }

  /// The destructive-content warning that gates actually turning NSFL on.
  void _confirmNsfl() {
    GlazeBottomSheet.show<void>(
      context,
      title: 'catalog_nsfl_warning_title'.tr(),
      bigInfo: BottomSheetBigInfo(
        icon: Icons.warning_amber_rounded,
        description: 'catalog_nsfl_warning_desc'.tr(),
      ),
      items: [
        BottomSheetItem(
          label: 'catalog_nsfl_btn'.tr(),
          isDestructive: true,
          centered: true,
          onTap: () {
            setState(() => _nsfl = true);
            Navigator.of(context, rootNavigator: true).pop();
          },
        ),
        BottomSheetItem(
          label: 'catalog_nsfl_btn_cancel'.tr(),
          centered: true,
          onTap: () => Navigator.of(context, rootNavigator: true).pop(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return FilterSheet(
      title: 'catalog_filters'.tr(),
      hasBar: true,
      onClear: _filters == _none ? null : () => setState(() => _show(_none)),
      sections: [
        // Timeline's endpoint reads only `nsfw`/`nsfl`; every other control
        // would silently do nothing, so a hint stands in for them.
        if (widget.timelineMode) ...[
          _contentGroup(),
          const FilterCustomSection(child: _TimelineFiltersHint()),
        ] else ...[
          _tagsSection(),
          _contentGroup(),
          if (_blockList != null)
            FilterCustomSection(
              padded: false,
              child: JanitorBlockedContentSection(
                allTags: _allTags,
                blockedTagIds: _blockedTagIds,
                blockedKeywords: _blockedKeywords,
                onToggleTag: _toggleBlockedTag,
                onAddKeyword: _addBlockedKeyword,
                onRemoveKeyword: _removeBlockedKeyword,
                onClear: _clearBlockedContent,
              ),
            ),
          // DataCat's Client API has no token bounds to send, and a control
          // that silently does nothing is worse than none.
          if (catalogSupportsTokenRange(widget.provider))
            FilterChoiceSection(
              title: 'catalog_filter_group_card'.tr(),
              description: 'catalog_filter_size_desc'.tr(),
              options: [
                'catalog_filter_size_short'.tr(),
                'catalog_filter_size_medium'.tr(),
                'catalog_filter_size_long'.tr(),
              ],
              selected: _size,
              onSelect: _setSize,
            ),
          if (_isChub) _requireGroup(),
          if (catalogSupportsTokenRange(widget.provider)) _advancedGroup(),
        ],
      ],
    );
  }

  FilterTagsSection _tagsSection() => FilterTagsSection(
    title: 'catalog_tags'.tr(),
    searchHint: 'catalog_search_tags'.tr(),
    tags: [for (final t in _allTags) FilterTag(id: t.id, name: t.name)],
    loading: _tagsLoading,
    collapsedCount: 16,
    selectedIds: _selectedTagIds,
    selectedNames: _selectedTagNames,
    onToggle: _toggleTag,
    onClear: _clearTags,
    options: [
      // "Any" only means something once there are two.
      if (_isChub &&
          (_inclusiveOr ||
              _selectedTagIds.length + _selectedTagNames.length > 1))
        _toggle(
          'catalog_filter_inclusive_or',
          _inclusiveOr,
          (v) => _inclusiveOr = v,
        ),
    ],
    // JanitorAI: `/hampter/tags` only covers the curated tags searched by id;
    // custom tags are free text (`custom_tags[]`) from the `/tags/suggest`
    // autocomplete. Chub: topics are free text too, and the grid holds only
    // the most-used ones. Either way the raw query can be searched verbatim.
    fetchSuggestions: _tagSuggestions,
    allowCustomTags: _isJanitor || _isChub,
  );
}

/// Explains why the filter sheet is nearly empty while Chub's Timeline feed is
/// selected: the feed's endpoint only reads `nsfw`/`nsfl`.
class _TimelineFiltersHint extends StatelessWidget {
  const _TimelineFiltersHint();

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 16,
          color: context.cs.onSurfaceVariant,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'catalog_chub_timeline_no_filters'.tr(),
            style: TextStyle(
              fontSize: 13,
              color: context.cs.onSurfaceVariant,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}
