import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:hrn_mobile/core/e2ee/ffi.dart';
import 'package:hrn_mobile/core/e2ee/session.dart';
import 'package:hrn_mobile/core/transport/pipe.dart';

/// Records in the clear: kind(1) ‖ stream(u32 BE) ‖ payload. Stands in for the e2ee session.
class PlainCodec implements RecordCodec {
  bool closed = false;

  static Uint8List frame(int kind, int stream, List<int> payload) {
    final b = BytesBuilder()
      ..addByte(kind)
      ..add((ByteData(4)..setUint32(0, stream)).buffer.asUint8List())
      ..add(payload);
    return b.toBytes();
  }

  static E2eeRecord parse(List<int> f) => E2eeRecord(
    f[0],
    ByteData.sublistView(Uint8List.fromList(f.sublist(1, 5))).getUint32(0),
    Uint8List.fromList(f.sublist(5)),
  );

  @override
  Uint8List seal(int kind, int stream, List<int> payload) {
    if (closed) throw const E2eeException('seal', Hc.eHandle);
    return frame(kind, stream, payload);
  }

  @override
  E2eeRecord open(List<int> frame) {
    if (closed) throw const E2eeException('open', Hc.eHandle);
    if (frame.length < 5 || frame[0] == 0xEE) {
      close();
      throw const E2eeException('open', Hc.eAuth);
    }
    return parse(frame);
  }

  @override
  void close() => closed = true;
}

/// CH starts with 0x01 and CF with 0x03; neither is a record kind.
bool isHandshake(List<int> f) => (f.length == Hc.chLen && f[0] == 1) || (f.length == Hc.cfLen && f[0] == 3);

final fakeCh = Uint8List.fromList(List.filled(Hc.chLen, 1));
final fakeSh = Uint8List.fromList(List.filled(Hc.shLen, 2));
final fakeCf = Uint8List.fromList(List.filled(Hc.cfLen, 3));

class FakeHs implements ClientHs {
  FakeHs(this.mode);
  final HsMode mode;
  static int started = 0;

  @override
  Uint8List get clientHello => fakeCh;

  @override
  HandshakeResult finish(List<int> serverHello) {
    if (serverHello.length != Hc.shLen) throw const E2eeException('client_finish', Hc.eParse);
    if (serverHello[0] != 2) throw const E2eeException('client_finish', Hc.eAuth);
    return HandshakeResult(fakeCf, PlainCodec(), mode == HsMode.pairing ? Uint8List(32) : null);
  }

  @override
  void abandon() {}

  static ClientHs start(Uint8List secret, HsMode mode) {
    started++;
    return FakeHs(mode);
  }
}

/// One fake WebSocket; the test plays the host on the other end.
class FakePipe implements RecordPipe {
  FakePipe(this.url);

  final Uri url;
  final _events = StreamController<PipeEvent>();
  final toHost = StreamController<Object>.broadcast();
  final sent = <Object>[];
  int? closedWith;
  bool get isClosed => closedWith != null;

  @override
  Stream<PipeEvent> get events => _events.stream;

  @override
  void send(Uint8List frame) {
    if (isClosed) return;
    sent.add(frame);
    toHost.add(frame);
  }

  @override
  void sendText(String text) {
    if (isClosed) return;
    sent.add(text);
    toHost.add(text);
  }

  @override
  Future<void> close([int code = 1000]) async => hostClose(code);

  void hostClose(int code) {
    if (isClosed) return;
    closedWith = code;
    _events.add(PipeClosed(code));
    unawaited(_events.close());
    unawaited(toHost.close());
  }

  void hostFrame(List<int> f) {
    if (!isClosed) _events.add(PipeFrame(Uint8List.fromList(f)));
  }

  void hostText(String t) {
    if (!isClosed) _events.add(PipeText(t));
  }

  /// h2c record in the [PlainCodec] framing.
  void hostRecord(int kind, int stream, [List<int> payload = const []]) =>
      hostFrame(PlainCodec.frame(kind, stream, payload));

  void hostJson(int kind, int stream, Object json) => hostRecord(kind, stream, utf8.encode(jsonEncode(json)));

  /// Records the client sent after its handshake frames, parsed.
  List<E2eeRecord> get records => [
    for (final f in sent.whereType<Uint8List>())
      if (!isHandshake(f)) PlainCodec.parse(f),
  ];
}

/// Hands out [FakePipe]s and lets the test script each open.
class FakeNet {
  final pipes = <FakePipe>[];
  final _opened = StreamController<FakePipe>.broadcast();

  /// url -> what happens on open: null = opens at once, a Duration = opens after it, 'fail' = refused, 'hang'.
  final behaviour = <String, Object?>{};

  Stream<FakePipe> get opened => _opened.stream;

  /// Runs synchronously on every open, before the client can send anything.
  void Function(FakePipe pipe)? onOpen;

  Future<RecordPipe> open(Uri url) async {
    final b = behaviour[url.toString()];
    if (b == 'fail') throw const SocketLikeError('refused');
    if (b == 'hang') return Completer<RecordPipe>().future;
    if (b is Duration) await Future<void>.delayed(b);
    final p = FakePipe(url);
    pipes.add(p);
    onOpen?.call(p);
    _opened.add(p);
    return p;
  }
}

class SocketLikeError implements Exception {
  const SocketLikeError(this.message);
  final String message;
}

/// Plays a cooperative host on [pipe]: answers CH with SH, then SESSION and ROUTES.
void acceptHandshake(FakePipe pipe, {Map<String, dynamic>? routes}) {
  late StreamSubscription<Object> sub;
  sub = pipe.toHost.stream.listen((m) {
    if (m is Uint8List && isHandshake(m) && m[0] == 1) {
      pipe.hostFrame(fakeSh);
    } else if (m is Uint8List && isHandshake(m) && m[0] == 3) {
      pipe.hostJson(0x50, 0, {'v': 1, 'host_uuid': 'h-1', 'host_name': 'Box', 'max_streams': 16, 'window': 262144});
      if (routes != null) pipe.hostJson(0x51, 0, routes);
      unawaited(sub.cancel());
    }
  });
}

Future<void> until(bool Function() cond, {Duration limit = const Duration(seconds: 3)}) async {
  final end = DateTime.now().add(limit);
  while (!cond()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}
