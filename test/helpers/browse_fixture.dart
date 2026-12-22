import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/catalog/catalog_models.dart';
import 'package:glaze_flutter/features/catalog/catalog_provider.dart';
import 'package:glaze_flutter/features/catalog/services/catalog_card_source.dart';
import 'package:glaze_flutter/features/catalog/services/datacat/datacat_cards.dart';
import 'package:glaze_flutter/features/catalog/services/datacat_provider.dart';

import 'character_library_fixture.dart';

/// Every source on, starting on Chub, with the one-time explainer seen.
const browsePrefs = <String, Object>{
  'gz_catalog_provider': 'chub',
  'gz_disabled_third_party_providers': <String>[],
  'catalog_onboarding_shown': true,
};

const _names = [
  'Mirelle of the Glass Harbour',
  'Ilse',
  'Captain Roan Vey',
  'The Cartographer’s Apprentice',
  'Sable',
  'Dr. Oda Lindqvist',
  'Wren & Wick',
  'Tamsin Hollow',
];

/// Set by [cacheCatalogArt]: rows have no picture until there are some.
final _art = <int>{};

/// A made-up row.
CatalogItem catalogItem(int i, {bool nsfw = false}) => CatalogItem(
  id: 'card-$i',
  fullPath: 'saltwick/card-$i',
  name: i < _names.length ? _names[i] : 'Visitor $i',
  creator: i.isEven ? 'saltwick' : 'northquill',
  tokens: 900 + i * 377,
  messageCount: i % 3 == 0 ? 1200 * (i + 1) : 0,
  avatarUrl: _art.contains(i) ? catalogArtUrl(i) : null,
  nsfw: nsfw,
  tags: const ['mystery', 'slow burn'],
);

String catalogArtUrl(int i) => 'https://catalog.test/$i.png';

/// Stands in for the catalog sites: pages and cards come from memory.
class FakeCatalog extends CatalogCardSource {
  List<CatalogItem> items = [for (var i = 0; i < 30; i++) catalogItem(i)];
  int pageSize = 24;
  Object? error;

  /// Set to fail every card, for instance with a login the site asks for.
  Object? cardError;

  /// While set, pages wait for it.
  Completer<void>? gate;

  /// While set, cards wait for it.
  Completer<void>? cardGate;

  /// The source of every page asked for, in order.
  final List<CatalogProvider> fetched = [];
  int _served = 0;

  /// The next page starts over, as a fresh search does.
  void rewind() => _served = 0;

  Future<CatalogSearchResult> fetch(CatalogProvider provider) async {
    fetched.add(provider);
    await gate?.future;
    if (error case final error?) throw error;
    final page = items.skip(_served).take(pageSize).toList();
    _served += page.length;
    return CatalogSearchResult(
      characters: page,
      total: items.length,
      hasMore: _served < items.length,
    );
  }

  /// Whether the source could not hand over the card's picture.
  bool pictureFailed = false;

  Future<DownloadedCharacter> _card(String id) async {
    await cardGate?.future;
    if (cardError case final error?) throw error;
    final item = items.firstWhere((i) => i.id == id || i.fullPath == id);
    return DownloadedCharacter(
      charData: CharacterData(
        name: item.name,
        description: 'Keeps the last lighthouse of the harbour burning.',
        firstMes: 'The lamp is lit. You are late.',
        creator: item.creator ?? '',
        creatorNotes:
            'A harbour city blown from sea glass, and the woman who keeps its '
            'last lighthouse burning. Slow burn, mystery and a great deal of '
            'weather.',
        tags: item.tags,
      ),
      avatarUrl: item.avatarUrl,
      avatarFailed: pictureFailed,
    );
  }

  @override
  Future<DownloadedCharacter> chub(String fullPath, {String? apiKey}) =>
      _card(fullPath);

  @override
  Future<DownloadedCharacter> janny(String id, String? slug) => _card(id);

  @override
  Future<DownloadedCharacter> datacat(
    String id, {
    String? sourceKind,
    required DatacatLeaseProvider obtainLease,
  }) => _card(id);

  @override
  Future<Map<String, dynamic>> janitorMeta(String id) async {
    await _card(id);
    return {'id': id, 'showdefinition': true};
  }

  @override
  Future<ExtractionResult> datacatCopy(
    String url, {
    void Function(String phase)? onPhaseChange,
  }) async => ExtractionResult();
}

/// The app with [catalog] in place of every catalog site. Imports keep their
/// images in a folder of the test's own, never in the app's real data folder.
LibraryFixture browseApp(WidgetTester tester, FakeCatalog catalog) {
  final images = Directory.systemTemp.createTempSync('glaze_browse');
  addTearDown(() => images.deleteSync(recursive: true));
  return LibraryFixture.create(
    tester,
    overrides: [
      catalogProvider.overrideWith(
        (ref) => CatalogNotifier(ref, fetchOverride: catalog.fetch),
      ),
      catalogCardSourceProvider.overrideWithValue(catalog),
      imageStorageProvider.overrideWith(
        (ref) async => ImageStorageService(images.path),
      ),
    ],
  );
}

extension BrowseData on LibraryFixture {
  Future<List<Character>> library() async => (await tester.runAsync(
    () => container.read(characterRepoProvider).getAll(),
  ))!;
}

/// Puts [art] where the image widgets look first, so nothing is downloaded.
Future<void> cacheCatalogArt(Map<int, Uint8List> art) async {
  _art
    ..clear()
    ..addAll(art.keys);
  for (final MapEntry(key: i, value: bytes) in art.entries) {
    final image = await decodeImageFromList(bytes);
    final url = catalogArtUrl(i);
    PaintingBinding.instance.imageCache.putIfAbsent(
      CachedNetworkImageProvider(url),
      () => OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: image)),
      ),
    );
  }
}
