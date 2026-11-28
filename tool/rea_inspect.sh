#!/usr/bin/env bash
# REA-backed static inspection of the reference ChaiChaiEmbyTV APK.
# Usage: tool/rea_inspect.sh class <fqcn> | method <fqcn> <name> [overload] | resources
# Output: docs/parity/rea/<kind>-<name>.json (Evidence JSON from REA).
set -euo pipefail
REA_DIR=${REA_DIR:-/root/work/rea}
APK=${CHAICHAI_REF_APK:-/root/Downloads/ChaiChaiEmbyTV-0.3.2-alpha5-arm64-v8a.apk}
OUT=${OUT:-$(cd "$(dirname "$0")/.." && pwd)/docs/parity/rea}
export PATH=/root/.local/node24/bin:$PATH
export REA_JADX_MCP_JAR=${REA_JADX_MCP_JAR:-/root/.local/rea-tools/jadx-headless-mcp-0.7.1-all.jar}
export REA_JADX_HEAP_MIB=${REA_JADX_HEAP_MIB:-3072}
mkdir -p "$OUT"
rea() { node "$REA_DIR/scripts/rea.mjs" "$@"; }
case "$1" in
  class)    rea inspect-android-class "$APK" "$2" --format json > "$OUT/class-${2##*.}.json" ;;
  method)   rea inspect-android-method "$APK" "$2" "$3" ${4:+--overload-index "$4"} --format json > "$OUT/method-${2##*.}-$3.json" ;;
  resources) rea decode-android-resources "$APK" --locale zh-rCN --format json > "$OUT/resources-zh.json" ;;
  *) echo "unknown: $1" >&2; exit 2 ;;
esac
