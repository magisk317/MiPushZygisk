#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT HUP INT TERM

MODULE_DIR="$TMP_DIR/module"
CONFIG_DIR="$TMP_DIR/config"
STOCK_DIR="$TMP_DIR/stock/product/app/split-XiaomiServiceFrameworkCN"
mkdir -p "$MODULE_DIR/defaults" "$CONFIG_DIR" "$STOCK_DIR" \
  "$TMP_DIR/modules/meta-overlayfs"
printf 'id=meta-overlayfs\nmetamodule=true\n' \
  > "$TMP_DIR/modules/meta-overlayfs/module.prop"
sed \
  -e "s#/data/adb/mipush_zygisk#$CONFIG_DIR#g" \
  -e "s#/data/adb/metamodule#$TMP_DIR/metamodule#g" \
  -e "s#/data/adb/modules#$TMP_DIR/modules#g" \
  -e "s#/data/adb/modules_update#$TMP_DIR/modules_update#g" \
  "$ROOT/magisk/mipushcut_guard.sh" > "$MODULE_DIR/mipushcut_guard.sh"
printf 'profile=miui14\nobserve=false\n' > "$MODULE_DIR/defaults/app.conf"
printf '# MiPush Zygisk device spoof config\n' > "$MODULE_DIR/defaults/device.conf"
printf 'stock-xmsf\n' > "$STOCK_DIR/base.apk"
printf 'both\n' > "$CONFIG_DIR/install_mode"

# Run the production customize path in an isolated fixture. The APatch
# environment and branch stay real; only Android paths are redirected.
CUSTOMIZE="$TMP_DIR/customize.sh"
sed \
  -e "s#^CONFIG_DIR=.*#CONFIG_DIR=$CONFIG_DIR#" \
  -e "s#^CONFIG_FILE=.*#CONFIG_FILE=\$CONFIG_DIR/app.conf#" \
  -e "s#^DEVICE_CONFIG_FILE=.*#DEVICE_CONFIG_FILE=\$CONFIG_DIR/device.conf#" \
  -e "s#^MIPUSHCUT_TARGET=.*#MIPUSHCUT_TARGET=$STOCK_DIR#" \
  -e "s#/data/adb/metamodule#$TMP_DIR/metamodule#g" \
  -e "s#/data/adb/modules#$TMP_DIR/modules#g" \
  -e "s#/data/adb/modules_update#$TMP_DIR/modules_update#g" \
  "$ROOT/magisk/customize.sh" > "$CUSTOMIZE"
{
  printf '%s\n' 'ui_print() { :; }' \
    'abort() { printf "ABORT: %s\n" "$1" >&2; exit 1; }'
  cat "$CUSTOMIZE"
  printf '%s\n' 'printf "REPLACE=%s MODE=%s\n" "$REPLACE" "$MODE"'
} > "$TMP_DIR/run-customize.sh"

output=$(APATCH=true KSU=false MODPATH="$MODULE_DIR" sh "$TMP_DIR/run-customize.sh")
printf '%s\n' "$output" | grep -F -x 'REPLACE=/system/product/app/split-XiaomiServiceFrameworkCN MODE=both' >/dev/null
[ "$(cat "$CONFIG_DIR/mipushcut.state")" = enabled ]
grep -F -x 'spoof=on' "$CONFIG_DIR/app.conf" >/dev/null

mv "$TMP_DIR/modules/meta-overlayfs/module.prop" "$TMP_DIR/module.prop.inactive"
if output=$(APATCH=true KSU=false MODPATH="$MODULE_DIR" sh "$TMP_DIR/run-customize.sh" 2>&1); then
  echo 'APatch MiPushCut unexpectedly proceeded without a metamodule' >&2
  exit 1
fi
printf '%s\n' "$output" | grep -F 'active APatch metamodule' >/dev/null

echo 'APatch customize path passed'
