import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/app_state.dart';
import 'package:hrn_mobile/core/theme/hrn_theme.dart';
import 'package:hrn_mobile/core/theme/tokens.dart';
import 'package:hrn_mobile/core/transport/pairing.dart';
import 'package:hrn_mobile/features/pair/pair_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hrn_mobile/core/api/models.dart';
import 'package:hrn_mobile/core/auth/host_store.dart';
import 'package:hrn_mobile/core/auth/pair_link.dart';
import 'package:hrn_mobile/core/e2ee/session.dart';
import 'package:hrn_mobile/core/transport/routes.dart';
import 'package:hrn_mobile/main.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_pipe.dart';

String toHex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// Plays the host side of a pairing on [p] (spec 3.4) and then of every paired handshake.
void pairingHost(FakePipe p, {required String outcome, void Function(FakePipe p)? onConfirm}) {
  p.toHost.stream.listen((m) {
    if (m is! Uint8List) return;
    if (isHandshake(m) && m[0] == 1) {
      p.hostFrame(fakeSh);
    } else if (isHandshake(m) && m[0] == 3) {
      p.hostJson(Kind.session, 0, {'v': 1, 'pairing': true, 'host_name': 'demo-pc', 'host_uuid': 'uuid-1'});
    } else {
      final r = PlainCodec.parse(m);
      if (r.kind == Kind.hello) {
        p.hostJson(Kind.pairNonce, 0, {'n_h': base64Url.encode(List.filled(16, 9)).replaceAll('=', '')});
      } else if (r.kind == Kind.pairReveal) {
        p.hostJson(Kind.pairState, 0, {'state': 'confirm'});
        onConfirm?.call(p);
        switch (outcome) {
          case 'grant':
            p.hostJson(Kind.grant, 0, {
              'dev_id': 'dev_1',
              'psk': base64Url.encode(List.filled(32, 5)).replaceAll('=', ''),
              'role': 'control',
              'host_uuid': 'uuid-1',
              'host_name': 'demo-pc',
              'routes': {
                'v': 1,
                'routes': [
                  {'k': 'relay', 'url': 'wss://relay.example.net/h/x/ws/c'},
                ],
              },
            });
          case 'deny':
            p.hostJson(Kind.denied, 0, {'reason': 'contested'});
        }
      }
    }
  });
}

void main() {
  final vectors = jsonDecode(File('test/vectors/pq-e2ee-v1.json').readAsStringSync()) as Map<String, dynamic>;

  group('V7 pair links', () {
    for (final c in (vectors['V7'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'], () {
        final t = parsePairLink(c['url'] as String)!;
        expect(t.isE2ee, isTrue);
        expect(toHex(t.pairSecret!), c['pair_secret']);
        final page = Uri.parse(c['route'] as String);
        expect(t.route, bootstrapRoute(page));
        expect(t.route!.kind, c['name'] == 'direct_lan' ? RouteKind.lan : RouteKind.relay);
        expect(t.route!.url.path, endsWith('/ws/c'));
      });
    }

    test('legacy links still parse as legacy', () {
      expect(parsePairLink('http://100.64.0.2:8787/#pair=AbC')!.isE2ee, isFalse);
      expect(parsePairLink('hrn://pair?u=http%3A%2F%2F10.0.2.2%3A1&c=X')!.isE2ee, isFalse);
    });

    test('a broken fragment is not taken for a pairing secret', () {
      final t = parsePairLink('http://192.168.100.200:48787/#AdR2-KJLt-wH-_5EfgDHAm')!;
      expect(t.isE2ee, isFalse);
    });
  });

  group('host store v2', () {
    test('v1 hosts migrate to v2 and keep the active one', () async {
      final mem = MemorySecretStore();
      mem.values['hosts.v1'] = jsonEncode([
        {'base': 'http://a:1', 'token': 't1', 'name': 'a', 'role': 'control'},
        {'base': 'http://b:1', 'token': 't2', 'name': 'b', 'role': 'view'},
      ]);
      mem.values['active_host.v1'] = 'http://b:1';
      mem.values['pref.theme'] = 'dark';
      final store = HostStore(mem);
      await store.load();
      expect(store.hosts.map((h) => h.name), ['a', 'b']);
      expect(store.active!.token, 't2');
      expect(store.active!.e2ee, isFalse);
      expect(mem.values.containsKey('hosts.v1'), isFalse);
      expect(mem.values.containsKey('active_host.v1'), isFalse);
      expect(mem.values['active_host.v2'], 'http://b:1');
      expect(mem.values['pref.theme'], 'dark');
      final again = HostStore(mem);
      await again.load();
      expect(again.active!.name, 'b');
    });

    test('e2ee host: list without the key, key under hrn.psk.<host_uuid>', () async {
      final mem = MemorySecretStore();
      final store = HostStore(mem);
      final relay = HostRoute(RouteKind.relay, Uri.parse('wss://relay.example.net/h/x/ws/c'));
      await store.writePsk('uuid-1', List.filled(32, 7));
      await store.upsert(
        PairedHost(
          base: 'https://relay.example.net/h/x',
          name: 'demo-pc',
          role: Role.control,
          deviceId: 'dev_1',
          hostUuid: 'uuid-1',
          routes: RouteBook([relay]),
          lastRoute: relay,
        ),
      );
      expect(mem.values['hosts.v2'], isNot(contains('psk')));
      expect(mem.values['hosts.v2'], isNot(contains('token')));
      final again = HostStore(mem);
      await again.load();
      final h = again.active!;
      expect(h.e2ee, isTrue);
      expect(h.id, 'e2ee:uuid-1');
      expect(h.routes.routes, [relay]);
      expect(h.lastRoute, relay);
      expect(await again.readPsk(h), List.filled(32, 7));
      await again.remove(h.id);
      expect(mem.values.containsKey('hrn.psk.uuid-1'), isFalse);
    });
  });

  group('pair screen', () {
    final link = (vectors['V7'] as List).first['url'] as String;

    testWidgets('shows the 6-digit code to confirm, then pairs', (tester) async {
      final net = FakeNet();
      var opens = 0;
      net.onOpen = (p) {
        if (opens++ == 0) {
          pairingHost(p, outcome: 'grant');
        } else {
          acceptHandshake(p);
        }
      };
      final mem = MemorySecretStore();
      final app = AppState(HostStore(mem), opener: net.open, handshake: FakeHs.start);
      await tester.pumpWidget(HrnApp(app: app, links: false));
      await tester.pumpAndSettle();
      final target = parsePairLink(link)!;
      final s = app.beginPairing(target);
      final run = s.run();
      for (var i = 0; i < 20 && s.code == null; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(s.code, inInclusiveRange(0, 999999));
      final grant = await tester.runAsync(() => run);
      expect(grant!.hostUuid, 'uuid-1');
      await tester.runAsync(() => app.completePairing(target, grant));
      await tester.pump();
      expect(app.host!.e2ee, isTrue);
      expect(mem.values['hrn.psk.uuid-1'], base64Url.encode(List.filled(32, 5)).replaceAll('=', ''));
      expect(app.connection!.tunnel, isNotNull);
      await tester.runAsync(() => app.connection!.stop());
    });

    testWidgets('code screen widget', (tester) async {
      final net = FakeNet();
      net.onOpen = (p) => pairingHost(p, outcome: 'hold');
      final app = AppState(HostStore(MemorySecretStore()), opener: net.open, handshake: FakeHs.start);
      await app.load();
      await tester.pumpWidget(HrnApp(app: app, links: false));
      await tester.pump();
      app.notice = null;
      // Drive the screen through a pasted link.
      await tester.enterText(find.byType(TextField).first, link);
      await tester.tap(find.text('Connect'));
      for (var i = 0; i < 30 && find.byKey(const ValueKey('sas-code')).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final shown = tester.widget<Text>(find.byKey(const ValueKey('sas-code'))).data!;
      expect(shown, matches(RegExp(r'^[0-9]{3} [0-9]{3}$')));
      expect(find.text('Confirm on your computer'), findsOneWidget);
      expect(find.textContaining('scan the code'), findsNothing);
      expect(find.text('End-to-end encrypted. The relay can not read it.'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('Pairing did not finish'), findsOneWidget);
    });

    Widget screen(AppState app, PairTarget initial) => MaterialApp(
      theme: buildTheme(HrnTokens.light),
      home: PairScreen(app: app, initial: initial),
    );

    testWidgets('a link opens a confirmation, and nothing connects before Connect', (tester) async {
      final net = FakeNet();
      net.onOpen = (p) => pairingHost(p, outcome: 'hold');
      final app = AppState(HostStore(MemorySecretStore()), opener: net.open, handshake: FakeHs.start);
      final lanLink = (vectors['V7'] as List).firstWhere((c) => c['name'] == 'direct_lan')['url'] as String;
      await tester.pumpWidget(screen(app, parsePairLink(lanLink)!));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(net.pipes, isEmpty);
      expect(find.text('Connect to this computer?'), findsOneWidget);
      expect(
        tester.widget<SelectableText>(find.byKey(const ValueKey('confirm-origin'))).data,
        'http://192.168.100.200:48787',
      );
      expect(find.byKey(const ValueKey('confirm-http-warning')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-connect')));
      for (var i = 0; i < 30 && find.byKey(const ValueKey('sas-code')).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(net.pipes, hasLength(1));
      expect(find.byKey(const ValueKey('sas-code')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('an https link shows its origin without the http warning; Cancel drops it', (tester) async {
      final net = FakeNet();
      final app = AppState(HostStore(MemorySecretStore()), opener: net.open, handshake: FakeHs.start);
      await tester.pumpWidget(screen(app, parsePairLink(link)!));
      await tester.pump();
      expect(
        tester.widget<SelectableText>(find.byKey(const ValueKey('confirm-origin'))).data,
        'https://relay.example.net',
      );
      expect(find.byKey(const ValueKey('confirm-http-warning')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(find.byKey(const ValueKey('confirm-origin')), findsNothing);
      expect(find.text('Scan pairing QR'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, isEmpty);
      expect(net.pipes, isEmpty);
    });

    testWidgets('a legacy target with a code sends no request until Connect', (tester) async {
      var requests = 0;
      final app = AppState(
        HostStore(MemorySecretStore()),
        clientFactory: () => MockClient((req) async {
          requests++;
          return http.Response('{}', 401);
        }),
      );
      await tester.pumpWidget(screen(app, const PairTarget('http://10.0.2.2:50123', 'XYZ')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(requests, 0);
      await tester.tap(find.byKey(const ValueKey('confirm-connect')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(requests, 1);
    });

    test('a second PAIR_NONCE fails the pairing and sends one reveal', () async {
      final net = FakeNet();
      net.onOpen = (p) => p.toHost.stream.listen((m) {
        if (m is! Uint8List) return;
        if (isHandshake(m) && m[0] == 1) {
          p.hostFrame(fakeSh);
        } else if (!isHandshake(m) && PlainCodec.parse(m).kind == Kind.hello) {
          final nH = base64Url.encode(List.filled(16, 9)).replaceAll('=', '');
          p.hostJson(Kind.pairNonce, 0, {'n_h': nH});
          p.hostJson(Kind.pairNonce, 0, {'n_h': nH});
        }
      });
      final app = AppState(HostStore(MemorySecretStore()), opener: net.open, handshake: FakeHs.start);
      final s = app.beginPairing(parsePairLink(link)!);
      await expectLater(s.run(), throwsA(isA<PairFailed>().having((e) => e.step, 'step', PairStep.failed)));
      expect(s.code, isNotNull);
      expect(net.pipes.single.records.where((r) => r.kind == Kind.pairReveal), hasLength(1));
      s.dispose();
    });

    testWidgets('a revoked phone shows removed and deletes its key only on Pair again', (tester) async {
      final net = FakeNet();
      net.onOpen = acceptHandshake;
      final mem = MemorySecretStore();
      final store = HostStore(mem);
      final lan = HostRoute(RouteKind.lan, Uri.parse('ws://192.168.1.20:48787/ws/c'));
      await store.writePsk('uuid-1', List.filled(32, 7));
      await store.upsert(
        PairedHost(
          base: 'http://192.168.1.20:48787',
          name: 'demo-pc',
          role: Role.control,
          hostUuid: 'uuid-1',
          routes: RouteBook([lan]),
        ),
      );
      final app = AppState(store, opener: net.open, handshake: FakeHs.start);
      await tester.runAsync(app.load);
      await tester.pumpWidget(HrnApp(app: app, links: false));
      await tester.runAsync(() => app.connection!.ready());
      net.pipes.last.hostRecord(Kind.revoked, 0);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(app.removed, isTrue);
      expect(find.text('This computer removed this phone'), findsOneWidget);
      expect(mem.values.containsKey('hrn.psk.uuid-1'), isTrue);
      await tester.tap(find.text('Pair again'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(mem.values.containsKey('hrn.psk.uuid-1'), isFalse);
      expect(find.text('Connect to your computer'), findsOneWidget);
    });
  });
}
