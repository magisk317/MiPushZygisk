# KernelSU and APatch source this file after extracting the module. Both expose
# the standard module REPLACE contract, but only KernelSU and APatch have
# platform-specific metamodule requirements. Magisk uses the dedicated
# installer loaded by update-binary.

CONFIG_DIR=/data/adb/mipush_zygisk
CONFIG_FILE=$CONFIG_DIR/app.conf
DEVICE_CONFIG_FILE=$CONFIG_DIR/device.conf
DEFAULT_CONFIG=$MODPATH/defaults/app.conf
DEFAULT_DEVICE_CONFIG=$MODPATH/defaults/device.conf
MIPUSHCUT_TARGET=/product/app/split-XiaomiServiceFrameworkCN
MIPUSHCUT_REPLACE_TARGET=/system/product/app/split-XiaomiServiceFrameworkCN
MIPUSHCUT_STATE_FILE=$CONFIG_DIR/mipushcut.state
PREVIOUS_MIPUSHCUT_REPLACE=false
REPLACE=''
MIPUSHCUT_HELPER_TEMP=''

mipushcut_load_guard() {
  if [ -r "${TMPDIR:-}/mipushcut_guard.sh" ]; then
    . "$TMPDIR/mipushcut_guard.sh"
    return 0
  fi
  if [ -r "${MODPATH:-}/mipushcut_guard.sh" ]; then
    . "$MODPATH/mipushcut_guard.sh"
    return 0
  fi
  [ -n "${ZIPFILE:-}" ] || return 1
  MIPUSHCUT_HELPER_TEMP="${TMPDIR:-/data/local/tmp}/mipushcut_guard.$$"
  mkdir -p "${MIPUSHCUT_HELPER_TEMP%/*}" 2>/dev/null || return 1
  if ! unzip -p "$ZIPFILE" mipushcut_guard.sh > "$MIPUSHCUT_HELPER_TEMP" 2>/dev/null; then
    MIPUSHCUT_HELPER_TEMP=''
    return 1
  fi
  . "$MIPUSHCUT_HELPER_TEMP"
}

if mipushcut_load_guard; then
  :
else
  mipushcut_should_enable_with_state() { return 1; }
  mipushcut_save_state() { return 1; }
  mipushcut_has_kernelsu_metamodule() { return 1; }
  mipushcut_has_apatch_metamodule() { return 1; }
  mipushcut_has_apatch_mount_backend() { return 1; }
  mipushcut_has_replace_marker() { return 1; }
  mipushcut_cleanup_nested_product() { return 0; }
  mipushcut_mark_image_replace() { return 2; }
  mipushcut_choose_mode() { MIPUSH_SELECTED_MODE=both; }
  mipushcut_systemui_shared_uid1000() { return 1; }
  mipushcut_write_spoof_state() { return 0; }
fi

# The picker sets MIPUSH_SELECTED_MODE globally: command substitution does
# not reliably capture function stdout in the KSU installer environment.
mipushcut_choose_mode "$MIPUSHCUT_STATE_FILE" "$CONFIG_FILE"
MODE=$MIPUSH_SELECTED_MODE
MIPUSHCUT_WANTED=false
case "$MODE" in cut|both) MIPUSHCUT_WANTED=true ;; esac

IS_KSU=false
IS_APATCH=false
[ "${KSU:-false}" = "true" ] && IS_KSU=true
[ "${APATCH:-false}" = "true" ] && IS_APATCH=true

if [ "$IS_KSU" = true ] || [ "$IS_APATCH" = true ]; then
  if [ "$MIPUSHCUT_WANTED" = true ]; then
    if [ "$IS_KSU" = true ] && ! mipushcut_has_kernelsu_metamodule; then
      abort "! MiPushCut 需要已激活的 KernelSU 变形模块 / MiPushCut requires an active KernelSU metamodule. Install meta-overlayfs first, reboot and retry."
    fi
    if [ "$IS_APATCH" = true ] && ! mipushcut_has_apatch_mount_backend; then
      abort "! MiPushCut 需要可用的 APatch/FolkPatch 挂载后端 / MiPushCut requires an active APatch/FolkPatch mount backend. Enable FolkPatch builtin/auto mount or install a metamodule, then retry."
    fi

    if [ "$IS_KSU" = true ]; then
      mipushcut_cleanup_nested_product || \
        ui_print "- Warning: could not clean legacy nested product content"
    fi

    for previous_module_path in \
      "/data/adb/modules/mipush_zygisk" \
      "/data/adb/modules_update/mipush_zygisk"; do
      [ "$previous_module_path" = "${MODPATH:-}" ] && continue
      if mipushcut_has_replace_marker "$previous_module_path"; then
        PREVIOUS_MIPUSHCUT_REPLACE=true
        break
      fi
    done

    # An explicit cut/both selection is authoritative: an already-cut image
    # intentionally has no stock APK path, so the safety probe must not undo it.
    if [ "$MODE" != cut ] && [ "$MODE" != both ] \
      && ! mipushcut_should_enable_with_state \
        "$MIPUSHCUT_TARGET" "$MIPUSHCUT_STATE_FILE" "$PREVIOUS_MIPUSHCUT_REPLACE"; then
      ui_print "- 精简模块跳过: stock XMSF 路径/APK 不存在 / skipped: stock XMSF path unavailable"
      MIPUSHCUT_WANTED=false
    elif mipushcut_systemui_shared_uid1000; then
      # Safety gate: on ROMs where SystemUI shares uid 1000 with stock XMSF
      # (older MIUI/HyperOS ports), hiding the platform-signed stock package can
      # flip the shared user's seinfo and crash-loop SystemUI. Require explicit
      # consent; unattended installs skip MiPushCut instead.
      ui_print "! 警告: 此 ROM 的 SystemUI 与 stock XMSF 同在 uid 1000 共享用户 / WARNING: SystemUI shares the uid 1000 shared user."
      ui_print "! 隐藏 stock XMSF 可能翻转共享用户 seinfo 并导致 SystemUI 崩溃 / hiding stock XMSF may crash SystemUI."
      if mipushcut_preserve_existing_cut "$MIPUSHCUT_STATE_FILE" "$PREVIOUS_MIPUSHCUT_REPLACE"; then
        ui_print "- 保留已有精简模块状态 / preserving existing slim module state"
      else
        ui_print "- 共享组安全门禁拦截, 精简模块已跳过 (伪装仍生效) / skipped by the shared-uid safety gate"
        MIPUSHCUT_WANTED=false
      fi
    fi
  fi

  if [ "$MIPUSHCUT_WANTED" = true ]; then
    # KernelSU normalizes system/product to product after processing REPLACE.
    # APatch consumes the same /system path and applies its OverlayFS marker
    # after customize.sh returns.
    REPLACE="$MIPUSHCUT_REPLACE_TARGET"
    if [ "$IS_KSU" = true ]; then
      rm -f "$MODPATH/system/product/app/split-XiaomiServiceFrameworkCN/.replace" \
        "$MODPATH/product/app/split-XiaomiServiceFrameworkCN/.replace"
      mipushcut_mark_image_replace && mipushcut_mark_status=0 || mipushcut_mark_status=$?
      if [ "$mipushcut_mark_status" -eq 2 ]; then
        ui_print "- Slim module: in-place metamodule detected; REPLACE marker is applied by the metamodule installer"
      elif [ "$mipushcut_mark_status" -ne 0 ]; then
        abort "! MiPushCut could not mark the meta-overlayfs image replacement target"
      fi
    fi
    mipushcut_save_state "$MIPUSHCUT_STATE_FILE" enabled || \
      ui_print "- Warning: could not persist slim module enabled state"
    ui_print "- 精简模块已启用 / enabled: $MIPUSHCUT_TARGET"
  else
    REPLACE=''
    mipushcut_save_state "$MIPUSHCUT_STATE_FILE" disabled || \
      ui_print "- Warning: could not persist slim module disabled state"
    rm -rf "$MODPATH/system/product/app/split-XiaomiServiceFrameworkCN"
    rm -f "$MODPATH/product/app/split-XiaomiServiceFrameworkCN/.replace"
    rmdir "$MODPATH/system/product/app" "$MODPATH/system/product" "$MODPATH/system" \
      "$MODPATH/product/app" "$MODPATH/product" 2>/dev/null || true
    [ "$MODE" = spoof ] && ui_print "- 只伪装模式: stock XMSF 未改动 / spoof-only: stock XMSF untouched"
  fi
  if [ -n "$MIPUSHCUT_HELPER_TEMP" ]; then
    rm -f "$MIPUSHCUT_HELPER_TEMP"
  fi
fi

mkdir -p "$CONFIG_DIR"
chmod 700 "$CONFIG_DIR"

if [ ! -f "$CONFIG_FILE" ] && [ -f "$DEFAULT_CONFIG" ]; then
  cp "$DEFAULT_CONFIG" "$CONFIG_FILE"
  chmod 600 "$CONFIG_FILE"
fi

if [ ! -f "$DEVICE_CONFIG_FILE" ] && [ -f "$DEFAULT_DEVICE_CONFIG" ]; then
  cp "$DEFAULT_DEVICE_CONFIG" "$DEVICE_CONFIG_FILE"
  chmod 600 "$DEVICE_CONFIG_FILE"
fi


# Spoof master switch follows the selected mode; cut-only disables spoofing.
case "$MODE" in
  cut) mipushcut_write_spoof_state "$CONFIG_FILE" off || \
    ui_print "- Warning: could not persist spoof=off" ;;
  *) mipushcut_write_spoof_state "$CONFIG_FILE" on || \
    ui_print "- Warning: could not persist spoof=on" ;;
esac
rm -f "$CONFIG_DIR/install_mode"
chmod 0755 "$MODPATH/bin/mipushctl" "$MODPATH/post-fs-data.sh" "$MODPATH/service.sh" 2>/dev/null || true
