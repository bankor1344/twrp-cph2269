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
  1|2|3|4|5) ;;
  *) echo "ERROR: CPH2269_STAGE must be 1..5, got '$STAGE'" >&2; exit 1 ;;
esac
fail() { echo "VALIDATION FAILED (stage $STAGE): $*" >&2; exit 1; }

bash -n patches/apply-cph2269-fixes.sh || fail "apply script syntax"
bash -n patches/validate-cph2269.sh || fail "validate script syntax"
[ -f "$DT/BoardConfig.mk" ] || fail "missing BoardConfig.mk"
[ -f "$DT/recovery.fstab" ] || fail "missing recovery.fstab"
[ -f "$DT/prebuilt/dtb.img" ] || fail "missing prebuilt/dtb.img"
[ -f "$DT/recovery/root/init.recovery.mt6765.rc" ] || fail "missing init rc"
grep -q 'TW_BRIGHTNESS_PATH' "$DT/BoardConfig.mk" || fail "no TW_BRIGHTNESS_PATH"
grep -q '^/data[[:space:]]' "$DT/recovery.fstab" || fail "no /data in fstab"
grep -q 'md_udc' "$DT/recovery.fstab" || fail "metadata partition is md_udc, not in fstab"
# fstab must stay in TWRP format at every stage (build #11 rewrote it).
if grep -q 'first_stage_mount' "$DT/recovery.fstab"; then
  fail "recovery.fstab rewritten to fs_mgr format"
fi

if [ "$STAGE" -lt 2 ]; then
  grep -q 'TW_MAX_BRIGHTNESS' "$DT/BoardConfig.mk" && fail "stage 1 must not add TW_MAX_BRIGHTNESS"
  grep -q 'cph2269-stage2' "$DT/recovery/root/init.recovery.mt6765.rc" && fail "stage 1 init changed"
else
  grep -q 'TW_MAX_BRIGHTNESS := 2047' "$DT/BoardConfig.mk" || fail "stage >=2 needs TW_MAX_BRIGHTNESS"
fi

if [ "$STAGE" -lt 3 ]; then
  grep -qE '^\S+[[:space:]]+erofs[[:space:]]+\S+[[:space:]]+flags=.*logical' "$DT/recovery.fstab" && fail "stage <3 must not switch logical partitions to erofs"
else
  grep -qE '^/vendor[[:space:]]+erofs[[:space:]]+vendor[[:space:]]+flags=.*logical' "$DT/recovery.fstab" || fail "stage >=3 needs erofs /vendor logical"
  grep -qE '^\S+[[:space:]]+ext4[[:space:]]+\S+[[:space:]]+flags=.*logical' "$DT/recovery.fstab" && fail "stage >=3 still has ext4 logical lines"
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

if [ "$STAGE" -lt 5 ]; then
  [ ! -e "$DT/recovery/root/system/etc/twrp.flags" ] || fail "stage <5 must not ship twrp.flags (mounttodecrypt)"
  grep -rq 'mounttodecrypt' "$DT/recovery/root" && fail "stage <5 contains mounttodecrypt"
  grep -q 'TW_INCLUDE_CRYPTO := true' "$DT/BoardConfig.mk" && fail "stage <5 must not enable crypto (decrypt at startup)"
else
  grep -q 'mounttodecrypt' "$DT/recovery/root/system/etc/twrp.flags" || fail "stage 5 needs mounttodecrypt"
  grep -q 'TW_INCLUDE_FBE_METADATA_DECRYPT := true' "$DT/BoardConfig.mk" || fail "stage 5 needs FBE metadata decrypt"
  LIST=$(grep '^BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST' "$DT/BoardConfig.mk" | tail -n 1 | cut -d= -f2)
  for p in $LIST; do
    case "$p" in
      system|vendor|product|system_ext|odm) ;;
      *) fail "BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST invalid name: $p" ;;
    esac
  done
fi

echo "CPH2269 stage $STAGE validation OK: $DT"
