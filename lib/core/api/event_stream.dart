import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'sse.dart';

enum StreamState { connecting, live, offline, unauthorized, closed }

typedef Delay = Future<void> Function(Duration);

/// SSE subscription that survives drops: reconnects with backoff and resumes from the last
/// persisted `seq` through both `?after_seq=` and `Last-Event-ID`.
class ResumableStream {
  ResumableStream({
    required this.api,
    required this.path,
    required this.onFrame,
    this.onResync,
    this.onState,
    this.initialSeq = 0,
    this._delay,
  });

  final HrnApi api;
  final String path;
  final void Function(SseFrame frame) onFrame;
  final void Function(Json data)? onResync;
  final void Function(StreamState state)? onState;
  final int initialSeq;
  final Delay? _delay;

  late int lastSeq = initialSeq;
  StreamState state = StreamState.closed;
  int attempts = 0;
  bool _running = false;
  bool _paused = false;
  http.Client? _client;
  Completer<void>? _wake;
  Timer? _timer;

  static const _backoff = [500, 1000, 2000, 4000, 8000, 10000];

  void start() {
    if (_running) return;
    _running = true;
    unawaited(_loop());
  }

  void stop() {
    _running = false;
    _client?.close();
    _client = null;
    _timer?.cancel();
    if (_wake?.isCompleted == false) _wake!.complete();
    _wake = null;
    _setState(StreamState.closed);
  }

  /// Background: drops the connection and waits with no timer until [resume].
  void pause() {
    if (_paused) return;
    _paused = true;
    kick();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    kick();
  }

  /// Drops the current connection and reconnects right away (app resumed, network changed).
  void kick() {
    _client?.close();
    _client = null;
    if (_wake != null && !_wake!.isCompleted) _wake!.complete();
  }

  void _setState(StreamState s) {
    if (state == s) return;
    state = s;
    onState?.call(s);
  }

  Uri uriFor(int seq) {
    final base = api.uri(path);
    if (seq <= 0) return base;
    return base.replace(queryParameters: {...base.queryParameters, 'after_seq': '$seq'});
  }

  Future<void> _loop() async {
    while (_running) {
      if (_paused) {
        final wake = Completer<void>();
        _wake = wake;
        await wake.future;
        _wake = null;
        continue;
      }
      _setState(StreamState.connecting);
      final client = api.newStreamClient();
      _client = client;
      var gotFrame = false;
      try {
        final req = http.Request('GET', uriFor(lastSeq));
        req.headers.addAll(api.headers);
        req.headers['Accept'] = 'text/event-stream';
        req.headers['Cache-Control'] = 'no-cache';
        if (lastSeq > 0) req.headers['Last-Event-ID'] = '$lastSeq';
        final res = await client.send(req);
        if (res.statusCode == 401 || res.statusCode == 403) {
          await res.stream.drain<void>();
          _running = false;
          _setState(StreamState.unauthorized);
          return;
        }
        if (res.statusCode != 200) {
          await res.stream.drain<void>();
          throw ApiError(res.statusCode, null, 'stream ${res.statusCode}');
        }
        _setState(StreamState.live);
        await for (final item in SseParser.bind(res.stream)) {
          if (!_running) break;
          if (item is SseComment && item.text.startsWith('lagged')) break;
          if (item is SseFrame) {
            gotFrame = true;
            attempts = 0;
            _handle(item);
          }
        }
      } catch (_) {
        // Connection errors fall through to the reconnect below.
      } finally {
        client.close();
        if (identical(_client, client)) _client = null;
      }
      if (!_running) break;
      _setState(StreamState.offline);
      if (_paused) continue;
      if (!gotFrame) attempts++;
      final ms = _backoff[(attempts.clamp(0, _backoff.length - 1))];
      final wake = Completer<void>();
      _wake = wake;
      final delay = _delay;
      if (delay != null) {
        await Future.any([delay(Duration(milliseconds: ms)), wake.future]);
      } else {
        // A cancellable timer, so a stopped stream leaves nothing pending.
        _timer = Timer(Duration(milliseconds: ms), () {
          if (!wake.isCompleted) wake.complete();
        });
        await wake.future;
        _timer?.cancel();
      }
      _wake = null;
    }
  }

  void _handle(SseFrame f) {
    if (f.event == 'resync') {
      Json data = const {};
      try {
        final d = jsonDecode(f.data);
        if (d is Map) data = d.cast<String, dynamic>();
      } catch (_) {}
      final latest = data['latest_seq'];
      if (latest is num && latest > 0) lastSeq = latest.toInt();
      onResync?.call(data);
      return;
    }
    final id = int.tryParse(f.id ?? '');
    if (id != null && id > lastSeq) lastSeq = id;
    onFrame(f);
  }
}
