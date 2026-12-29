import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/glossary/glossary_models.dart';
import '../../core/glossary/glossary_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/ui_scale.dart';
import '../../shared/utils/external_link.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/sheet_view.dart';
import '../../shared/widgets/menu_group.dart';
import '../settings/app_settings_provider.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/shell/desktop/sidebar_sheet_provider.dart';

/// Bottom-sheet glossary viewer — port of `GlossarySheet.vue`.
///
/// Three-step navigation: categories → terms list → article.
/// When opened with [initialTerm], jumps straight to that article.
class GlossarySheet extends ConsumerStatefulWidget {
  final String? initialTerm;
  final bool startExpanded;

  /// Closes the glossary when it is hosted outside a route — the desktop
  /// glossary window, whose title bar has the close button. Stepping back out
  /// of the top level calls this instead of popping a route that is not the
  /// glossary's.
  final VoidCallback? onDismiss;

  const GlossarySheet({
    super.key,
    this.initialTerm,
    this.startExpanded = false,
    this.onDismiss,
  });

  /// Convenience launcher used by `HelpTip` and menu entries.
  static Future<void> show(
    BuildContext context, {
    String? initialTerm,
    bool startExpanded = false,
  }) {
    return showGlazeSheet<void>(
      context: context,
      windowDialog: true,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (_) =>
          GlossarySheet(initialTerm: initialTerm, startExpanded: startExpanded),
    );
  }

  @override
  ConsumerState<GlossarySheet> createState() => _GlossarySheetState();
}

enum _View { categories, terms, article }

class _NavFrame {
  final _View view;
  final GlossaryCategory? cat;
  final GlossaryTerm? term;
  const _NavFrame(this.view, this.cat, this.term);
}

class _GlossarySheetState extends ConsumerState<GlossarySheet> {
  _View _view = _View.categories;
  GlossaryCategory? _cat;
  GlossaryTerm? _term;
  String _query = '';
  bool _forward = true;
  final _stack = <_NavFrame>[];
  late bool _openedViaHelptip = widget.initialTerm != null;

  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _selectCategory(GlossaryCategory c) {
    setState(() {
      _forward = true;
      _stack.clear();
      _cat = c;
      _view = _View.terms;
    });
  }

  void _selectTerm(GlossaryTerm t, List<GlossaryCategory> all) {
    setState(() {
      _forward = true;
      _stack.add(_NavFrame(_view, _cat, _term));
      _cat = all.firstWhere(
        (c) => c.terms.any((tt) => tt.id == t.id),
        orElse: () => _cat ?? all.first,
      );
      _term = t;
      _view = _View.article;
    });
  }

  void _goToChip(String termId, List<GlossaryCategory> all) {
    final term = _findTerm(all, termId);
    if (term == null) return;
    setState(() {
      _forward = true;
      _stack.add(_NavFrame(_view, _cat, _term));
      _cat = all.firstWhere(
        (c) => c.terms.any((tt) => tt.id == termId),
        orElse: () => _cat ?? all.first,
      );
      _term = term;
      _view = _View.article;
    });
  }

  GlossaryTerm? _findTerm(List<GlossaryCategory> all, String id) {
    for (final c in all) {
      for (final t in c.terms) {
        if (t.id == id) return t;
      }
    }
    return null;
  }

  void _dismiss() {
    final onDismiss = widget.onDismiss;
    if (onDismiss != null) {
      onDismiss();
      return;
    }
    // A pop, not maybePop(): when presented as a fullscreen route the host
    // SheetView wraps us in a PopScope with canPop:false, so maybePop()
    // re-invokes this same handler and spins an unbounded microtask loop
    // (hard UI freeze). In a desktop sidebar panel it closes the panel.
    closeSheet(context);
  }

  void _goBack() {
    if (_stack.isNotEmpty) {
      final prev = _stack.removeLast();
      setState(() {
        _forward = false;
        _view = prev.view;
        _cat = prev.cat;
        _term = prev.term;
      });
      return;
    }
    if (_openedViaHelptip || _view == _View.categories) {
      _dismiss();
      return;
    }
    setState(() {
      _forward = false;
      if (_view == _View.article) {
        _term = null;
        _view = _View.terms;
      } else if (_view == _View.terms) {
        _cat = null;
        _view = _View.categories;
      }
    });
  }

  static const Map<String, IconData> _categoryIcons = {
    'basics': Icons.layers_outlined,
    'characters': Icons.group_outlined,
    'chat': Icons.chat_bubble_outline,
    'presets': Icons.tune_rounded,
    'memory': Icons.psychology_outlined,
    'lorebooks': Icons.menu_book_outlined,
    'extraction': Icons.travel_explore_rounded,
    'regex': Icons.code_rounded,
    'interface': Icons.edit_outlined,
    'faq': Icons.help_outline_rounded,
    'advanced': Icons.public_outlined,
  };

  IconData _iconFor(String id) =>
      _categoryIcons[id] ?? _categoryIcons['advanced']!;

  // ── Build ──────────────────────────────────────────────────────────────

  String _title() {
    if (_view == _View.terms && _cat != null) return _cat!.label;
    if (_view == _View.article && _term != null) return _term!.name;
    return _safeTr('menu_glossary', fallback: 'Glossary');
  }

  String _safeTr(String key, {required String fallback}) {
    try {
      final translated = key.tr();
      if (translated == key) return fallback;
      return translated;
    } catch (_) {
      return fallback;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(appSettingsProvider).value?.language ?? 'en';
    final asyncCats = ref.watch(glossaryProvider(lang));

    return asyncCats.when(
      loading: () => SheetView(
        title: _safeTr('menu_glossary', fallback: 'Glossary'),
        body: const Center(child: GlazeSpinner()),
      ),
      error: (e, _) => SheetView(
        title: _safeTr('menu_glossary', fallback: 'Glossary'),
        body: Center(child: Text('${'title_error'.tr()}: $e')),
      ),
      data: (categories) {
        // If first build & we want to land on a specific term, resolve it.
        if (widget.initialTerm != null &&
            _view == _View.categories &&
            _term == null) {
          final t = _findTerm(categories, widget.initialTerm!);
          if (t != null) {
            _term = t;
            _cat = categories.firstWhere(
              (c) => c.terms.any((tt) => tt.id == widget.initialTerm),
              orElse: () => categories.first,
            );
            _view = _View.article;
            _openedViaHelptip = true;
          }
        }

        final bool showSearch = _view == _View.categories;

        return SheetView(
          title: _title(),
          showBack:
              _view != _View.categories ||
              (widget.onDismiss == null &&
                  ModalRoute.of(context) is! ModalBottomSheetRoute),
          // A back gesture steps out of the terms list or the article one level
          // at a time, the way the header's back button does, instead of
          // dismissing the whole sheet from underneath the reader.
          canPop: _view == _View.categories,
          onBack: _goBack,
          startExpanded: widget.startExpanded,
          headerBottom: showSearch ? _buildSearchBar(context) : null,
          body: Builder(
            builder: (innerContext) {
              final mediaPad = EdgeInsets.only(
                top: MediaQuery.paddingOf(innerContext).top,
                bottom: MediaQuery.paddingOf(innerContext).bottom,
              );
              return AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) {
                  final offsetTween = Tween<Offset>(
                    begin: Offset(_forward ? 0.08 : -0.08, 0),
                    end: Offset.zero,
                  );
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: offsetTween.animate(anim),
                      child: child,
                    ),
                  );
                },
                child: _buildContent(innerContext, categories, mediaPad),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    return TextField(
      controller: _searchCtrl,
      onChanged: (v) => setState(() => _query = v),
      style: TextStyle(color: context.cs.onSurface, fontSize: 14),
      decoration: InputDecoration(
        hintText: _safeTr('search', fallback: 'Search...'),
        hintStyle: TextStyle(color: context.cs.onSurfaceVariant),
        prefixIcon: Icon(
          Icons.search,
          size: 18,
          color: context.cs.onSurfaceVariant,
        ),
        suffixIcon: _query.trim().isEmpty
            ? null
            : IconButton(
                icon: Icon(
                  Icons.close,
                  size: 16,
                  color: context.cs.onSurfaceVariant,
                ),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _query = '');
                },
              ),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        filled: true,
        fillColor: context.cs.surfaceContainerLow,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    List<GlossaryCategory> cats,
    EdgeInsets mediaPad,
  ) {
    switch (_view) {
      case _View.categories:
        return KeyedSubtree(
          key: const ValueKey('cats'),
          child: _query.trim().isEmpty
              ? _buildCategories(context, cats, mediaPad)
              : _buildSearchResults(context, cats, mediaPad),
        );
      case _View.terms:
        return KeyedSubtree(
          key: ValueKey('terms-${_cat?.id}'),
          child: _buildTermsList(context, cats, mediaPad),
        );
      case _View.article:
        return KeyedSubtree(
          key: ValueKey('article-${_term?.id}'),
          child: _buildArticle(context, cats, mediaPad),
        );
    }
  }

  Widget _buildCategories(
    BuildContext context,
    List<GlossaryCategory> cats,
    EdgeInsets mediaPad,
  ) => _rows(mediaPad, [
    for (final c in cats)
      MenuItem(
        icon: _iconFor(c.id),
        label: c.label,
        subtitle: 'glossary_terms'.plural(c.terms.length),
        onTap: () => _selectCategory(c),
      ),
  ]);

  /// The rows of one page, as one quiet block.
  Widget _rows(EdgeInsets mediaPad, List<Widget> rows) => QuietMenuGroups(
    child: ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 24).add(mediaPad),
      children: [MenuGroup(items: rows)],
    ),
  );

  Widget _buildSearchResults(
    BuildContext context,
    List<GlossaryCategory> cats,
    EdgeInsets mediaPad,
  ) {
    final q = _query.trim().toLowerCase();
    // Name and alias hits precede mentions buried inside an article.
    final names = <(GlossaryTerm, String)>[];
    final mentions = <(GlossaryTerm, String)>[];
    final exact = <(GlossaryTerm, String)>[];
    for (final c in cats) {
      for (final t in c.terms) {
        final labels = [
          t.name.toLowerCase(),
          if (t.alt != null) t.alt!.toLowerCase(),
        ];
        if (labels.contains(q)) {
          exact.add((t, c.label));
        } else if (labels.any((s) => s.contains(q))) {
          names.add((t, c.label));
        } else if (c.label.toLowerCase().contains(q) ||
            t.desc.toLowerCase().contains(q)) {
          mentions.add((t, c.label));
        }
      }
    }
    final results = [...exact, ...names, ...mentions];
    if (results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 40, 20, 40).add(mediaPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off,
              size: 32,
              color: context.cs.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text(
              _safeTr('no_results', fallback: 'No results'),
              style: TextStyle(
                fontSize: 14,
                color: context.cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    return _rows(mediaPad, [
      for (final (term, catLabel) in results)
        MenuItem(
          label: term.name,
          subtitle: term.alt != null ? '$catLabel · ${term.alt}' : catLabel,
          onTap: () => _selectTerm(term, cats),
        ),
    ]);
  }

  Widget _buildTermsList(
    BuildContext context,
    List<GlossaryCategory> cats,
    EdgeInsets mediaPad,
  ) => _rows(mediaPad, [
    for (final t in _cat?.terms ?? const <GlossaryTerm>[])
      MenuItem(
        label: t.name,
        subtitle: t.alt,
        onTap: () => _selectTerm(t, cats),
      ),
  ]);

  /// The header already names the term, so the page starts with its other name.
  Widget _buildArticle(
    BuildContext context,
    List<GlossaryCategory> cats,
    EdgeInsets mediaPad,
  ) {
    final term = _term;
    if (term == null) return const SizedBox.shrink();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32).add(mediaPad),
      children: [
        if (term.alt case final alt?) ...[
          Text(
            alt,
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: context.cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
        ],
        _RichDescription(
          desc: term.desc,
          categories: cats,
          onChipTap: (id) => _goToChip(id, cats),
        ),
      ],
    );
  }
}

// ── Description renderer ────────────────────────────────────────────────

class _RichDescription extends StatelessWidget {
  final String desc;
  final List<GlossaryCategory> categories;
  final ValueChanged<String> onChipTap;

  const _RichDescription({
    required this.desc,
    required this.categories,
    required this.onChipTap,
  });

  static final _re = RegExp(
    r'\[\[([^\]|]+)(?:\|([^\]]*))?\]\]|\[([^\]]+)\]\((https?:\/\/[^)]+)\)|\[icon:([^\]]+)\]',
  );

  static const Map<String, IconData> _inlineIcons = {
    'triggered-items': Icons.layers_outlined,
  };

  GlossaryTerm? _lookup(String id) {
    for (final c in categories) {
      for (final t in c.terms) {
        if (t.id == id) return t;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    int lastEnd = 0;

    final baseStyle = TextStyle(
      fontSize: 15,
      height: 1.7,
      color: context.cs.onSurface.withValues(alpha: 0.9),
    );

    for (final m in _re.allMatches(desc)) {
      if (m.start > lastEnd) {
        spans.add(TextSpan(text: desc.substring(lastEnd, m.start)));
      }
      if (m.group(5) != null) {
        // inline icon
        final id = m.group(5)!;
        final icon = _inlineIcons[id] ?? Icons.layers_outlined;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Icon(icon, size: 15, color: context.cs.onSurfaceVariant),
            ),
          ),
        );
      } else if (m.group(4) != null) {
        // external link
        final label = m.group(3)!;
        final url = m.group(4)!;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _LinkChip(
              label: label,
              external: true,
              onTap: () => openExternalLink(url),
            ),
          ),
        );
      } else {
        // term chip
        final termId = m.group(1)!;
        final display = m.group(2);
        final ref = _lookup(termId);
        final label = display ?? ref?.name ?? termId;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _LinkChip(label: label, onTap: () => onChipTap(termId)),
          ),
        );
      }
      lastEnd = m.end;
    }
    if (lastEnd < desc.length) {
      spans.add(TextSpan(text: desc.substring(lastEnd)));
    }

    return Text.rich(TextSpan(style: baseStyle, children: spans));
  }
}

/// Another term, or a page on the web, inside an article.
class _LinkChip extends StatelessWidget {
  final String label;
  final bool external;
  final VoidCallback onTap;

  const _LinkChip({
    required this.label,
    required this.onTap,
    this.external = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = context.cs.primary;
    return Semantics(
      button: !external,
      link: external,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: context.glazeBorderRadius(6),
            ),
            child: Text.rich(
              TextSpan(
                text: label,
                children: [
                  if (external)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 4),
                        child: Icon(
                          Icons.open_in_new_rounded,
                          size: 13,
                          color: color,
                        ),
                      ),
                    ),
                ],
              ),
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 1.5,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
