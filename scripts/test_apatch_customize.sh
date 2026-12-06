#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT HUP INT TERM

MODULE_DIR="$TMP_DIR/module"
CONFIG_DIR="$TMP_DIR/config"
STOCK_DIR="$TMP_DIR/stock/product/app/split-XiaomiServiceFrameworkCN"
MOUNT_DIR="$TMP_DIR/ap"
mkdir -p "$MODULE_DIR/defaults" "$CONFIG_DIR" "$STOCK_DIR" "$MOUNT_DIR" \
  "$TMP_DIR/modules/meta-overlayfs"
printf 'id=meta-overlayfs\nmetamodule=true\n' \
  > "$TMP_DIR/modules/meta-overlayfs/module.prop"
sed \
  -e "s#/data/adb/mipush_zygisk#$CONFIG_DIR#g" \
  -e "s#/data/adb/metamodule#$TMP_DIR/metamodule#g" \
  -e "s#/data/adb/modules#$TMP_DIR/modules#g" \
  -e "s#/data/adb/modules_update#$TMP_DIR/modules_update#g" \
  -e "s#/data/adb/ap/folk_mount_mode#$MOUNT_DIR/folk_mount_mode#g" \
  "$ROOT/magisk/mipushcut_guard.sh" > "$MODULE_DIR/mipushcut_guard.sh"
printf 'profile=miui14\nobserve=false\n' > "$MODULE_DIR/defaults/app.conf"
printf '# MiPush Zygisk device spoof config\n' > "$MODULE_DIR/defaults/device.conf"
printf 'stock-xmsf\n' > "$STOCK_DIR/base.apk"
printf 'both\n' > "$CONFIG_DIR/install_mode"

CUSTOMIZE="$TMP_DIR/customize.sh"
sed \
  -e "s#^CONFIG_DIR=.*#CONFIG_DIR=$CONFIG_DIR#" \
  -e "s#^CONFIG_FILE=.*#CONFIG_FILE=\$CONFIG_DIR/app.conf#" \
  -e "s#^DEVICE_CONFIG_FILE=.*#DEVICE_CONFIG_FILE=\$CONFIG_DIR/device.conf#" \
  -e "s#^MIPUSHCUT_TARGET=.*#MIPUSHCUT_TARGET=$STOCK_DIR#" \
  -e "s#/data/adb/metamodule#$TMP_DIR/metamodule#g" \
  -e "s#/data/adb/modules#$TMP_DIR/modules#g" \
  -e "s#/data/adb/modules_update#$TMP_DIR/modules_update#g" \
  -e "s#/data/adb/ap/folk_mount_mode#$MOUNT_DIR/folk_mount_mode#g" \
  "$ROOT/magisk/customize.sh" > "$CUSTOMIZE"
{
  printf '%s\n' 'ui_print() { :; }' \
    'abort() { printf "ABORT: %s\n" "$1" >&2; exit 1; }'
  cat "$CUSTOMIZE"
  printf '%s\n' 'printf "REPLACE=%s MODE=%s\n" "$REPLACE" "$MODE"'
} > "$TMP_DIR/run-customize.sh"

run_case() {
  mode=$1
  expected=$2
  printf '%s\n' "$mode" > "$MOUNT_DIR/folk_mount_mode"
  rm -f "$TMP_DIR/modules/meta-overlayfs/module.prop"
  rm -f "$CONFIG_DIR/mipushcut.state" "$CONFIG_DIR/app.conf"
  printf 'both\n' > "$CONFIG_DIR/install_mode"
  if output=$(APATCH=true KSU=false MODPATH="$MODULE_DIR" sh "$TMP_DIR/run-customize.sh" 2>&1); then
    actual=success
  else
    actual=failure
  fi
  [ "$actual" = "$expected" ] || {
    printf '%s\n' "$output" >&2
    echo "unexpected FolkPatch mode result: $mode -> $actual (expected $expected)" >&2
    exit 1
  }
  if [ "$expected" = success ]; then
    printf '%s\n' "$output" | grep -F -x 'REPLACE=/system/product/app/split-XiaomiServiceFrameworkCN MODE=both' >/dev/null
  else
    printf '%s\n' "$output" | grep -F 'active APatch/FolkPatch mount backend' >/dev/null
  fi
}

run_case builtin success
run_case auto success
run_case off failure
run_case metamodule failure
rm -f "$MOUNT_DIR/folk_mount_mode"

# A normal APatch installation without FolkPatch's mount-mode contract still
# requires a real metamodule.
if output=$(APATCH=true KSU=false MODPATH="$MODULE_DIR" sh "$TMP_DIR/run-customize.sh" 2>&1); then
  echo 'plain APatch MiPushCut unexpectedly proceeded without a backend' >&2
  exit 1
fi
printf '%s\n' "$output" | grep -F 'active APatch/FolkPatch mount backend' >/dev/null

# The original APatch metamodule path remains supported.
printf 'id=meta-overlayfs\nmetamodule=true\n' > "$TMP_DIR/modules/meta-overlayfs/module.prop"
if ! APATCH=true KSU=false MODPATH="$MODULE_DIR" sh "$TMP_DIR/run-customize.sh" >/dev/null 2>&1; then
  echo 'APatch metamodule backend unexpectedly failed' >&2
  exit 1
fi

echo 'APatch customize path passed'
