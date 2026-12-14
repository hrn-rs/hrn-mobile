import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// What a pipe delivers: binary frames, the text keepalive, or its end.
sealed class PipeEvent {
  const PipeEvent();
}

class PipeFrame extends PipeEvent {
  const PipeFrame(this.bytes);
  final Uint8List bytes;
}

class PipeText extends PipeEvent {
  const PipeText(this.text);
  final String text;
}

class PipeClosed extends PipeEvent {
  const PipeClosed(this.code, [this.reason]);
  final int? code;
  final String? reason;

  @override
  String toString() => 'PipeClosed($code${reason == null || reason!.isEmpty ? '' : ', $reason'})';
}

/// One WebSocket to the daemon's `/ws/c` or to a relay room (spec 4.1, 5.3).
/// Binary frames carry the handshake and records; text is only "ping"/"pong".
abstract class RecordPipe {
  /// Single-subscription; ends with exactly one [PipeClosed].
  Stream<PipeEvent> get events;
  void send(Uint8List frame);
  void sendText(String text);
  Future<void> close([int code = 1000]);
}

/// Opens a pipe to [url]; the racer adds the timeout.
typedef PipeOpener = Future<RecordPipe> Function(Uri url);

class WebSocketPipe implements RecordPipe {
  WebSocketPipe._(this._ws) {
    _sub = _ws.listen(
      (m) {
        if (m is String) {
          _events.add(PipeText(m));
        } else if (m is List<int>) {
          _events.add(PipeFrame(m is Uint8List ? m : Uint8List.fromList(m)));
        }
      },
      onError: (Object _) => _end(),
      onDone: _end,
      cancelOnError: true,
    );
  }

  static Future<RecordPipe> connect(Uri url) async => WebSocketPipe._(await WebSocket.connect(url.toString()));

  final WebSocket _ws;
  late final StreamSubscription<dynamic> _sub;
  final _events = StreamController<PipeEvent>();
  bool _ended = false;

  void _end() {
    if (_ended) return;
    _ended = true;
    _events.add(PipeClosed(_ws.closeCode, _ws.closeReason));
    unawaited(_events.close());
  }

  @override
  Stream<PipeEvent> get events => _events.stream;

  @override
  void send(Uint8List frame) {
    if (!_ended) _ws.add(frame);
  }

  @override
  void sendText(String text) {
    if (!_ended) _ws.add(text);
  }

  @override
  Future<void> close([int code = 1000]) async {
    await _ws.close(code);
    await _sub.cancel();
    _end();
  }
}
