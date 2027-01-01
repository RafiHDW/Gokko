import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/character.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/utils/platform_paths.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../catalog/third_party_providers_provider.dart';
import 'onboarding_page.dart';
import 'setup_model_picker.dart' show SetupChoiceTint;

/// Bring a character along, then start chatting with it.
class OnboardingCharacterStep extends ConsumerStatefulWidget {
  const OnboardingCharacterStep({
    super.key,
    required this.onImportFile,
    required this.onImportGallery,
    required this.onImportLink,
    required this.onBrowse,
    required this.onStartChat,
    required this.onSkip,
    required this.busy,
  });

  final VoidCallback onImportFile;

  /// Null where there is no photo gallery to pick from.
  final VoidCallback? onImportGallery;
  final VoidCallback onImportLink;
  final VoidCallback onBrowse;
  final ValueChanged<String> onStartChat;
  final VoidCallback onSkip;
  final bool busy;

  @override
  ConsumerState<OnboardingCharacterStep> createState() =>
      _OnboardingCharacterStepState();
}

class _OnboardingCharacterStepState
    extends ConsumerState<OnboardingCharacterStep> {
  /// Characters that were here before this step opened.
  Set<String>? _before;
  String? _picked;

  @override
  Widget build(BuildContext context) {
    final characters = ref.watch(charactersProvider).value;
    if (characters != null) {
      _before ??= {for (final c in characters) c.id};
    }
    bool isNew(Character c) => !(_before?.contains(c.id) ?? true);
    final newest = [
      for (final c in characters ?? const <Character>[])
        if (!c.hidden) c,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final shown = newest.take(3).toList();
    final chosen =
        shown.where((c) => c.id == _picked).firstOrNull ?? shown.firstOrNull;
    final chevron = Icon(
      Icons.chevron_right_rounded,
      color: context.cs.onSurfaceVariant,
    );

    return OnboardingPage(
      title: 'onboarding_character_title'.tr(),
      description: 'onboarding_character_desc'.tr(),
      icon: Icons.person_add_alt_1_outlined,
      primary: chosen == null
          ? null
          : OnboardingAction(
              label: 'onboarding_btn_start_chat'.tr(),
              icon: Icons.chat_bubble_outline_rounded,
              busy: widget.busy,
              onTap: () => widget.onStartChat(chosen.id),
            ),
      onSkip: widget.busy ? null : widget.onSkip,
      body: QuietMenuGroups(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MenuGroup(
              items: [
                MenuItem(
                  icon: Icons.file_open_outlined,
                  label: 'onboarding_character_file'.tr(),
                  subtitle: 'onboarding_character_file_sub'.tr(),
                  trailing: chevron,
                  onTap: widget.onImportFile,
                ),
                if (widget.onImportGallery case final onImportGallery?)
                  MenuItem(
                    icon: Icons.photo_library_outlined,
                    label: 'import_from_gallery'.tr(),
                    subtitle: 'onboarding_character_gallery_sub'.tr(),
                    trailing: chevron,
                    onTap: onImportGallery,
                  ),
                MenuItem(
                  icon: Icons.link_rounded,
                  label: 'onboarding_character_link'.tr(),
                  subtitle: 'onboarding_character_link_sub'.tr(),
                  trailing: chevron,
                  onTap: widget.onImportLink,
                ),
                if (ref.watch(catalogVisibleProvider))
                  MenuItem(
                    icon: Icons.explore_outlined,
                    label: 'onboarding_character_browse'.tr(),
                    trailing: chevron,
                    onTap: widget.onBrowse,
                  ),
              ],
            ),
            if (shown.isNotEmpty) ...[
              const SizedBox(height: 4),
              MenuGroup(
                items: [
                  for (final character in shown)
                    _CharacterRow(
                      character: character,
                      isNew: isNew(character),
                      selected: character.id == chosen?.id,
                      onTap: () => setState(() => _picked = character.id),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CharacterRow extends StatelessWidget {
  const _CharacterRow({
    required this.character,
    required this.isNew,
    required this.selected,
    required this.onTap,
  });

  final Character character;
  final bool isNew;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SetupChoiceTint(
    selected: selected,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            _Avatar(character: character),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    characterDisplayName(character),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: context.cs.onSurface,
                    ),
                  ),
                  if (isNew)
                    Text(
                      'onboarding_character_added'.tr(),
                      style: TextStyle(
                        fontSize: 12,
                        color: context.cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_rounded, size: 20, color: context.cs.primary),
          ],
        ),
      ),
    ),
  );
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.character});

  final Character character;
  static const double _size = 44;

  @override
  Widget build(BuildContext context) {
    final path = resolveGlazeThumbnailPath(character.avatarPath);
    final initial = ColoredBox(
      color: context.cs.surfaceContainerHighest,
      child: Center(
        child: Text(
          characterDisplayName(
            character,
          ).characters.take(1).toUpperCase().string,
          style: TextStyle(fontSize: 16, color: context.cs.onSurfaceVariant),
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(
        context.glazeUiScale.avatarRadius(_size),
      ),
      child: SizedBox.square(
        dimension: _size,
        child: path == null
            ? initial
            : Image.file(
                File(path),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => initial,
              ),
      ),
    );
  }
}
