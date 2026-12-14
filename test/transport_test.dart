import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/api/api_client.dart';
import 'package:hrn_mobile/core/api/event_stream.dart';
import 'package:hrn_mobile/core/e2ee/session.dart';
import 'package:hrn_mobile/core/transport/connection.dart';
import 'package:hrn_mobile/core/transport/http_client.dart';
import 'package:hrn_mobile/core/transport/pipe.dart';
import 'package:hrn_mobile/core/transport/racer.dart';
import 'package:hrn_mobile/core/transport/routes.dart';
import 'package:hrn_mobile/core/transport/tunnel.dart';

import 'support/fake_pipe.dart';

final lan = HostRoute(RouteKind.lan, Uri.parse('ws://192.168.1.20:48787/ws/c'));
final ts = HostRoute(RouteKind.tailscale, Uri.parse('ws://100.101.2.3:48787/ws/c'));
final relay = HostRoute(RouteKind.relay, Uri.parse('wss://relay.example.net/h/x/ws/c'));
final book = RouteBook([lan, ts, relay]);

HostConnection conn(
  FakeNet net, {
  RouteBook? routes,
  HsMode mode = HsMode.paired,
  bool reconnect = true,
  Duration pingEvery = const Duration(seconds: 25),
  Duration pongTimeout = const Duration(seconds: 10),
  List<int> backoff = const [0, 0, 0],
}) => HostConnection(
  secret: () async => Uint8List(32),
  routes: routes ?? RouteBook([lan]),
  mode: mode,
  reconnect: reconnect,
  racer: RouteRacer(net.open, stagger: const Duration(milliseconds: 5)),
  handshake: FakeHs.start,
  pingEvery: pingEvery,
  pongTimeout: pongTimeout,
  backoff: backoff,
);

/// A host that answers every request on [pipe] with [respond].
void serve(FakePipe pipe, void Function(FakePipe pipe, int stream, Map<String, dynamic> req, List<int> body) respond) {
  final bodies = <int, List<int>>{};
  final heads = <int, Map<String, dynamic>>{};
  pipe.toHost.stream.listen((m) {
    if (m is! Uint8List || isHandshake(m)) return;
    final r = PlainCodec.parse(m);
    switch (r.kind) {
      case Kind.req:
        heads[r.stream] = (jsonDecode(utf8.decode(r.payload)) as Map).cast<String, dynamic>();
        bodies[r.stream] = [];
      case Kind.reqBody:
        bodies[r.stream]!.addAll(r.payload);
      case Kind.reqEnd:
        respond(pipe, r.stream, heads[r.stream]!, bodies[r.stream]!);
    }
  });
}

void ok(FakePipe p, int stream, Object json) {
  p.hostJson(Kind.resHead, stream, {
    's': 200,
    'h': {'content-type': 'application/json'},
  });
  p.hostRecord(Kind.resData, stream, utf8.encode(jsonEncode(json)));
  p.hostRecord(Kind.resEnd, stream);
}

void main() {
  group('routes', () {
    test('route book parses and drops junk', () {
      final b = RouteBook.parse(
        jsonEncode({
          'v': 1,
          'routes': [
            {'k': 'lan', 'url': 'ws://192.168.1.20:48787/ws/c'},
            {'k': 'nope', 'url': 'ws://x/ws/c'},
            {'k': 'relay', 'url': 'https://not-a-ws/'},
            {'k': 'relay', 'url': 'wss://relay.example.net/h/x/ws/c'},
          ],
        }),
      );
      expect(b.routes.map((r) => r.kind), [RouteKind.lan, RouteKind.relay]);
      expect(RouteBook.parse({'v': 2, 'routes': []}).routes, isEmpty);
      expect(RouteBook.parse(b.toJson()).routes, b.routes);
    });

    test('race order: last winner, tailscale, lan, relay', () {
      expect(book.raceOrder(), [ts, lan, relay]);
      expect(book.raceOrder(lastWinner: relay), [relay, ts, lan]);
      final other = HostRoute(RouteKind.lan, Uri.parse('ws://10.0.2.2:1/ws/c'));
      expect(book.raceOrder(lastWinner: other), [other, ts, lan, relay]);
      expect(book.raceOrder(lastWinner: lan), [lan, ts, relay]);
    });

    test('bootstrap route from the pair link page', () {
      expect(
        bootstrapRoute(Uri.parse('https://relay.example.net/h/MNLx9x-A2xI9_GgraDfiIslShEP5u0qv/')),
        HostRoute(RouteKind.relay, Uri.parse('wss://relay.example.net/h/MNLx9x-A2xI9_GgraDfiIslShEP5u0qv/ws/c')),
      );
      expect(
        bootstrapRoute(Uri.parse('http://192.168.100.200:48787/')),
        HostRoute(RouteKind.lan, Uri.parse('ws://192.168.100.200:48787/ws/c')),
      );
      expect(bootstrapRoute(Uri.parse('http://100.101.2.3:48787/'))!.kind, RouteKind.tailscale);
      expect(bootstrapRoute(Uri.parse('ftp://x/')), isNull);
    });
  });

  group('racer', () {
    test('staggers by 300 ms, keeps 2 in flight, first open wins, losers closed', () {
      fakeAsync((fa) {
        final starts = <String, Duration>{};
        final pipes = <FakePipe>[];
        final gates = <String, Completer<RecordPipe>>{};
        Future<RecordPipe> open(Uri u) {
          starts[u.host] = fa.elapsed;
          final c = Completer<RecordPipe>();
          gates[u.host] = c;
          return c.future;
        }

        RaceWin? win;
        RouteRacer(open).race([ts, lan, relay]).then((w) => win = w);
        fa.elapse(const Duration(milliseconds: 299));
        expect(starts.keys, ['100.101.2.3']);
        fa.elapse(const Duration(milliseconds: 1));
        expect(starts.keys, ['100.101.2.3', '192.168.1.20']);
        fa.elapse(const Duration(milliseconds: 600));
        expect(starts.length, 2, reason: 'never more than 2 in flight');
        final p = FakePipe(lan.url);
        pipes.add(p);
        gates['192.168.1.20']!.complete(p);
        fa.flushMicrotasks();
        expect(win!.route, lan);
        final late = FakePipe(ts.url);
        gates['100.101.2.3']!.complete(late);
        fa.flushMicrotasks();
        expect(late.isClosed, isTrue);
        expect(starts.length, 2, reason: 'nothing starts after a win');
      });
    });

    test('a failure starts the next route at once; timeouts 1.5 s direct, 8 s relay', () {
      fakeAsync((fa) {
        final starts = <String, Duration>{};
        Future<RecordPipe> open(Uri u) {
          starts[u.host] = fa.elapsed;
          if (u.host == '100.101.2.3') return Future.error(const SocketLikeError('refused'));
          return Completer<RecordPipe>().future;
        }

        Object? err;
        RouteRacer(open).race([ts, lan, relay]).catchError((Object e) {
          err = e;
          return RaceWin(relay, FakePipe(relay.url));
        });
        fa.flushMicrotasks();
        expect(starts['192.168.1.20'], Duration.zero);
        fa.elapse(const Duration(milliseconds: 300));
        expect(starts['relay.example.net'], const Duration(milliseconds: 300));
        fa.elapse(const Duration(milliseconds: 1200));
        expect(err, isNull, reason: 'lan times out at 1.5 s, relay still has time');
        fa.elapse(const Duration(milliseconds: 6799));
        expect(err, isNull, reason: 'relay started at 300 ms, times out at 8.3 s');
        fa.elapse(const Duration(milliseconds: 1));
        expect(err, isA<RaceFailed>());
        expect((err! as RaceFailed).errors.length, 3);
      });
    });
  });

  test('retry table of spec 4.4', () {
    expect(retryable('GET', '/api/mux/tabs/t1/events?after_seq=4'), isTrue);
    expect(retryable('POST', '/api/mux/tabs/t1/prompt'), isTrue);
    expect(retryable('POST', '/api/mux/tabs/t1/approve'), isTrue);
    expect(retryable('POST', '/api/mux/tabs/t1/ask'), isTrue);
    expect(retryable('POST', '/api/mux/tabs/t1/cancel'), isTrue);
    expect(retryable('POST', '/api/mux/tabs/t1/close'), isTrue);
    expect(retryable('DELETE', '/api/mux/tabs/t1/queue/q1'), isTrue);
    expect(retryable('POST', '/api/mux/tabs/t1/queue/q1/steer'), isTrue);
    expect(retryable('POST', '/api/mux/tabs'), isFalse);
    expect(retryable('POST', '/api/sessions/s1/prompt'), isFalse);
    expect(retryable('POST', '/api/me/logout'), isFalse);
  });

  group('connection', () {
    test('handshake, SESSION and ROUTES, then requests', () async {
      final net = FakeNet();
      net.onOpen = (p) {
        acceptHandshake(p, routes: book.toJson());
        serve(p, (p, id, req, body) => ok(p, id, {'path': req['p'], 'm': req['m']}));
      };
      RouteBook? learned;
      HostRoute? winner;
      final c = HostConnection(
        secret: () async => Uint8List(32),
        routes: RouteBook([lan]),
        racer: RouteRacer(net.open),
        handshake: FakeHs.start,
        onRoutes: (b) => learned = b,
        onWinner: (r) => winner = r,
      );
      final api = HrnApi.overTunnel(c);
      final info = await api.me().catchError((Object e) => throw e);
      expect(info, isNotNull);
      expect(c.phase, ConnPhase.established);
      expect(c.session!['host_name'], 'Box');
      expect(learned!.routes, book.routes);
      expect(winner, lan);
      final p = net.pipes.single;
      expect(p.sent.first, fakeCh);
      expect(p.sent[1], fakeCf);
      final req = p.records.firstWhere((r) => r.kind == Kind.req);
      expect(req.stream, 1);
      expect(req.json, {
        'm': 'GET',
        'p': '/api/me',
        'h': {'accept': 'application/json'},
      });
      await c.stop();
    });

    test('HOST_DOWN waits on the socket, HOST_UP sends a fresh ClientHello', () async {
      final net = FakeNet();
      final c = conn(net);
      c.start();
      await until(() => net.pipes.isNotEmpty && net.pipes.first.sent.isNotEmpty);
      final p = net.pipes.single;
      p.hostFrame([hostDown]);
      await until(() => c.phase == ConnPhase.waiting);
      expect(c.offline, isTrue);
      expect(p.isClosed, isFalse);
      acceptHandshake(p);
      p.hostFrame([hostUp]);
      await until(() => c.phase == ConnPhase.established);
      expect(p.sent.whereType<Uint8List>().where((f) => f.length == 1235).length, 2);
      expect(net.pipes.length, 1);
      await c.stop();
    });

    test('no text pong in time: the socket is dropped and the race runs again', () async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final c = conn(net, pingEvery: const Duration(milliseconds: 20), pongTimeout: const Duration(milliseconds: 30));
      c.start();
      await until(() => c.phase == ConnPhase.established);
      final first = net.pipes.first;
      await until(() => first.sent.contains('ping'));
      await until(() => first.isClosed);
      await until(() => net.pipes.length >= 2 && c.phase == ConnPhase.established);
      await c.stop();
    });

    test('a pong keeps the socket', () async {
      final net = FakeNet();
      net.onOpen = (p) {
        acceptHandshake(p);
        p.toHost.stream.listen((m) {
          if (m == 'ping') p.hostText('pong');
        });
      };
      final c = conn(net, pingEvery: const Duration(milliseconds: 10), pongTimeout: const Duration(milliseconds: 30));
      c.start();
      await until(() => c.phase == ConnPhase.established);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(net.pipes.length, 1);
      expect(net.pipes.first.sent.where((m) => m == 'ping').length, greaterThan(3));
      await c.stop();
    });

    test('REVOKED ends the connection for good', () async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final c = conn(net);
      final ready = c.ready();
      await ready;
      final pending = expectLater(HrnApi.overTunnel(c).me(), throwsA(isA<ApiError>()));
      await until(() => net.pipes.single.records.any((r) => r.kind == Kind.req));
      net.pipes.single.hostRecord(Kind.revoked, 0);
      await until(() => c.phase == ConnPhase.revoked);
      await pending;
      await expectLater(c.ready(), throwsA(isA<ConnectionClosed>()));
      expect(net.pipes.length, 1);
    });

    test('a secret that arrives after the socket closed is wiped and never used', () async {
      final net = FakeNet();
      final gate = Completer<void>();
      final secret = Uint8List.fromList(List.filled(32, 7));
      final before = FakeHs.started;
      final c = HostConnection(
        secret: () async {
          await gate.future;
          return secret;
        },
        routes: RouteBook([lan]),
        reconnect: false,
        racer: RouteRacer(net.open),
        handshake: FakeHs.start,
      );
      c.start();
      await until(() => net.pipes.isNotEmpty);
      net.pipes.single.hostClose(WsClose.normal);
      await pumpEventQueue();
      gate.complete();
      await until(() => secret.every((b) => b == 0));
      expect(FakeHs.started, before);
      expect(net.pipes.single.sent, isEmpty);
      await c.stop();
    });

    test('UNKNOWN_KEY three times over two routes means removed', () async {
      final net = FakeNet();
      final rejectedOn = <String>[];
      net.onOpen = (p) => p.toHost.stream.listen((m) {
        if (m is Uint8List && m.length == 1235) {
          rejectedOn.add(p.url.host);
          p.hostClose(WsClose.rejected);
        }
      });
      var lanOpens = 0;
      final c = HostConnection(
        secret: () async => Uint8List(32),
        routes: RouteBook([lan, relay]),
        racer: RouteRacer((u) {
          // Every other round the LAN socket hangs, so the relay wins that round.
          if (u == lan.url && (lanOpens++).isOdd) return Completer<RecordPipe>().future;
          return net.open(u);
        }, stagger: Duration.zero),
        handshake: FakeHs.start,
        backoff: const [0],
      );
      c.start();
      await until(() => c.phase == ConnPhase.revoked);
      expect(c.failure, ConnFailure.unknownKey);
      expect(rejectedOn.length, 3);
      expect(rejectedOn.toSet().length, 2);
    });

    test('UNKNOWN_KEY on one route within 60 s is not enough', () async {
      final net = FakeNet();
      var rejects = 0;
      net.onOpen = (p) => p.toHost.stream.listen((m) {
        if (m is Uint8List && m.length == 1235) {
          if (rejects++ < 3) {
            p.hostClose(WsClose.rejected);
          } else {
            p.hostFrame(fakeSh);
          }
        }
      });
      final c = conn(net);
      c.start();
      await until(() => c.phase == ConnPhase.established);
      expect(net.pipes.length, 4);
      await c.stop();
    });

    test('pairing: UNKNOWN_KEY fails at once with no retry', () async {
      final net = FakeNet();
      net.onOpen = (p) => p.toHost.stream.listen((m) {
        if (m is Uint8List && m.length == 1235) p.hostClose(WsClose.rejected);
      });
      final c = conn(net, mode: HsMode.pairing, reconnect: false);
      c.start();
      await until(() => c.phase == ConnPhase.failed);
      expect(c.failure, ConnFailure.unknownKey);
      expect(net.pipes.length, 1);
    });

    test('a tampered record ends the session and the client re-races', () async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final c = conn(net);
      await c.ready();
      net.pipes.first.hostFrame([0xEE, 0, 0, 0, 0]);
      await until(() => net.pipes.length == 2 && c.phase == ConnPhase.established);
      expect(net.pipes.first.isClosed, isTrue);
      await c.stop();
    });
  });

  group('flow control', () {
    test('request body waits for WINDOW credit', () async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final c = conn(net);
      final t = await c.ready();
      final p = net.pipes.single;
      final body = Uint8List(600 * 1024);
      var sentAll = false;
      unawaited(t.request('POST', '/api/x', body: body).then((_) => sentAll = true));
      await until(
        () =>
            p.records.where((r) => r.kind == Kind.reqBody).fold<int>(0, (a, r) => a + r.payload.length) >= streamWindow,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      int bodyBytes() => p.records.where((r) => r.kind == Kind.reqBody).fold<int>(0, (a, r) => a + r.payload.length);
      expect(bodyBytes(), streamWindow);
      expect(p.records.where((r) => r.kind == Kind.reqBody).every((r) => r.payload.length <= chunkSize), isTrue);
      expect(sentAll, isFalse);
      p.hostRecord(Kind.window, 1, (ByteData(4)..setUint32(0, streamWindow)).buffer.asUint8List());
      await until(() => bodyBytes() == 2 * streamWindow);
      p.hostRecord(Kind.window, 1, (ByteData(4)..setUint32(0, streamWindow)).buffer.asUint8List());
      await until(() => sentAll);
      expect(bodyBytes(), body.length);
      expect(p.records.last.kind, Kind.reqEnd);
      await c.stop();
    });

    test('response data is acknowledged as it is read, and a host over the window is a protocol error', () async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final c = conn(net);
      final t = await c.ready();
      final p = net.pipes.single;
      final s = await t.request('GET', '/big');
      p.hostJson(Kind.resHead, 1, {'s': 200, 'h': {}});
      final got = <int>[];
      final sub = s.data.listen(got.addAll);
      for (var i = 0; i < 8; i++) {
        p.hostRecord(Kind.resData, 1, Uint8List(16 * 1024));
      }
      await until(() => got.length == 128 * 1024);
      final windows = p.records.where((r) => r.kind == Kind.window && r.stream == 1).toList();
      expect(windows, isNotEmpty);
      final acked = windows.fold<int>(0, (a, r) => a + ByteData.sublistView(r.payload).getUint32(0));
      expect(acked, 128 * 1024);

      sub.pause();
      for (var i = 0; i < 17; i++) {
        p.hostRecord(Kind.resData, 1, Uint8List(16 * 1024));
      }
      await until(() => c.phase != ConnPhase.established || p.isClosed);
      final close = p.records.lastWhere((r) => r.kind == Kind.close);
      expect(close.json, {'code': 'PROTOCOL'});
      await sub.cancel();
      await c.stop();
    });

    test('16 streams at most; the 17th waits for a free slot', () async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final c = conn(net);
      final t = await c.ready();
      final p = net.pipes.single;
      final streams = [for (var i = 0; i < 16; i++) await t.request('GET', '/s$i')];
      var opened17 = false;
      unawaited(t.request('GET', '/s16').then((_) => opened17 = true));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(opened17, isFalse);
      expect(p.records.where((r) => r.kind == Kind.req).length, 16);
      p.hostJson(Kind.resErr, streams.first.id, {'code': 'not_found', 'msg': 'x'});
      await until(() => opened17);
      expect(p.records.where((r) => r.kind == Kind.req).last.stream, 33);
      await c.stop();
    });
  });

  group('retry and resume over a drop', () {
    test('a prompt without RES_HEAD is re-sent with the same client_msg_id', () async {
      final net = FakeNet();
      final prompts = <Map<String, dynamic>>[];
      net.onOpen = (p) {
        acceptHandshake(p);
        serve(p, (p, id, req, body) {
          prompts.add((jsonDecode(utf8.decode(body)) as Map).cast<String, dynamic>());
          if (net.pipes.length == 1) {
            p.hostClose(WsClose.gone);
          } else {
            ok(p, id, {'delivery': 'started'});
          }
        });
      };
      final c = conn(net);
      final api = HrnApi.overTunnel(c);
      final res = await api.sendPrompt('t1', 'hello');
      expect(res.delivery, PromptDelivery.sent);
      expect(prompts.length, 2);
      expect(prompts[0]['client_msg_id'], isNotEmpty);
      expect(prompts[1]['client_msg_id'], prompts[0]['client_msg_id']);
      await c.stop();
    });

    test('creating a tab is never re-sent: the drop surfaces', () async {
      final net = FakeNet();
      var creates = 0;
      net.onOpen = (p) {
        acceptHandshake(p);
        serve(p, (p, id, req, body) {
          creates++;
          p.hostClose(WsClose.gone);
        });
      };
      final c = conn(net);
      final client = TunnelHttpClient(c);
      await expectLater(
        client.post(Uri.parse('tunnel://host/api/mux/tabs'), body: '{}'),
        throwsA(predicate((e) => '$e'.contains('Connection dropped - check the result'))),
      );
      expect(creates, 1);
      await c.stop();
    });

    test('a re-sent close answered 404 counts as done', () async {
      final net = FakeNet();
      net.onOpen = (p) {
        acceptHandshake(p);
        serve(p, (p, id, req, body) {
          if (net.pipes.length == 1) {
            p.hostClose(WsClose.gone);
          } else {
            p.hostJson(Kind.resHead, id, {'s': 404, 'h': {}});
            p.hostRecord(Kind.resEnd, id);
          }
        });
      };
      final c = conn(net);
      final r = await TunnelHttpClient(c).post(Uri.parse('tunnel://host/api/mux/tabs/t1/close'));
      expect(r.statusCode, 200);
      await c.stop();
    });

    test('RES_ERR before the head becomes an HTTP error', () async {
      final net = FakeNet();
      net.onOpen = (p) {
        acceptHandshake(p);
        serve(p, (p, id, req, body) => p.hostJson(Kind.resErr, id, {'code': 'forbidden', 'msg': 'view role'}));
      };
      final c = conn(net);
      await expectLater(
        HrnApi.overTunnel(c).approve('t1', 'a1'),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 403).having((e) => e.kind, 'kind', 'forbidden')),
      );
      await c.stop();
    });

    test('SSE resumes from the last seq after the session drops', () async {
      final net = FakeNet();
      final paths = <String>[];
      net.onOpen = (p) {
        acceptHandshake(p);
        serve(p, (p, id, req, body) {
          paths.add(req['p'] as String);
          p.hostJson(Kind.resHead, id, {
            's': 200,
            'h': {'content-type': 'text/event-stream'},
          });
          if (net.pipes.length == 1) {
            p.hostRecord(Kind.resData, id, utf8.encode('id: 7\nevent: tab\ndata: {"seq":7}\n\n'));
            Timer(const Duration(milliseconds: 20), () => p.hostClose(WsClose.restarted));
          } else {
            p.hostRecord(Kind.resData, id, utf8.encode('id: 8\nevent: tab\ndata: {"seq":8}\n\n'));
          }
        });
      };
      final c = conn(net);
      final seen = <String?>[];
      final rs = ResumableStream(
        api: HrnApi.overTunnel(c),
        path: '/api/mux/tabs/t1/events',
        onFrame: (f) => seen.add(f.id),
        delay: (_) async {},
      )..start();
      await until(() => seen.length == 2);
      expect(seen, ['7', '8']);
      expect(paths, ['/api/mux/tabs/t1/events', '/api/mux/tabs/t1/events?after_seq=7']);
      final reqs = net.pipes[1].records.where((r) => r.kind == Kind.req).single.json as Map;
      expect((reqs['h'] as Map)['last-event-id'], '7');
      rs.stop();
      await c.stop();
    });
  });

  test('cancel sends turn_id', () async {
    final net = FakeNet();
    Map<String, dynamic>? got;
    net.onOpen = (p) {
      acceptHandshake(p);
      serve(p, (p, id, req, body) {
        got = (jsonDecode(utf8.decode(body)) as Map).cast<String, dynamic>();
        ok(p, id, {'ok': true});
      });
    };
    final c = conn(net);
    await HrnApi.overTunnel(c).stop('t1', turnId: 'turn-9');
    expect(got, {'turn_id': 'turn-9'});
    await c.stop();
  });

  group('background', () {
    test('suspend closes the socket and nothing reconnects until resume', () async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final c = conn(net);
      await c.ready();
      final first = net.pipes.single;
      c.suspend();
      expect(c.phase, ConnPhase.idle);
      await until(() => first.isClosed);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(net.pipes.length, 1);
      expect(c.phase, ConnPhase.idle);
      await c.resume();
      await until(() => net.pipes.length == 2 && c.phase == ConnPhase.established);
      expect(net.pipes.last.isClosed, isFalse);
      await c.stop();
    });

    test('suspend while the computer is offline stops the retry loop', () async {
      final net = FakeNet();
      net.behaviour[lan.url.toString()] = 'fail';
      var opens = 0;
      final c = HostConnection(
        secret: () async => Uint8List(32),
        routes: RouteBook([lan]),
        racer: RouteRacer((u) {
          opens++;
          return net.open(u);
        }),
        handshake: FakeHs.start,
        backoff: const [0],
      );
      c.start();
      await until(() => opens >= 3);
      c.suspend();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final parked = opens;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(opens, parked);
      net.behaviour.remove(lan.url.toString());
      net.onOpen = acceptHandshake;
      await c.resume();
      await until(() => c.phase == ConnPhase.established);
      await c.stop();
    });

    test('a quick suspend and resume runs one loop, not two', () async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final c = conn(net);
      await c.ready();
      c.suspend();
      await c.resume();
      await until(() => c.phase == ConnPhase.established && net.pipes.length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(net.pipes.length, 2);
      expect(net.pipes.where((p) => !p.isClosed).length, 1);
      await c.stop();
    });
  });

  test('e2e PING on resume; no PONG in time re-races', () async {
    final net = FakeNet();
    net.onOpen = acceptHandshake;
    final c = HostConnection(
      secret: () async => Uint8List(32),
      routes: RouteBook([lan]),
      racer: RouteRacer(net.open),
      handshake: FakeHs.start,
      e2ePingTimeout: const Duration(milliseconds: 30),
      backoff: const [0],
    );
    await c.ready();
    final p = net.pipes.single;
    final answering = p.toHost.stream.listen((m) {
      if (m is Uint8List && m[0] == Kind.ping) p.hostRecord(Kind.pong, 0, m.sublist(5));
    });
    await c.resume();
    expect(net.pipes.length, 1);
    await answering.cancel();
    await c.resume();
    await until(() => net.pipes.length == 2 && c.phase == ConnPhase.established);
    await c.stop();
  });
}
