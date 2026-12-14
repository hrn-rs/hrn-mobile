import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

const updateRepo = 'hrn-rs/hrn-mobile';
const apkAsset = 'hrn-mobile.apk';
const sumsAsset = 'SHA256SUMS.txt';

const allowedHosts = {
  'api.github.com',
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
};
const maxRedirects = 5;
const maxMetaBytes = 1 << 20;

/// Release APKs are about 60 MiB with three ABIs; the cap leaves room to grow.
const maxApkBytes = 160 << 20;

const defaultCheckInterval = Duration(hours: 24);
const minCheckInterval = Duration(hours: 12);

const _ident = r'[0-9A-Za-z-]{1,16}(?:\.[0-9A-Za-z-]{1,16}){0,3}';
final _tagRe = RegExp('^v?(\\d{1,6})\\.(\\d{1,6})\\.(\\d{1,6})(?:-($_ident))?(?:\\+$_ident)?\$');

class UpdateError implements Exception {
  const UpdateError(this.code, [this.detail = '']);

  final String code;
  final String detail;

  @override
  String toString() => detail.isEmpty ? 'UpdateError($code)' : 'UpdateError($code: $detail)';
}

/// Major, minor, patch and pre-release of `X.Y.Z[-pre][+build]`, or null.
(int, int, int, String)? parseVersion(String raw) {
  final m = _tagRe.firstMatch(raw.trim());
  if (m == null) return null;
  return (int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), m[4] ?? '');
}

/// A release tag as `X.Y.Z[-pre]`, rebuilt from its parts; null for build metadata or anything else.
String? releaseVersion(String raw) {
  if (raw.contains('+')) return null;
  final v = parseVersion(raw);
  if (v == null) return null;
  return '${v.$1}.${v.$2}.${v.$3}${v.$4.isEmpty ? '' : '-${v.$4}'}';
}

/// Same order as hrn's `is_newer_version`, except an unparseable side is never newer.
bool isNewer(String current, String remote) {
  final c = parseVersion(current);
  final r = parseVersion(remote);
  if (c == null || r == null) return false;
  final core = [r.$1 - c.$1, r.$2 - c.$2, r.$3 - c.$3].firstWhere((d) => d != 0, orElse: () => 0);
  if (core != 0) return core > 0;
  if (c.$4.isEmpty != r.$4.isEmpty) return r.$4.isEmpty;
  return r.$4.compareTo(c.$4) > 0;
}

/// The lowercase SHA-256 hex for [name] in a `sha256sum` listing.
String expectedSha256(String sums, String name) {
  String? found;
  for (final raw in const LineSplitter().convert(sums)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length != 2) continue;
    final file = parts[1].startsWith('*') ? parts[1].substring(1) : parts[1];
    if (file != name) continue;
    final hex = parts[0].toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) throw const UpdateError('sums_invalid');
    if (found != null && found != hex) throw const UpdateError('sums_invalid');
    found = hex;
  }
  if (found == null) throw const UpdateError('sums_missing');
  return found;
}

bool ctEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

void checkUpdateUrl(Uri url) {
  if (url.scheme != 'https') throw UpdateError('not_https', url.scheme);
  if (url.userInfo.isNotEmpty) throw const UpdateError('bad_url');
  if (url.hasPort && url.port != 443) throw const UpdateError('bad_url');
  if (!allowedHosts.contains(url.host.toLowerCase())) throw UpdateError('host_not_allowed', url.host);
}

Uri releasePageUrl(String version) => Uri.parse('https://github.com/$updateRepo/releases/tag/v$version');
Uri assetUrl(String version, String name) =>
    Uri.parse('https://github.com/$updateRepo/releases/download/v$version/$name');

/// HTTPS to the GitHub allowlist only, every redirect hop re-checked, no cookies or tokens.
class UpdateHttp {
  UpdateHttp(this.client, {required this.userAgent, this.timeout = const Duration(seconds: 30)});

  final http.Client client;
  final String userAgent;
  final Duration timeout;

  Future<http.StreamedResponse> send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    bool follow = true,
  }) async {
    var u = url;
    for (var hop = 0; ; hop++) {
      checkUpdateUrl(u);
      final req = http.Request(method, u)
        ..followRedirects = false
        ..headers.addAll({'User-Agent': userAgent, ...headers});
      final resp = await client.send(req).timeout(timeout);
      if (!follow || !_redirect(resp.statusCode)) return resp;
      unawaited(resp.stream.drain<void>().catchError((_) {}));
      if (hop == maxRedirects) throw const UpdateError('too_many_redirects');
      final loc = resp.headers['location'];
      if (loc == null || loc.isEmpty) throw const UpdateError('bad_redirect');
      u = u.resolve(loc);
    }
  }

  static bool _redirect(int code) => const {301, 302, 303, 307, 308}.contains(code);

  /// The whole body, refusing anything past [cap] bytes.
  static Future<Uint8List> readCapped(http.StreamedResponse resp, int cap) async {
    final len = resp.contentLength;
    if (len != null && len > cap) throw const UpdateError('too_large');
    final out = BytesBuilder(copy: false);
    await for (final chunk in resp.stream) {
      out.add(chunk);
      if (out.length > cap) throw const UpdateError('too_large');
    }
    return out.takeBytes();
  }
}

/// Small key-value store; SharedPreferences in the app, a map in tests.
abstract class UpdatePrefs {
  Future<Object?> get(String key);
  Future<void> set(String key, Object? value);
}

class MemoryUpdatePrefs implements UpdatePrefs {
  final values = <String, Object?>{};

  @override
  Future<Object?> get(String key) async => values[key];

  @override
  Future<void> set(String key, Object? value) async => value == null ? values.remove(key) : values[key] = value;
}

class UpdateCache {
  int? checkedAt;
  String? etag;
  String? latestVersion;
  String? releaseUrl;
  String? dismissedVersion;
  bool autoCheck = true;

  static const kCheckedAt = 'update.checked_at';
  static const kEtag = 'update.etag';
  static const kLatest = 'update.latest_version';
  static const kRelease = 'update.release_url';
  static const kDismissed = 'update.dismissed_version';
  static const kAuto = 'update.auto_check';

  static Future<UpdateCache> load(UpdatePrefs p) async {
    final c = UpdateCache();
    final at = await p.get(kCheckedAt);
    c.checkedAt = at is int ? at : null;
    c.etag = _str(await p.get(kEtag));
    final latest = _str(await p.get(kLatest));
    c.latestVersion = latest == null ? null : releaseVersion(latest);
    c.releaseUrl = c.latestVersion == null ? null : releasePageUrl(c.latestVersion!).toString();
    c.dismissedVersion = _str(await p.get(kDismissed));
    c.autoCheck = await p.get(kAuto) != false;
    return c;
  }

  Future<void> save(UpdatePrefs p) async {
    await p.set(kCheckedAt, checkedAt);
    await p.set(kEtag, etag);
    await p.set(kLatest, latestVersion);
    await p.set(kRelease, releaseUrl);
    await p.set(kDismissed, dismissedVersion);
    await p.set(kAuto, autoCheck);
  }

  static String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
}

/// The releases/latest lookup with ETag and the rate-limit fallback.
class UpdateChecker {
  UpdateChecker(this.http, {DateTime Function()? now, this.interval = defaultCheckInterval})
    : now = now ?? DateTime.now;

  final UpdateHttp http;
  final DateTime Function() now;
  final Duration interval;

  int get _nowSecs => now().millisecondsSinceEpoch ~/ 1000;

  bool due(UpdateCache c) {
    if (!c.autoCheck) return false;
    final at = c.checkedAt;
    if (at == null) return true;
    final every = interval < minCheckInterval ? minCheckInterval : interval;
    final age = _nowSecs - at;
    return age < 0 || age >= every.inSeconds;
  }

  /// Updates [c] in place; the caller saves it.
  Future<void> check(UpdateCache c) async {
    final api = Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest');
    final etag = c.latestVersion == null ? null : c.etag;
    final resp = await http.send(
      'GET',
      api,
      headers: {'Accept': 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28', 'If-None-Match': ?etag},
    );
    switch (resp.statusCode) {
      case 200:
        final body = await UpdateHttp.readCapped(resp, maxMetaBytes);
        final Object? json;
        try {
          json = jsonDecode(utf8.decode(body));
        } on FormatException {
          throw const UpdateError('bad_release');
        }
        final tag = json is Map ? json['tag_name'] : null;
        _setLatest(c, tag is String ? tag : '');
        c.etag = resp.headers['etag'];
      case 304:
        unawaited(resp.stream.drain<void>().catchError((_) {}));
      case 403 || 429:
        unawaited(resp.stream.drain<void>().catchError((_) {}));
        await _fallback(c);
      default:
        unawaited(resp.stream.drain<void>().catchError((_) {}));
        throw UpdateError('http_${resp.statusCode}');
    }
    c.checkedAt = _nowSecs;
  }

  /// `HEAD github.com/<repo>/releases/latest` answers with a redirect to `.../releases/tag/vX.Y.Z`.
  Future<void> _fallback(UpdateCache c) async {
    final page = Uri.parse('https://github.com/$updateRepo/releases/latest');
    final resp = await http.send('HEAD', page, follow: false);
    unawaited(resp.stream.drain<void>().catchError((_) {}));
    final loc = resp.headers['location'];
    if (!UpdateHttp._redirect(resp.statusCode) || loc == null) throw UpdateError('http_${resp.statusCode}');
    final target = page.resolve(loc);
    checkUpdateUrl(target);
    final prefix = '/$updateRepo/releases/tag/';
    if (target.host != 'github.com' || !target.path.startsWith(prefix)) throw const UpdateError('bad_release');
    _setLatest(c, Uri.decodeComponent(target.path.substring(prefix.length)));
  }

  void _setLatest(UpdateCache c, String tag) {
    final v = releaseVersion(tag);
    if (v == null) throw const UpdateError('bad_release');
    c.latestVersion = v;
    c.releaseUrl = releasePageUrl(v).toString();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// Downloads the release APK and keeps it only when it matches SHA256SUMS.txt.
class ApkDownloader {
  ApkDownloader(this.http, {this.cap = maxApkBytes});

  final UpdateHttp http;
  final int cap;

  Future<File> download(String raw, Directory dir, {void Function(int got, int? total)? progress}) async {
    final version = releaseVersion(raw);
    if (version == null) throw const UpdateError('bad_release');
    final sumsResp = await http.send('GET', assetUrl(version, sumsAsset));
    if (sumsResp.statusCode != 200) {
      unawaited(sumsResp.stream.drain<void>().catchError((_) {}));
      throw UpdateError('http_${sumsResp.statusCode}');
    }
    final sums = await UpdateHttp.readCapped(sumsResp, maxMetaBytes);
    final expected = utf8.encode(expectedSha256(utf8.decode(sums, allowMalformed: true), apkAsset));

    await clear(dir);
    await dir.create(recursive: true);
    final part = File('${dir.path}/$apkAsset.part');
    final done = File('${dir.path}/hrn-mobile-$version.apk');
    try {
      final resp = await http.send('GET', assetUrl(version, apkAsset));
      if (resp.statusCode != 200) {
        unawaited(resp.stream.drain<void>().catchError((_) {}));
        throw UpdateError('http_${resp.statusCode}');
      }
      final total = resp.contentLength;
      if (total != null && total > cap) throw const UpdateError('too_large');
      final digest = _DigestSink();
      final hasher = sha256.startChunkedConversion(digest);
      final out = part.openWrite();
      var got = 0;
      try {
        await for (final chunk in resp.stream) {
          got += chunk.length;
          if (got > cap) throw const UpdateError('too_large');
          hasher.add(chunk);
          out.add(chunk);
          progress?.call(got, total);
        }
      } finally {
        await out.close();
      }
      hasher.close();
      if (!ctEq(utf8.encode(digest.value.toString()), expected)) throw const UpdateError('sha_mismatch');
      return await part.rename(done.path);
    } catch (_) {
      await _delete(part);
      await _delete(done);
      rethrow;
    }
  }

  static Future<void> clear(Directory dir) async {
    if (!await dir.exists()) return;
    await for (final e in dir.list(followLinks: false)) {
      await _delete(e);
    }
  }

  static Future<void> _delete(FileSystemEntity e) async {
    try {
      await e.delete(recursive: true);
    } on FileSystemException {
      // already gone
    }
  }
}
