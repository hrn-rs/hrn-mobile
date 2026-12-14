#!/usr/bin/env bash
# Builds libhrn_e2ee.so for the APK ABIs into android/app/src/main/jniLibs and checks the size budget.
# Needs cargo-ndk, ANDROID_NDK_HOME and the pinned nightly with rust-src.
set -euo pipefail
cd "$(dirname "$0")"

toolchain="${HRN_E2EE_NIGHTLY:-nightly-2026-12-13}"
out=../../android/app/src/main/jniLibs
max_bytes=307200

# std's panic hook links a DWARF symbolizer (~170 KB per ABI); immediate-abort drops it.
# RUSTFLAGS replaces any target rustflags, so the 16 KB page alignment is set here too.
export RUSTFLAGS="-Zunstable-options -Cpanic=immediate-abort -Clink-arg=-Wl,-z,max-page-size=16384"
cargo +"$toolchain" ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -o "$out" \
  build --release --locked -Z build-std=std,panic_abort

status=0
for abi in arm64-v8a armeabi-v7a x86_64; do
  size=$(wc -c < "$out/$abi/libhrn_e2ee.so")
  line="$abi libhrn_e2ee.so: $size bytes ($(( (size + 1023) / 1024 )) KB, budget 300 KB)"
  echo "$line"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "- $line" >> "$GITHUB_STEP_SUMMARY"; fi
  if [ "$size" -gt "$max_bytes" ]; then
    echo "::error::$abi libhrn_e2ee.so is over 300 KB"
    status=1
  fi
done
exit $status
