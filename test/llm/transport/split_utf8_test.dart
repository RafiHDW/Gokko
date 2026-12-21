import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/transport/anthropic_chat_transport.dart';
import 'package:glaze_flutter/core/llm/transport/chat_transport.dart';
import 'package:glaze_flutter/core/llm/transport/chat_transport_request.dart';
import 'package:glaze_flutter/core/llm/transport/gemini_chat_transport.dart';
import 'package:glaze_flutter/core/llm/transport/openai_responses_transport.dart';

/// Sends the body one byte at a time, so every character longer than a byte is
/// split between chunks.
class _ByteByByteAdapter implements HttpClientAdapter {
  _ByteByByteAdapter(this.body);

  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody(
    Stream.fromIterable([
      for (final byte in utf8.encode(body)) Uint8List.fromList([byte]),
    ]),
    200,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream'],
    },
  );

  @override
  void close({bool force = false}) {}
}

const _reply = 'Привет — “wait” 🙂';

void main() {
  final transports = <String, (ChatTransport Function(Dio), String)>{
    'Claude': (
      (dio) => AnthropicChatTransport(dio: dio),
      'data: {"type":"content_block_delta","delta":'
          '{"type":"text_delta","text":"$_reply"}}\n'
          'data: {"type":"message_stop"}\n\n',
    ),
    'Gemini': (
      (dio) => GeminiChatTransport(dio: dio),
      'data: {"candidates":[{"content":{"parts":[{"text":"$_reply"}]},'
          '"finishReason":"STOP"}]}\n\n',
    ),
    'Responses': (
      (dio) => OpenAiResponsesTransport(dio: dio),
      'data: {"type":"response.output_text.delta","delta":"$_reply"}\n'
          'data: {"type":"response.completed","response":{}}\n\n',
    ),
  };

  for (final MapEntry(key: name, value: (create, body)) in transports.entries) {
    test('$name keeps characters that a network chunk splits', () async {
      final updates = StringBuffer();
      String? complete;
      await create(Dio()..httpClientAdapter = _ByteByByteAdapter(body)).stream(
        request: const ChatTransportRequest(
          endpoint: 'https://example.invalid/v1',
          apiKey: 'test',
          model: 'test',
          messages: [
            {'role': 'user', 'content': 'hi'},
          ],
          maxTokens: 100,
          temperature: 1,
          topP: 1,
          stream: true,
        ),
        onUpdate: (delta, _) => updates.write(delta),
        onComplete: (text, _, {rawResponseJson}) => complete = text,
        onError: (e) => fail('unexpected error: $e'),
      );

      expect(updates.toString(), _reply);
      expect(complete, _reply);
    });
  }
}
