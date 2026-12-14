import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../e2ee/session.dart';
import 'connection.dart';
import 'pipe.dart';
import 'racer.dart';
import 'routes.dart';
import 'tunnel.dart';

/// Phone side of spec 3.4: SCANNED -> HANDSHAKE(pairing) -> CODE_SHOWN -> GRANT | DENIED.
enum PairStep { connecting, code, granted, denied, expired, failed }

class PairGrant {
  const PairGrant({
    required this.devId,
    required this.psk,
    required this.role,
    required this.hostUuid,
    required this.hostName,
    required this.routes,
  });

  final String devId;
  final Uint8List psk;
  final String role;
  final String hostUuid;
  final String hostName;
  final RouteBook routes;

  static PairGrant? parse(Object? j) {
    if (j is! Map) return null;
    final psk = _b64(j['psk']);
    final devId = j['dev_id'];
    final hostUuid = j['host_uuid'];
    if (psk == null || psk.length != 32 || devId is! String || hostUuid is! String) return null;
    return PairGrant(
      devId: devId,
      psk: psk,
      role: j['role'] is String ? j['role'] as String : 'view',
      hostUuid: hostUuid,
      hostName: j['host_name'] is String ? j['host_name'] as String : '',
      routes: RouteBook.parse(j['routes']),
    );
  }
}

Uint8List? _b64(Object? s) {
  if (s is! String) return null;
  try {
    return base64Url.decode(base64Url.normalize(s.replaceAll('+', '-').replaceAll('/', '_')));
  } on FormatException {
    return null;
  }
}

String _b64u(List<int> b) => base64Url.encode(b).replaceAll('=', '');

class PairingSession extends ChangeNotifier {
  PairingSession({
    required Uint8List pairSecret,
    required this.route,
    required this.label,
    required this.platform,
    this._opener,
    this._handshake,
    Random? random,
  }) : _secret = Uint8List.fromList(pairSecret),
       _random = random ?? Random.secure();

  final HostRoute route;
  final String label;
  final String platform;
  final Uint8List _secret;
  final PipeOpener? _opener;
  final HandshakeStarter? _handshake;
  final Random _random;

  PairStep step = PairStep.connecting;
  int? code;
  String? deniedReason;
  PairGrant? grant;
  HostConnection? _conn;
  Uint8List? _sasKey;
  Uint8List? _nC;
  Tunnel? _tunnel;
  final _done = Completer<PairGrant>();

  Future<PairGrant> run() {
    final conn = HostConnection(
      secret: () async => Uint8List.fromList(_secret),
      routes: RouteBook([route]),
      mode: HsMode.pairing,
      reconnect: false,
      racer: _opener == null ? null : RouteRacer(_opener),
      handshake: _handshake,
      onEstablished: _established,
      onControl: _control,
    );
    _conn = conn;
    conn.addListener(() {
      if (conn.phase == ConnPhase.failed || conn.phase == ConnPhase.closed || conn.phase == ConnPhase.revoked) {
        if (step == PairStep.connecting || step == PairStep.code) {
          _finish(conn.failure == ConnFailure.unknownKey ? PairStep.expired : PairStep.failed);
        }
      }
    });
    conn.start();
    return _done.future;
  }

  void _established(Tunnel t, HandshakeResult hs) {
    _tunnel = t;
    _sasKey = Uint8List.fromList(hs.sasKey!);
    final nC = Uint8List.fromList([for (var i = 0; i < 16; i++) _random.nextInt(256)]);
    _nC = nC;
    t.sendJson(Kind.hello, {'label': label, 'platform': platform, 'commit': _b64u(pairCommit(nC))});
  }

  void _control(E2eeRecord rec) {
    final t = _tunnel;
    switch (rec.kind) {
      case Kind.pairNonce:
        final nH = _b64((rec.json as Map?)?['n_h']);
        final key = _sasKey;
        final nC = _nC;
        _sasKey = null;
        _nC = null;
        if (t == null || key == null || nC == null || nH == null || nH.length != 16) {
          key?.fillRange(0, key.length, 0);
          t?.close('PROTOCOL');
          _finish(PairStep.failed);
          return;
        }
        try {
          code = sasCode(key, nC, nH);
        } finally {
          key.fillRange(0, key.length, 0);
        }
        t.sendJson(Kind.pairReveal, {'n_c': _b64u(nC)});
        nC.fillRange(0, nC.length, 0);
      case Kind.pairState:
        if ((rec.json as Map?)?['state'] == 'confirm' && code != null) {
          step = PairStep.code;
          notifyListeners();
        }
      case Kind.grant:
        final g = PairGrant.parse(rec.json);
        if (g == null) {
          _finish(PairStep.failed);
          return;
        }
        grant = g;
        _finish(PairStep.granted);
      case Kind.denied:
        final r = (rec.json as Map?)?['reason'];
        deniedReason = r is String ? r : 'denied';
        _finish(PairStep.denied);
      case Kind.close:
        final c = (rec.json as Map?)?['code'];
        if (c == 'PAIR_FAIL') _finish(PairStep.failed);
    }
  }

  void _finish(PairStep s) {
    if (_done.isCompleted) return;
    step = s;
    _secret.fillRange(0, _secret.length, 0);
    final g = grant;
    if (s == PairStep.granted && g != null) {
      _done.complete(g);
    } else {
      _done.completeError(PairFailed(s, deniedReason));
    }
    unawaited(_conn?.stop());
    notifyListeners();
  }

  Future<void> cancel() async {
    _finish(PairStep.failed);
  }

  @override
  void dispose() {
    unawaited(_conn?.stop());
    super.dispose();
  }
}

class PairFailed implements Exception {
  const PairFailed(this.step, [this.reason]);
  final PairStep step;
  final String? reason;

  @override
  String toString() => 'PairFailed(${step.name}${reason == null ? '' : ', $reason'})';
}
