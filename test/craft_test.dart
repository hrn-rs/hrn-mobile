import 'dart:ui' show ImageFilter;

import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/app_state.dart';
import 'package:hrn_mobile/core/auth/host_store.dart';
import 'package:hrn_mobile/core/theme/hrn_theme.dart';
import 'package:hrn_mobile/core/theme/tokens.dart';
import 'package:hrn_mobile/features/transcript/blocks.dart';
import 'package:hrn_mobile/features/transcript/transcript_model.dart';
import 'package:hrn_mobile/ui/mark.dart';
import 'package:material_ui/material_ui.dart';

import 'widgets_test.dart' show pairedApp;

Widget host(Widget child, {HrnTokens tokens = HrnTokens.dark}) => MaterialApp(
  theme: buildTheme(tokens),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  test('diff gutter numbers removals by the old file and the rest by the new one', () {
    final rows = parseDiff(
      '--- a/src/parser.rs\n+++ b/src/parser.rs\n@@ -88,3 +88,4 @@ fn x\n ctx\n-old\n+new\n+more\n tail\n',
    );
    expect(rows.map((r) => r.kind).toList(), [
      DiffKind.hunk,
      DiffKind.context,
      DiffKind.del,
      DiffKind.add,
      DiffKind.add,
      DiffKind.context,
    ]);
    expect(rows.map((r) => r.number).toList(), [null, 88, 89, 89, 90, 91]);
  });

  testWidgets('diff card shows the gutter numbers and a +n -n stat', (tester) async {
    await tester.pumpWidget(
      host(
        DiffCard(
          block: DiffBlock(callId: 'd', path: 'src/parser.rs', diff: '@@ -88,2 +88,2 @@\n ctx\n-old\n+new\n', state: 'applied'),
        ),
      ),
    );
    expect(find.text('88'), findsOneWidget);
    expect(find.text('89'), findsNWidgets(2));
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('-1'), findsOneWidget);
    expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
  });

  testWidgets('the mark paints at both geometries in both themes', (tester) async {
    for (final tokens in [HrnTokens.dark, HrnTokens.light]) {
      await tester.pumpWidget(host(const Column(children: [MarkTile(size: 60), HrnMark(size: 20)]), tokens: tokens));
      expect(find.byType(HrnMark), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('blur stays on the chrome: header, approval and composer only', (tester) async {
    final (app, _) = await pairedApp(tester);
    final filters = tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).toList();
    expect(filters.length, 3);
    for (final f in filters) {
      expect(f.filter, ImageFilter.blur(sigmaX: 18, sigmaY: 18));
    }
    app.dispose();
  });

  testWidgets('theme switch in the drawer applies and persists', (tester) async {
    final (app, _) = await pairedApp(tester);
    expect(app.themeMode, ThemeMode.system);
    await tester.tap(find.byIcon(Icons.menu_rounded));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('Light'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(app.themeMode, ThemeMode.light);
    expect(await app.store.pref('theme'), 'light');
    app.dispose();
  });

  test('host store keeps prefs apart from hosts', () async {
    final mem = MemorySecretStore();
    final store = HostStore(mem);
    await store.setPref('theme', 'dark');
    await store.load();
    expect(store.hosts, isEmpty);
    expect(await store.pref('theme'), 'dark');
    final app = AppState(store);
    await app.load();
    expect(app.themeMode, ThemeMode.dark);
    app.dispose();
  });
}
