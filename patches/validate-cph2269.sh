#!/usr/bin/env bash
# Fast local validation before a full TWRP build. Catches the errors
# that previously only surfaced after 8-31 minutes of CI:
# invalid BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST names and the
# ramdisk rsync vendor-symlink conflict.
set -euo pipefail
DT="${1:-twrp/device/oppo/CPH2269}"
bash -n patches/apply-cph2269-fixes.sh
grep -q 'TW_BRIGHTNESS_PATH := "/sys/class/leds/lcd-backlight/brightness"' "$DT/BoardConfig.mk"
grep -q 'TW_MAX_BRIGHTNESS := 2047' "$DT/BoardConfig.mk"
grep -q 'TW_DEFAULT_BRIGHTNESS := 1024' "$DT/BoardConfig.mk"
LIST=$(grep '^BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST' "$DT/BoardConfig.mk" | tail -n 1 | cut -d= -f2)
for p in $LIST; do
  case "$p" in
    system|vendor|product|system_ext|odm) ;;
    *) echo "BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST contains invalid partition name $p"; exit 1 ;;
  esac
done
echo "dynamic partition list OK:$LIST"
grep -q 'wait,logical,first_stage_mount' "$DT/recovery.fstab"
grep -q 'metadata_encryption=aes-256-xts' "$DT/recovery.fstab"
grep -q 'fileencryption=aes-256-xts:aes-256-cts:v2' "$DT/recovery.fstab"
grep -q '/mnt/vendor/persist' "$DT/recovery.fstab"
if grep -qE '^/persist[[:space:]]' "$DT/recovery.fstab"; then echo 'stale /persist entry'; exit 1; fi
test -L "$DT/recovery/root/vendor"
test "$(readlink "$DT/recovery/root/vendor")" = 'system/vendor'
test -f "$DT/recovery/root/system/vendor/bin/mcDriverDaemon"
test -f "$DT/recovery/root/system/vendor/bin/hw/android.hardware.gatekeeper@1.0-service"
test -d "$DT/recovery/root/system/vendor/app/mcRegistry"
# Simulate AOSP ramdisk staging: root/vendor is a symlink to
# system/vendor, recovery/root/vendor must already be that symlink
# (health vintf manifest installs through it), then rsync root->recovery.
TMP=$(mktemp -d)
mkdir -p "$TMP/root/system/vendor" "$TMP/recovery/root/system/vendor/etc/vintf/manifest"
ln -s system/vendor "$TMP/root/vendor"
ln -s system/vendor "$TMP/recovery/root/vendor"
touch "$TMP/recovery/root/vendor/etc/vintf/manifest/android.hardware.health.xml"
rsync -a "$TMP/root/" "$TMP/recovery/root/"
test -L "$TMP/recovery/root/vendor"
test -f "$TMP/recovery/root/system/vendor/etc/vintf/manifest/android.hardware.health.xml"
rm -rf "$TMP"
test -s "$DT/prebuilt/dtb.img"; test -s "$DT/prebuilt/dtb.dtb"; cmp "$DT/prebuilt/dtb.img" "$DT/prebuilt/dtb.dtb"; ls -lh "$DT/prebuilt/dtb.img" "$DT/prebuilt/dtb.dtb"; echo 'CPH2269 validation OK'
