import 'package:easy_localization/easy_localization.dart';

import '../../../core/models/chat_message.dart';

enum ReplyIssueKind {
  /// The request failed after part of the reply had arrived.
  interrupted,

  /// The provider's content filter ended the reply.
  blocked,

  /// The connection closed without the provider saying the reply was done.
  incomplete,
}

/// Why a reply that has text may not be the whole reply.
///
/// Stored per variation in `swipesMeta[i]['replyIssue']`, next to the
/// output-cap flag, so it follows the variation on screen. The message itself
/// is an ordinary one: it is sent to the model, continued and regenerated like
/// any other. A reply with no text at all is an error bubble instead.
class ReplyIssue {
  const ReplyIssue(this.kind, {this.error});

  static const metaKey = 'replyIssue';

  final ReplyIssueKind kind;

  /// The failure as `formatError` words it.
  final String? error;

  Map<String, dynamic> toJson() => {'kind': kind.name, 'error': ?error};

  /// The issue of the variation of [message] on screen.
  static ReplyIssue? of(ChatMessage message) {
    final index = message.swipeId;
    if (index < 0 || index >= message.swipesMeta.length) return null;
    final raw = message.swipesMeta[index][metaKey];
    if (raw is! Map) return null;
    final kind = ReplyIssueKind.values
        .where((kind) => kind.name == raw['kind'])
        .firstOrNull;
    if (kind == null) return null;
    final error = raw['error'];
    return ReplyIssue(kind, error: error is String ? error : null);
  }

  /// One line for the notice under the reply.
  String get label => switch (kind) {
    ReplyIssueKind.interrupted => 'reply_issue_interrupted'.tr(
      namedArgs: {'error': error?.split('\n').first ?? ''},
    ),
    ReplyIssueKind.blocked => 'reply_issue_blocked'.tr(),
    ReplyIssueKind.incomplete => 'reply_issue_incomplete'.tr(),
  };
}
