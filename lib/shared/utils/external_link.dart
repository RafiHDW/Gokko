import 'package:url_launcher/url_launcher.dart';

/// Whether [uri] may leave the app from content the app did not write: a web
/// page or an email address. Any other scheme can start a program or open a
/// file on the device.
bool isExternalLinkAllowed(Uri uri) => switch (uri.scheme) {
  'http' || 'https' => uri.host.isNotEmpty,
  'mailto' => true,
  _ => false,
};

/// Opens [url] in the browser or the mail app when it is a web or email link
/// and ignores it otherwise. Returns whether it was opened.
///
/// Every link that comes from a card, a message, a plugin or a server goes
/// through here instead of calling `launchUrl` itself.
Future<bool> openExternalLink(String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !isExternalLinkAllowed(uri)) return false;
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}
