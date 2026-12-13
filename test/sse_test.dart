import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/api/sse.dart';

void main() {
  test('frames split across chunks reassemble', () {
    final p = SseParser();
    final out = <SseItem>[];
    for (final chunk in ['id: 4', '2\nevent: ta', 'b\ndata: {"a"', ':1}\n', '\n']) {
      out.addAll(p.add(chunk));
    }
    expect(out, hasLength(1));
    final f = out.single as SseFrame;
    expect(f.id, '42');
    expect(f.event, 'tab');
    expect(jsonDecode(f.data), {'a': 1});
  });

  test('CRLF, CR and multi-line data', () {
    final out = SseParser().add('event: x\r\ndata: one\r\ndata: two\r\n\r\ndata: three\r\r');
    expect(out.whereType<SseFrame>().map((f) => (f.event, f.data)).toList(), [('x', 'one\ntwo'), ('message', 'three')]);
  });

  test('CR at the end of one chunk and LF at the start of the next is one line break', () {
    final p = SseParser();
    final out = [...p.add('data: a\r'), ...p.add('\n\r'), ...p.add('\n')];
    expect(out.whereType<SseFrame>().single.data, 'a');
  });

  test('comments surface separately and do not end a frame', () {
    final out = SseParser().add(': ping\ndata: x\n: lagged 3 events\n\n');
    expect(out.whereType<SseComment>().map((c) => c.text).toList(), ['ping', 'lagged 3 events']);
    expect(out.whereType<SseFrame>().single.data, 'x');
  });

  test('frames without id leave it null (live deltas)', () {
    final f = SseParser().add('event: tab\ndata: {}\n\n').single as SseFrame;
    expect(f.id, isNull);
  });

  test('bind decodes utf-8 split inside a code point', () async {
    final bytes = utf8.encode('data: \u00E9t\u00E9\n\n');
    final items = await SseParser.bind(Stream.fromIterable([bytes.sublist(0, 7), bytes.sublist(7)])).toList();
    expect((items.single as SseFrame).data, '\u00E9t\u00E9');
  });
}
