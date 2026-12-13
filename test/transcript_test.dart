import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/features/fleet/fleet_controller.dart';
import 'package:hrn_mobile/core/api/api_client.dart';
import 'package:hrn_mobile/features/transcript/transcript_model.dart';

TabEnvelope env(int seq, Json event, {int ts = 1000, String? turn}) =>
    TabEnvelope.fromJson({'tab_id': 'tab_1', 'seq': seq, 'timestamp_ms': ts, 'turn_id': turn, 'event': event});

void main() {
  test('unknown event types decode as unknown and are skipped', () {
    final e = TabEvent.fromJson({'type': 'future_thing', 'x': 1});
    expect(e, isA<UnknownEvent>());
    final t = Transcript();
    expect(t.apply(env(1, {'type': 'future_thing'})), isTrue);
    expect(t.turns, isEmpty);
  });

  test('replayed persisted events are dropped by seq', () {
    final t = Transcript();
    t.apply(env(1, {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'hi'}));
    t.apply(env(2, {'type': 'assistant_message', 'text': 'hello'}));
    expect(t.apply(env(2, {'type': 'assistant_message', 'text': 'hello'})), isFalse);
    expect(t.apply(env(1, {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'hi'})), isFalse);
    expect(t.turns, hasLength(1));
    expect(t.turns.single.blocks.whereType<TextBlock>(), hasLength(1));
  });

  test('streamed deltas are replaced in place by the final message', () {
    final t = Transcript();
    t.apply(env(1, {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'fix it'}, ts: 1000));
    t.apply(env(0, {'type': 'thinking_delta', 'delta': 'Look'}, ts: 1100));
    t.apply(env(0, {'type': 'thinking_delta', 'delta': 'ing'}, ts: 1200));
    t.apply(env(0, {'type': 'text_delta', 'delta': 'Do'}, ts: 4100));
    t.apply(env(0, {'type': 'text_delta', 'delta': 'ne'}, ts: 4200));
    final turn = t.turns.single;
    expect((turn.blocks[0] as ThinkingBlock).live, isFalse);
    expect((turn.blocks[0] as ThinkingBlock).durationMs, 3000);
    expect((turn.blocks[1] as TextBlock).text, 'Done');
    t.apply(env(2, {'type': 'assistant_message', 'text': 'Done.', 'thinking': 'Looking hard'}, ts: 4300));
    expect(turn.blocks, hasLength(2));
    expect((turn.blocks[0] as ThinkingBlock).text, 'Looking hard');
    expect((turn.blocks[1] as TextBlock).text, 'Done.');
    expect((turn.blocks[1] as TextBlock).live, isFalse);
  });

  test('a replay without deltas still shows reasoning before text', () {
    final t = Transcript();
    t.apply(env(1, {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'q'}));
    t.apply(env(2, {'type': 'assistant_message', 'text': 'answer', 'thinking': 'plan'}));
    final b = t.turns.single.blocks;
    expect(b.map((x) => x.runtimeType).toList(), [ThinkingBlock, TextBlock]);
  });

  test('second LLM call in a turn keeps the first reasoning', () {
    final t = Transcript();
    t.apply(env(1, {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'q'}));
    t.apply(env(2, {'type': 'assistant_message', 'text': '', 'thinking': 'first'}));
    t.apply(env(3, {'type': 'tool_start', 'call_id': 'c1', 'name': 'bash', 'arguments': '{"command":"ls"}'}));
    t.apply(env(4, {'type': 'tool_done', 'call_id': 'c1', 'name': 'bash', 'output': 'a\nb', 'is_error': false}));
    t.apply(env(5, {'type': 'assistant_message', 'text': 'two files', 'thinking': 'second'}));
    final thoughts = t.turns.single.blocks.whereType<ThinkingBlock>().map((b) => b.text).toList();
    expect(thoughts, ['first', 'second']);
  });

  test('tool lifecycle and failure by exit code', () {
    final t = Transcript();
    t.apply(env(1, {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'q'}));
    t.apply(env(2, {'type': 'tool_start', 'call_id': 'c1', 'name': 'bash', 'arguments': '{"command":"cargo test"}'}));
    t.apply(env(0, {'type': 'tool_delta', 'call_id': 'c1', 'delta': 'running 3 tests'}));
    final tool = t.turns.single.blocks.single as ToolBlock;
    expect(tool.state, ToolState.running);
    expect(tool.output, 'running 3 tests');
    t.apply(
      env(3, {
        'type': 'tool_done',
        'call_id': 'c1',
        'name': 'bash',
        'output': 'failed',
        'is_error': false,
        'exit_code': 101,
        'duration_ms': 2400,
      }),
    );
    expect(tool.state, ToolState.error);
    expect(tool.durationMs, 2400);
  });

  test('approvals open and resolve', () {
    final t = Transcript();
    t.apply(
      env(1, {
        'type': 'approval_requested',
        'request': {
          'id': 'ap_1',
          'session_id': 's',
          'tool_name': 'bash',
          'summary': 'rm -rf build',
          'choices': ['once'],
        },
      }),
    );
    expect(t.approvals['ap_1']!.alwaysScope, isNull);
    t.apply(env(2, {'type': 'approval_resolved', 'id': 'ap_1', 'decision': 'approve'}));
    expect(t.approvals, isEmpty);
  });

  test('always scope follows the offered choices', () {
    ApprovalRequest r(List<String> c) => ApprovalRequest(id: 'a', toolName: 't', summary: 's', choices: c);
    expect(r([]).alwaysScope, 'tool_session');
    expect(r(['once', 'persistent']).alwaysScope, 'persistent');
    expect(r(['once']).alwaysScope, isNull);
  });

  test('turn_done text is added only when no message came', () {
    final t = Transcript();
    t.apply(env(1, {'type': 'turn_start', 'turn_id': 't1', 'user_text': 'q'}, ts: 0));
    t.apply(env(2, {'type': 'turn_done', 'turn_id': 't1', 'text': 'final', 'model': 'demo'}, ts: 5000));
    final turn = t.turns.single;
    expect(turn.state, TurnState.done);
    expect(turn.model, 'demo');
    expect((turn.blocks.single as TextBlock).text, 'final');
  });

  test('fleet applies tab and workspace events', () {
    final fleet = FleetController(HrnApi(base: 'http://h'));
    MuxEnvelope mux(Json event) => MuxEnvelope.fromJson({'seq': 1, 'timestamp_ms': 0, 'event': event});
    fleet.applyEvent(
      mux({
        'type': 'workspace_created',
        'workspace': {'id': 'ws_1', 'index': 1, 'name': 'demo-app', 'cwd': 'C:/d'},
      }),
    );
    fleet.applyEvent(
      mux({
        'type': 'tab_created',
        'tab': {
          'id': 'tab_1',
          'index': 1,
          'workspace_id': 'ws_1',
          'title': 'x',
          'status': 'working',
          'attention': 'approval',
        },
      }),
    );
    expect(fleet.tabsOf('ws_1').single.needsYou, isTrue);
    expect(fleet.needsYouCount, 1);
    fleet.applyEvent(mux({'type': 'tab_closed', 'tab_id': 'tab_1'}));
    expect(fleet.tabs, isEmpty);
    fleet.applyEvent(mux({'type': 'chat_message', 'tab_id': 'tab_1'}));
    expect(fleet.workspaces.single.name, 'demo-app');
  });
}
