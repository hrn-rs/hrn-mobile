import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/update/platform.dart';
import '../../core/update/update.dart';

enum UpdatePhase { idle, checking, downloading, installing }

class UpdateController extends ChangeNotifier {
  UpdateController({
    required this.current,
    required this.prefs,
    required this.checker,
    required this.downloader,
    required this.platform,
  });

  final String current;
  final UpdatePrefs prefs;
  final UpdateChecker checker;
  final ApkDownloader downloader;
  final UpdatePlatform platform;

  UpdateCache cache = UpdateCache();
  UpdatePhase phase = UpdatePhase.idle;
  String? error;
  String? info;
  double? progress;
  DateTime? _lastAttempt;
  bool _disposed = false;

  String? get latest => cache.latestVersion;
  bool get available => latest != null && isNewer(current, latest!);
  bool get showBanner => available && cache.dismissedVersion != latest;
  bool get busy => phase != UpdatePhase.idle;
  DateTime? get checkedAt =>
      cache.checkedAt == null ? null : DateTime.fromMillisecondsSinceEpoch(cache.checkedAt! * 1000);

  Future<void> load() async {
    cache = await UpdateCache.load(prefs);
    if (platform.canInstall) {
      try {
        await ApkDownloader.clear(await platform.updateDir());
      } catch (_) {
        // no cache dir yet
      }
    }
    _notify();
  }

  /// Background check: at most once per interval, and once an hour after a failure.
  Future<void> maybeCheck() async {
    if (busy || !checker.due(cache)) return;
    final last = _lastAttempt;
    if (last != null && checker.now().difference(last) < const Duration(hours: 1)) return;
    await _check(quiet: true);
  }

  Future<void> checkNow() => _check(quiet: false);

  Future<void> _check({required bool quiet}) async {
    if (busy) return;
    phase = UpdatePhase.checking;
    error = null;
    info = null;
    _lastAttempt = checker.now();
    _notify();
    try {
      await checker.check(cache);
      await cache.save(prefs);
      if (!quiet && !available) info = 'hrn-mobile $current is the latest version.';
    } catch (e) {
      if (!quiet) error = describe(e);
    } finally {
      phase = UpdatePhase.idle;
      _notify();
    }
  }

  Future<void> setAutoCheck(bool on) async {
    cache.autoCheck = on;
    _notify();
    await cache.save(prefs);
    if (on) unawaited(maybeCheck());
  }

  Future<void> dismiss() async {
    cache.dismissedVersion = latest;
    _notify();
    await cache.save(prefs);
  }

  Future<void> openRelease() async {
    final v = latest;
    try {
      await platform.openUrl(v == null ? Uri.parse('https://github.com/$updateRepo/releases') : releasePageUrl(v));
    } catch (e) {
      error = describe(e);
      _notify();
    }
  }

  /// Android: download, verify against SHA256SUMS.txt, hand to the system installer. iOS: the release page.
  Future<void> update() async {
    final v = latest;
    if (v == null || !available || busy) return;
    if (!platform.canInstall) return openRelease();
    phase = UpdatePhase.downloading;
    error = null;
    info = null;
    progress = 0;
    _notify();
    try {
      final dir = await platform.updateDir();
      final apk = await downloader.download(
        v,
        dir,
        progress: (got, total) {
          final p = total == null || total == 0 ? null : got / total;
          if (p != progress) {
            progress = p;
            _notify();
          }
        },
      );
      phase = UpdatePhase.installing;
      progress = null;
      _notify();
      switch (await platform.install(apk)) {
        case InstallResult.started:
          info = 'Follow the Android installer. If it says the app was not installed, see the release page.';
        case InstallResult.needsPermission:
          error = 'Allow hrn to install apps in the screen that opened, then tap Update again.';
        case InstallResult.signatureMismatch:
          await ApkDownloader.clear(dir);
          error = signatureMessage;
        case InstallResult.invalidPackage:
          await ApkDownloader.clear(dir);
          error = 'The downloaded file is not an hrn app package. Nothing was installed.';
        case InstallResult.failed:
          error = 'Android could not open the installer. Get the APK from the release page.';
      }
    } catch (e) {
      error = describe(e);
    } finally {
      phase = UpdatePhase.idle;
      progress = null;
      _notify();
    }
  }

  static const signatureMessage =
      'This release is signed with a different key than the installed app, so Android will refuse it. '
      'Install it from the release page after uninstalling this app (paired computers will need pairing again).';

  static String describe(Object e) {
    if (e is! UpdateError) {
      return e is TimeoutException ? 'GitHub did not answer in time.' : 'Could not reach GitHub.';
    }
    return switch (e.code) {
      'sha_mismatch' => 'The download did not match SHA256SUMS.txt and was deleted. Nothing was installed.',
      'sums_missing' => 'The release has no checksum for $apkAsset. Nothing was installed.',
      'sums_invalid' => 'The release checksum file is malformed. Nothing was installed.',
      'too_large' => 'The download is larger than allowed and was dropped.',
      'too_many_redirects' => 'GitHub redirected too many times.',
      'not_https' ||
      'host_not_allowed' ||
      'bad_url' ||
      'bad_redirect' => 'GitHub redirected to an address hrn does not trust.',
      'bad_release' => 'GitHub returned a release hrn could not read.',
      'http_403' || 'http_429' => 'GitHub rate limit reached. Try again later.',
      _ => 'Update check failed (${e.code}).',
    };
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
