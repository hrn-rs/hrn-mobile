// Runs against an isolated daemon started by harness-wt/pw/pq_daemon.js; skipped without HRN_LIVE_STATE.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/api/api_client.dart';
import 'package:hrn_mobile/core/api/event_stream.dart';
import 'package:hrn_mobile/core/e2ee/session.dart';
import 'package:hrn_mobile/core/transport/connection.dart';
import 'package:hrn_mobile/core/transport/pairing.dart';
import 'package:hrn_mobile/core/transport/routes.dart';

void main() {
  final statePath = Platform.environment['HRN_LIVE_STATE'];
  final skip = statePath == null ? 'set HRN_LIVE_STATE to a pq_daemon.js state file' : null;

  test(
    'pair, reconnect without gaps, revoke',
    () async {
      final st = jsonDecode(File(statePath!).readAsStringSync()) as Map<String, dynamic>;
      final http = HttpClient();
      Future<Object?> admin(String method, String path, [Object? body]) async {
        final req = await http.openUrl(method, Uri.parse('http://${st['admin']}$path'));
        req.headers.set('Authorization', 'Bearer ${st['token']}');
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final res = await req.close();
        final text = await res.transform(utf8.decoder).join();
        expect(res.statusCode, lessThan(300), reason: '$method $path -> $text');
        return text.isEmpty ? null : jsonDecode(text);
      }

      final pairing = (await admin('POST', '/v1/remote/pairings', {'role': 'control', 'ttl_secs': 300}))! as Map;
      final link = Uri.parse(pairing['url'] as String);
      final secret = decodePairFragment(link.fragment)!;
      final route = bootstrapRoute(link.removeFragment())!;
      final ps = PairingSession(pairSecret: secret, route: route, label: 'Pixel - hrn app', platform: 'android');
      final granted = ps.run();
      Map confirm;
      do {
        confirm = (await admin('GET', '/v1/remote/pairings/${pairing['id']}?wait_ms=5000'))! as Map;
      } while (confirm['state'] == 'waiting');
      expect(confirm['state'], 'confirm');
      final req = confirm['request'] as Map;
      expect(req['code'], ps.code.toString().padLeft(6, '0'));
      expect(req['label'], 'Pixel - hrn app');
      expect(ps.step, PairStep.code);
      await admin('POST', '/v1/remote/pairings/${pairing['id']}/decide', {'req_id': req['req_id'], 'allow': true});
      final grant = await granted;
      expect(grant.role, 'control');

      final psk = grant.psk;
      final conn = HostConnection(
        secret: () async => Uint8List.fromList(psk),
        routes: RouteBook([route, ...grant.routes.routes]),
      );
      final api = HrnApi.overTunnel(conn);
      final me = await api.me();
      expect(me, isNotNull);
      final devices = (await admin('GET', '/v1/remote/devices'))! as List;
      final dev = devices.cast<Map>().firstWhere((d) => d['id'] == grant.devId);
      expect(dev['state'], 'active');

      final tab = st['tab'] as String;
      final seqs = <int>[];
      final rs = ResumableStream(
        api: api,
        path: '/api/mux/tabs/$tab/events',
        onFrame: (f) {
          final s = int.tryParse(f.id ?? '');
          if (s != null) seqs.add(s);
        },
      )..start();
      await api.sendPrompt(tab, 'first');
      await _until(() => seqs.length >= 3, what: 'first events $seqs ${conn.phase}');
      final before = seqs.length;

      final phases = <ConnPhase>[];
      conn.addListener(() => phases.add(conn.phase));
      final dropped = DateTime.now();
      conn.dropSocket();
      await _until(
        () => phases.contains(ConnPhase.racing) && conn.phase == ConnPhase.established,
        limit: const Duration(seconds: 5),
        what: 'reconnect $phases ${conn.phase}',
      );
      final took = DateTime.now().difference(dropped);
      expect(took, lessThan(const Duration(seconds: 5)));
      await api.sendPrompt(tab, 'second');
      await _until(() => seqs.length > before + 2, limit: const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(seconds: 2));
      for (var i = 1; i < seqs.length; i++) {
        expect(seqs[i], seqs[i - 1] + 1, reason: 'no gap or repeat: $seqs');
      }

      await admin('POST', '/v1/remote/devices/${grant.devId}/revoke');
      await _until(() => conn.phase == ConnPhase.revoked, what: 'revoked ${conn.phase}');
      rs.stop();
      http.close();
      // ignore: avoid_print
      print('reconnect took ${took.inMilliseconds} ms, ${seqs.length} events ${seqs.first}..${seqs.last}');
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<void> _until(bool Function() cond, {Duration limit = const Duration(seconds: 15), String what = ''}) async {
  final end = DateTime.now().add(limit);
  while (!cond()) {
    if (DateTime.now().isAfter(end)) throw StateError('condition not met in $limit: $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
