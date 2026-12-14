import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/theme/hrn_theme.dart';
import 'package:hrn_mobile/core/theme/tokens.dart';
import 'package:hrn_mobile/core/update/platform.dart';
import 'package:hrn_mobile/core/update/update.dart';
import 'package:hrn_mobile/features/update/update_controller.dart';
import 'package:hrn_mobile/features/update/update_views.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'widgets_test.dart' show pairedApp;

const api = 'https://api.github.com/repos/hrn-rs/hrn-mobile/releases/latest';
const page = 'https://github.com/hrn-rs/hrn-mobile/releases/latest';

String dl(String v, String name) => 'https://github.com/hrn-rs/hrn-mobile/releases/download/v$v/$name';
String hex(List<int> b) => sha256.convert(b).toString();

/// Routes by full URL; every request is recorded.
class Net {
  final routes = <String, http.Response Function(http.Request)>{};
  final seen = <http.Request>[];

  late final client = MockClient((req) async {
    seen.add(req);
    final key = '${req.method} ${req.url}';
    final h = routes[key] ?? routes[req.url.toString()];
    if (h == null) return http.Response('not found: $key', 404);
    return h(req);
  });

  Net on(String key, http.Response Function(http.Request) h) {
    routes[key] = h;
    return this;
  }

  UpdateHttp get net => UpdateHttp(client, userAgent: 'hrn-mobile/test');
}

http.Response redirect(String to, [int code = 302]) => http.Response('', code, headers: {'location': to});

class FakePlatform implements UpdatePlatform {
  FakePlatform(this.dir, {this.canInstall = true});

  final Directory dir;
  @override
  final bool canInstall;
  InstallResult next = InstallResult.started;
  final installed = <String>[];
  final opened = <Uri>[];

  @override
  Future<Directory> updateDir() async => dir;

  @override
  Future<InstallResult> install(File apk) async {
    installed.add(apk.path);
    return next;
  }

  @override
  Future<void> openUrl(Uri url) async => opened.add(url);
}

void main() {
  group('version compare', () {
    test('orders major, minor, patch', () {
      expect(isNewer('0.3.0', '0.3.1'), isTrue);
      expect(isNewer('0.3.0', 'v0.4.0'), isTrue);
      expect(isNewer('0.3.9', '0.10.0'), isTrue);
      expect(isNewer('1.0.0', '0.9.9'), isFalse);
      expect(isNewer('0.3.1', '0.3.1'), isFalse);
      expect(isNewer('0.3.1+7', 'v0.3.1'), isFalse);
    });

    test('a pre-release is older than its release', () {
      expect(isNewer('0.3.1-rc.1', '0.3.1'), isTrue);
      expect(isNewer('0.3.1', '0.3.1-rc.2'), isFalse);
      expect(isNewer('0.3.1-rc.1', '0.3.1-rc.2'), isTrue);
    });

    test('build metadata may not carry path characters', () {
      for (final bad in ['1.2.3+/../../escaped', '1.2.3+a/b', '1.2.3+..', '1.2.3-rc/1', '1.2.3-..', '1.2.3+']) {
        expect(parseVersion(bad), isNull, reason: bad);
        expect(releaseVersion(bad), isNull, reason: bad);
      }
      expect(parseVersion('0.3.1+7'), (0, 3, 1, ''));
      expect(releaseVersion('0.3.1+7'), isNull);
      expect(releaseVersion('v0.3.1-rc.1'), '0.3.1-rc.1');
      expect(releaseVersion('v00.3.1'), '0.3.1');
    });

    test('garbage is never newer', () {
      expect(isNewer('0.3.0', 'latest'), isFalse);
      expect(isNewer('0.3.0', '../../x'), isFalse);
      expect(isNewer('dev', '9.9.9'), isFalse);
      expect(parseVersion('1.2'), isNull);
    });
  });

  group('SHA256SUMS.txt', () {
    final a = 'a' * 64;
    final b = 'B' * 64;

    test('finds the exact asset line in text and binary mode', () {
      expect(expectedSha256('$a  hrn-mobile.apk\n$b  hrn-mobile-unsigned.ipa\n', apkAsset), a);
      expect(expectedSha256('$b *hrn-mobile.apk\r\n', apkAsset), b.toLowerCase());
    });

    test('does not match a prefix, suffix or path', () {
      final sums = '$a  hrn-mobile.apk.sig\n$a  old/hrn-mobile.apk\n$a  xhrn-mobile.apk\n';
      expect(
        () => expectedSha256(sums, apkAsset),
        throwsA(isA<UpdateError>().having((e) => e.code, 'code', 'sums_missing')),
      );
    });

    test('rejects a bad digest and conflicting lines', () {
      expect(() => expectedSha256('${'z' * 64}  hrn-mobile.apk', apkAsset), throwsA(isA<UpdateError>()));
      expect(() => expectedSha256('${'a' * 63}  hrn-mobile.apk', apkAsset), throwsA(isA<UpdateError>()));
      expect(
        () => expectedSha256('$a  hrn-mobile.apk\n${'c' * 64}  hrn-mobile.apk\n', apkAsset),
        throwsA(isA<UpdateError>().having((e) => e.code, 'code', 'sums_invalid')),
      );
    });

    test('constant-time equality', () {
      expect(ctEq([1, 2, 3], [1, 2, 3]), isTrue);
      expect(ctEq([1, 2, 3], [1, 2, 4]), isFalse);
      expect(ctEq([1, 2], [1, 2, 3]), isFalse);
    });
  });

  group('network rules', () {
    test('allowlist and https only', () {
      for (final ok in [
        api,
        page,
        'https://objects.githubusercontent.com/x',
        'https://release-assets.githubusercontent.com/y',
      ]) {
        checkUpdateUrl(Uri.parse(ok));
      }
      for (final bad in [
        'http://github.com/hrn-rs/hrn-mobile',
        'https://evil.example/x',
        'https://github.com.evil.example/x',
        'https://user:pw@github.com/x',
        'https://github.com:8443/x',
        'ftp://github.com/x',
      ]) {
        expect(() => checkUpdateUrl(Uri.parse(bad)), throwsA(isA<UpdateError>()), reason: bad);
      }
    });

    test('an http:// start is refused before any request', () async {
      final n = Net();
      await expectLater(n.net.send('GET', Uri.parse('http://github.com/x')), throwsA(isA<UpdateError>()));
      expect(n.seen, isEmpty);
    });

    test('an off-allowlist redirect hop is refused and not fetched', () async {
      final n = Net()..routes[dl('0.3.1', sumsAsset)] = (_) => redirect('https://evil.example/sums');
      await expectLater(
        n.net.send('GET', Uri.parse(dl('0.3.1', sumsAsset))),
        throwsA(isA<UpdateError>().having((e) => e.code, 'code', 'host_not_allowed')),
      );
      expect(n.seen.map((r) => r.url.host), ['github.com']);
    });

    test('a redirect down to http:// is refused', () async {
      final n = Net()..routes[dl('0.3.1', sumsAsset)] = (_) => redirect('http://objects.githubusercontent.com/s');
      await expectLater(n.net.send('GET', Uri.parse(dl('0.3.1', sumsAsset))), throwsA(isA<UpdateError>()));
    });

    test('five redirects are followed, the sixth is refused', () async {
      Net chain(int hops) {
        final n = Net();
        for (var i = 0; i < hops; i++) {
          n.routes['https://objects.githubusercontent.com/$i'] = (_) =>
              redirect('https://objects.githubusercontent.com/${i + 1}');
        }
        n.routes['https://objects.githubusercontent.com/$hops'] = (_) => http.Response('ok', 200);
        return n;
      }

      final five = chain(5);
      final r = await five.net.send('GET', Uri.parse('https://objects.githubusercontent.com/0'));
      expect(r.statusCode, 200);
      expect(five.seen, hasLength(6));

      final six = chain(6);
      await expectLater(
        six.net.send('GET', Uri.parse('https://objects.githubusercontent.com/0')),
        throwsA(isA<UpdateError>().having((e) => e.code, 'code', 'too_many_redirects')),
      );
    });

    test('sends a fixed user agent and no identifiers', () async {
      final n = Net()..routes[api] = (_) => http.Response(jsonEncode({'tag_name': 'v0.3.1'}), 200);
      await UpdateChecker(n.net).check(UpdateCache());
      final h = n.seen.single.headers;
      expect(h['User-Agent'], 'hrn-mobile/test');
      expect(h.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      expect(h.keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
      expect(n.seen.single.url.query, isEmpty);
    });

    test('caps the metadata size', () async {
      final big = http.StreamedResponse(Stream.value(List.filled(maxMetaBytes + 1, 32)), 200);
      await expectLater(UpdateHttp.readCapped(big, maxMetaBytes), throwsA(isA<UpdateError>()));
    });
  });

  group('checker', () {
    final t0 = DateTime.utc(2026, 12, 14, 12);
    var now = t0;
    setUp(() => now = t0);

    test('reads the latest tag, stores the ETag, then sends If-None-Match and keeps it on 304', () async {
      final n = Net();
      n.routes[api] = (req) => req.headers['If-None-Match'] == '"e1"'
          ? http.Response('', 304)
          : http.Response(jsonEncode({'tag_name': 'v0.3.1'}), 200, headers: {'etag': '"e1"'});
      final c = UpdateChecker(n.net, now: () => now);
      final cache = UpdateCache();
      await c.check(cache);
      expect(cache.latestVersion, '0.3.1');
      expect(cache.etag, '"e1"');
      expect(cache.releaseUrl, 'https://github.com/hrn-rs/hrn-mobile/releases/tag/v0.3.1');
      expect(n.seen.single.headers['If-None-Match'], isNull);

      now = t0.add(const Duration(hours: 25));
      await c.check(cache);
      expect(n.seen.last.headers['If-None-Match'], '"e1"');
      expect(cache.latestVersion, '0.3.1');
      expect(cache.checkedAt, now.millisecondsSinceEpoch ~/ 1000);
    });

    test('a hostile tag is refused', () async {
      final n = Net()..routes[api] = (_) => http.Response(jsonEncode({'tag_name': 'v1.0.0/../../x'}), 200);
      final cache = UpdateCache();
      await expectLater(UpdateChecker(n.net).check(cache), throwsA(isA<UpdateError>()));
      expect(cache.latestVersion, isNull);
    });

    test('403 falls back to the releases/latest redirect', () async {
      final n = Net()
          .on(api, (_) => http.Response('rate limited', 403))
          .on('HEAD $page', (_) => redirect('https://github.com/hrn-rs/hrn-mobile/releases/tag/v0.4.0'));
      final cache = UpdateCache();
      await UpdateChecker(n.net).check(cache);
      expect(cache.latestVersion, '0.4.0');
      expect(n.seen.map((r) => r.method), ['GET', 'HEAD']);
    });

    test('the fallback refuses a Location off the allowlist or outside the repo', () async {
      for (final loc in [
        'https://evil.example/hrn-rs/hrn-mobile/releases/tag/v9.9.9',
        'https://github.com/someone/else/releases/tag/v9.9.9',
        'http://github.com/hrn-rs/hrn-mobile/releases/tag/v9.9.9',
      ]) {
        final n = Net().on(api, (_) => http.Response('', 429)).on('HEAD $page', (_) => redirect(loc));
        final cache = UpdateCache();
        await expectLater(UpdateChecker(n.net).check(cache), throwsA(isA<UpdateError>()), reason: loc);
        expect(cache.latestVersion, isNull);
        expect(n.seen.where((r) => r.url.host != 'api.github.com' && r.url.host != 'github.com'), isEmpty);
      }
    });

    test('interval: 24h by default, clamped to 12h, off when disabled', () {
      final c = UpdateChecker(Net().net, now: () => now);
      final cache = UpdateCache();
      expect(c.due(cache), isTrue);
      cache.checkedAt = t0.millisecondsSinceEpoch ~/ 1000;
      now = t0.add(const Duration(hours: 23));
      expect(c.due(cache), isFalse);
      now = t0.add(const Duration(hours: 24));
      expect(c.due(cache), isTrue);

      final fast = UpdateChecker(Net().net, now: () => now, interval: const Duration(minutes: 5));
      now = t0.add(const Duration(hours: 11));
      expect(fast.due(cache), isFalse);
      now = t0.add(const Duration(hours: 12));
      expect(fast.due(cache), isTrue);

      now = t0.subtract(const Duration(days: 3));
      expect(c.due(cache), isTrue, reason: 'a clock moved backwards');

      cache.autoCheck = false;
      expect(c.due(cache), isFalse);
    });

    test('cache round-trips through prefs and drops a bad stored version', () async {
      final p = MemoryUpdatePrefs();
      final c = UpdateCache()
        ..checkedAt = 42
        ..etag = 'W/"x"'
        ..latestVersion = '0.3.1'
        ..releaseUrl = releasePageUrl('0.3.1').toString()
        ..dismissedVersion = '0.3.1'
        ..autoCheck = false;
      await c.save(p);
      expect(p.values.keys, everyElement(startsWith('update.')));
      final back = await UpdateCache.load(p);
      expect(
        [back.checkedAt, back.etag, back.latestVersion, back.releaseUrl, back.dismissedVersion, back.autoCheck],
        [42, 'W/"x"', '0.3.1', 'https://github.com/hrn-rs/hrn-mobile/releases/tag/v0.3.1', '0.3.1', false],
      );
      await p.set(UpdateCache.kLatest, 'javascript:alert(1)');
      expect((await UpdateCache.load(p)).latestVersion, isNull);
    });
  });

  group('APK download', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('hrn-update-test'));
    tearDown(() async => dir.delete(recursive: true));

    final apk = utf8.encode('PK fake apk bytes');

    Net release(String sums, {List<int>? body}) => Net()
        .on(dl('0.3.1', sumsAsset), (_) => redirect('https://release-assets.githubusercontent.com/sums'))
        .on('https://release-assets.githubusercontent.com/sums', (_) => http.Response(sums, 200))
        .on(dl('0.3.1', apkAsset), (_) => redirect('https://release-assets.githubusercontent.com/apk'))
        .on('https://release-assets.githubusercontent.com/apk', (_) => http.Response.bytes(body ?? apk, 200));

    test('keeps the file when the digest matches', () async {
      final n = release('${hex(apk)}  hrn-mobile.apk\n${'0' * 64}  hrn-mobile-unsigned.ipa\n');
      final f = await ApkDownloader(n.net).download('0.3.1', dir);
      expect(await f.readAsBytes(), apk);
      expect(dir.listSync().map((e) => e.uri.pathSegments.last), ['hrn-mobile-0.3.1.apk']);
    });

    test('a mismatch deletes the download', () async {
      final n = release('${hex(utf8.encode('other'))}  hrn-mobile.apk\n');
      await expectLater(
        ApkDownloader(n.net).download('0.3.1', dir),
        throwsA(isA<UpdateError>().having((e) => e.code, 'code', 'sha_mismatch')),
      );
      expect(dir.listSync(), isEmpty);
    });

    test('a missing sums line downloads nothing', () async {
      final n = release('${hex(apk)}  hrn-mobile-unsigned.ipa\n');
      await expectLater(ApkDownloader(n.net).download('0.3.1', dir), throwsA(isA<UpdateError>()));
      expect(n.seen.where((r) => r.url.path.endsWith('.apk') || r.url.path.endsWith('/apk')), isEmpty);
      expect(dir.listSync(), isEmpty);
    });

    test('an oversize APK is dropped', () async {
      final big = List.filled(2048, 7);
      final n = release('${hex(big)}  hrn-mobile.apk\n', body: big);
      await expectLater(ApkDownloader(n.net, cap: 1024).download('0.3.1', dir), throwsA(isA<UpdateError>()));
      expect(dir.listSync(), isEmpty);
    });

    test('a version with path characters never reaches the file name or the network', () async {
      final root = await Directory.systemTemp.createTemp('hrn-update-escape');
      addTearDown(() => root.delete(recursive: true));
      final updates = Directory('${root.path}/updates');
      for (final v in ['1.2.3+/../../escaped', '0.3.1+x/../../../escaped', '../0.3.1']) {
        final n = release('${hex(apk)}  hrn-mobile.apk\n');
        await expectLater(
          ApkDownloader(n.net).download(v, updates),
          throwsA(isA<UpdateError>().having((e) => e.code, 'code', 'bad_release')),
          reason: v,
        );
        expect(n.seen, isEmpty);
      }
      expect(root.listSync(recursive: true).whereType<File>(), isEmpty);
    });

    test('a tampered cached version is dropped on load', () async {
      final p = MemoryUpdatePrefs();
      await p.set(UpdateCache.kLatest, '1.2.3+/../../escaped');
      expect((await UpdateCache.load(p)).latestVersion, isNull);
      await p.set(UpdateCache.kLatest, 'v0.3.1');
      expect((await UpdateCache.load(p)).latestVersion, '0.3.1');
    });

    test('stale files in the update dir are removed first', () async {
      File('${dir.path}/hrn-mobile-0.2.0.apk').writeAsStringSync('old');
      final n = release('${hex(apk)}  hrn-mobile.apk\n');
      await ApkDownloader(n.net).download('0.3.1', dir);
      expect(dir.listSync().map((e) => e.uri.pathSegments.last), ['hrn-mobile-0.3.1.apk']);
    });
  });

  group('controller', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('hrn-update-ctl'));
    tearDown(() async => dir.delete(recursive: true));

    final apk = utf8.encode('PK apk');

    UpdateController make(Net n, FakePlatform p, {MemoryUpdatePrefs? prefs, DateTime Function()? now}) =>
        UpdateController(
          current: '0.3.0',
          prefs: prefs ?? MemoryUpdatePrefs(),
          checker: UpdateChecker(n.net, now: now),
          downloader: ApkDownloader(n.net),
          platform: p,
        );

    Net withRelease(String sums) => Net()
        .on(api, (_) => http.Response(jsonEncode({'tag_name': 'v0.3.1'}), 200))
        .on(dl('0.3.1', sumsAsset), (_) => http.Response(sums, 200))
        .on(dl('0.3.1', apkAsset), (_) => http.Response.bytes(apk, 200));

    test('background check honours the interval, Check now does not', () async {
      final n = withRelease('');
      final prefs = MemoryUpdatePrefs();
      final u = make(n, FakePlatform(dir), prefs: prefs);
      await u.load();
      await u.maybeCheck();
      expect(u.available, isTrue);
      expect(u.showBanner, isTrue);
      await u.maybeCheck();
      expect(n.seen.where((r) => r.url.host == 'api.github.com'), hasLength(1));
      await u.checkNow();
      expect(n.seen.where((r) => r.url.host == 'api.github.com'), hasLength(2));
      expect(prefs.values[UpdateCache.kLatest], '0.3.1');
    });

    test('auto check off: no background request', () async {
      final n = withRelease('');
      final u = make(n, FakePlatform(dir));
      await u.load();
      await u.setAutoCheck(false);
      await u.maybeCheck();
      expect(n.seen, isEmpty);
    });

    test('Hide for this version persists and a newer release shows again', () async {
      final prefs = MemoryUpdatePrefs();
      final n = withRelease('');
      final u = make(n, FakePlatform(dir), prefs: prefs);
      await u.load();
      await u.checkNow();
      await u.dismiss();
      expect(u.showBanner, isFalse);
      expect(u.available, isTrue);
      final again = make(n, FakePlatform(dir), prefs: prefs);
      await again.load();
      expect(again.showBanner, isFalse);
      n.routes[api] = (_) => http.Response(jsonEncode({'tag_name': 'v0.3.2'}), 200);
      await again.checkNow();
      expect(again.showBanner, isTrue);
    });

    test('verified APK goes to the installer', () async {
      final p = FakePlatform(dir);
      final u = make(withRelease('${hex(apk)}  hrn-mobile.apk\n'), p);
      await u.load();
      await u.checkNow();
      await u.update();
      expect(u.error, isNull);
      expect(p.installed, hasLength(1));
      expect(File(p.installed.single).readAsBytesSync(), apk);
    });

    test('a mismatch shows an error, deletes the file and never installs', () async {
      final p = FakePlatform(dir);
      final u = make(withRelease('${'f' * 64}  hrn-mobile.apk\n'), p);
      await u.load();
      await u.checkNow();
      await u.update();
      expect(u.error, contains('did not match SHA256SUMS.txt'));
      expect(p.installed, isEmpty);
      expect(dir.listSync(), isEmpty);
    });

    test('a different signing key gets a clear message and the file is dropped', () async {
      final p = FakePlatform(dir)..next = InstallResult.signatureMismatch;
      final u = make(withRelease('${hex(apk)}  hrn-mobile.apk\n'), p);
      await u.load();
      await u.checkNow();
      await u.update();
      expect(u.error, UpdateController.signatureMessage);
      expect(dir.listSync(), isEmpty);
    });

    test('unknown sources not allowed asks the user to allow it', () async {
      final p = FakePlatform(dir)..next = InstallResult.needsPermission;
      final u = make(withRelease('${hex(apk)}  hrn-mobile.apk\n'), p);
      await u.load();
      await u.checkNow();
      await u.update();
      expect(u.error, contains('Allow hrn to install apps'));
    });

    test('iOS opens the release page and downloads nothing', () async {
      final p = FakePlatform(dir, canInstall: false);
      final n = withRelease('');
      final u = make(n, p);
      await u.load();
      await u.checkNow();
      await u.update();
      expect(p.opened, [Uri.parse('https://github.com/hrn-rs/hrn-mobile/releases/tag/v0.3.1')]);
      expect(n.seen.where((r) => r.url.path.contains('/download/')), isEmpty);
    });
  });

  group('views', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('hrn-update-view'));
    tearDown(() async => dir.delete(recursive: true));

    Future<UpdateController> ready(Net n, {bool android = true}) async {
      final u = UpdateController(
        current: '0.3.0',
        prefs: MemoryUpdatePrefs(),
        checker: UpdateChecker(n.net),
        downloader: ApkDownloader(n.net),
        platform: FakePlatform(dir, canInstall: android),
      );
      await u.load();
      await u.checkNow();
      return u;
    }

    Widget wrap(Widget child, HrnTokens tokens) => MaterialApp(
      theme: buildTheme(tokens),
      home: Scaffold(body: ListView(children: [child])),
    );

    testWidgets('banner shows, hides for this version, in both themes', (tester) async {
      for (final tokens in [HrnTokens.dark, HrnTokens.light]) {
        final n = Net()..routes[api] = (_) => http.Response(jsonEncode({'tag_name': 'v0.3.1'}), 200);
        final u = await tester.runAsync(() => ready(n));
        await tester.pumpWidget(wrap(UpdateBanner(updates: u), tokens));
        expect(find.text('hrn-mobile 0.3.1 is available'), findsOneWidget);
        expect(find.text('Update'), findsOneWidget);
        await tester.tap(find.text('Hide for this version'));
        await tester.pump();
        expect(find.byKey(const ValueKey('update-banner')), findsNothing);
      }
    });

    testWidgets('settings section on iOS offers View release', (tester) async {
      final n = Net()..routes[api] = (_) => http.Response(jsonEncode({'tag_name': 'v0.3.1'}), 200);
      final u = await tester.runAsync(() => ready(n, android: false));
      await tester.pumpWidget(wrap(UpdatesSection(updates: u!), HrnTokens.light));
      expect(find.text('View release'), findsOneWidget);
      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.text('Check for updates automatically'), findsOneWidget);
    });
    testWidgets('the drawer shows the banner and its gear opens Settings', (tester) async {
      final n = Net()..routes[api] = (_) => http.Response(jsonEncode({'tag_name': 'v0.3.1'}), 200);
      final u = UpdateController(
        current: '0.3.0',
        prefs: MemoryUpdatePrefs(),
        checker: UpdateChecker(n.net),
        downloader: ApkDownloader(n.net),
        platform: FakePlatform(dir),
      );
      final (app, _) = await pairedApp(tester, updates: u);
      await tester.runAsync(u.checkNow);
      await tester.tap(find.byIcon(Icons.menu_rounded));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const ValueKey('update-banner')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('open-settings')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Settings'), findsWidgets);
      expect(find.text('Update to 0.3.1'), findsOneWidget);
      app.dispose();
    });
  });
}
