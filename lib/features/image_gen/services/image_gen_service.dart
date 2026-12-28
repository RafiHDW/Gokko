import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/chat_message.dart';
import '../../../core/state/db_provider.dart';
import '../../../core/utils/error_format.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../chat/chat_provider.dart';
import '../drawing_pictures_provider.dart';
import '../image_gen_settings.dart';
import '../message_pictures.dart';
import '../scene_backgrounds_provider.dart';
import 'scene_prompt_writer.dart';
import 'swarm_client.dart';

final swarmClientProvider = Provider<SwarmClient>((ref) => SwarmClient());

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

  /// Markers drawn by themselves in one reply. A model that lost count could
  /// write a hundred.
  static const maxMarked = 4;

  static const _pictureSide = 1024;
  static const _sceneLong = 1216;
  static const _sceneShort = 832;
  static const _sceneTags = 'scenery, no humans';
  static const _sceneNegative = 'people, 1girl, 1boy, character, text, logo';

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
      try {
        // Side by side: the model words the background while SwarmUI draws.
        await Future.wait([
          if (marked.isNotEmpty)
            _drawMarked(settings, charId, session.id, message, marked, token),
          if (scene) _drawScene(settings, charId, session, token),
        ]);
        _failures = 0;
      } catch (e) {
        if (token.isCancelled) return;
        debugPrint('[image-gen] after reply: $e');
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

  /// What [message] marked for drawing by itself.
  List<String> _marked(ImageGenSettings settings, ChatMessage message) =>
      settings.isReady && settings.replyPictures
      ? MessagePictures.missing(message).take(maxMarked).toList()
      : const [];

  Future<void> _drawMarked(
    ImageGenSettings settings,
    String charId,
    String sessionId,
    ChatMessage message,
    List<String> places,
    CancelToken token,
  ) async {
    final swarm = await _ref.read(swarmClientProvider).openSession(settings);
    for (final place in places) {
      if (token.isCancelled) return;
      await _drawInto(
        settings,
        charId,
        sessionId,
        message,
        swarm: swarm,
        prompt: MessagePictures.promptOf(place),
        place: place,
        token: token,
      );
    }
  }

  Future<void> _drawScene(
    ImageGenSettings settings,
    String charId,
    ChatSession session,
    CancelToken token,
  ) async {
    final client = _ref.read(swarmClientProvider);
    // Asked before the model is: with SwarmUI off, the request would be paid
    // for nothing.
    final swarm = await client.openSession(settings);
    final scenes = await _ref.read(sceneBackgroundsProvider.future);
    if (token.isCancelled) return;
    final scene = await _writer.background(
      settings,
      charId,
      session,
      currentScene: scenes[session.id]?.scene ?? '',
      token: token,
    );
    if (scene == null || token.isCancelled) return;
    final portrait = Platform.isAndroid || Platform.isIOS;
    final bytes = await client.draw(
      settings,
      session: swarm,
      prompt: _joined([settings.style, scene, _sceneTags]),
      negativePrompt: _joined([settings.negativePrompt, _sceneNegative]),
      width: portrait ? _sceneShort : _sceneLong,
      height: portrait ? _sceneLong : _sceneShort,
      cancelToken: token,
    );
    if (token.isCancelled) return;
    await _ref
        .read(sceneBackgroundsProvider.notifier)
        .put(session.id, bytes, scene);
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
        namedArgs: {'error': reason(error)},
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
    if (session == null || at < 0 || !_asked.add(messageId)) return;
    final message = session.messages[at];
    final places = place == null
        ? MessagePictures.missing(message)
        : [if (place != MessagePictures.below) place];
    GlazeToast.showWithoutContext('images_drawing'.tr());
    try {
      final settings = await _ref.read(imageGenSettingsProvider.future);
      final token = CancelToken();
      if (places.isNotEmpty) {
        _ref.read(drawingPicturesProvider.notifier).add(messageId);
        await _drawMarked(settings, charId, session.id, message, places, token);
      } else {
        final swarm = await _ref
            .read(swarmClientProvider)
            .openSession(settings);
        final prompt = await _writer.picture(
          settings,
          charId,
          session,
          index: at,
          token: token,
        );
        await _drawInto(
          settings,
          charId,
          session.id,
          message,
          swarm: swarm,
          prompt: prompt,
          token: token,
        );
      }
      _failures = 0;
    } catch (e) {
      debugPrint('[image-gen] on request: $e');
      GlazeToast.showWithoutContext(
        'images_failed'.tr(namedArgs: {'error': reason(e)}),
        isError: true,
        duration: 6000,
      );
    } finally {
      _asked.remove(messageId);
      giveUp(messageId);
    }
  }

  // ── Shared ──

  /// Draws one picture and stores it at [place] of [message].
  Future<void> _drawInto(
    ImageGenSettings settings,
    String charId,
    String sessionId,
    ChatMessage message, {
    required String swarm,
    required String prompt,
    required CancelToken token,
    String place = MessagePictures.below,
  }) async {
    final bytes = await _ref
        .read(swarmClientProvider)
        .draw(
          settings,
          session: swarm,
          prompt: _joined([settings.style, prompt]),
          negativePrompt: settings.negativePrompt.trim(),
          width: _pictureSide,
          height: _pictureSide,
          cancelToken: token,
        );
    if (token.isCancelled) return;
    final path = await _save(bytes);
    await _ref
        .read(chatProvider(charId).notifier)
        .changePictures(
          sessionId: sessionId,
          messageId: message.id,
          swipeId: message.swipeId,
          content: message.content,
          place: place,
          change: (pictures) => pictures.adding((path: path, prompt: prompt)),
        );
  }

  Future<String> _save(Uint8List bytes) async {
    final images = await _ref.read(imageStorageProvider.future);
    final name = 'drawn_${DateTime.now().microsecondsSinceEpoch}';
    await images.saveBytes(bytes, 'generated', name, 'png');
    return 'generated/$name.png';
  }

  static String _joined(List<String> parts) => [
    for (final part in parts)
      if (part.trim().isNotEmpty) part.trim(),
  ].join(', ');

  /// What went wrong, in one line for a toast.
  static String reason(Object error) => switch (error) {
    DioException(
      type: DioExceptionType.connectionError ||
          DioExceptionType.connectionTimeout,
    ) =>
      'images_unreachable'.tr(),
    FormatException(:final message) => message,
    _ => formatError(error).split('\n').first,
  };
}
