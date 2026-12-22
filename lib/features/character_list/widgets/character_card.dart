import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/character.dart';
import '../../../core/state/character_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/dust_disintegration.dart';
import '../character_actions.dart';
import '../character_detail_launcher.dart';
import '../character_selection_provider.dart';
import 'character_cover.dart';

/// A character's cover with its name over the art.
///
/// In the library a card stands for a whole variation group: tapping it opens
/// the character, or the group when there are several, and a long press or
/// right-click selects it.
class CharacterCard extends ConsumerStatefulWidget {
  final Character character;

  /// Turns the card into a picker entry: a tap hands the character to this
  /// callback instead of opening it, and there is no menu or selection.
  final ValueChanged<Character>? onPick;

  const CharacterCard({super.key, required this.character, this.onPick});

  @override
  ConsumerState<CharacterCard> createState() => _CharacterCardState();
}

class _CharacterCardState extends ConsumerState<CharacterCard>
    with SingleTickerProviderStateMixin {
  final _boundaryKey = GlobalKey();
  late final AnimationController _dustCtrl;
  DustParticles? _dust;

  Character get character => widget.character;
  bool get _selectable => widget.onPick == null;

  @override
  void initState() {
    super.initState();
    _dustCtrl = AnimationController(
      vsync: this,
      duration: kCharacterDustDuration,
    );
  }

  @override
  void dispose() {
    _dustCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A replaced avatar keeps its path, so the card has to be told.
    ref.watch(avatarVersionProvider);
    // A delete marks all its ids at once, so the covers crumble together.
    ref.listen<bool>(
      characterDisintegrationProvider.select((s) => s.contains(character.id)),
      (_, marked) {
        if (marked) _playDust();
      },
    );

    final dust = _dust;
    if (dust != null) {
      return IgnorePointer(
        child: AnimatedBuilder(
          animation: _dustCtrl,
          builder: (_, _) => CustomPaint(
            painter: DustPainter(dust, _dustCtrl.value),
            child: const SizedBox.expand(),
          ),
        ),
      );
    }

    final selecting =
        _selectable &&
        ref.watch(characterSelectionProvider.select((s) => s.active));
    final selected =
        _selectable &&
        ref.watch(
          characterSelectionProvider.select((s) => s.contains(character.id)),
        );
    final stats = variantGroupStatsOf(ref, characterGroupId(character));
    final variations = stats.count;
    final radius = context.glazeBorderRadius(kCoverRadius);

    return RepaintBoundary(
      key: _boundaryKey,
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(child: _buildArt()),
            if (selected)
              ColoredBox(color: context.cs.primary.withValues(alpha: 0.28)),
            _buildTapTarget(
              context,
              radius: radius,
              selecting: selecting,
              selected: selected,
              variations: variations,
              isFavorite: stats.anyFav,
            ),
            if (variations > 1)
              _corner(left: 4, child: VariationCountBadge(variations)),
            if (selecting)
              _corner(right: 6, child: CoverSelectionCheck(selected: selected))
            else if (stats.anyFav)
              _corner(right: 6, child: const CoverFavoriteMark()),
            if (selected)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: context.cs.primary, width: 3),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildArt() {
    return Stack(
      fit: StackFit.expand,
      children: [
        CharacterCoverImage(character: character),
        const Align(
          alignment: Alignment.bottomCenter,
          child: FractionallySizedBox(
            widthFactor: 1,
            heightFactor: 0.4,
            child: CoverTitleFade(),
          ),
        ),
        Positioned(
          left: 8,
          right: 8,
          bottom: 8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [CoverTitle(characterDisplayName(character))],
          ),
        ),
      ],
    );
  }

  /// The whole cover: ripple, hover, keyboard focus and what a screen reader
  /// says. The marks over it repeat part of that label, so they stay silent.
  Widget _buildTapTarget(
    BuildContext context, {
    required BorderRadius radius,
    required bool selecting,
    required bool selected,
    required int variations,
    required bool isFavorite,
  }) {
    final onMenu = _selectable ? _toggleSelected : null;
    return Semantics(
      button: true,
      selected: selecting ? selected : null,
      label: [
        characterDisplayName(character),
        if (variations > 1) 'variations_count'.plural(variations),
        if (isFavorite) 'folder_favorites'.tr(),
      ].join(', '),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          borderRadius: radius,
          hoverColor: context.cs.onSurface.withValues(alpha: 0.08),
          focusColor: context.cs.primary.withValues(alpha: 0.35),
          onTap: selecting ? _toggleSelected : _open,
          onLongPress: onMenu,
          onSecondaryTap: onMenu,
        ),
      ),
    );
  }

  Widget _corner({double? left, double? right, required Widget child}) =>
      Positioned(
        top: left ?? right,
        left: left,
        right: right,
        child: ExcludeSemantics(child: IgnorePointer(child: child)),
      );

  void _toggleSelected() =>
      ref.read(characterSelectionProvider.notifier).toggle(character.id);

  /// A group asks which variation first; a single character opens directly.
  void _open() {
    final onPick = widget.onPick;
    if (onPick != null) {
      onPick(character);
      return;
    }
    final groupId = characterGroupId(character);
    final count =
        ref.read(variantGroupStatsProvider).value?[groupId]?.count ?? 1;
    if (count > 1) {
      openCharacterVariations(
        context,
        groupId: groupId,
        sourceId: character.id,
      );
      return;
    }
    openCharacterDetail(context, character.id);
  }

  Future<void> _playDust() async {
    if (_dust != null) return;
    final data = await DustParticles.capture(_boundaryKey);
    if (!mounted || data == null) return;
    setState(() => _dust = data);
    await _dustCtrl.forward(from: 0);
  }
}
