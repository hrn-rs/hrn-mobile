import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/auth/host_store.dart';
import 'package:hrn_mobile/core/api/models.dart';
import 'package:hrn_mobile/core/auth/pair_link.dart';

void main() {
  test('pairing QR url keeps the code from the fragment', () {
    expect(
      parsePairLink('http://100.64.0.2:8787/#pair=AbC-123_x'),
      const PairTarget('http://100.64.0.2:8787', 'AbC-123_x'),
    );
  });

  test('deep link with url-encoded base, code and host key', () {
    expect(
      parsePairLink('hrn://pair?u=http%3A%2F%2F10.0.2.2%3A50123&c=XYZ&fp=SHA256%3Aab12'),
      const PairTarget('http://10.0.2.2:50123', 'XYZ', 'SHA256:ab12'),
    );
  });

  test('typed address gets http and no code', () {
    expect(parsePairLink('  100.64.0.2:8787  '), const PairTarget('http://100.64.0.2:8787'));
    expect(parsePairLink('https://box.tailnet.ts.net/'), const PairTarget('https://box.tailnet.ts.net'));
  });

  test('ipv6 host keeps its brackets', () {
    expect(parsePairLink('http://[fd7a:115c::1]:8787/#pair=c')!.base, 'http://[fd7a:115c::1]:8787');
  });

  test('junk and other schemes are rejected', () {
    expect(parsePairLink(''), isNull);
    expect(parsePairLink('ftp://x/#pair=c'), isNull);
    expect(parsePairLink('hrn://open?u=http://h'), isNull);
    expect(parsePairLink('hrn://pair?c=only-code'), isNull);
  });

  test('external deep links never carry a bearer code', () {
    expect(parseExternalPairLink(Uri.parse('hrn://pair?u=http%3A%2F%2F10.0.2.2%3A50123&c=XYZ')), isNull);
    expect(parseExternalPairLink(Uri.parse('hrn://pair?u=http%3A%2F%2Fh%3A1&c=XYZ&fp=SHA256%3Aab')), isNull);
    expect(
      parseExternalPairLink(Uri.parse('hrn://pair?u=http%3A%2F%2F10.0.2.2%3A50123')),
      const PairTarget('http://10.0.2.2:50123'),
    );
    expect(parseExternalPairLink(Uri.parse('hrn://open?u=http%3A%2F%2Fh')), isNull);
  });

  test('blank code in the fragment counts as no code', () {
    expect(parsePairLink('http://h:1/#pair=')!.code, isNull);
  });

  test('host store keeps several hosts and the active one', () async {
    final mem = MemorySecretStore();
    final store = HostStore(mem);
    await store.upsert(PairedHost(base: 'http://a:1', token: 't1', name: 'a', role: Role.control));
    await store.upsert(PairedHost(base: 'http://b:1', token: 't2', name: 'b', role: Role.view));
    final again = HostStore(mem);
    await again.load();
    expect(again.hosts.map((h) => h.name), ['a', 'b']);
    expect(again.active!.name, 'b');
    expect(again.active!.role, Role.view);
    await again.remove('http://b:1');
    expect(again.active!.name, 'a');
  });
}
