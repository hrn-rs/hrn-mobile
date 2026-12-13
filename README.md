# hrn-mobile

Android app for [hrn](https://github.com/hrn-rs/hrn) remote: a thin WebView shell around the phone client that the hrn daemon serves itself. The UI ships with hrn, so the app rarely needs an update.

## Use

1. On the computer: hrn-desk, Settings, Remote. Turn the phone listener on and press **Pair a phone**.
2. On the phone: open hrn remote and tap **Scan pairing QR**. You can also open the `hrn://pair?...` link, or type the host address (`100.64.0.2:8787`) and enter the code on the page.

The app remembers the host. Pairing gives this phone its own device token, which you can revoke from hrn-desk at any time.

## Notes

- The pairing code travels in the URL fragment (`#pair=`), so it never reaches proxy or access logs.
- Navigation stays on the paired host. Links to other sites open in the browser.
- Cleartext HTTP is allowed because Tailscale and LAN hosts usually have no TLS certificate. The token lives in the WebView's private storage, inside the app sandbox.
- QR scanning uses ZXing (no Google Play services).

## Build

JDK 21 and the Android SDK (platform 36):

```
./gradlew testReleaseUnitTest assembleRelease
```

The APK is at `app/build/outputs/apk/release/app-release.apk`. It is debug-signed unless `HRN_MOBILE_KEYSTORE` (with `HRN_MOBILE_KEYSTORE_PASSWORD`, `HRN_MOBILE_KEY_ALIAS` and `HRN_MOBILE_KEY_PASSWORD`) points at a release keystore. CI reads these from the `HRN_MOBILE_KEYSTORE_B64` secret and the matching password secrets. Pushing a `v*` tag attaches `hrn-mobile.apk` to a GitHub release.

## License

MIT
