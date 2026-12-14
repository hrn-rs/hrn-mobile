import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/e2ee/ffi.dart';

void main() {
  test('HRN_E2EE_LIB is ignored unless the build allows it', () {
    const env = {'HRN_E2EE_LIB': '/tmp/evil.so'};
    expect(libraryOverride(env, allowed: false), isNull);
    expect(libraryOverride(env, allowed: true), '/tmp/evil.so');
    expect(libraryOverride(const {'HRN_E2EE_LIB': ''}, allowed: true), isNull);
    expect(libraryOverride(const {}, allowed: true), isNull);
  });

  test('test runs are debug builds, so the override stays available to them', () {
    expect(libraryOverride(const {'HRN_E2EE_LIB': 'x'}), 'x');
  });
}
