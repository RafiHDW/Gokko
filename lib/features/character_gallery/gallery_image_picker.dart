import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/gallery_entry.dart';
import '../../core/utils/platform_paths.dart';
import '../../shared/utils/sized_picture.dart';
import '../../shared/widgets/glaze_spinner.dart';
import 'gallery_provider.dart';
import '../../shared/widgets/glaze_sheet.dart';

Future<GalleryEntry?> showCharacterGalleryImagePicker(
  BuildContext context, {
  required String charId,
}) {
  return showGlazeSheet<GalleryEntry>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    windowChrome: false,
    builder: (_) => _GalleryImagePicker(charId: charId),
  );
}

class _GalleryImagePicker extends ConsumerWidget {
  const _GalleryImagePicker({required this.charId});

  final String charId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gallery = ref.watch(galleryProvider(charId));
    final inWindow = GlazeSheetWindowScope.of(context);
    return SizedBox(
      height: inWindow
          ? double.infinity
          : MediaQuery.sizeOf(context).height * 0.75,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'gallery_picker_title'.tr(),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Expanded(
            child: gallery.when(
              loading: () => const Center(child: GlazeSpinner()),
              error: (error, _) => Center(child: Text(error.toString())),
              data: (entries) {
                if (entries.isEmpty) {
                  return Center(child: Text('gallery_empty'.tr()));
                }
                return GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 6,
                    mainAxisSpacing: 6,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    final path =
                        resolveGlazeFilePath(entry.imagePath) ??
                        entry.imagePath;
                    return InkWell(
                      mouseCursor: SystemMouseCursors.click,
                      onTap: () => Navigator.pop(context, entry),
                      borderRadius: BorderRadius.circular(8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LayoutBuilder(
                          builder: (context, tile) => Image(
                            // Twice the tile, for wide pictures cropped to
                            // fill it.
                            image: sizedPicture(
                              context,
                              path,
                              tile.maxWidth * 2,
                            ),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const ColoredBox(
                              color: Colors.black12,
                              child: Icon(Icons.broken_image_outlined),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
