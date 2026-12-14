import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/app_state.dart';
import 'package:hrn_mobile/core/api/models.dart';
import 'package:hrn_mobile/core/auth/host_store.dart';
import 'package:hrn_mobile/core/theme/hrn_theme.dart';
import 'package:hrn_mobile/core/theme/tokens.dart';
import 'package:hrn_mobile/features/controls/controls.dart';
import 'package:hrn_mobile/features/transcript/blocks.dart';
import 'package:hrn_mobile/features/update/update_controller.dart';
import 'package:hrn_mobile/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

Widget host(Widget child, {HrnTokens tokens = HrnTokens.dark}) => MaterialApp(
  theme: buildTheme(tokens),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

String sse(List<Json> events) => events.indexed
    .map(
      (e) =>
          'id: ${e.$1 + 1}\nevent: tab\ndata: ${jsonEncode({'tab_id': 'tab_1', 'seq': e.$1 + 1, 'timestamp_ms': 1765600000000 + e.$1 * 1000, 'event': e.$2})}\n\n',
    )
    .join();

/// Minimal phone listener: one workspace, one working tab with a queued prompt and an approval.
class FakeDaemon {
  final calls = <String>[];

  http.Client client() => MockClient.streaming((req, body) async {
    final path = req.url.path;
    calls.add('${req.method} $path');
    if (path.endsWith('/events')) {
      final ctl = StreamController<List<int>>();
      if (path.contains('/tabs/')) {
        ctl.add(
          utf8.encode(
            sse([
              {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'parse_header panics on short input'},
              {'type': 'assistant_message', 'text': 'Checking the bounds.', 'thinking': 'Read the parser first.'},
              {
                'type': 'tool_start',
                'call_id': 'c1',
                'name': 'bash',
                'arguments': '{"command":"cargo test -p parser"}',
              },
              {
                'type': 'approval_requested',
                'request': {'id': 'ap_1', 'session_id': 's', 'tool_name': 'bash', 'summary': 'cargo test -p parser'},
              },
            ]),
          ),
        );
      }
      return http.StreamedResponse(ctl.stream, 200);
    }
    final json = switch (path) {
      '/api/mux/workspaces' => [
        {'id': 'ws_1', 'index': 1, 'name': 'demo-app', 'cwd': 'C:/hrn-demo/demo-app'},
      ],
      '/api/mux/tabs' => [_tab],
      _ => {'ok': true},
    };
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(json))), 200);
  });

  static final _tab = {
    'id': 'tab_1',
    'index': 1,
    'workspace_id': 'ws_1',
    'title': 'Fix parser panic',
    'driver': 'hrn',
    'transport': {'kind': 'structured', 'protocol': 'hrn_acp'},
    'status': 'working',
    'attention': 'approval',
    'queued_prompts': [
      {'id': 'qp_1', 'prompt': 'then add a regression test', 'queued_at_ms': 1},
    ],
  };
}

Future<(AppState, FakeDaemon)> pairedApp(WidgetTester tester, {UpdateController? updates}) async {
  final fake = FakeDaemon();
  final mem = MemorySecretStore();
  await HostStore(mem).upsert(PairedHost(base: 'http://10.0.2.2:1', token: 't', name: 'demo-pc', role: Role.control));
  final app = AppState(HostStore(mem), clientFactory: fake.client, updates: updates);
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(HrnApp(app: app, links: false));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return (app, fake);
}

void main() {
  testWidgets('approval card calls each decision', (tester) async {
    final hits = <String>[];
    await tester.pumpWidget(
      host(
        ApprovalCard(
          request: ApprovalRequest(id: 'a', toolName: 'bash', summary: 'cargo test', targets: const ['C:/demo']),
          onApprove: () => hits.add('once'),
          onAlways: () => hits.add('always'),
          onDeny: () => hits.add('deny'),
        ),
      ),
    );
    await tester.tap(find.text('Allow once'));
    await tester.tap(find.text('Always'));
    await tester.tap(find.text('Deny'));
    expect(hits, ['once', 'always', 'deny']);
  });

  testWidgets('approval card hides Always when only once is allowed', (tester) async {
    await tester.pumpWidget(
      host(
        ApprovalCard(
          request: ApprovalRequest(id: 'a', toolName: 'bash', summary: 's', choices: const ['once']),
          onApprove: () {},
          onAlways: () {},
          onDeny: () {},
        ),
      ),
    );
    expect(find.text('Always'), findsNothing);
  });

  testWidgets('queued card offers steer and cancel', (tester) async {
    final hits = <String>[];
    await tester.pumpWidget(
      host(
        QueuedCard(
          prompt: QueuedPrompt(id: 'q', prompt: 'next'),
          onSteer: () => hits.add('steer'),
          onCancel: () => hits.add('cancel'),
        ),
      ),
    );
    await tester.tap(find.text('Steer now'));
    await tester.tap(find.text('Cancel'));
    expect(hits, ['steer', 'cancel']);
    expect(find.text('Queued'), findsOneWidget);
  });

  testWidgets('home shows the live transcript, approval and queue without Material chrome', (tester) async {
    final (app, fake) = await pairedApp(tester);
    expect(find.text('Fix parser panic'), findsOneWidget);
    expect(find.text('parse_header panics on short input'), findsOneWidget);
    expect(find.text('Allow once'), findsOneWidget);
    expect(find.text('then add a regression test'), findsOneWidget);
    expect(find.byType(ToolCard), findsOneWidget);
    // Reasoning starts expanded, as in hrn-desk.
    expect(find.text('Read the parser first.'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byType(AppBar), findsNothing);
    expect(fake.calls, contains('GET /api/mux/tabs/tab_1/events'));

    // Flush-left user turn: its prompt block starts at the list's left padding, not pushed right.
    final userLeft = tester.getTopLeft(find.byType(UserTurn)).dx;
    final toolLeft = tester.getTopLeft(find.byType(ToolCard)).dx;
    expect(userLeft, toolLeft);
    expect(tester.getSize(find.byType(UserTurn)).width, tester.getSize(find.byType(ToolCard)).width);

    await tester.tap(find.text('Allow once'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(fake.calls, contains('POST /api/mux/tabs/tab_1/approve'));

    await tester.tap(find.text('Steer now'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(fake.calls, contains('POST /api/mux/tabs/tab_1/queue/qp_1/steer'));
    app.dispose();
  });

  testWidgets('tap targets meet the 44 px iOS guideline', (tester) async {
    final handle = tester.ensureSemantics();
    final (app, _) = await pairedApp(tester);
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    handle.dispose();
    app.dispose();
  });
}
