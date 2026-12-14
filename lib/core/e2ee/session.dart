import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'ffi.dart';

/// Record kinds of pq-e2ee-v1 (spec 3.6).
abstract final class Kind {
  static const req = 0x10;
  static const reqBody = 0x11;
  static const reqEnd = 0x12;
  static const resHead = 0x20;
  static const resData = 0x21;
  static const resEnd = 0x22;
  static const resErr = 0x23;
  static const cancel = 0x30;
  static const window = 0x31;
  static const ping = 0x40;
  static const pong = 0x41;
  static const session = 0x50;
  static const routes = 0x51;
  static const hello = 0x52;
  static const pairNonce = 0x53;
  static const pairReveal = 0x54;
  static const pairState = 0x55;
  static const grant = 0x56;
  static const denied = 0x57;
  static const close = 0x60;
  static const revoked = 0x61;
}

/// Handshake mode byte of the ClientHello.
enum HsMode {
  paired(0, 32),
  pairing(1, 16);

  const HsMode(this.byte, this.secretLen);
  final int byte;
  final int secretLen;
}

class E2eeException implements Exception {
  const E2eeException(this.op, this.code);

  final String op;
  final int code;

  bool get isAuth => code == Hc.eAuth;

  @override
  String toString() => 'E2eeException($op: ${Hc.name(code)})';
}

class E2eeRecord {
  const E2eeRecord(this.kind, this.stream, this.payload);

  final int kind;
  final int stream;
  final Uint8List payload;

  String get text => utf8.decode(payload);
  Object? get json => jsonDecode(text);

  @override
  String toString() => 'E2eeRecord(0x${kind.toRadixString(16)}, $stream, ${payload.length} B)';
}

Pointer<Uint8> _copyIn(Allocator a, List<int> bytes) {
  final p = a<Uint8>(bytes.isEmpty ? 1 : bytes.length);
  p.asTypedList(bytes.isEmpty ? 1 : bytes.length).setAll(0, bytes);
  return p;
}

/// Backs the record arenas; tests swap in an allocator that inspects buffers on free.
@visibleForTesting
Allocator recordAllocator = calloc;

void _wipe(Pointer<Uint8> p, int len) {
  final n = len == 0 ? 1 : len;
  p.asTypedList(n).fillRange(0, n, 0);
}

void _check(String op, int rc) {
  if (rc != Hc.ok) throw E2eeException(op, rc);
}

/// Seals outgoing and opens incoming records of one session.
abstract interface class RecordCodec {
  Uint8List seal(int kind, int stream, List<int> payload);

  /// Throws [E2eeException]; the session is dead after any error.
  E2eeRecord open(List<int> frame);
  void close();
}

/// The client side of one handshake attempt.
abstract interface class ClientHs {
  Uint8List get clientHello;
  HandshakeResult finish(List<int> serverHello);
  void abandon();
}

/// A client handshake in flight: [clientHello] goes out, the ServerHello comes back into [finish].
class ClientHandshake implements ClientHs {
  ClientHandshake._(this._hs, this.mode, this.clientHello);

  int? _hs;
  final HsMode mode;
  @override
  final Uint8List clientHello;

  /// Starts a handshake. The native side copies [secret] and zeroizes its copy;
  /// [secret] itself is overwritten with zeros once the call returns.
  static ClientHandshake start(Uint8List secret, HsMode mode) {
    try {
      return _start(secret, mode, null);
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  /// Deterministic start for test vectors: seed = e_c_priv(32) ‖ mlkem_d(32) ‖ mlkem_z(32).
  /// Needs a core built with the `kat` feature.
  static ClientHandshake startSeeded(List<int> secret, HsMode mode, List<int> seed) => _start(secret, mode, seed);

  static ClientHandshake _start(List<int> secret, HsMode mode, List<int>? seed) {
    final b = hc;
    return using((arena) {
      final sec = _copyIn(arena, secret);
      final outHs = arena<Uint64>();
      final ch = arena<Uint8>(Hc.chLen);
      try {
        final int rc;
        if (seed == null) {
          rc = b.clientStart(sec, secret.length, mode.byte, outHs, ch);
        } else {
          final seeded = b.clientStartSeeded;
          if (seeded == null) throw StateError('hrn_e2ee was built without the kat feature');
          rc = seeded(sec, secret.length, mode.byte, _copyIn(arena, seed), seed.length, outHs, ch);
        }
        _check('client_start', rc);
        return ClientHandshake._(outHs.value, mode, Uint8List.fromList(ch.asTypedList(Hc.chLen)));
      } finally {
        sec.asTypedList(secret.isEmpty ? 1 : secret.length).fillRange(0, secret.isEmpty ? 1 : secret.length, 0);
      }
    });
  }

  /// Verifies the ServerHello. The handshake handle is spent whatever the result:
  /// a failed handshake starts over with a fresh ClientHello.
  @override
  HandshakeResult finish(List<int> serverHello) {
    final hs = _hs;
    if (hs == null) throw const E2eeException('client_finish', Hc.eHandle);
    _hs = null;
    return using((arena) {
      final sh = _copyIn(arena, serverHello);
      final cf = arena<Uint8>(Hc.cfLen);
      final outSess = arena<Uint64>();
      final sasKey = arena<Uint8>(Hc.sasKeyLen);
      try {
        _check('client_finish', hc.clientFinish(hs, sh, serverHello.length, cf, outSess, sasKey));
        return HandshakeResult(
          Uint8List.fromList(cf.asTypedList(Hc.cfLen)),
          E2eeSession._(outSess.value),
          mode == HsMode.pairing ? Uint8List.fromList(sasKey.asTypedList(Hc.sasKeyLen)) : null,
        );
      } finally {
        sasKey.asTypedList(Hc.sasKeyLen).fillRange(0, Hc.sasKeyLen, 0);
      }
    });
  }

  /// Drops a handshake that will not be finished.
  @override
  void abandon() {
    final hs = _hs;
    _hs = null;
    if (hs != null) hc.free(hs);
  }
}

class HandshakeResult {
  const HandshakeResult(this.clientFinished, this.session, this.sasKey);

  final Uint8List clientFinished;
  final RecordCodec session;

  /// K_sas in pairing mode, null for a paired session.
  final Uint8List? sasKey;
}

/// An established session: sealing and opening records with the session's counters.
/// Any error from [open] other than [Hc.eSpace] kills the session.
class E2eeSession implements RecordCodec {
  E2eeSession._(this._sess);

  int? _sess;

  bool get isClosed => _sess == null;

  int get _handle {
    final s = _sess;
    if (s == null) throw const E2eeException('session', Hc.eHandle);
    return s;
  }

  @override
  Uint8List seal(int kind, int stream, List<int> payload) {
    final s = _handle;
    if (payload.length > Hc.maxPayload) throw const E2eeException('seal', Hc.eArg);
    return using((arena) {
      final pt = _copyIn(arena, payload);
      final cap = payload.length + Hc.overhead;
      final out = arena<Uint8>(cap);
      try {
        final outLen = arena<Size>();
        _check('seal', hc.seal(s, kind, stream, pt, payload.length, out, cap, outLen));
        return Uint8List.fromList(out.asTypedList(outLen.value));
      } finally {
        _wipe(pt, payload.length);
        _wipe(out, cap);
      }
    }, recordAllocator);
  }

  @override
  E2eeRecord open(List<int> frame) {
    final s = _handle;
    if (frame.length > Hc.maxPayload + Hc.overhead) {
      close();
      throw const E2eeException('open', Hc.eParse);
    }
    return using((arena) {
      final ct = _copyIn(arena, frame);
      final cap = frame.length > Hc.overhead ? frame.length - Hc.overhead : 1;
      final out = arena<Uint8>(cap);
      try {
        final kind = arena<Uint8>();
        final stream = arena<Uint32>();
        final outLen = arena<Size>();
        final rc = hc.open(s, ct, frame.length, kind, stream, out, cap, outLen);
        if (rc != Hc.ok) {
          close();
          throw E2eeException('open', rc);
        }
        return E2eeRecord(kind.value, stream.value, Uint8List.fromList(out.asTypedList(outLen.value)));
      } finally {
        _wipe(out, cap);
      }
    }, recordAllocator);
  }

  @override
  void close() {
    final s = _sess;
    _sess = null;
    if (s != null) hc.free(s);
  }
}

/// `SHA256("hrn/v1 commit" ‖ n_c)` for the pairing HELLO (spec 3.4).
Uint8List pairCommit(List<int> nC) =>
    Uint8List.fromList(crypto.sha256.convert([...ascii.encode('hrn/v1 commit'), ...nC]).bytes);

/// The 6-digit code both screens show.
int sasCode(List<int> sasKey, List<int> nC, List<int> nH) {
  if (sasKey.length != 32 || nC.length != 16 || nH.length != 16) {
    throw const E2eeException('sas', Hc.eArg);
  }
  return using((arena) {
    final key = _copyIn(arena, sasKey);
    final out = arena<Uint32>();
    try {
      _check('sas', hc.sas(key, _copyIn(arena, nC), _copyIn(arena, nH), out));
      return out.value;
    } finally {
      key.asTypedList(32).fillRange(0, 32, 0);
    }
  });
}

/// "482 913".
String formatSas(int code) {
  final s = code.toString().padLeft(6, '0');
  return '${s.substring(0, 3)} ${s.substring(3)}';
}

/// Pair link fragment: `v(0x01) ‖ pair_secret(16)` as unpadded base64url, 23 chars (spec 3.5).
String encodePairFragment(List<int> pairSecret) {
  if (pairSecret.length != 16) throw ArgumentError('pair secret must be 16 bytes');
  return base64Url.encode([1, ...pairSecret]).replaceAll('=', '');
}

/// The 16-byte pair secret, or null for anything that is not a v1 fragment.
Uint8List? decodePairFragment(String fragment) {
  if (fragment.length != 23 || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(fragment)) return null;
  final Uint8List raw;
  try {
    raw = base64Url.decode('$fragment=');
  } on FormatException {
    return null;
  }
  if (raw.length != 17 || raw[0] != 1) return null;
  return Uint8List.sublistView(raw, 1);
}
