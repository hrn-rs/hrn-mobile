// pq-e2ee-v1 vectors (spec 12) against the host-built core:
//   cargo build --release --features kat --manifest-path native/hrn_e2ee_ffi/Cargo.toml
// HRN_E2EE_LIB overrides the library path. test/vectors/pq-e2ee-v1.json is a copy of
// crates/edge/e2ee/tests/vectors/pq-e2ee-v1.json at the hrn rev pinned in native/hrn_e2ee_ffi/Cargo.toml;
// CI checks that the copy matches.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/e2ee/ffi.dart';
import 'package:hrn_mobile/core/e2ee/session.dart';

Uint8List hex(String s) {
  final out = Uint8List(s.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String toHex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

List<int> hmac(List<int> key, List<int> data) => Hmac(sha256, key).convert(data).bytes;
List<int> extract(List<int> salt, List<int> ikm) => hmac(salt, ikm);
List<int> expand32(List<int> prk, List<int> info) => hmac(prk, [...info, 1]);

final proto = ascii.encode('hrn-pq-e2ee-v1');

Uint8List seedOf(Map<String, dynamic> rand) =>
    Uint8List.fromList([...hex(rand['e_c']), ...hex(rand['d']), ...hex(rand['z'])]);

/// Copies every buffer as it is freed.
class FreeProbe implements Allocator {
  final freed = <Uint8List>[];
  final _sizes = <int, int>{};
  int allocations = 0;

  @override
  Pointer<T> allocate<T extends NativeType>(int byteCount, {int? alignment}) {
    allocations++;
    final p = calloc.allocate<T>(byteCount, alignment: alignment);
    _sizes[p.address] = byteCount;
    return p;
  }

  @override
  void free(Pointer<NativeType> pointer) {
    final n = _sizes.remove(pointer.address)!;
    freed.add(Uint8List.fromList(pointer.cast<Uint8>().asTypedList(n)));
    calloc.free(pointer);
  }
}

Matcher throwsHc(int code) => throwsA(isA<E2eeException>().having((e) => e.code, 'code', code));

void main() {
  final v = jsonDecode(File('test/vectors/pq-e2ee-v1.json').readAsStringSync()) as Map<String, dynamic>;
  final v2 = (v['V2'] as List).single as Map<String, dynamic>;
  final v3 = (v['V3'] as List).single as Map<String, dynamic>;

  E2eeSession v2Session() {
    final hs = ClientHandshake.startSeeded(hex(v2['psk']), HsMode.paired, seedOf(v2['rand']));
    return hs.finish(hex(v2['sh'])).session as E2eeSession;
  }

  setUpAll(() {
    expect(hc.abiVersion(), 1);
    expect(hc.clientStartSeeded, isNotNull, reason: 'build the core with --features kat');
  });

  test('suite', () => expect(v['suite'], 'hrn-pq-e2ee-v1'));

  group('V1 kdf chain', () {
    for (final c in (v['V1'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'], () {
        final psk = c['name'] == 'pairing'
            ? expand32(extract(ascii.encode('hrn/v1 pair'), hex(c['pair_secret'])), ascii.encode('hrn/v1 pair psk'))
            : hex(c['psk']);
        expect(toHex(psk), c['psk']);
        final prk0 = extract(sha256.convert(proto).bytes, psk);
        expect(toHex(prk0), c['prk0']);
        final kTag = expand32(prk0, ascii.encode('hrn/v1 tag'));
        expect(toHex(kTag), c['k_tag']);

        // The core must derive the same K_tag: check the tag of a ClientHello it builds.
        final mode = c['name'] == 'pairing' ? HsMode.pairing : HsMode.paired;
        final secret = mode == HsMode.pairing ? hex(c['pair_secret']) : hex(c['psk']);
        final hs = ClientHandshake.startSeeded(secret, mode, seedOf(v2['rand']));
        final ch = hs.clientHello;
        hs.abandon();
        expect(ch.length, Hc.chLen);
        expect(ch.sublist(0, 3), [1, 1, mode.byte]);
        final tag = hmac(kTag, [...ch.sublist(0, 3), ...ch.sublist(19, 51), ...sha256.convert(ch.sublist(51)).bytes]);
        expect(toHex(ch.sublist(3, 19)), toHex(tag.sublist(0, 16)));
      });
    }
  });

  test('V2 paired handshake', () {
    final hs = ClientHandshake.startSeeded(hex(v2['psk']), HsMode.paired, seedOf(v2['rand']));
    expect(toHex(hs.clientHello), v2['ch']);
    final r = hs.finish(hex(v2['sh']));
    expect(toHex(r.clientFinished), v2['cf']);
    expect(r.sasKey, isNull);
    r.session.close();
    expect(() => hs.finish(hex(v2['sh'])), throwsHc(Hc.eHandle));
  });

  test('V3 pairing handshake, commit and code', () {
    final hs = ClientHandshake.startSeeded(hex(v3['pair_secret']), HsMode.pairing, seedOf(v3['rand']));
    expect(toHex(hs.clientHello), v3['ch']);
    final r = hs.finish(hex(v3['sh']));
    expect(toHex(r.clientFinished), v3['cf']);
    expect(toHex(r.sasKey!), v3['k_sas']);
    final commit = pairCommit(hex(v3['n_c']));
    expect(toHex(commit), v3['commit']);
    expect(base64Url.encode(commit).replaceAll('=', ''), v3['commit_b64']);
    final code = sasCode(r.sasKey!, hex(v3['n_c']), hex(v3['n_h']));
    expect(code, v3['sas']);
    expect(formatSas(code), v3['sas_text']);
    r.session.close();
  });

  group('V4 records', () {
    final recs = (v['V4'] as List).cast<Map<String, dynamic>>();
    final h2cFirst = recs.firstWhere((r) => r['dir'] == 'h2c' && r['ctr'] == 0);
    for (final r in recs) {
      final name = '${r['dir']} kind ${r['kind']} stream ${r['stream']} ctr ${r['ctr']}';
      final ctr = r['ctr'] as int;
      if (ctr > 1) {
        // Counter 2^32-1 is reachable only after 2^32 records through the ABI.
        test(name, () {}, skip: 'counter not reachable through the C ABI');
        continue;
      }
      test(name, () {
        expect(r['key'], r['dir'] == 'c2h' ? v2['k_c2h'] : v2['k_h2c']);
        final s = v2Session();
        if (r['dir'] == 'c2h') {
          if (ctr == 1) s.seal(Kind.ping, 0, Uint8List(8));
          expect(toHex(s.seal(r['kind'], r['stream'], hex(r['payload']))), r['frame']);
        } else {
          if (ctr == 1) s.open(hex(h2cFirst['frame']));
          final rec = s.open(hex(r['frame']));
          expect(rec.kind, r['kind']);
          expect(rec.stream, r['stream']);
          expect(toHex(rec.payload), r['payload']);
        }
        s.close();
      });
    }

    group('native buffers', () {
      late FreeProbe probe;
      setUp(() => recordAllocator = probe = FreeProbe());
      tearDown(() => recordAllocator = calloc);

      test('seal wipes plaintext and output before freeing', () {
        final s = v2Session();
        final payload = List.filled(64, 0xAB);
        final frame = s.seal(Kind.reqBody, 1, payload);
        expect(frame.length, 64 + Hc.overhead);
        final big = probe.freed.where((b) => b.length >= 64).toList();
        expect(big, hasLength(2));
        expect(big.every((b) => b.every((x) => x == 0)), isTrue);
        s.close();
      });

      test('open wipes the plaintext buffer before freeing', () {
        final s = v2Session();
        final frame = hex(h2cFirst['frame']);
        final rec = s.open(frame);
        expect(rec.payload, isNotEmpty);
        final out = probe.freed.where((b) => b.length == frame.length - Hc.overhead).single;
        expect(out.every((x) => x == 0), isTrue);
        s.close();
      });

      test('an oversized frame kills the session before any native allocation', () {
        final s = v2Session();
        expect(() => s.open(Uint8List(Hc.maxPayload + Hc.overhead + 1)), throwsHc(Hc.eParse));
        expect(s.isClosed, isTrue);
        expect(probe.allocations, 0);
      });

      test('an oversized payload is refused before any native allocation', () {
        final s = v2Session();
        expect(() => s.seal(Kind.reqBody, 1, Uint8List(Hc.maxPayload + 1)), throwsHc(Hc.eArg));
        expect(s.isClosed, isFalse);
        expect(probe.allocations, 0);
        s.close();
      });
    });

    test('ctr 0 frame opened at ctr 1 fails and kills the session', () {
      final s = v2Session();
      s.open(hex(h2cFirst['frame']));
      expect(() => s.open(hex(h2cFirst['frame'])), throwsHc(Hc.eAuth));
      expect(s.isClosed, isTrue);
    });
  });

  group('V5 negative (client side)', () {
    for (final c in (v['V5'] as List).cast<Map<String, dynamic>>()) {
      final name = c['name'] as String;
      switch (c['check']) {
        case 'client_sh':
          test(name, () {
            final hs = ClientHandshake.startSeeded(hex(c['psk']), HsMode.paired, seedOf(c['rand']));
            final want = switch (c['expect']) {
              'HS_BAD_KEY' => Hc.eBadKey,
              'PARSE' => Hc.eParse,
              'HS_AUTH' => Hc.eAuth,
              final e => fail('unmapped $e'),
            };
            expect(() => hs.finish(hex(c['input'])), throwsHc(want));
          });
        case 'record_open':
          // c2h frames are opened by the host; the client's reorder case is in V4 above.
          test(name, () {}, skip: 'host-side check');
        default:
          test(name, () {}, skip: 'host-side check (${c['check']})');
      }
    }
  });

  group('V7 pair link', () {
    for (final c in (v['V7'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'], () {
        final url = c['url'] as String;
        expect(url.length, c['chars']);
        expect(url, '${c['route']}#${c['fragment']}');
        expect(encodePairFragment(hex(c['pair_secret'])), c['fragment']);
        expect(toHex(decodePairFragment(c['fragment'])!), c['pair_secret']);
      });
    }

    test('malformed fragments', () {
      final good = (v['V7'] as List).first['fragment'] as String;
      expect(decodePairFragment(good.substring(1)), isNull);
      expect(decodePairFragment('${good}A'), isNull);
      expect(decodePairFragment('B${good.substring(1)}'), isNull, reason: 'version byte must be 1');
      expect(decodePairFragment(good.replaceRange(5, 6, '+')), isNull);
    });
  });

  test('misuse maps to error codes', () {
    expect(() => ClientHandshake.start(Uint8List(31), HsMode.paired), throwsHc(Hc.eArg));
    final secret = Uint8List.fromList(List.filled(32, 7));
    final hs = ClientHandshake.start(secret, HsMode.paired);
    expect(secret.every((b) => b == 0), isTrue);
    expect(hs.clientHello.length, Hc.chLen);
    hs.abandon();
    expect(() => hs.finish(Uint8List(Hc.shLen)), throwsHc(Hc.eHandle));
    final s = v2Session();
    expect(() => s.seal(Kind.reqBody, 1, Uint8List(Hc.maxPayload + 1)), throwsHc(Hc.eArg));
    s.close();
    expect(() => s.seal(Kind.req, 1, const []), throwsHc(Hc.eHandle));
  });
}
