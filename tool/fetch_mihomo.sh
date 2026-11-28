#!/usr/bin/env bash
# Stages the official mihomo v1.19.34 Android core into jniLibs as libmihomo.so.
#
# Android 10+ refuses to execve() anything in the app's writable data dir (W^X), so the
# core cannot be downloaded at runtime. Shipping it under lib/<abi>/ makes the installer
# extract it into the read-only nativeLibraryDir, which is executable. Every archive and
# extracted binary is pinned by SHA-256; MainActivity re-checks the binary before each run.
set -euo pipefail

VERSION=v1.19.34
BASE="https://github.com/MetaCubeX/mihomo/releases/download/${VERSION}"
OUT="${1:-android/app/src/main/jniLibs}"
CACHE="${MIHOMO_CACHE:-${TMPDIR:-/tmp}/mihomo-${VERSION}}"
mkdir -p "$CACHE"

# abi  asset-arch  archive-sha256  binary-sha256
while read -r abi arch archive_sha binary_sha; do
  [ -n "$abi" ] || continue
  gz="mihomo-android-${arch}-${VERSION}.gz"
  if [ ! -s "$CACHE/$gz" ]; then
    curl -fsSL --retry 3 --retry-delay 2 -o "$CACHE/$gz.part" "$BASE/$gz"
    mv "$CACHE/$gz.part" "$CACHE/$gz"
  fi
  echo "${archive_sha}  $CACHE/$gz" | sha256sum -c -
  mkdir -p "$OUT/$abi"
  gzip -dc "$CACHE/$gz" > "$OUT/$abi/libmihomo.so"
  echo "${binary_sha}  $OUT/$abi/libmihomo.so" | sha256sum -c -
  chmod 0755 "$OUT/$abi/libmihomo.so"
done <<'PINS'
arm64-v8a   arm64-v8  48a71fc6a68e2909587176e0ab7185d8f2fac298fa96ccdacf30ea86ab2359b5  1369bebba2b7a6fe971fe6ece0cb5aa18c81e49c89dd8340f43e5e7583d3da36
armeabi-v7a armv7     a4959825f5af98f5a60c7b6ab0d23e766d647d17795315e3ac57b5b5bed918e7  5047466f174206ef718a505f09652ca8f17c1f126c4a60639dc1208be990c58d
PINS
