import 'dart:convert';

enum RouteKind {
  lan,
  tailscale,
  relay;

  static RouteKind? parse(Object? s) => values.asNameMap()[s];

  /// "via home Wi-Fi" and friends (spec 11).
  String get via => switch (this) {
    lan => 'via home Wi-Fi',
    tailscale => 'via Tailscale',
    relay => 'via relay',
  };
}

class HostRoute {
  const HostRoute(this.kind, this.url);

  final RouteKind kind;
  final Uri url;

  Map<String, dynamic> toJson() => {'k': kind.name, 'url': url.toString()};

  static HostRoute? fromJson(Object? j) {
    if (j is! Map) return null;
    final k = RouteKind.parse(j['k']);
    final u = j['url'] is String ? Uri.tryParse(j['url'] as String) : null;
    if (k == null || u == null || (u.scheme != 'ws' && u.scheme != 'wss') || u.host.isEmpty) return null;
    return HostRoute(k, u);
  }

  @override
  bool operator ==(Object other) => other is HostRoute && other.kind == kind && other.url == url;

  @override
  int get hashCode => Object.hash(kind, url);

  @override
  String toString() => '${kind.name} $url';
}

/// The ROUTES record (spec 7.1): `{"v":1,"routes":[{"k":"lan","url":"ws://.../ws/c"}, ...]}`.
class RouteBook {
  const RouteBook(this.routes);

  final List<HostRoute> routes;

  static RouteBook parse(Object? j) {
    if (j is String) {
      try {
        j = jsonDecode(j);
      } on FormatException {
        return const RouteBook([]);
      }
    }
    if (j is! Map || j['v'] != 1 || j['routes'] is! List) return const RouteBook([]);
    return RouteBook([for (final r in j['routes'] as List) ?HostRoute.fromJson(r)]);
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'routes': [for (final r in routes) r.toJson()],
  };

  /// Race order: [last winner, tailscale, lan, relay], each url once. The last winner goes first even
  /// when the book lacks it: the host lists its own view of its addresses, the phone knows what worked.
  List<HostRoute> raceOrder({HostRoute? lastWinner}) {
    final out = <HostRoute>[];
    void add(HostRoute r) {
      if (!out.any((x) => x.url == r.url)) out.add(r);
    }

    if (lastWinner != null) add(lastWinner);
    for (final k in const [RouteKind.tailscale, RouteKind.lan, RouteKind.relay]) {
      routes.where((r) => r.kind == k).forEach(add);
    }
    return out;
  }
}

/// The bootstrap route of a pair link: `https://relay/h/<hid>/` -> `wss://relay/h/<hid>/ws/c`,
/// `http://192.168.1.20:48787/` -> `ws://192.168.1.20:48787/ws/c`.
HostRoute? bootstrapRoute(Uri page) {
  final scheme = switch (page.scheme) {
    'https' => 'wss',
    'http' => 'ws',
    _ => null,
  };
  if (scheme == null || page.host.isEmpty) return null;
  var path = page.path;
  if (!path.endsWith('/')) path = '$path/';
  final segs = page.pathSegments.where((s) => s.isNotEmpty).toList();
  final kind = segs.length >= 2 && segs[0] == 'h'
      ? RouteKind.relay
      : _isTailscale(page.host)
      ? RouteKind.tailscale
      : RouteKind.lan;
  return HostRoute(
    kind,
    Uri(scheme: scheme, host: page.host, port: page.hasPort ? page.port : null, path: '${path}ws/c'),
  );
}

bool _isTailscale(String host) {
  if (host.endsWith('.ts.net')) return true;
  final p = host.split('.').map(int.tryParse).toList();
  return p.length == 4 && p[0] == 100 && p[1] != null && p[1]! >= 64 && p[1]! < 128;
}
