/// The tabs of Setup, named in its address.
enum SetupSection {
  presets('tab_presets'),
  api('tab_api'),
  agents('studio_agents');

  const SetupSection(this.labelKey);
  final String labelKey;

  /// `section=models` is the retired Models tab; its model picker lives in API.
  static SetupSection fromUri(Uri uri) {
    final name = uri.queryParameters['section'];
    if (name == 'models') return api;
    return values.asNameMap()[name] ?? presets;
  }

  String location([Uri? source]) => (source ?? Uri())
      .replace(
        path: '/setup',
        queryParameters: {...?source?.queryParametersAll, 'section': name},
      )
      .toString();
}
