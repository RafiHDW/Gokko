import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/state/character_provider.dart';
import '../../../core/utils/image_src.dart';
import '../../../core/utils/platform_paths.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/utils/avatar_image.dart';

/// Whose picture floats over the chat.
enum PortraitOwner { character, persona }

/// The one of the two whose avatar the page reported as [src], or null for any
/// other picture.
PortraitOwner? portraitOwnerOf(
  String src, {
  required String? characterPath,
  required String? personaPath,
}) {
  String? key(String? path) {
    final resolved = resolveGlazeFilePath(path);
    if (resolved == null || resolved.isEmpty) return null;
    return p.canonicalize(resolved).toLowerCase();
  }

  final tapped = key(
    glazeFilePathFromLoopbackUrl(src) ?? imageSrcToFilePath(src),
  );
  if (tapped == null) return null;
  if (tapped == key(characterPath)) return PortraitOwner.character;
  if (tapped == key(personaPath)) return PortraitOwner.persona;
  return null;
}

/// Which portraits are open, which lies on top, and where each was put.
class FloatingPortraitsController extends ChangeNotifier {
  /// From the lowest to the topmost.
  final List<PortraitOwner> _open = [];
  final Map<PortraitOwner, _Place> _places = {
    for (final owner in PortraitOwner.values) owner: _Place(),
  };

  bool isOpen(PortraitOwner owner) => _open.contains(owner);

  void toggle(PortraitOwner owner) {
    if (!_open.remove(owner)) _open.add(owner);
    notifyListeners();
  }

  void closeAll() {
    if (_open.isEmpty) return;
    _open.clear();
    notifyListeners();
  }

  void close(PortraitOwner owner) {
    if (_open.remove(owner)) notifyListeners();
  }

  void _raise(PortraitOwner owner) {
    if (_open.lastOrNull == owner || !_open.remove(owner)) return;
    _open.add(owner);
    notifyListeners();
  }

  @override
  void dispose() {
    for (final place in _places.values) {
      place.wanted.dispose();
    }
    super.dispose();
  }
}

class _Place {
  /// Where it was dragged to, or null while it stands where it opened. May lie
  /// outside the room there is; what is drawn never does.
  final wanted = ValueNotifier<Offset?>(null);
  Offset shown = Offset.zero;
}

/// The character's and the user's picture in small windows over the chat, both
/// at once, so a story can be read with the two of them in view. A tap on an
/// avatar in the chat opens and closes its window; it can be dragged anywhere
/// in the box this widget fills, and a tap on it shows the picture full screen.
class FloatingPortraits extends ConsumerWidget {
  const FloatingPortraits({
    super.key,
    required this.controller,
    required this.characterName,
    required this.characterPath,
    required this.personaName,
    required this.personaPath,
    required this.onView,
  });

  final FloatingPortraitsController controller;
  final String? characterName, characterPath, personaName, personaPath;
  final ValueChanged<PortraitOwner> onView;

  static const double _wide = 240, _narrow = 168, _gap = 8;

  /// Less height than this is no room for a picture, as with a keyboard up on
  /// a phone held sideways.
  static const double _minHeight = 96;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A replaced picture keeps its path.
    ref.watch(avatarVersionProvider);
    return LayoutBuilder(
      builder: (context, room) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final width = math.min(
            room.maxWidth >= 720 ? _wide : _narrow,
            (room.maxWidth - _gap) / 2,
          );
          final order = [
            ...PortraitOwner.values.where((o) => !controller.isOpen(o)),
            ...controller._open,
          ];
          return Stack(
            children: [
              for (final owner in order)
                Positioned.fill(
                  key: ValueKey(owner),
                  child: _window(
                    context,
                    owner,
                    width: width,
                    fits: room.maxHeight >= _minHeight,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _window(
    BuildContext context,
    PortraitOwner owner, {
    required double width,
    required bool fits,
  }) {
    final isCharacter = owner == PortraitOwner.character;
    final path = isCharacter ? characterPath : personaPath;
    final place = controller._places[owner]!;
    final open = fits && controller.isOpen(owner) && (path ?? '').isNotEmpty;
    final still = MediaQuery.disableAnimationsOf(context);
    return CustomSingleChildLayout(
      delegate: _PlaceLayout(place, width: width, atEnd: !isCharacter),
      child: AnimatedSwitcher(
        duration: still ? Duration.zero : const Duration(milliseconds: 180),
        reverseDuration: still
            ? Duration.zero
            : const Duration(milliseconds: 120),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeOutCubic.flipped,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: .94, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: !open
            ? const SizedBox.shrink()
            : GestureDetector(
                key: const ValueKey('open'),
                onPanStart: (_) {
                  place.wanted.value = place.shown;
                  controller._raise(owner);
                },
                onPanUpdate: (drag) =>
                    place.wanted.value = place.wanted.value! + drag.delta,
                onPanEnd: (_) => place.wanted.value = place.shown,
                child: _PortraitCard(
                  name: (isCharacter ? characterName : personaName) ?? '',
                  path: path!,
                  width: width,
                  onView: () => onView(owner),
                  onClose: () => controller.close(owner),
                ),
              ),
      ),
    );
  }
}

/// Puts a window where it was dragged to, always whole inside the box.
class _PlaceLayout extends SingleChildLayoutDelegate {
  _PlaceLayout(this.place, {required this.width, required this.atEnd})
    : super(relayout: place.wanted);

  final _Place place;
  final double width;

  /// Opens on the right, like the user's messages in a chat with bubbles.
  final bool atEnd;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: math.min(constraints.maxHeight, width * 1.6),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final right = math.max(0.0, size.width - childSize.width);
    final bottom = math.max(0.0, size.height - childSize.height);
    final wanted = place.wanted.value ?? Offset(atEnd ? right : 0, 0);
    return place.shown = Offset(
      wanted.dx.clamp(0, right),
      wanted.dy.clamp(0, bottom),
    );
  }

  @override
  bool shouldRelayout(_PlaceLayout old) =>
      old.width != width || old.atEnd != atEnd || old.place != place;
}

class _PortraitCard extends StatelessWidget {
  const _PortraitCard({
    required this.name,
    required this.path,
    required this.width,
    required this.onView,
    required this.onClose,
  });

  final String name;
  final String path;
  final double width;
  final VoidCallback onView, onClose;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final radius = context.glazeBorderRadius(kGlazeCardRadius);
    // Keeps the window's size while the picture loads, or when it cannot.
    Widget blank([Widget? child]) => SizedBox(
      width: width,
      height: width * 1.5,
      child: ColoredBox(color: cs.surfaceContainerHighest, child: child),
    );
    final image = glazeAvatarImage(path);
    final broken = blank(
      Icon(
        Icons.broken_image_outlined,
        size: 32,
        color: cs.onSurfaceVariant,
        semanticLabel: 'image_viewer_load_failed'.tr(),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: .35),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        // Keeps a dark picture apart from a black page.
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: cs.outlineVariant),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            children: [
              if (image == null)
                broken
              else
                Image(
                  image: image,
                  width: width,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  gaplessPlayback: true,
                  frameBuilder: (_, child, frame, _) =>
                      frame == null ? blank() : child,
                  errorBuilder: (_, _, _) => broken,
                ),
              Positioned.fill(
                child: Semantics(
                  container: true,
                  button: true,
                  label: '$name, ${'character_view_cover'.tr()}',
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: radius,
                      focusColor: cs.primary.withValues(alpha: .4),
                      onTap: onView,
                    ),
                  ),
                ),
              ),
              PositionedDirectional(
                top: 0,
                end: 0,
                child: IconButton(
                  tooltip: 'btn_close'.tr(),
                  onPressed: onClose,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  // White on its own dark disc, like the full-screen viewer:
                  // it lies on a picture of any colour.
                  icon: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .55),
                      shape: BoxShape.circle,
                    ),
                    child: const SizedBox.square(
                      dimension: 28,
                      child: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
