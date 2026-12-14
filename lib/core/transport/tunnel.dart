import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../e2ee/session.dart';
import 'pipe.dart';

/// Per-stream credit in each direction (spec 3.6).
const streamWindow = 262144;
const maxStreams = 16;
const chunkSize = 16 * 1024;

/// RES_HEAD of a stream.
class TunnelHead {
  const TunnelHead(this.status, this.headers);
  final int status;
  final Map<String, String> headers;
}

/// RES_ERR (spec 4.7): `bad_request`, `forbidden`, `not_found`, `too_large`, `too_many_streams`, `cancelled`, `internal`.
class TunnelError implements Exception {
  const TunnelError(this.code, this.message);
  final String code;
  final String message;

  int get status => switch (code) {
    'bad_request' => 400,
    'forbidden' => 403,
    'not_found' => 404,
    'too_large' => 413,
    'too_many_streams' => 429,
    'cancelled' => 499,
    _ => 500,
  };

  @override
  String toString() => 'TunnelError($code: $message)';
}

/// The session ended under a stream. [headSeen] decides whether a mutation may be re-sent (spec 4.4).
class TunnelDropped implements Exception {
  const TunnelDropped(this.headSeen, this.reason);
  final bool headSeen;
  final TunnelEnd reason;

  @override
  String toString() => 'TunnelDropped(head: $headSeen, $reason)';
}

enum TunnelEndKind { dropped, closed, revoked, recAuth, protocol, local }

class TunnelEnd {
  const TunnelEnd(this.kind, {this.wsCode, this.closeCode});
  final TunnelEndKind kind;

  /// WebSocket close code when the pipe went away.
  final int? wsCode;

  /// `code` of a CLOSE record.
  final String? closeCode;

  @override
  String toString() =>
      'TunnelEnd(${kind.name}${wsCode == null ? '' : ' ws $wsCode'}${closeCode == null ? '' : ' $closeCode'})';
}

class TunnelStream {
  TunnelStream._(this._tunnel, this.id, this.probe) {
    _data = StreamController<Uint8List>(onResume: _flushAck, onListen: _flushAck, onCancel: cancel);
  }

  final Tunnel _tunnel;
  final int id;

  /// Watched for stalls (8 s without a byte); off for long-lived streams like SSE.
  final bool probe;

  final _head = Completer<TunnelHead>();
  late final StreamController<Uint8List> _data;
  int _sendCredit = streamWindow;
  Completer<void>? _creditWait;
  int _inFlight = 0;
  int _unacked = 0;
  bool _ended = false;
  Timer? _stall;

  Future<TunnelHead> get head => _head.future;
  Stream<Uint8List> get data => _data.stream;
  bool get headSeen => _head.isCompleted;
  bool get isDone => _ended;

  void _touch() {
    if (!probe || _ended) return;
    _stall?.cancel();
    _stall = Timer(_tunnel.stallAfter, () => _tunnel.onStall?.call());
  }

  /// Sends body bytes on an open stream (PTY input: `op(1) ‖ data`), waiting for credit.
  Future<void> write(List<int> bytes) async {
    var off = 0;
    while (off < bytes.length) {
      if (_ended) throw TunnelDropped(headSeen, _tunnel._end ?? const TunnelEnd(TunnelEndKind.local));
      while (_sendCredit <= 0) {
        _creditWait ??= Completer<void>();
        await _creditWait!.future;
        if (_ended) throw TunnelDropped(headSeen, _tunnel._end ?? const TunnelEnd(TunnelEndKind.local));
      }
      final n = min(min(chunkSize, _sendCredit), bytes.length - off);
      _sendCredit -= n;
      _tunnel._send(Kind.reqBody, id, bytes.sublist(off, off + n));
      off += n;
    }
  }

  void endRequest() {
    if (!_ended) _tunnel._send(Kind.reqEnd, id, const []);
  }

  /// CANCEL; the host answers RES_ERR cancelled, which is ignored once the stream is gone.
  void cancel() {
    if (_ended) return;
    _tunnel._send(Kind.cancel, id, const []);
    _finish(error: const TunnelError('cancelled', 'cancelled'));
  }

  void _credit(int n) {
    _sendCredit += n;
    final w = _creditWait;
    _creditWait = null;
    w?.complete();
  }

  bool _onData(Uint8List bytes) {
    _inFlight += bytes.length;
    if (_inFlight > streamWindow) return false;
    _touch();
    _unacked += bytes.length;
    _data.add(bytes);
    _flushAck();
    return true;
  }

  /// WINDOW goes back once a quarter of the window is consumed, so a quiet stream costs no extra records.
  void _flushAck() {
    if (_unacked == 0 || !_data.hasListener || _data.isPaused || _ended) return;
    if (_unacked < streamWindow ~/ 4 && _inFlight < streamWindow ~/ 2) return;
    final n = _unacked;
    _unacked = 0;
    _inFlight -= n;
    final b = ByteData(4)..setUint32(0, n);
    _tunnel._send(Kind.window, id, b.buffer.asUint8List());
  }

  void _finish({Object? error}) {
    if (_ended) return;
    _ended = true;
    _stall?.cancel();
    if (!_head.isCompleted) {
      _head.completeError(error ?? TunnelDropped(false, _tunnel._end ?? const TunnelEnd(TunnelEndKind.local)));
      // Nobody may be listening to a stream that never got a head.
      _head.future.ignore();
    } else if (error != null && !(error is TunnelError && error.code == 'cancelled')) {
      _data.addError(error);
    }
    unawaited(_data.close());
    final w = _creditWait;
    _creditWait = null;
    w?.complete();
    _tunnel._release(this);
  }
}

/// Stream multiplexer over an established session (spec 3.6): REQ/RES records, WINDOW credit,
/// PING/PONG and the stream-0 control records. The connection feeds it frames.
class Tunnel {
  Tunnel(this._session, this._pipe, {this.onControl, this.onStall, this.stallAfter = const Duration(seconds: 8)});

  final RecordCodec _session;
  final RecordPipe _pipe;

  /// Stream-0 records other than PING/PONG: SESSION, ROUTES, pairing kinds, CLOSE, REVOKED.
  final void Function(E2eeRecord record)? onControl;

  /// A probed request saw no bytes for [stallAfter].
  final void Function()? onStall;
  final Duration stallAfter;

  final _streams = <int, TunnelStream>{};
  final _slotWaiters = <Completer<void>>[];
  final _pings = <int, Completer<void>>{};
  final _done = Completer<TunnelEnd>();
  int _nextId = 1;
  int _pingSeq = 0;
  TunnelEnd? _end;

  bool get isOpen => _end == null;
  Future<TunnelEnd> get done => _done.future;
  int get openStreams => _streams.length;

  void _send(int kind, int stream, List<int> payload) {
    if (_end != null) return;
    final Uint8List frame;
    try {
      frame = _session.seal(kind, stream, payload);
    } on E2eeException {
      // Counter exhausted or the session is gone: a fresh handshake is the only way on.
      end(const TunnelEnd(TunnelEndKind.closed, closeCode: 'ROTATE'));
      return;
    }
    _pipe.send(frame);
  }

  /// A stream-0 record (pairing HELLO, PAIR_REVEAL).
  void sendControl(int kind, List<int> payload) => _send(kind, 0, payload);

  void sendJson(int kind, Object json) => sendControl(kind, utf8.encode(jsonEncode(json)));

  /// Opens a request stream. [body] is sent and the request ended unless [keepOpen] (PTY).
  Future<TunnelStream> request(
    String method,
    String path, {
    Map<String, String> headers = const {},
    List<int>? body,
    bool keepOpen = false,
    bool probe = true,
    String? upgrade,
  }) async {
    while (_streams.length >= maxStreams) {
      if (_end != null) throw TunnelDropped(false, _end!);
      final w = Completer<void>();
      _slotWaiters.add(w);
      await w.future;
    }
    if (_end != null) throw TunnelDropped(false, _end!);
    final id = _nextId;
    _nextId += 2;
    final s = TunnelStream._(this, id, probe);
    _streams[id] = s;
    _send(Kind.req, id, utf8.encode(jsonEncode({'m': method, 'p': path, 'h': headers, 'up': ?upgrade})));
    s._touch();
    if (body != null && body.isNotEmpty) await s.write(body);
    if (!keepOpen) s.endRequest();
    return s;
  }

  /// End-to-end PING (spec 5.5): resolves on the matching PONG, false on timeout or end.
  Future<bool> ping(Duration timeout) async {
    if (_end != null) return false;
    final seq = ++_pingSeq;
    final c = Completer<void>();
    _pings[seq] = c;
    final b = ByteData(8)..setUint64(0, seq);
    _send(Kind.ping, 0, b.buffer.asUint8List());
    try {
      await c.future.timeout(timeout);
      return true;
    } on TimeoutException {
      return false;
    } on TunnelDropped {
      return false;
    } finally {
      _pings.remove(seq);
    }
  }

  void _release(TunnelStream s) {
    if (_streams.remove(s.id) == null) return;
    if (_slotWaiters.isNotEmpty) _slotWaiters.removeAt(0).complete();
  }

  /// One frame from the pipe.
  void handleFrame(Uint8List frame) {
    if (_end != null) return;
    final E2eeRecord rec;
    try {
      rec = _session.open(frame);
    } on E2eeException {
      end(const TunnelEnd(TunnelEndKind.recAuth));
      return;
    }
    if (!_dispatch(rec)) {
      _send(Kind.close, 0, utf8.encode('{"code":"PROTOCOL"}'));
      end(const TunnelEnd(TunnelEndKind.protocol));
    }
  }

  bool _dispatch(E2eeRecord rec) {
    final s = _streams[rec.stream];
    switch (rec.kind) {
      case Kind.resHead:
        if (rec.stream.isEven) return false;
        if (s == null) return true;
        if (s.headSeen) return false;
        final j = _jsonMap(rec.payload);
        final status = j?['s'];
        if (status is! int) return false;
        final h = j!['h'];
        s._head.complete(
          TunnelHead(status, {
            if (h is Map)
              for (final e in h.entries)
                if (e.key is String && e.value is String) (e.key as String).toLowerCase(): e.value as String,
          }),
        );
        s._touch();
      case Kind.resData:
        if (rec.stream.isEven) return false;
        if (s == null) return true;
        if (!s.headSeen) return false;
        return s._onData(rec.payload);
      case Kind.resEnd:
        if (rec.stream.isEven) return false;
        s?._finish();
      case Kind.resErr:
        if (rec.stream.isEven) return false;
        final j = _jsonMap(rec.payload);
        s?._finish(error: TunnelError('${j?['code'] ?? 'internal'}', '${j?['msg'] ?? ''}'));
      case Kind.window:
        if (rec.payload.length != 4) return false;
        if (rec.stream != 0) s?._credit(ByteData.sublistView(rec.payload).getUint32(0));
      case Kind.ping:
        if (rec.stream != 0) return false;
        _send(Kind.pong, 0, rec.payload);
      case Kind.pong:
        if (rec.stream != 0 || rec.payload.length != 8) return false;
        _pings[ByteData.sublistView(rec.payload).getUint64(0)]?.complete();
      case Kind.close:
        if (rec.stream != 0) return false;
        onControl?.call(rec);
        final code = _jsonMap(rec.payload)?['code'];
        end(
          TunnelEnd(
            code == 'REVOKED' ? TunnelEndKind.revoked : TunnelEndKind.closed,
            closeCode: code is String ? code : null,
          ),
        );
      case Kind.revoked:
        if (rec.stream != 0) return false;
        onControl?.call(rec);
        end(const TunnelEnd(TunnelEndKind.revoked));
      case Kind.session || Kind.routes || Kind.pairNonce || Kind.pairState || Kind.grant || Kind.denied:
        if (rec.stream != 0) return false;
        onControl?.call(rec);
      default:
        return false;
    }
    return true;
  }

  static Map<String, dynamic>? _jsonMap(Uint8List b) {
    try {
      final j = jsonDecode(utf8.decode(b));
      return j is Map ? j.cast<String, dynamic>() : null;
    } on FormatException {
      return null;
    }
  }

  /// Ends the tunnel: every stream fails with [TunnelDropped], the session keys are freed
  /// and the pipe is closed.
  void end(TunnelEnd why, {int wsCode = 1000}) {
    if (_end != null) return;
    _end = why;
    for (final s in _streams.values.toList()) {
      s._finish(error: TunnelDropped(s.headSeen, why));
    }
    for (final w in _slotWaiters) {
      w.complete();
    }
    _slotWaiters.clear();
    for (final p in _pings.values) {
      if (!p.isCompleted) p.completeError(TunnelDropped(false, why));
    }
    _session.close();
    if (why.kind != TunnelEndKind.dropped) unawaited(_pipe.close(wsCode));
    _done.complete(why);
  }

  /// Polite close: CLOSE{"code":code} then the pipe.
  void close([String code = 'SHUTDOWN']) {
    _send(Kind.close, 0, utf8.encode(jsonEncode({'code': code})));
    end(const TunnelEnd(TunnelEndKind.local));
  }
}
