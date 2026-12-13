import 'dart:async';
import 'dart:convert';

sealed class SseItem {
  const SseItem();
}

class SseFrame extends SseItem {
  const SseFrame({required this.event, required this.data, this.id});

  final String event;
  final String data;
  final String? id;

  @override
  String toString() => 'SseFrame($event, id=$id, $data)';
}

class SseComment extends SseItem {
  const SseComment(this.text);

  final String text;
}

/// Incremental `text/event-stream` parser. Feed it decoded text in arbitrary chunks.
class SseParser {
  final _line = StringBuffer();
  final _data = <String>[];
  String _event = '';
  String? _id;
  bool _pendingCr = false;

  List<SseItem> add(String chunk) {
    final out = <SseItem>[];
    for (var i = 0; i < chunk.length; i++) {
      final c = chunk[i];
      if (_pendingCr) {
        _pendingCr = false;
        if (c == '\n') continue;
      }
      if (c == '\r') {
        _pendingCr = true;
        _endLine(out);
      } else if (c == '\n') {
        _endLine(out);
      } else {
        _line.write(c);
      }
    }
    return out;
  }

  void _endLine(List<SseItem> out) {
    final line = _line.toString();
    _line.clear();
    if (line.isEmpty) {
      if (_data.isNotEmpty || _event.isNotEmpty) {
        out.add(SseFrame(event: _event.isEmpty ? 'message' : _event, data: _data.join('\n'), id: _id));
      }
      _data.clear();
      _event = '';
      _id = null;
      return;
    }
    if (line.startsWith(':')) {
      out.add(SseComment(line.substring(1).trimLeft()));
      return;
    }
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'data':
        _data.add(value);
      case 'event':
        _event = value;
      case 'id':
        _id = value;
    }
  }

  /// Transforms a byte stream into SSE items.
  static Stream<SseItem> bind(Stream<List<int>> bytes) async* {
    final parser = SseParser();
    await for (final text in bytes.transform(const Utf8Decoder(allowMalformed: true))) {
      for (final item in parser.add(text)) {
        yield item;
      }
    }
  }
}
