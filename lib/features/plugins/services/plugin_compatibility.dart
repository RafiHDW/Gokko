import 'dart:convert';

import '../models/plugin_manifest.dart';
import 'plugin_package_reader.dart';

/// Features a plugin may rely on that Glaze does not provide.
enum UnsupportedPluginFeature { tts, images }

final _calls = {
  UnsupportedPluginFeature.tts: RegExp(r'\b(?:tavo|glaze|gokko)\s*\.\s*tts\b'),
  UnsupportedPluginFeature.images: RegExp(
    r'\b(?:tavo\s*\.\s*image|(?:glaze|gokko)\s*\.\s*images)\s*\.\s*generate\b',
  ),
};

/// What in [package] will not work in Glaze: text-to-speech and image
/// generation, by the permission it asks for or by a script that calls them.
Set<UnsupportedPluginFeature> unsupportedPluginFeatures(PluginPackage package) {
  final found = {
    if (package.manifest.hasPermission('tts')) UnsupportedPluginFeature.tts,
    if (package.manifest.hasPermission(PluginPermission.images))
      UnsupportedPluginFeature.images,
  };
  for (final entry in package.files.entries) {
    final name = entry.key.toLowerCase();
    if (!name.endsWith('.js') && !name.endsWith('.html')) continue;
    final source = utf8.decode(entry.value, allowMalformed: true);
    for (final e in _calls.entries) {
      if (e.value.hasMatch(source)) found.add(e.key);
    }
  }
  return found;
}
