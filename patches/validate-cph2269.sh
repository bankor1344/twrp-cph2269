#!/usr/bin/env bash
# Fast, stage-aware validation. Run before the expensive repo sync/build
# (workflow does this on a throwaway extraction) and again on the real
# device tree after apply-cph2269-fixes.sh.
#
# The point is the splash-hang regression: stages below 5 must contain
# nothing that forces a mount/decrypt during TWRP startup, and stage 1
# must be the build #6 tree (no crypto flags, no vendor HAL blobs, no
# twrp.flags, original TWRP-format fstab).
set -euo pipefail

DT="${1:-twrp/device/oppo/CPH2269}"
STAGE="${CPH2269_STAGE:-1}"
case "$STAGE" in
  1|2|3|4|5|6|7|8|9|10|11|12|13|14|15|16|17|18|19|20|21|22|23|24) ;;
  *) echo "ERROR: CPH2269_STAGE must be 1..24, got '$STAGE'" >&2; exit 1 ;;
esac
fail() { echo "VALIDATION FAILED (stage $STAGE): $*" >&2; exit 1; }

bash -n patches/apply-cph2269-fixes.sh || fail "apply script syntax"
bash -n patches/validate-cph2269.sh || fail "validate script syntax"
[ -f "$DT/BoardConfig.mk" ] || fail "missing BoardConfig.mk"
[ -f "$DT/recovery.fstab" ] || fail "missing recovery.fstab"
[ -s "$DT/prebuilt/dtb.dtb" ] || fail "missing/empty prebuilt/dtb.dtb (mkbootimg DTB)"
[ -f "$DT/recovery/root/init.recovery.mt6765.rc" ] || fail "missing init rc"
grep -q 'TW_BRIGHTNESS_PATH' "$DT/BoardConfig.mk" || fail "no TW_BRIGHTNESS_PATH"
# Check the TWRP-format fstab (recovery.fstab on stages <19, twrp.fstab on >=19).
if [ "$STAGE" -ge 19 ]; then
  TWRP_FSTAB="$DT/recovery/root/system/etc/twrp.fstab"
  [ -f "$TWRP_FSTAB" ] || fail "stage 19 needs recovery/root/system/etc/twrp.fstab"
  grep -q 'first_stage_mount' "$DT/recovery.fstab" || fail "stage 19 recovery.fstab must be stock fs_mgr format"
  grep -q '/dev/block/by-name/userdata' "$DT/recovery.fstab" || fail "stage 19 fs_mgr fstab missing userdata"
  grep -q '/dev/block/by-name/md_udc' "$DT/recovery.fstab" || fail "stage 19 fs_mgr fstab missing md_udc"
else
  TWRP_FSTAB="$DT/recovery.fstab"
fi
grep -q '^/data[[:space:]]' "$TWRP_FSTAB" || fail "no /data in TWRP fstab"
grep -q 'md_udc' "$TWRP_FSTAB" || fail "metadata partition is md_udc, not in TWRP fstab"
# TWRP fstab must stay in TWRP format at every stage.
if grep -q 'first_stage_mount' "$TWRP_FSTAB"; then
  fail "TWRP fstab rewritten to fs_mgr format"
fi

if [ "$STAGE" -lt 2 ]; then
  grep -q 'TW_MAX_BRIGHTNESS' "$DT/BoardConfig.mk" && fail "stage 1 must not add TW_MAX_BRIGHTNESS"
  grep -q 'cph2269-stage2' "$DT/recovery/root/init.recovery.mt6765.rc" && fail "stage 1 init changed"
else
  grep -q 'TW_MAX_BRIGHTNESS := 2047' "$DT/BoardConfig.mk" || fail "stage >=2 needs TW_MAX_BRIGHTNESS"
fi

if [ "$STAGE" -lt 3 ] || [ "$STAGE" -ge 5 ]; then
  # Stage 5 reverts stage 3: stock kernel has no erofs, stock fstabs
  # list every logical partition ext4 (build #17 Invalid argument).
  grep -qE '^\S+[[:space:]]+erofs[[:space:]]+\S+[[:space:]]+flags=.*logical' "$DT/recovery.fstab" && fail "stage $STAGE must not have erofs logical lines (kernel: CONFIG_EROFS_FS not set)"
  if [ "$STAGE" -eq 5 ]; then
    grep -qE '^/vendor[[:space:]]+ext4[[:space:]]+vendor[[:space:]]+flags=.*logical' "$DT/recovery.fstab" || fail "stage 5 needs ext4 /vendor logical"
    grep -qE '^/persist[[:space:]]+emmc[[:space:]]' "$DT/recovery.fstab" || fail "stage 5 /persist must be emmc image (init mounts it, EBUSY otherwise)"
  fi
  if [ "$STAGE" -ge 6 ]; then
    grep -qE '^/persist[[:space:]]+emmc[[:space:]]' "$TWRP_FSTAB" || fail "stage 6 /persist must be emmc image"
    # every logical line read-only (GUI rw mount = Invalid argument)
    if grep -E 'flags=.*logical' "$TWRP_FSTAB" | grep -qv 'fsflags=ro'; then
      fail "stage 6 logical line without fsflags=ro"
    fi
    grep -q 'cph2269-stage6-gatekeeper-dir' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 6 needs gatekeeper dir mkdir"
  fi
  if [ "$STAGE" -eq 6 ]; then
    grep -qE '^/vendor_root[[:space:]]+ext4[[:space:]]+vendor[[:space:]]+flags=.*logical.*fsflags=ro' "$TWRP_FSTAB" || fail "stage 6 needs ext4 /vendor_root logical fsflags=ro"
  fi
  if [ "$STAGE" -ge 7 ]; then
    # TWRP prepares logical partitions by mountpoint name: vendor
    # must be /vendor; HAL paths live under /system/vendor instead.
    grep -qE '^/vendor[[:space:]]+ext4[[:space:]]+vendor[[:space:]]+flags=.*logical.*fsflags=ro' "$TWRP_FSTAB" || fail "stage 7 needs ext4 /vendor logical fsflags=ro"
    grep -q '/system/vendor/bin/mcDriverDaemon' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 7 mobicore path"
    grep -q '/system/vendor/app/mcRegistry/' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 7 mcRegistry path"
    if grep -qE 'service .* /vendor/' "$DT/recovery/root/init.recovery.mt6765.rc"; then
      fail "stage 7 service still points at /vendor"
    fi
    [ -f "$DT/recovery/root/system/etc/vintf/manifest.xml" ] || fail "stage 7 needs system VINTF manifest"
  fi
  if [ "$STAGE" -ge 8 ]; then
    grep -qE '^PLATFORM_SECURITY_PATCH := 2021-08-05' "$DT/BoardConfig.mk" || fail "stage 8 needs stock SPL"
    grep -qE '^VENDOR_SECURITY_PATCH := 2021-08-05' "$DT/BoardConfig.mk" || fail "stage 8 needs stock vendor SPL"
  fi
  if [ "$STAGE" -ge 9 ]; then
    ! grep -q '/system/system/vendor' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 9 double system prefix"
    grep -qE '^/data[[:space:]]+ext4[[:space:]]' "$TWRP_FSTAB" || fail "stage 9 needs ext4 data fallback"
  fi
  if [ "$STAGE" -ge 10 ]; then
    grep -q 'metadata_encryption=aes-256-xts' "$TWRP_FSTAB" || fail "stage 10 needs metadata_encryption flag"
    grep -q 'cph2269-stage10-metadata' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 10 needs init metadata block"
  fi
  if [ "$STAGE" -ge 11 ]; then
    grep -q 'cph2269-stage11-gemini' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 11 needs gemini bundle"
    grep -q '^service keystore ' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 11 needs keystore service"
  fi
  if [ "$STAGE" -ge 12 ]; then
    grep -q 'cph2269-stage12-para' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 12 needs para clear"
  fi
  if [ "$STAGE" -ge 14 ]; then
    grep -q '^TW_CRYPTO_USE_SYSTEM_VOLD' "$DT/BoardConfig.mk" && fail "stage 14 must not use system vold"
  fi
  if [ "$STAGE" -ge 18 ]; then
    [ -f "$DT/recovery/root/fstab.mt6765" ] || fail "stage 18 needs /fstab.mt6765 for ReadDefaultFstab()"
    [ -f "$DT/recovery/root/system/etc/fstab.mt6765" ] || fail "stage 18 needs /system/etc/fstab.mt6765 for ReadDefaultFstab()"
    grep -q '^service vold ' "$DT/recovery/root/init.recovery.mt6765.rc" && fail "stage 18 must not launch stock vold"
    grep -q 'cph2269-stage18-default-fstab' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 18 needs default fstab props"
  fi
  if [ "$STAGE" -ge 20 ]; then
    grep -q '^TWRP_INCLUDE_LOGCAT := true' "$DT/BoardConfig.mk" || fail "stage 20 needs TWRP_INCLUDE_LOGCAT"
    grep -q 'cph2269-stage20-mtp-logcat' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 20 needs ConfigFS MTP block"
    grep -q 'mtp.gs0' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 20 needs mtp.gs0"
  fi
  if [ "$STAGE" -ge 21 ]; then
    grep -q 'cph2269-stage21-keyring-mtp' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 21 needs keyring+mtp block"
    grep -q 'install_keyring' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 21 needs install_keyring"
  fi
  if [ "$STAGE" -ge 22 ]; then
    [ -f "$DT/recovery/root/system/app/mcRegistry/07061000000000000000000000000000.tlbin" ] || fail "stage 22 needs Gatekeeper tlbin in /system/app/mcRegistry"
    grep -q 'service keystore_auth /system/bin/keystore_auth' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 22 needs keystore_auth service"
  fi
  if [ "$STAGE" -ge 23 ]; then
    grep -q 'cph2269-stage23-final' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 23 marker missing"
    grep -q 'service keystore /system/bin/keystore /tmp/misc/keystore' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 23 keystore must use /tmp/misc/keystore"
    grep -q '0x4ee2' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 23 needs universal MTP PID 0x4ee2"
  fi
  if [ "$STAGE" -ge 24 ]; then
    grep -q '^TW_DEVICE_VERSION := BANKOR' "$DT/BoardConfig.mk" || fail "stage 24 needs TW_DEVICE_VERSION := BANKOR"
  fi
  if [ "$STAGE" -ge 13 ]; then
    grep -q '^service tee-1-1 ' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 13 needs tee service"
    [ -f "$DT/recovery/root/system/vendor/bin/hw/vendor.trustonic.tee@1.1-service" ] || fail "stage 13 needs tee blob"
  fi
else
  grep -qE '^/vendor[[:space:]]+erofs[[:space:]]+vendor[[:space:]]+flags=.*logical' "$DT/recovery.fstab" || fail "stage 3-4 needs erofs /vendor logical"
  grep -qE '^\S+[[:space:]]+ext4[[:space:]]+\S+[[:space:]]+flags=.*logical' "$DT/recovery.fstab" && fail "stage 3-4 still has ext4 logical lines"
fi

if [ "$STAGE" -lt 4 ]; then
  [ ! -e "$DT/recovery/root/vendor" ] || fail "stage <4 must not ship recovery/root/vendor"
  [ ! -e "$DT/recovery/root/system/vendor" ] || fail "stage <4 must not ship system/vendor HAL blobs"
else
  [ -L "$DT/recovery/root/vendor" ] || fail "stage >=4 vendor must be the AOSP symlink"
  [ "$(readlink "$DT/recovery/root/vendor")" = "system/vendor" ] || fail "vendor symlink target"
  [ -f "$DT/recovery/root/system/vendor/bin/mcDriverDaemon" ] || fail "missing mcDriverDaemon"
  [ -f "$DT/recovery/root/system/vendor/bin/hw/android.hardware.gatekeeper@1.0-service" ] || fail "missing gatekeeper HAL"
fi

# No mounttodecrypt at any stage yet: mounting vendor over the
# /vendor -> system/vendor symlink covers the HAL blobs (stage 6
# relocates them first). Crypto flags are in the original BoardConfig.
[ ! -e "$DT/recovery/root/system/etc/twrp.flags" ] || fail "twrp.flags/mounttodecrypt not allowed yet"
grep -rq 'mounttodecrypt' "$DT/recovery/root" && fail "mounttodecrypt not allowed yet"
if [ "$STAGE" -ge 5 ]; then
  for f in system/bin/gatekeeperd system/lib64/libkeymaster4.so \
           system/lib64/libpuresoftkeymasterdevice.so \
           system/lib64/libgatekeeper_aidl.so; do
    [ -f "$DT/recovery/root/$f" ] || fail "stage 5 missing stock blob $f"
  done
  grep -q 'service gatekeeperd' "$DT/recovery/root/init.recovery.mt6765.rc" || fail "stage 5 needs gatekeeperd service"
  grep -q 'TW_INCLUDE_FBE_METADATA_DECRYPT := true' "$DT/BoardConfig.mk" || fail "stage 5 needs FBE metadata decrypt (original BoardConfig)"
fi

echo "CPH2269 stage $STAGE validation OK: $DT"
