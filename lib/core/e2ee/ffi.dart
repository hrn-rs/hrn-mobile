import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;

/// Status codes of `native/hrn_e2ee_ffi/include/hrn_e2ee.h`.
abstract final class Hc {
  static const ok = 0;
  static const eArg = -1;
  static const eHandle = -2;
  static const eParse = -3;
  static const eAuth = -4;
  static const eBadKey = -5;
  static const eSpace = -6;
  static const eExhausted = -7;
  static const eRng = -8;

  static const chLen = 1235;
  static const shLen = 1153;
  static const cfLen = 33;
  static const overhead = 21;
  static const maxPayload = 65531;
  static const sasKeyLen = 32;

  static const abiVersion = 1;

  static String name(int code) => switch (code) {
    ok => 'OK',
    eArg => 'ARG',
    eHandle => 'HANDLE',
    eParse => 'PARSE',
    eAuth => 'AUTH',
    eBadKey => 'BADKEY',
    eSpace => 'SPACE',
    eExhausted => 'EXHAUSTED',
    eRng => 'RNG',
    _ => 'UNKNOWN($code)',
  };
}

typedef _AbiVersionC = Int32 Function();
typedef _AbiVersion = int Function();
typedef _StartC = Int32 Function(Pointer<Uint8>, Size, Uint8, Pointer<Uint64>, Pointer<Uint8>);
typedef _Start = int Function(Pointer<Uint8>, int, int, Pointer<Uint64>, Pointer<Uint8>);
typedef _StartSeededC = Int32 Function(
  Pointer<Uint8>,
  Size,
  Uint8,
  Pointer<Uint8>,
  Size,
  Pointer<Uint64>,
  Pointer<Uint8>,
);
typedef _StartSeeded = int Function(Pointer<Uint8>, int, int, Pointer<Uint8>, int, Pointer<Uint64>, Pointer<Uint8>);
typedef _FinishC = Int32 Function(Uint64, Pointer<Uint8>, Size, Pointer<Uint8>, Pointer<Uint64>, Pointer<Uint8>);
typedef _Finish = int Function(int, Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint64>, Pointer<Uint8>);
typedef _SasC = Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint32>);
typedef _Sas = int Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint32>);
typedef _SealC = Int32 Function(Uint64, Uint8, Uint32, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Pointer<Size>);
typedef _Seal = int Function(int, int, int, Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Size>);
typedef _OpenC = Int32 Function(
  Uint64,
  Pointer<Uint8>,
  Size,
  Pointer<Uint8>,
  Pointer<Uint32>,
  Pointer<Uint8>,
  Size,
  Pointer<Size>,
);
typedef _Open = int Function(
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  Pointer<Uint32>,
  Pointer<Uint8>,
  int,
  Pointer<Size>,
);
typedef _FreeC = Void Function(Uint64);
typedef _Free = void Function(int);

/// Typed entry points of the native pq-e2ee-v1 core.
final class HcBindings {
  HcBindings(DynamicLibrary lib)
    : abiVersion = lib.lookupFunction<_AbiVersionC, _AbiVersion>('hc_abi_version'),
      clientStart = lib.lookupFunction<_StartC, _Start>('hc_client_start'),
      clientFinish = lib.lookupFunction<_FinishC, _Finish>('hc_client_finish'),
      sas = lib.lookupFunction<_SasC, _Sas>('hc_sas'),
      seal = lib.lookupFunction<_SealC, _Seal>('hc_seal'),
      open = lib.lookupFunction<_OpenC, _Open>('hc_open'),
      free = lib.lookupFunction<_FreeC, _Free>('hc_free'),
      clientStartSeeded = lib.providesSymbol('hc_client_start_seeded')
          ? lib.lookupFunction<_StartSeededC, _StartSeeded>('hc_client_start_seeded')
          : null;

  final int Function() abiVersion;
  final int Function(Pointer<Uint8> secret, int secretLen, int mode, Pointer<Uint64> outHs, Pointer<Uint8> outCh)
  clientStart;
  final int Function(
    int hs,
    Pointer<Uint8> sh,
    int shLen,
    Pointer<Uint8> outCf,
    Pointer<Uint64> outSess,
    Pointer<Uint8> outSasKey,
  )
  clientFinish;
  final int Function(Pointer<Uint8> sasKey, Pointer<Uint8> nC, Pointer<Uint8> nH, Pointer<Uint32> outCode) sas;
  final int Function(
    int sess,
    int kind,
    int stream,
    Pointer<Uint8> pt,
    int ptLen,
    Pointer<Uint8> out,
    int outCap,
    Pointer<Size> outLen,
  )
  seal;
  final int Function(
    int sess,
    Pointer<Uint8> ct,
    int ctLen,
    Pointer<Uint8> outKind,
    Pointer<Uint32> outStream,
    Pointer<Uint8> out,
    int outCap,
    Pointer<Size> outLen,
  )
  open;
  final void Function(int handle) free;

  /// Only in builds with the `kat` feature (host test builds).
  final int Function(Pointer<Uint8>, int, int, Pointer<Uint8>, int, Pointer<Uint64>, Pointer<Uint8>)? clientStartSeeded;
}

HcBindings? _bindings;

/// The process-wide bindings, opened on first use.
HcBindings get hc => _bindings ??= _load();

/// Opens a specific library file; for tests that build the core themselves.
void useHcLibrary(String path) => _bindings = HcBindings(DynamicLibrary.open(path));

HcBindings _load() {
  final b = HcBindings(_openLibrary());
  final v = b.abiVersion();
  if (v != Hc.abiVersion) {
    throw StateError('hrn_e2ee ABI $v, expected ${Hc.abiVersion}');
  }
  return b;
}

/// `HRN_E2EE_LIB`, honoured only in debug builds and in builds with `--dart-define=HRN_TEST_FFI=true`.
@visibleForTesting
String? libraryOverride(
  Map<String, String> env, {
  bool allowed = kDebugMode || const bool.fromEnvironment('HRN_TEST_FFI'),
}) {
  if (!allowed) return null;
  final v = env['HRN_E2EE_LIB'];
  return v == null || v.isEmpty ? null : v;
}

DynamicLibrary _openLibrary() {
  final override = libraryOverride(Platform.environment);
  if (override != null) return DynamicLibrary.open(override);
  if (Platform.isAndroid) return DynamicLibrary.open('libhrn_e2ee.so');
  // iOS links the static core into Runner (ios/HrnE2ee/HrnE2ee.xcconfig).
  if (Platform.isIOS) return DynamicLibrary.process();
  final name = Platform.isWindows
      ? 'hrn_e2ee.dll'
      : Platform.isMacOS
      ? 'libhrn_e2ee.dylib'
      : 'libhrn_e2ee.so';
  return DynamicLibrary.open('native/hrn_e2ee_ffi/target/release/$name');
}
