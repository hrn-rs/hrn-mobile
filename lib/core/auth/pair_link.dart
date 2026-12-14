import 'dart:typed_data';

import '../e2ee/session.dart';
import '../transport/routes.dart';

/// A host to pair with and, when known, the one-time code.
class PairTarget {
  const PairTarget(this.base, [this.code, this.fingerprint]) : pairSecret = null, route = null;

  /// pq-e2ee-v1 pair link (spec 3.5): the page is the bootstrap route, the fragment holds the secret.
  const PairTarget.e2ee(this.base, Uint8List this.pairSecret, HostRoute this.route) : code = null, fingerprint = null;

  final String base;
  final String? code;
  final String? fingerprint;
  final Uint8List? pairSecret;
  final HostRoute? route;

  bool get isE2ee => pairSecret != null;

  @override
  bool operator ==(Object other) =>
      other is PairTarget &&
      other.base == base &&
      other.code == code &&
      other.fingerprint == fingerprint &&
      other.route == route &&
      _sameBytes(other.pairSecret, pairSecret);

  @override
  int get hashCode =>
      Object.hash(base, code, fingerprint, route, pairSecret == null ? null : Object.hashAll(pairSecret!));

  @override
  String toString() => isE2ee ? 'PairTarget.e2ee($base, $route)' : 'PairTarget($base, $code, $fingerprint)';
}

bool _sameBytes(Uint8List? a, Uint8List? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Accepts the pq-e2ee-v1 pair link (`https://relay/h/<hid>/#<23 chars>`, `http://192.168.1.20:48787/#<23>`),
/// the legacy pairing QR (`http://host:port/#pair=CODE`), the deep link
/// (`hrn://pair?u=<base>&c=<code>&fp=<host key>`) or a typed address (`100.64.0.2:8787`).
PairTarget? parsePairLink(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  if (text.toLowerCase().startsWith('hrn://')) return _parseDeepLink(text);
  final withScheme = text.contains('://') ? text : 'http://$text';
  final hashAt = withScheme.indexOf('#');
  final beforeHash = hashAt >= 0 ? withScheme.substring(0, hashAt) : withScheme;
  final fragment = hashAt >= 0 ? withScheme.substring(hashAt + 1) : '';
  final secret = decodePairFragment(fragment);
  if (secret != null) {
    final page = Uri.tryParse(beforeHash);
    final route = page == null ? null : bootstrapRoute(page);
    if (route == null) return null;
    final base = _normalizeBase(beforeHash);
    if (base == null) return null;
    return PairTarget.e2ee(base, secret, route);
  }
  final base = _normalizeBase(beforeHash);
  if (base == null) return null;
  String? code;
  for (final part in fragment.split('&')) {
    if (part.startsWith('pair=')) {
      final v = _decode(part.substring(5));
      if (v.trim().isNotEmpty) code = v.trim();
      break;
    }
  }
  return PairTarget(base, code);
}

/// A pairing link that arrived from outside the app (another app, a web page).
/// The legacy deep link with a bearer code is refused: opening it would redeem a code nobody typed.
PairTarget? parseExternalPairLink(Uri uri) {
  final t = parsePairLink(uri.toString());
  if (t == null || t.code != null) return null;
  return t;
}

PairTarget? _parseDeepLink(String text) {
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.toLowerCase() != 'pair') return null;
  final params = <String, String>{};
  for (final part in uri.query.split('&')) {
    final eq = part.indexOf('=');
    if (eq <= 0) continue;
    params[part.substring(0, eq)] = _decode(part.substring(eq + 1));
  }
  final u = params['u'];
  final base = u == null ? null : _normalizeBase(u);
  if (base == null) return null;
  String? nonBlank(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();
  return PairTarget(base, nonBlank(params['c']), nonBlank(params['fp']));
}

String? _normalizeBase(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  final port = uri.hasPort ? ':${uri.port}' : '';
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return '$scheme://$host$port$path';
}

String _decode(String s) {
  try {
    return Uri.decodeQueryComponent(s);
  } catch (_) {
    return s;
  }
}
