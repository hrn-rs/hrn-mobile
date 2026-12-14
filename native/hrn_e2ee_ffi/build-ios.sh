#!/usr/bin/env bash
# Builds ios/HrnE2ee/HrnE2ee.xcframework: a device slice and a fat simulator slice.
# Runner links it through ios/HrnE2ee/HrnE2ee.xcconfig, so run this before any iOS build.
set -euo pipefail
cd "$(dirname "$0")"

export IPHONEOS_DEPLOYMENT_TARGET=15.0
for t in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
  cargo build --release --locked --target "$t"
done

mkdir -p target/ios-sim
lipo -create \
  target/aarch64-apple-ios-sim/release/libhrn_e2ee.a \
  target/x86_64-apple-ios/release/libhrn_e2ee.a \
  -output target/ios-sim/libhrn_e2ee.a

out=../../ios/HrnE2ee/HrnE2ee.xcframework
rm -rf "$out"
xcodebuild -create-xcframework \
  -library target/aarch64-apple-ios/release/libhrn_e2ee.a -headers include \
  -library target/ios-sim/libhrn_e2ee.a -headers include \
  -output "$out"
ls "$out"
