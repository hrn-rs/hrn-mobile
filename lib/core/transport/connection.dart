import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../e2ee/ffi.dart';
import '../e2ee/session.dart';
import 'pipe.dart';
import 'racer.dart';
import 'routes.dart';
import 'tunnel.dart';

/// Phases of spec 7.2.
enum ConnPhase { idle, racing, handshaking, waiting, established, backoff, revoked, failed, closed }

/// Relay ops toward the phone before the bridge (spec 5.3).
const hostDown = 0xF1;
const hostUp = 0xF2;

/// WebSocket close codes of spec 4.7 the client acts on.
abstract final class WsClose {
  static const normal = 1000;
  static const protocol = 4400;
  static const rejected = 4403;
  static const timeout = 4408;
  static const duplicate = 4409;
  static const gone = 4410;
  static const version = 4426;
  static const busy = 4429;
  static const restarted = 4502;
  static const overflow = 4507;
}

/// Why a connection stopped trying, for the UI.
enum ConnFailure { unknownKey, version, protocol, pairing }

class ConnectionClosed implements Exception {
  const ConnectionClosed(this.phase);
  final ConnPhase phase;

  @override
  String toString() => 'ConnectionClosed(${phase.name})';
}

typedef SecretSource = Future<Uint8List> Function();
typedef HandshakeStarter = ClientHs Function(Uint8List secret, HsMode mode);

/// One phone-to-host connection: races the route book, runs the handshake, keeps the
/// session alive and reconnects (spec 7.2). Requests go through [ready].
class HostConnection extends ChangeNotifier {
  HostConnection({
    required this.secret,
    required this._routes,
    this.mode = HsMode.paired,
    this._lastWinner,
    PipeOpener? opener,
    RouteRacer? racer,
    this.reconnect = true,
    this.onRoutes,
    this.onWinner,
    this.onSession,
    this.onControl,
    this.onEstablished,
    this.allowInsecure = true,
    HandshakeStarter? handshake,
    Random? random,
    this.handshakeTimeout = const Duration(seconds: 8),
    this.pingEvery = const Duration(seconds: 25),
    this.pongTimeout = const Duration(seconds: 10),
    this.e2ePingTimeout = const Duration(seconds: 5),
    this.offlineAfter = const Duration(seconds: 30),
    this.backoff = const [1, 2, 4, 8, 15, 30],
  }) : _startHs = handshake ?? ClientHandshake.start,
       _racer = racer ?? RouteRacer(opener ?? WebSocketPipe.connect),
       _random = random ?? Random();

  final SecretSource secret;
  final HsMode mode;
  final bool reconnect;
  final bool allowInsecure;
  final void Function(RouteBook book)? onRoutes;
  final void Function(HostRoute route)? onWinner;
  final void Function(Map<String, dynamic> session)? onSession;

  /// Pairing records (PAIR_NONCE, PAIR_STATE, GRANT, DENIED) and CLOSE.
  final void Function(E2eeRecord record)? onControl;

  /// Called right after CF, before any other record is processed; pairing sends HELLO here.
  final void Function(Tunnel tunnel, HandshakeResult hs)? onEstablished;

  final Duration handshakeTimeout;
  final Duration pingEvery;
  final Duration pongTimeout;
  final Duration e2ePingTimeout;
  final Duration offlineAfter;
  final List<int> backoff;

  RouteBook _routes;
  HostRoute? _lastWinner;
  final RouteRacer _racer;
  final HandshakeStarter _startHs;
  final Random _random;

  ConnPhase phase = ConnPhase.idle;
  ConnFailure? failure;
  HostRoute? via;
  Map<String, dynamic>? session;
  Tunnel? _tunnel;
  bool _running = false;
  int _epoch = 0;
  bool _visible = true;
  int _attempts = 0;
  DateTime? _backoffSince;
  Completer<void>? _wake;
  Timer? _offlineTimer;
  RecordPipe? _pipe;
  final _ready = <Completer<Tunnel>>[];
  final _strikes = <(DateTime, RouteKind)>[];

  RouteBook get routes => _routes;
  HostRoute? get lastWinner => _lastWinner;
  Tunnel? get tunnel => phase == ConnPhase.established ? _tunnel : null;

  /// "Reconnecting..." while racing or handshaking (spec 7.2).
  bool get reconnecting => phase == ConnPhase.racing || phase == ConnPhase.handshaking;

  /// "Computer is offline": WAITING, or BACKOFF for 30 s.
  bool get offline =>
      phase == ConnPhase.waiting ||
      (phase == ConnPhase.backoff &&
          _backoffSince != null &&
          DateTime.now().difference(_backoffSince!) >= offlineAfter);

  bool get stopped => phase == ConnPhase.revoked || phase == ConnPhase.failed || phase == ConnPhase.closed;

  void _set(ConnPhase p) {
    if (phase == p) return;
    phase = p;
    _offlineTimer?.cancel();
    if (p == ConnPhase.backoff) {
      _backoffSince = DateTime.now();
      _offlineTimer = Timer(offlineAfter, () {
        if (!_disposed) notifyListeners();
      });
    } else {
      _backoffSince = null;
    }
    if (stopped) {
      for (final c in _ready) {
        c.completeError(ConnectionClosed(p));
      }
      _ready.clear();
    }
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  void start() {
    if (_running || stopped) return;
    _running = true;
    unawaited(_loop(++_epoch));
  }

  bool _live(int epoch) => _running && epoch == _epoch;

  /// The established tunnel, waiting through reconnects.
  Future<Tunnel> ready() {
    final t = tunnel;
    if (t != null && t.isOpen) return Future.value(t);
    if (stopped) return Future.error(ConnectionClosed(phase));
    final c = Completer<Tunnel>();
    _ready.add(c);
    start();
    return c.future;
  }

  /// Visible / online / user tap: skip the rest of a backoff.
  void kick() {
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  void setVisible(bool visible) {
    _visible = visible;
    if (visible) kick();
  }

  /// Background: closes the socket and stops reconnecting until [resume] (spec 7.2: no
  /// sockets in the background). Pending [ready] calls wait for the resume.
  void suspend() {
    _visible = false;
    if (!_running) return;
    _running = false;
    _drop();
    kick();
    _set(ConnPhase.idle);
  }

  /// Back from the background: an e2e PING proves the session, otherwise race (spec 5.5).
  Future<void> resume() async {
    _visible = true;
    if (!_running && !stopped) return start();
    final t = tunnel;
    if (t == null) return kick();
    if (!await t.ping(e2ePingTimeout)) _drop();
  }

  /// Drops the socket as a network change would.
  @visibleForTesting
  void dropSocket() => _drop();

  void updateRoutes(RouteBook book) {
    _routes = book;
    onRoutes?.call(book);
  }

  void _drop() {
    final t = _tunnel;
    if (t != null && t.isOpen) {
      t.end(const TunnelEnd(TunnelEndKind.local), wsCode: WsClose.normal);
    } else {
      unawaited(_pipe?.close());
    }
  }

  Future<void> stop() async {
    _running = false;
    _tunnel?.close();
    await _pipe?.close();
    kick();
    _set(ConnPhase.closed);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    _offlineTimer?.cancel();
    super.dispose();
  }

  List<HostRoute> _order() =>
      _routes.raceOrder(lastWinner: _lastWinner).where((r) => allowInsecure || r.url.scheme == 'wss').toList();

  Future<void> _loop(int epoch) async {
    while (_live(epoch) && !stopped) {
      _set(ConnPhase.racing);
      RaceWin win;
      try {
        win = await _racer.race(_order());
      } on RaceFailed {
        if (!_live(epoch)) break;
        if (!reconnect) {
          failure = null;
          _set(ConnPhase.failed);
          break;
        }
        await _backoff();
        continue;
      }
      if (!_live(epoch)) {
        unawaited(win.pipe.close());
        break;
      }
      final out = await _run(win);
      if (!_live(epoch) || stopped) break;
      if (!reconnect) {
        _set(out == _Outcome.ended ? ConnPhase.closed : ConnPhase.failed);
        break;
      }
      if (out == _Outcome.ended) {
        _attempts = 0;
        continue;
      }
      await _backoff();
    }
    if (epoch == _epoch) _running = false;
  }

  Future<void> _backoff() async {
    _set(ConnPhase.backoff);
    final base = backoff[min(_attempts, backoff.length - 1)];
    _attempts++;
    final jitter = 0.8 + _random.nextDouble() * 0.4;
    final wake = Completer<void>();
    _wake = wake;
    final timer = Timer(Duration(milliseconds: (base * 1000 * jitter).round()), () {
      if (!wake.isCompleted) wake.complete();
    });
    await wake.future;
    timer.cancel();
  }

  /// UNKNOWN_KEY three times over two routes or 60 s means the host removed this phone (spec 3.7).
  bool _strike(RouteKind kind) {
    final now = DateTime.now();
    _strikes.add((now, kind));
    if (_strikes.length < 3) return false;
    final routes = _strikes.map((s) => s.$2).toSet();
    final span = now.difference(_strikes.first.$1);
    return routes.length >= 2 || span >= const Duration(seconds: 60);
  }

  Future<_Outcome> _run(RaceWin win) async {
    final pipe = win.pipe;
    _pipe = pipe;
    via = win.route;
    final done = Completer<_Outcome>();
    ClientHs? hs;
    Tunnel? tunnel;
    Timer? hsDeadline;
    Timer? pingTimer;
    Timer? pongDeadline;

    void finish(_Outcome o) {
      hsDeadline?.cancel();
      pingTimer?.cancel();
      pongDeadline?.cancel();
      hs?.abandon();
      hs = null;
      if (!done.isCompleted) done.complete(o);
    }

    void sendPing() {
      if (!_visible || pongDeadline != null) return;
      pipe.sendText('ping');
      pongDeadline = Timer(pongTimeout, () {
        if (tunnel != null) {
          tunnel!.end(const TunnelEnd(TunnelEndKind.local), wsCode: WsClose.normal);
        } else {
          unawaited(pipe.close());
        }
      });
    }

    pingTimer = Timer.periodic(pingEvery, (_) => sendPing());

    Future<void> hello() async {
      hs?.abandon();
      final s = await secret();
      if (done.isCompleted) {
        s.fillRange(0, s.length, 0);
        return;
      }
      try {
        hs = _startHs(s, mode);
      } on E2eeException {
        finish(_Outcome.failed);
        unawaited(pipe.close());
        return;
      }
      _set(ConnPhase.handshaking);
      pipe.send(hs!.clientHello);
      hsDeadline?.cancel();
      hsDeadline = Timer(handshakeTimeout, () => unawaited(pipe.close(WsClose.timeout)));
    }

    void onFrame(Uint8List f) {
      final t = tunnel;
      if (t != null) {
        t.handleFrame(f);
        return;
      }
      if (f.length == 1 && f[0] == hostDown) {
        hsDeadline?.cancel();
        hs?.abandon();
        hs = null;
        _set(ConnPhase.waiting);
        return;
      }
      if (f.length == 1 && f[0] == hostUp) {
        unawaited(hello());
        return;
      }
      final h = hs;
      if (h == null) {
        unawaited(pipe.close(WsClose.protocol));
        return;
      }
      hs = null;
      hsDeadline?.cancel();
      final HandshakeResult r;
      try {
        r = h.finish(f);
      } on E2eeException catch (e) {
        failure = e.code == Hc.eParse ? ConnFailure.protocol : null;
        unawaited(pipe.close(WsClose.protocol));
        return;
      }
      pipe.send(r.clientFinished);
      final created = Tunnel(r.session, pipe, onControl: _onControl, onStall: () => unawaited(resume()));
      tunnel = created;
      _tunnel = created;
      _strikes.clear();
      _attempts = 0;
      failure = null;
      _lastWinner = win.route;
      onWinner?.call(win.route);
      onEstablished?.call(created, r);
      final sas = r.sasKey;
      if (sas != null) sas.fillRange(0, sas.length, 0);
      _set(ConnPhase.established);
      for (final c in _ready) {
        c.complete(created);
      }
      _ready.clear();
      unawaited(
        created.done.then((why) {
          if (why.kind == TunnelEndKind.revoked) {
            _set(ConnPhase.revoked);
            finish(_Outcome.revoked);
          } else if (why.kind == TunnelEndKind.closed && why.closeCode == 'PAIR_FAIL') {
            failure = ConnFailure.pairing;
            finish(_Outcome.failed);
          } else {
            finish(_Outcome.ended);
          }
        }),
      );
    }

    void onClosed(int? code) {
      if (tunnel != null) {
        tunnel!.end(TunnelEnd(TunnelEndKind.dropped, wsCode: code));
        return;
      }
      switch (code) {
        case WsClose.rejected:
          if (mode == HsMode.pairing) {
            failure = ConnFailure.unknownKey;
            _set(ConnPhase.failed);
            finish(_Outcome.failed);
          } else if (_strike(win.route.kind)) {
            failure = ConnFailure.unknownKey;
            _set(ConnPhase.revoked);
            finish(_Outcome.revoked);
          } else {
            finish(_Outcome.failed);
          }
        case WsClose.version:
          failure = ConnFailure.version;
          _set(ConnPhase.failed);
          finish(_Outcome.failed);
        case WsClose.duplicate:
          // A fresh ClientHello fixes a duplicate; race again without waiting.
          finish(_Outcome.ended);
        default:
          finish(_Outcome.failed);
      }
    }

    final sub = pipe.events.listen((e) {
      switch (e) {
        case PipeFrame(:final bytes):
          onFrame(bytes);
        case PipeText(:final text):
          if (text == 'pong') {
            pongDeadline?.cancel();
            pongDeadline = null;
          }
        case PipeClosed(:final code):
          onClosed(code);
      }
    });

    await hello();
    final out = await done.future;
    await sub.cancel();
    if (identical(_pipe, pipe)) _pipe = null;
    if (identical(_tunnel, tunnel)) _tunnel = null;
    return out;
  }

  void _onControl(E2eeRecord rec) {
    switch (rec.kind) {
      case Kind.session:
        final j = _json(rec.payload);
        if (j != null) {
          session = j;
          onSession?.call(j);
          if (!_disposed) notifyListeners();
        }
      case Kind.routes:
        final book = RouteBook.parse(utf8.decode(rec.payload, allowMalformed: true));
        if (book.routes.isNotEmpty) updateRoutes(book);
      default:
        onControl?.call(rec);
    }
  }

  static Map<String, dynamic>? _json(List<int> b) {
    try {
      final j = jsonDecode(utf8.decode(b));
      return j is Map ? j.cast<String, dynamic>() : null;
    } on FormatException {
      return null;
    }
  }
}

enum _Outcome { ended, failed, revoked }
