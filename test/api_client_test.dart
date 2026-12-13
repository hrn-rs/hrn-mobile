import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/api/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late List<http.Request> seen;
  HrnApi apiWith(http.Response Function(http.Request) handler, {String? token = 'tok'}) {
    seen = [];
    return HrnApi(
      base: 'http://100.64.0.2:8787',
      token: token,
      clientFactory: () => MockClient((req) async {
        seen.add(req);
        return handler(req);
      }),
    );
  }

  test('pair posts the code and device name without a bearer', () async {
    final api = apiWith(
      (_) => http.Response(
        jsonEncode({
          'token': 'T',
          'role': 'control',
          'device_id': 'dev_1',
          'host': {'host_name': 'demo-pc', 'mode': 'mux', 'models': [], 'version': '0.1.2'},
        }),
        200,
      ),
      token: null,
    );
    final res = await api.pair('CODE', 'Android phone');
    expect(seen.single.url.path, '/api/pair');
    expect(seen.single.headers.containsKey('Authorization'), isFalse);
    expect(jsonDecode(seen.single.body), {'code': 'CODE', 'device_name': 'Android phone'});
    expect(res.token, 'T');
    expect(res.role, Role.control);
    expect(res.host.hostName, 'demo-pc');
    expect(res.deviceId, 'dev_1');
  });

  test('typed error code wins; status is the fallback', () async {
    var api = apiWith((_) => http.Response('{"error":"view-only session cannot mutate","code":"forbidden"}', 403));
    await expectLater(
      api.stop('tab_1'),
      throwsA(
        isA<ApiError>()
            .having((e) => e.kind, 'kind', 'forbidden')
            .having((e) => e.message, 'message', contains('view-only')),
      ),
    );
    api = apiWith((_) => http.Response('{"error":"too many"}', 429));
    await expectLater(api.tabs(), throwsA(isA<ApiError>().having((e) => e.kind, 'kind', 'rate_limited')));
    api = apiWith((_) => http.Response('', 401));
    await expectLater(api.me(), throwsA(isA<ApiError>().having((e) => e.unauthorized, 'unauthorized', isTrue)));
  });

  test('prompt carries client_msg_id and reports queued delivery', () async {
    final api = apiWith(
      (_) => http.Response(
        jsonEncode({
          'ok': true,
          'delivery': 'queued',
          'position': 1,
          'queued': {'id': 'qp_7', 'prompt': 'next', 'queued_at_ms': 1},
        }),
        202,
      ),
    );
    final res = await api.sendPrompt('tab_3', 'next', clientMsgId: 'm1');
    expect(seen.single.headers['Authorization'], 'Bearer tok');
    expect(jsonDecode(seen.single.body), {'prompt': 'next', 'client_msg_id': 'm1'});
    expect(res.delivery, PromptDelivery.queued);
    expect(res.queued!.id, 'qp_7');
    expect(res.position, 1);
  });

  test('pre-queue daemons answer only ok, which means sent', () async {
    final api = apiWith((_) => http.Response('{"ok":true}', 202));
    expect((await api.sendPrompt('t', 'x')).delivery, PromptDelivery.sent);
  });

  test('approve and deny use the tagged decision shape', () async {
    final api = apiWith((_) => http.Response('{"ok":true}', 200));
    await api.approve('tab_1', 'ap_1', scope: 'tool_session');
    await api.deny('tab_1', 'ap_2');
    expect(seen[0].url.path, '/api/mux/tabs/tab_1/approve');
    expect(jsonDecode(seen[0].body), {
      'id': 'ap_1',
      'decision': {'decision': 'approve', 'scope': 'tool_session'},
    });
    expect(jsonDecode(seen[1].body), {
      'id': 'ap_2',
      'decision': {'decision': 'deny'},
    });
  });

  test('queue routes', () async {
    final tab = jsonEncode({'id': 'tab_1', 'index': 1, 'status': 'working', 'queued_prompts': []});
    final api = apiWith((_) => http.Response(tab, 200));
    await api.steerQueued('tab_1', 'qp_1');
    await api.cancelQueued('tab_1', 'qp_2');
    expect(seen.map((r) => '${r.method} ${r.url.path}').toList(), [
      'POST /api/mux/tabs/tab_1/queue/qp_1/steer',
      'DELETE /api/mux/tabs/tab_1/queue/qp_2',
    ]);
  });
}
