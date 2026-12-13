import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/api/api_client.dart';
import 'package:hrn_mobile/core/api/event_stream.dart';
import 'package:hrn_mobile/core/api/sse.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Serves one scripted SSE body per connection attempt and records each request.
class Script {
  Script(this.bodies);

  final List<(int, String)> bodies;
  final requests = <http.BaseRequest>[];

  http.Client client() => MockClient.streaming((req, _) async {
    requests.add(req);
    final i = requests.length - 1;
    if (i >= bodies.length) {
      // Holds the connection open, as a live stream would.
      return http.StreamedResponse(StreamController<List<int>>().stream, 200);
    }
    final (status, body) = bodies[i];
    return http.StreamedResponse(Stream.value(utf8.encode(body)), status);
  });
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test('reconnect resumes from the last persisted seq by query and Last-Event-ID', () async {
    final script = Script([
      (200, 'id: 7\nevent: tab\ndata: {"seq":7}\n\nevent: tab\ndata: {"seq":0}\n\n'),
      (200, 'id: 8\nevent: tab\ndata: {"seq":8}\n\n'),
    ]);
    final api = HrnApi(base: 'http://h:1', token: 'tok', clientFactory: script.client);
    final frames = <SseFrame>[];
    final s = ResumableStream(api: api, path: '/api/mux/tabs/tab_1/events', onFrame: frames.add, delay: (_) async {})
      ..start();
    await settle();
    s.stop();

    expect(frames.map((f) => f.data).take(3).toList(), ['{"seq":7}', '{"seq":0}', '{"seq":8}']);
    final first = script.requests[0];
    expect(first.url.queryParameters.containsKey('after_seq'), isFalse);
    expect(first.headers['Authorization'], 'Bearer tok');
    final second = script.requests[1];
    expect(second.url.queryParameters['after_seq'], '7');
    expect(second.headers['Last-Event-ID'], '7');
    expect(s.lastSeq, 8);
  });

  test('resync reports to the caller and moves the cursor to latest_seq', () async {
    final script = Script([(200, 'event: resync\ndata: {"reason":"cursor_unknown","latest_seq":500}\n\n')]);
    final api = HrnApi(base: 'http://h:1', token: 't', clientFactory: script.client);
    final resyncs = <Json>[];
    final s = ResumableStream(
      api: api,
      path: '/api/mux/events',
      initialSeq: 3,
      onFrame: (_) {},
      onResync: resyncs.add,
      delay: (_) async {},
    )..start();
    await settle();
    s.stop();
    expect(resyncs.single['reason'], 'cursor_unknown');
    expect(script.requests.first.url.queryParameters['after_seq'], '3');
    expect(script.requests[1].url.queryParameters['after_seq'], '500');
  });

  test('a lagged comment drops the connection so the gap refills', () async {
    final script = Script([
      (200, 'id: 2\nevent: tab\ndata: a\n\n: lagged 4 events\n\nid: 3\nevent: tab\ndata: never\n\n'),
      (200, 'id: 3\nevent: tab\ndata: b\n\n'),
    ]);
    final api = HrnApi(base: 'http://h:1', clientFactory: script.client);
    final frames = <String>[];
    final s = ResumableStream(api: api, path: '/x', onFrame: (f) => frames.add(f.data), delay: (_) async {})..start();
    await settle();
    s.stop();
    expect(frames.take(2).toList(), ['a', 'b']);
    expect(script.requests[1].url.queryParameters['after_seq'], '2');
  });

  test('401 stops retrying and reports unauthorized', () async {
    final script = Script([(401, '{"error":"revoked","code":"unauthorized"}')]);
    final api = HrnApi(base: 'http://h:1', clientFactory: script.client);
    final states = <StreamState>[];
    final s = ResumableStream(api: api, path: '/x', onFrame: (_) {}, onState: states.add, delay: (_) async {})..start();
    await settle();
    expect(states.last, StreamState.unauthorized);
    expect(script.requests, hasLength(1));
    s.stop();
  });

  test('backoff grows while connects fail and resets after a frame', () async {
    final script = Script([(500, ''), (500, ''), (200, 'id: 1\nevent: tab\ndata: x\n\n')]);
    final api = HrnApi(base: 'http://h:1', clientFactory: script.client);
    final waits = <Duration>[];
    final s = ResumableStream(api: api, path: '/x', onFrame: (_) {}, delay: (d) async => waits.add(d))..start();
    await settle();
    s.stop();
    expect(waits.take(3).toList(), [
      const Duration(milliseconds: 1000),
      const Duration(milliseconds: 2000),
      const Duration(milliseconds: 500),
    ]);
  });
}
