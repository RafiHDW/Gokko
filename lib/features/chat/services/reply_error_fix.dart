import 'package:easy_localization/easy_localization.dart';

import '../../../core/models/chat_message.dart';

/// Where a reader goes to fix a reply that failed. The error bubble has a
/// button for it.
enum ReplyErrorFix {
  /// The provider refused the key or the address, or was not there.
  connection('chat_model_edit_connection'),

  /// The provider answered, but this model will not: gone, busy, out of
  /// credit, or nothing to say.
  model('chat_model_change');

  const ReplyErrorFix(this._labelKey);

  final String _labelKey;

  String get label => _labelKey.tr();

  static final _status = RegExp(r'^HTTP (\d{3})\b');

  /// The fix for the failed reply [message] shows. The bubble keeps only the
  /// text `formatError` made, so that is what this reads. Null for a failure
  /// neither would help with.
  static ReplyErrorFix? of(ChatMessage message) {
    if (!message.isError) return null;
    final text = message.content.trim();
    final code = int.tryParse(_status.firstMatch(text)?.group(1) ?? '');
    if (code != null) {
      return switch (code) {
        301 || 302 || 307 || 308 || 401 || 403 || 405 => connection,
        409 || 413 => null,
        _ => model,
      };
    }
    bool says(String key) => text.startsWith(key.tr());
    if (says('error_connection_failed_check_network') ||
        says('error_connection_timed_out') ||
        says('error_ssl_certificate')) {
      return connection;
    }
    if (says('error_reply_blocked') || says('error_empty_reply')) return model;
    return null;
  }
}
