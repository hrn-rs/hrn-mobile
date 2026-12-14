import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../core/theme/tokens.dart';

/// Assistant prose: GitHub-flavoured markdown drawn with hrn tokens only.
class MarkdownView extends StatefulWidget {
  const MarkdownView(this.source, {super.key, this.color, this.size = 15});

  final String source;
  final Color? color;
  final double size;

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

/// Streaming rebuilds the whole transcript list once per frame; unchanged blocks hand back the
/// same widget so Flutter skips the parse and the subtree.
class _MarkdownViewState extends State<MarkdownView> {
  Widget? _built;
  String? _source;
  Color? _color;
  double? _size;
  HrnTokens? _tokens;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final w = widget;
    final cached = _built;
    if (cached != null && _source == w.source && _color == w.color && _size == w.size && identical(_tokens, t)) {
      return cached;
    }
    _source = w.source;
    _color = w.color;
    _size = w.size;
    _tokens = t;
    return _built = _render(t);
  }

  Widget _render(HrnTokens t) {
    final doc = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored, encodeHtml: false);
    final nodes = doc.parseLines(widget.source.replaceAll('\r\n', '\n').split('\n'));
    final r = _Renderer(t, widget.color ?? t.ink2, widget.size);
    final children = r.blocks(nodes);
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 10), children[i]],
        ],
      ),
    );
  }
}

class _Renderer {
  _Renderer(this.t, this.ink, this.size);

  final HrnTokens t;
  final Color ink;
  final double size;

  TextStyle get body => TextStyle(fontSize: size, height: 1.55, color: ink, letterSpacing: 0);

  List<Widget> blocks(List<md.Node> nodes, {int depth = 0}) {
    final out = <Widget>[];
    for (final n in nodes) {
      final w = block(n, depth: depth);
      if (w != null) out.add(w);
    }
    return out;
  }

  Widget? block(md.Node n, {int depth = 0}) {
    if (n is md.Text) {
      final s = n.text.trim();
      return s.isEmpty ? null : Text(s, style: body);
    }
    if (n is! md.Element) return null;
    switch (n.tag) {
      case 'p':
        return Text.rich(TextSpan(children: inline(n.children ?? const [], body)), style: body);
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final s = switch (n.tag) {
          'h1' => size + 3,
          'h2' => size + 2,
          'h3' => size + 1,
          _ => size,
        };
        final style = body.copyWith(fontSize: s, fontWeight: FontWeight.w600, color: t.ink, height: 1.4);
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text.rich(TextSpan(children: inline(n.children ?? const [], style)), style: style),
        );
      case 'pre':
        final code = n.textContent.replaceAll(RegExp(r'\n$'), '');
        return CodeBlock(code);
      case 'ul' || 'ol':
        final ordered = n.tag == 'ol';
        final start = int.tryParse(n.attributes['start'] ?? '') ?? 1;
        final items = (n.children ?? const []).whereType<md.Element>().toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: ordered ? 24 : 16,
                      child: Text(
                        ordered ? '${start + i}.' : '\u2022',
                        style: body.copyWith(color: t.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    ),
                    Expanded(child: _listItem(items[i], depth)),
                  ],
                ),
              ),
          ],
        );
      case 'blockquote':
        return Container(
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: t.borderStrong, width: 2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: blocks(n.children ?? const [], depth: depth + 1),
          ),
        );
      case 'hr':
        return Divider(color: t.border, height: 12);
      case 'table':
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            n.textContent,
            style: body.copyWith(fontFamily: Hrn.mono, fontSize: size - 2.5),
          ),
        );
      default:
        final kids = n.children ?? const [];
        if (kids.isEmpty) return null;
        return Text.rich(TextSpan(children: inline(kids, body)), style: body);
    }
  }

  Widget _listItem(md.Element li, int depth) {
    final kids = li.children ?? const [];
    final hasBlocks = kids.any((k) => k is md.Element && const {'p', 'ul', 'ol', 'pre', 'blockquote'}.contains(k.tag));
    if (!hasBlocks) return Text.rich(TextSpan(children: inline(kids, body)), style: body);
    final ws = blocks(kids, depth: depth + 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < ws.length; i++) ...[if (i > 0) const SizedBox(height: 4), ws[i]],
      ],
    );
  }

  List<InlineSpan> inline(List<md.Node> nodes, TextStyle style) {
    final out = <InlineSpan>[];
    for (final n in nodes) {
      if (n is md.Text) {
        out.add(TextSpan(text: n.text, style: style));
        continue;
      }
      if (n is! md.Element) continue;
      final kids = n.children ?? const [];
      switch (n.tag) {
        case 'strong':
          out.addAll(inline(kids, style.copyWith(fontWeight: FontWeight.w600, color: t.ink)));
        case 'em':
          out.addAll(inline(kids, style.copyWith(fontStyle: FontStyle.italic)));
        case 'del':
          out.addAll(inline(kids, style.copyWith(decoration: TextDecoration.lineThrough)));
        case 'code':
          out.add(
            TextSpan(
              text: n.textContent,
              style: style.copyWith(
                fontFamily: Hrn.mono,
                fontSize: (style.fontSize ?? size) - 1.5,
                color: t.ink,
                backgroundColor: t.fillActive,
              ),
            ),
          );
        case 'a':
          out.addAll(
            inline(kids, style.copyWith(color: t.ink, decoration: TextDecoration.underline, decorationColor: t.muted)),
          );
        case 'br':
          out.add(const TextSpan(text: '\n'));
        default:
          out.addAll(inline(kids, style));
      }
    }
    return out;
  }
}

class CodeBlock extends StatelessWidget {
  const CodeBlock(this.code, {super.key, this.maxLines});

  final String code;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Container(
      decoration: BoxDecoration(
        color: t.codeBg,
        borderRadius: BorderRadius.circular(Hrn.rControl),
        border: Border.all(color: t.border),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Text(
        code,
        maxLines: maxLines,
        style: TextStyle(fontFamily: Hrn.mono, fontSize: 12.5, height: 1.55, color: t.codeInk, letterSpacing: 0),
      ),
    );
  }
}
