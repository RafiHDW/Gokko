import 'dart:async';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/chat_message.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../chat/chat_provider.dart';
import '../drawing_pictures_provider.dart';
import '../image_gen_settings.dart';
import '../message_pictures.dart';
import '../scene_backgrounds_provider.dart';
import 'image_failure.dart';
import 'picture_drawer.dart';
import 'scene_prompt_writer.dart';

final imageGenServiceProvider = Provider<ImageGenService>(ImageGenService.new);

/// Draws backgrounds and pictures. Everything here runs beside the chat and
/// never holds it up.
class ImageGenService {
  ImageGenService(this._ref);

  final Ref _ref;
  late final _writer = ScenePromptWriter(_ref);

  /// The automatic job of each chat. A newer reply takes the place of an
  /// older one still being drawn.
  final Map<String, CancelToken> _automatic = {};

  /// Messages being drawn because the reader asked.
  final Set<String> _asked = {};

  /// Automatic drawing rests after this many failures in a row, until the
  /// settings change or a picture the reader asks for works. Each try costs a
  /// request to the chat's model.
  static const maxFailures = 3;
  int _failures = 0;
  ImageGenSettings? _failedWith;

  /// Markers drawn in one go. A model that lost count could write a hundred.
  static const maxMarked = 4;

  // ── After a reply ──

  /// Shows the placeholders of the reply that just ended, until
  /// [afterReply] is through with it. Called as the reply is published, so
  /// that they do not blink.
  void expect(ChatSession? session, String messageId) {
    final message = _message(session, messageId);
    final settings = _ref.read(imageGenSettingsProvider).value;
    if (message == null || settings == null) return;
    if (_isResting(settings) || _marked(settings, message).isEmpty) return;
    _ref.read(drawingPicturesProvider.notifier).add(messageId);
  }

  /// Takes the placeholders of [messageId] down again.
  void giveUp(String messageId) {
    if (_ref.mounted) {
      _ref.read(drawingPicturesProvider.notifier).remove(messageId);
    }
  }

  /// Draws what the reply [messageId] marked, and the background when the
  /// scene changed with it.
  Future<void> afterReply(
    String charId,
    ChatSession? session,
    String messageId,
  ) async {
    try {
      final message = _message(session, messageId);
      if (session == null || message == null) return;
      final settings = await _ref.read(imageGenSettingsProvider.future);
      if (_isResting(settings)) return;
      final marked = _marked(settings, message);
      final scene =
          settings.isReady &&
          settings.backgrounds &&
          session.messages.last.id == messageId;
      if (marked.isEmpty && !scene) return;

      _automatic[session.id]?.cancel();
      final token = _automatic[session.id] = CancelToken();
      final job = _Job(settings, charId, session, message, token);
      try {
        if (settings.connection.service.onOwnComputer) {
          // Side by side: the model words the background while it draws.
          await Future.wait([
            if (marked.isNotEmpty) _drawMarked(job, marked),
            if (scene) _drawScene(job),
          ]);
        } else if (!scene || !await _drawScene(job)) {
          await _drawMarked(job, marked);
        }
        _failures = 0;
      } catch (e) {
        if (token.isCancelled) return;
        debugPrint(
          '[image-gen] after reply: '
          '${imageFailureForLog(e, settings.connection)}',
        );
        _failed(settings, e);
      } finally {
        if (identical(_automatic[session.id], token)) {
          _automatic.remove(session.id);
        }
      }
    } finally {
      giveUp(messageId);
    }
  }

  static ChatMessage? _message(ChatSession? session, String messageId) {
    final message = session?.messages
        .where((m) => m.id == messageId)
        .firstOrNull;
    return message == null || message.role == 'user' || message.isError
        ? null
        : message;
  }

  /// What [message] marked for drawing by itself. A service that may charge
  /// for it draws one picture per reply, the background included.
  List<String> _marked(ImageGenSettings settings, ChatMessage message) =>
      settings.isReady && settings.replyPictures
      ? MessagePictures.missing(message)
            .take(settings.connection.service.onOwnComputer ? maxMarked : 1)
            .toList()
      : const [];

  Future<void> _drawMarked(_Job job, List<String> places) async {
    final drawer = _drawer(job);
    for (final place in places) {
      if (job.token.isCancelled) return;
      await _drawInto(
        job,
        drawer,
        MessagePictures.promptOf(place),
        place: place,
      );
    }
  }

  /// Returns whether the scene has changed, and with it the background.
  Future<bool> _drawScene(_Job job) async {
    final sessionId = job.session.id;
    final drawer = _drawer(job);
    // Asked before the model is: with the service off, the request would be
    // paid for nothing.
    await drawer.check();
    final scenes = await _ref.read(sceneBackgroundsProvider.future);
    if (job.token.isCancelled) return false;
    final scene = await _writer.background(
      job.settings,
      job.charId,
      job.session,
      currentScene: scenes[sessionId]?.scene ?? '',
      token: job.token,
    );
    if (scene == null || job.token.isCancelled) return false;
    // It takes the place of what the reply marked.
    if (!job.settings.connection.service.onOwnComputer) giveUp(job.message.id);
    final bytes = await drawer.background(scene);
    if (job.token.isCancelled) return true;
    await _ref
        .read(sceneBackgroundsProvider.notifier)
        .put(sessionId, bytes, scene);
    return true;
  }

  bool _isResting(ImageGenSettings settings) {
    if (!identical(settings, _failedWith)) _failures = 0;
    return _failures >= maxFailures;
  }

  /// Says it once when the trouble starts and once when drawing rests.
  void _failed(ImageGenSettings settings, Object error) {
    _failedWith = settings;
    _failures++;
    if (_failures != 1 && _failures != maxFailures) return;
    GlazeToast.warningWithoutContext(
      (_failures == 1 ? 'images_failed' : 'images_resting').tr(
        namedArgs: {'error': imageFailure(error, settings.connection)},
      ),
      duration: 6000,
    );
  }

  // ── On request ──

  /// Draws a picture for one message, with a toast for how it went.
  ///
  /// [place] is the picture to draw again. Without one, it draws what the
  /// message marked and never got, or else a new picture under it.
  Future<void> drawPicture(
    String charId,
    String messageId, {
    String? place,
  }) async {
    final session = _ref.read(chatProvider(charId)).value?.session;
    final at = session?.messages.indexWhere((m) => m.id == messageId) ?? -1;
    if (session == null || at < 0) return;
    final settings = await _ref.read(imageGenSettingsProvider.future);
    if (!_asked.add(messageId)) return;
    final message = session.messages[at];
    final missing = MessagePictures.missing(message);
    final places = place != null
        ? [if (place != MessagePictures.below) place]
        : settings.connection.service.onOwnComputer
        ? missing
        : missing.take(maxMarked).toList();
    final job = _Job(settings, charId, session, message, CancelToken());
    GlazeToast.showWithoutContext('images_drawing'.tr());
    try {
      if (places.isNotEmpty) {
        _ref.read(drawingPicturesProvider.notifier).add(messageId);
        await _drawMarked(job, places);
      } else {
        final drawer = _drawer(job);
        await drawer.check();
        final prompt = await _writer.picture(
          settings,
          charId,
          session,
          index: at,
          token: job.token,
        );
        await _drawInto(job, drawer, prompt);
      }
      _failures = 0;
    } catch (e) {
      final connection = settings.connection;
      debugPrint(
        '[image-gen] on request: ${imageFailureForLog(e, connection)}',
      );
      GlazeToast.showWithoutContext(
        'images_failed'.tr(namedArgs: {'error': imageFailure(e, connection)}),
        isError: true,
        duration: 6000,
      );
    } finally {
      _asked.remove(messageId);
      giveUp(messageId);
    }
  }

  // ── Shared ──

  PictureDrawer _drawer(_Job job) =>
      PictureDrawer(_ref, job.settings, job.charId, job.token);

  /// Draws one picture and stores it at [place] of the message.
  Future<void> _drawInto(
    _Job job,
    PictureDrawer drawer,
    String prompt, {
    String place = MessagePictures.below,
  }) async {
    final path = await drawer.picture(prompt);
    if (path == null) return;
    await _ref
        .read(chatProvider(job.charId).notifier)
        .changePictures(
          sessionId: job.session.id,
          messageId: job.message.id,
          swipeId: job.message.swipeId,
          content: job.message.content,
          place: place,
          change: (pictures) => pictures.adding((path: path, prompt: prompt)),
        );
  }
}

/// What is being drawn for one message.
class _Job {
  const _Job(
    this.settings,
    this.charId,
    this.session,
    this.message,
    this.token,
  );

  final ImageGenSettings settings;
  final String charId;
  final ChatSession session;
  final ChatMessage message;
  final CancelToken token;
}
