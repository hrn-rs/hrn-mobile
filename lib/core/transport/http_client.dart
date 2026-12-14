import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'connection.dart';
import 'tunnel.dart';

/// Spec 4.4: may this request be re-sent when the session dropped before its RES_HEAD?
bool retryable(String method, String path) {
  final segs = Uri.parse(path).pathSegments.where((s) => s.isNotEmpty).toList();
  final m = method.toUpperCase();
  if (m == 'GET') return true;
  if (segs.length < 4 || segs[0] != 'api' || segs[1] != 'mux' || segs[2] != 'tabs') return false;
  if (m == 'POST' && segs.length == 5) {
    return const {'prompt', 'approve', 'ask', 'cancel', 'close'}.contains(segs[4]);
  }
  if (segs.length >= 6 && segs[4] == 'queue') {
    return (m == 'DELETE' && segs.length == 6) || (m == 'POST' && segs.length == 7 && segs[6] == 'steer');
  }
  return false;
}

/// A repeat of these is answered 404 when the first attempt already went through (spec 4.4).
bool _notFoundIsDone(String method, String path) {
  final segs = Uri.parse(path).pathSegments;
  return segs.length >= 5 && (segs[4] == 'close' || segs[4] == 'queue');
}

/// `package:http` client whose requests travel as REQ/RES records over a [HostConnection].
/// HrnApi and the SSE reader use it unchanged.
class TunnelHttpClient extends http.BaseClient {
  TunnelHttpClient(this.connection, {this.maxRetries = 3});

  final HostConnection connection;
  final int maxRetries;
  final _open = <TunnelStream>{};
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) throw http.ClientException('client closed', request.url);
    final body = await request.finalize().toBytes();
    final path = request.url.hasQuery ? '${request.url.path}?${request.url.query}' : request.url.path;
    final sse = (request.headers['Accept'] ?? request.headers['accept'] ?? '').contains('text/event-stream');
    final headers = <String, String>{
      for (final e in request.headers.entries)
        if (e.key.toLowerCase() != 'authorization') e.key.toLowerCase(): e.value,
    };
    for (var attempt = 0; ; attempt++) {
      final Tunnel tunnel;
      try {
        tunnel = await connection.ready();
      } on ConnectionClosed catch (e) {
        throw http.ClientException('Not connected (${e.phase.name})', request.url);
      }
      if (_closed) throw http.ClientException('client closed', request.url);
      TunnelStream? s;
      try {
        s = await tunnel.request(request.method, path, headers: headers, body: body, probe: !sse);
        _open.add(s);
        final head = await s.head;
        if (head.status == 404 && attempt > 0 && _notFoundIsDone(request.method, path)) {
          s.cancel();
          _open.remove(s);
          return _synthetic(request, 200, const {'ok': true, 'already': true});
        }
        final stream = s;
        return http.StreamedResponse(_wrap(stream, request.url), head.status, headers: head.headers, request: request);
      } on TunnelDropped catch (e) {
        if (s != null) _open.remove(s);
        if (!e.headSeen && retryable(request.method, path) && attempt < maxRetries && !_closed) continue;
        throw http.ClientException('Connection dropped - check the result', request.url);
      } on TunnelError catch (e) {
        if (s != null) _open.remove(s);
        return _synthetic(request, e.status, {'error': e.message.isEmpty ? e.code : e.message, 'code': e.code});
      }
    }
  }

  Stream<List<int>> _wrap(TunnelStream s, Uri url) {
    final out = StreamController<List<int>>();
    late StreamSubscription<List<int>> sub;
    out.onListen = () {
      sub = s.data.listen(
        out.add,
        onError: (Object e) => out.addError(http.ClientException('$e', url)),
        onDone: () {
          _open.remove(s);
          unawaited(out.close());
        },
      );
    };
    out.onPause = () => sub.pause();
    out.onResume = () => sub.resume();
    out.onCancel = () {
      _open.remove(s);
      return sub.cancel();
    };
    return out.stream;
  }

  http.StreamedResponse _synthetic(http.BaseRequest request, int status, Map<String, Object?> json) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(json))),
        status,
        headers: const {'content-type': 'application/json'},
        request: request,
      );

  /// Cancels this client's open streams; the connection stays up for other clients.
  @override
  void close() {
    _closed = true;
    for (final s in _open.toList()) {
      s.cancel();
    }
    _open.clear();
  }
}
