# hrn-mobile

Phone client for [hrn](https://github.com/hrn-rs/hrn) remote: watch your agents, approve tool calls, queue and steer prompts from Android or iPhone.

From 0.2.0 this is a native Flutter app. Earlier versions were a Kotlin WebView shell around the PWA the daemon serves; that code is in the history up to fafb99e. The app now talks to the daemon's phone listener (`/api/*`) directly. It renders with Impeller (Vulkan or OpenGL ES on Android, Metal on iOS) and uses no WebView.

## Download

- Android: `hrn-mobile.apk` from the [latest release](https://github.com/hrn-rs/hrn-mobile/releases/latest).
- iPhone: `hrn-mobile-unsigned.ipa` from the same release, for sideloading with SideStore or AltStore. If you do not sideload, scan the pairing QR in Safari and add the web client to the Home Screen.

## Use

1. On the computer: hrn-desk, Settings, Remote. Turn the phone listener on and press **Pair a phone**.
2. On the phone: open hrn and tap **Scan pairing QR**. You can also open the `hrn://pair?...` link, or paste the pairing link or host address and enter the code.

Each pairing gives this phone its own device token, kept in the Android Keystore or the iOS Keychain. You can revoke it from hrn-desk at any time. The app can remember several hosts.

## What it shows

- Tabs of every workspace, with live status: working, idle, needs approval.
- The transcript of a structured tab: your prompts, reasoning, tool calls with their output, diffs and the agent's answer, streamed live and resumed after a reconnect.
- An approval card (Allow once, Always, Deny), the prompt queue (Steer now, Cancel) and Stop.

Light and dark follow the system and use the same tokens as hrn-desk.

## Notes

- The pairing code travels in the URL fragment (`#pair=`), so it never reaches proxy or access logs.
- Cleartext HTTP is allowed because Tailscale and LAN hosts usually have no TLS certificate.
- QR scanning uses `mobile_scanner` (CameraX and ML Kit on Android, AVFoundation on iOS).

## Build

Flutter 3.50 (stable), JDK 21 and the Android SDK:

```
flutter test
flutter build apk --release
flutter build ios --release --no-codesign
```

The APK is debug-signed unless `HRN_MOBILE_KEYSTORE` (with `HRN_MOBILE_KEYSTORE_PASSWORD`, `HRN_MOBILE_KEY_ALIAS` and `HRN_MOBILE_KEY_PASSWORD`) points at a release keystore. CI reads these from the `HRN_MOBILE_KEYSTORE_B64` secret and the matching password secrets. Pushing a `v*` tag attaches `hrn-mobile.apk` and `hrn-mobile-unsigned.ipa` to a GitHub release.

Layout: `lib/core` (API client, resumable SSE, auth, theme tokens), `lib/features` (pair, fleet, transcript, controls).

## License

MIT. Cascadia Mono is bundled under the SIL Open Font License (`assets/fonts/OFL.txt`).
