import 'dart:async';
import 'dart:convert';

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/app_state.dart';
import 'package:hrn_mobile/core/api/models.dart';
import 'package:hrn_mobile/core/auth/host_store.dart';
import 'package:hrn_mobile/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

/// A host with one finished turn and nothing running. Event streams stay open until their client closes.
class QuietDaemon {
  final calls = <String>[];
  final _open = <StreamController<List<int>>>{};

  int get openStreams => _open.length;

  http.Client client() => _Client(this);

  static String _tabEvents() =>
      [
        {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'parse_header panics on short input'},
        {'type': 'assistant_message', 'text': 'Fixed: `parse_header` returns `Truncated` below 4 bytes.'},
        {'type': 'turn_done', 'turn_id': 't1', 'text': ''},
      ].indexed.map((e) {
        final env = {'tab_id': 'tab_1', 'seq': e.$1 + 1, 'timestamp_ms': 1765600000000, 'event': e.$2};
        return 'id: ${e.$1 + 1}\nevent: tab\ndata: ${jsonEncode(env)}\n\n';
      }).join();

  static final _tab = {
    'id': 'tab_1',
    'index': 1,
    'workspace_id': 'ws_1',
    'title': 'Fix parser panic',
    'driver': 'hrn',
    'transport': {'kind': 'structured', 'protocol': 'hrn_acp'},
    'status': 'idle',
  };
}

class _Client extends http.BaseClient {
  _Client(this.daemon);

  final QuietDaemon daemon;
  final _mine = <StreamController<List<int>>>[];

  late final _inner = MockClient.streaming((req, body) async {
    daemon.calls.add('${req.method} ${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}');
    final path = req.url.path;
    if (path.endsWith('/events')) {
      final ctl = StreamController<List<int>>();
      if (path.contains('/tabs/') && !req.url.queryParameters.containsKey('after_seq')) {
        ctl.add(utf8.encode(QuietDaemon._tabEvents()));
      }
      _mine.add(ctl);
      daemon._open.add(ctl);
      return http.StreamedResponse(ctl.stream, 200);
    }
    final json = switch (path) {
      '/api/mux/workspaces' => [
        {'id': 'ws_1', 'index': 1, 'name': 'demo-app', 'cwd': 'C:/hrn-demo/demo-app'},
      ],
      '/api/mux/tabs' => [QuietDaemon._tab],
      _ => {'ok': true},
    };
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(json))), 200);
  });

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _inner.send(request);

  @override
  void close() {
    for (final c in _mine) {
      daemon._open.remove(c);
      unawaited(c.close());
    }
    _mine.clear();
  }
}

Future<(AppState, QuietDaemon)> quietApp(WidgetTester tester) async {
  final fake = QuietDaemon();
  final mem = MemorySecretStore();
  await HostStore(mem).upsert(PairedHost(base: 'http://10.0.2.2:1', token: 't', name: 'demo-pc', role: Role.control));
  final app = AppState(HostStore(mem), clientFactory: fake.client);
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(HrnApp(app: app, links: false));
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return (app, fake);
}

void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final s in states) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

void main() {
  testWidgets('an idle tab schedules no frames and sends no requests for a minute', (tester) async {
    final (app, fake) = await quietApp(tester);
    expect(find.text('parse_header panics on short input'), findsOneWidget);
    expect(fake.openStreams, 2);
    final calls = fake.calls.length;
    for (var s = 0; s < 60; s++) {
      await tester.pump(const Duration(seconds: 1));
      expect(SchedulerBinding.instance.hasScheduledFrame, isFalse, reason: 'frame requested at ${s}s');
      expect(SchedulerBinding.instance.transientCallbackCount, 0, reason: 'animation running at ${s}s');
    }
    expect(fake.calls.length, calls);
    app.dispose();
  });

  testWidgets('in the background the streams close after the grace and nothing runs until resume', (tester) async {
    final (app, fake) = await quietApp(tester);
    expect(fake.openStreams, 2);
    lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);

    await tester.pump(app.backgroundGrace - const Duration(seconds: 1));
    expect(fake.openStreams, 2, reason: 'a quick app switch keeps the session');
    await tester.pump(const Duration(seconds: 2));
    expect(fake.openStreams, 0);

    final calls = fake.calls.length;
    for (var m = 0; m < 30; m++) {
      await tester.pump(const Duration(minutes: 1));
    }
    expect(fake.calls.length, calls, reason: 'no reconnects or polls while in the background');

    lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fake.openStreams, 2);
    expect(fake.calls.skip(calls), contains('GET /api/mux/tabs/tab_1/events?after_seq=3'));
    expect(find.text('parse_header panics on short input'), findsOneWidget);
    app.dispose();
  });

  testWidgets('a quick app switch keeps the streams', (tester) async {
    final (app, fake) = await quietApp(tester);
    final calls = fake.calls.length;
    lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    await tester.pump(const Duration(seconds: 5));
    lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await tester.pump(app.backgroundGrace * 2);
    expect(fake.openStreams, 2);
    // Resume still kicks the fleet stream, as before.
    expect(fake.calls.skip(calls).where((c) => c.startsWith('GET /api/mux/tabs/tab_1/events')), isEmpty);
    app.dispose();
  });
}
