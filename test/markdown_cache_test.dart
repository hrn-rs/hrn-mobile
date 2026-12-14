import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/theme/hrn_theme.dart';
import 'package:hrn_mobile/core/theme/tokens.dart';
import 'package:hrn_mobile/ui/markdown_view.dart';
import 'package:material_ui/material_ui.dart';

const _done = 'Done. `parse_header` returns a typed error.\n\n- `src/parser.rs`\n- `tests/parser.rs`';

Widget _list(List<String> texts, HrnTokens tokens) => MaterialApp(
  theme: buildTheme(tokens),
  home: Scaffold(body: Column(children: [for (final s in texts) MarkdownView(s)])),
);

List<SelectionArea> _areas(WidgetTester tester) =>
    tester.widgetList<SelectionArea>(find.byType(SelectionArea)).toList();

void main() {
  testWidgets('a streaming rebuild reuses the finished blocks and re-renders only the live one', (tester) async {
    await tester.pumpWidget(_list([_done, 'Checking'], HrnTokens.dark));
    final before = _areas(tester);

    await tester.pumpWidget(_list([_done, 'Checking the bounds'], HrnTokens.dark));
    final after = _areas(tester);
    expect(identical(before[0], after[0]), isTrue, reason: 'unchanged block must not be parsed again');
    expect(identical(before[1], after[1]), isFalse);
    expect(find.text('Checking the bounds'), findsOneWidget);
  });

  testWidgets('a theme change renders again with the new tokens', (tester) async {
    await tester.pumpWidget(_list([_done], HrnTokens.dark));
    final dark = _areas(tester).single;
    await tester.pumpWidget(_list([_done], HrnTokens.light));
    await tester.pumpAndSettle();
    expect(identical(dark, _areas(tester).single), isFalse);
    final ink = tester.widget<RichText>(find.byType(RichText).first).text.style?.color;
    expect(ink, HrnTokens.light.ink2);
  });
}
