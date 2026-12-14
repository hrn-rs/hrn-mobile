import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'update.dart';

enum InstallResult { started, needsPermission, signatureMismatch, invalidPackage, failed }

/// What the updater needs from the OS.
abstract class UpdatePlatform {
  bool get canInstall;
  Future<Directory> updateDir();
  Future<InstallResult> install(File apk);
  Future<void> openUrl(Uri url);
}

class SharedUpdatePrefs implements UpdatePrefs {
  final _prefs = SharedPreferencesAsync();

  @override
  Future<Object?> get(String key) async => switch (key) {
    UpdateCache.kCheckedAt => await _prefs.getInt(key),
    UpdateCache.kAuto => await _prefs.getBool(key),
    _ => await _prefs.getString(key),
  };

  @override
  Future<void> set(String key, Object? value) => switch (value) {
    null => _prefs.remove(key),
    int v => _prefs.setInt(key, v),
    bool v => _prefs.setBool(key, v),
    _ => _prefs.setString(key, value.toString()),
  };
}

class DeviceUpdatePlatform implements UpdatePlatform {
  static const _channel = MethodChannel('rs.hrn.mobile/update');

  @override
  bool get canInstall => Platform.isAndroid;

  /// `<cacheDir>/updates`, the only folder the FileProvider shares.
  @override
  Future<Directory> updateDir() async {
    final path = await _channel.invokeMethod<String>('updateDir');
    if (path == null) throw const UpdateError('no_cache_dir');
    return Directory(path);
  }

  @override
  Future<InstallResult> install(File apk) async {
    final r = await _channel.invokeMethod<String>('install', {'path': apk.path});
    return switch (r) {
      'started' => InstallResult.started,
      'needs_permission' => InstallResult.needsPermission,
      'signature_mismatch' => InstallResult.signatureMismatch,
      'invalid_package' => InstallResult.invalidPackage,
      _ => InstallResult.failed,
    };
  }

  @override
  Future<void> openUrl(Uri url) async {
    checkUpdateUrl(url);
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }
}
