import 'dart:async';
import 'dart:typed_data';

import 'catalog_http.dart';

const _wholeDownload = Duration(seconds: 60);

/// Downloads a card's picture. Throws when the site does not answer in time or
/// answers with something that is not a picture, such as an error page.
Future<Uint8List> fetchCatalogAvatar(String url) async {
  final bytes = Uint8List.fromList(
    await catalogGetBytes(url, const {}).timeout(_wholeDownload),
  );
  if (!_looksLikePicture(bytes)) {
    throw const FormatException('The answer is not a picture');
  }
  return bytes;
}

/// No picture format starts with whitespace, `<` or `{`; web pages and error
/// messages do. Listing the formats instead would reject one the device can
/// show and this list does not know.
bool _looksLikePicture(Uint8List bytes) =>
    bytes.isNotEmpty &&
    !const {0x20, 0x0a, 0x0d, 0x3c, 0x7b}.contains(bytes[0]);
