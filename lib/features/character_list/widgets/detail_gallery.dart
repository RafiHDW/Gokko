import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/gallery_entry.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/sheet_view.dart';
import '../../character_gallery/gallery_provider.dart';
import '../../character_gallery/widgets/character_gallery_view.dart';
import 'detail_section.dart';

/// A strip of the character's images. Its header opens all of them, with
/// importing, in a sheet of their own.
class DetailGallery extends ConsumerWidget {
  final String charId;

  /// Catalog previews only: the images of a character that is not stored.
  final List<GalleryEntry>? entries;

  const DetailGallery({super.key, required this.charId, this.entries});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final images = entries ?? ref.watch(galleryProvider(charId)).value;
    // A preview cannot be added to, so without images it has no section.
    if (images == null || (images.isEmpty && entries != null)) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DetailSectionHeader(
          title: 'section_images'.tr(),
          count: images.isEmpty ? null : images.length,
          tapHint: 'character_all_images'.tr(),
          onTap: images.isEmpty ? null : () => _openAll(context),
        ),
        if (images.isEmpty)
          _buildEmpty(context, ref)
        else
          _buildStrip(context, ref, images),
      ],
    );
  }

  Widget _buildStrip(
    BuildContext context,
    WidgetRef ref,
    List<GalleryEntry> images,
  ) {
    return SizedBox(
      height: 144,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        primary: false,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        itemCount: images.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => AspectRatio(
          aspectRatio: 2 / 3,
          child: GalleryTile(
            entry: images[i],
            charId: charId,
            onTap: () => openGalleryViewer(
              context,
              ref,
              charId: charId,
              entries: images,
              initialIndex: i,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context, WidgetRef ref) {
    return QuietMenuGroups(
      child: MenuGroup(
        items: [
          MenuItem(
            icon: Icons.add_photo_alternate_outlined,
            label: 'gallery_add'.tr(),
            subtitle: 'gallery_empty_desc'.tr(),
            onTap: () => addGalleryImage(context, ref, charId),
          ),
        ],
      ),
    );
  }

  void _openAll(BuildContext context) {
    showGlazeSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SheetView(
        title: 'section_images'.tr(),
        showBack: true,
        bodyPadding: EdgeInsets.zero,
        body: Builder(
          builder: (context) => Padding(
            padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
            child: CharacterGalleryView(charId: charId, entries: entries),
          ),
        ),
      ),
    );
  }
}
