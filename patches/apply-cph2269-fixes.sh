#!/usr/bin/env bash
# OPPO A16 CPH2269 (mt6765) TWRP fixes after Renaldi on-device test:
# touchscreen OK, but brightness dark; /vendor /system_root /odm
# /my_product /product mount Invalid argument; /data No such file or
# directory; cannot decrypt adopted storage / unable to mount storage;
# /persist busy. Applied to the extracted device tree before building.
set -euo pipefail
DT="${1:-twrp/device/oppo/CPH2269}"
test -f "$DT/BoardConfig.mk"
test -f "$DT/recovery.fstab"
test -f "$DT/device.mk"
mkdir -p "$DT/recovery/root/system/etc"

# --- BoardConfig: brightness scale, dynamic partitions, FBE v2 ---
if ! grep -q 'CPH2269 Renaldi test fixes' "$DT/BoardConfig.mk"; then
cat >> "$DT/BoardConfig.mk" <<'EOF'

# === CPH2269 Renaldi test fixes (2026-12-18) ===
# Brightness: mt6765 lcd-backlight is a 0..2047 LED, not 0..255.
# Without max/default TWRP wrote <=255, hence the dark screen.
TW_BRIGHTNESS_PATH := "/sys/class/leds/lcd-backlight/brightness"
TW_SECONDARY_BRIGHTNESS_PATH := "/sys/devices/platform/leds-mt65xx/leds/lcd-backlight/brightness"
TW_MAX_BRIGHTNESS := 2047
TW_DEFAULT_BRIGHTNESS := 1024
# Dynamic partitions: AOSP only allows system/vendor/product/system_ext/odm here;# Oppo my_product/my_odm are handled via recovery.fstab/twrp.flags only.
BOARD_SUPER_PARTITION_GROUPS := dynamic_partitions
BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST := system vendor product
BOARD_DYNAMIC_PARTITIONS_SIZE := 8644460544
# FBE v2 + metadata encryption decrypt (/data, /metadata=md_udc).
TW_INCLUDE_CRYPTO := true
TW_INCLUDE_CRYPTO_FBE := true
TW_INCLUDE_FBE_METADATA_DECRYPT := true
BOARD_USES_METADATA_PARTITION := true
TW_CRYPTO_REAL_BLKDEV := "/dev/block/platform/bootdevice/by-name/userdata"
TW_CRYPTO_MNT_POINT := "/data"
TW_CRYPTO_FS_TYPE := "f2fs"
TW_CRYPTO_FS_OPTIONS := "noatime,nosuid,nodev,discard,inline_xattr,inline_data,inlinecrypt,fsync_mode=nobarrier,reserve_root=32768,resgid=1065"
RECOVERY_SDCARD_ON_DATA := true
TW_INCLUDE_RESETPROP := true
TW_INCLUDE_LIBRESETPROP := true
TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/recovery.fstab
BOARD_ROOT_EXTRA_FOLDERS += metadata my_product odm mnt/vendor/persist
EOF
fi

# --- recovery.fstab: fs_mgr format ---
# Logical partitions get ro mount options plus
# wait,logical,first_stage_mount (the old TWRP-format entries had no
# mount options and mounted rw, failing with Invalid argument on the
# verity-protected logical partitions). ext4 is stock; erofs lines are
# a fallback for newer ColorOS firmware. /data gains
# metadata_encryption + keydirectory for FBE v2, /metadata is
# first_stage_mount, persist is mounted once at /mnt/vendor/persist
# (init already mounts it there; a second /persist mount was busy),
# and all block devices use the canonical bootdevice by-name path
# (/dev/block/by-name/userdata did not exist, hence /data ENOENT).
cat > "$DT/recovery.fstab" <<'EOF'
# OPPO A16 CPH2269 recovery.fstab (fs_mgr format, twrp-11)
system /system_root ext4 ro,barrier=1 wait,logical,first_stage_mount
system /system_root erofs ro wait,logical,first_stage_mount
vendor /vendor ext4 ro,barrier=1 wait,logical,first_stage_mount
vendor /vendor erofs ro wait,logical,first_stage_mount
product /product ext4 ro,barrier=1 wait,logical,first_stage_mount
product /product erofs ro wait,logical,first_stage_mount
my_product /my_product ext4 ro,barrier=1 wait,logical,first_stage_mount
my_product /my_product erofs ro wait,logical,first_stage_mount
my_odm /odm ext4 ro,barrier=1 wait,logical,first_stage_mount
my_odm /odm erofs ro wait,logical,first_stage_mount
/dev/block/platform/bootdevice/by-name/md_udc /metadata ext4 noatime,nosuid,nodev,discard wait,check,formattable,first_stage_mount
/dev/block/platform/bootdevice/by-name/userdata /data f2fs noatime,nosuid,nodev,discard,inline_xattr,inline_data,inlinecrypt,fsync_mode=nobarrier,reserve_root=32768,resgid=1065 latemount,wait,check,formattable,fileencryption=aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized,keydirectory=/metadata/vold/metadata_encryption,metadata_encryption=aes-256-xts,quota,reservedsize=128M,checkpoint=fs
/dev/block/platform/bootdevice/by-name/cache /cache ext4 noatime,nosuid,nodev,discard wait,check,formattable
/dev/block/platform/bootdevice/by-name/persist /mnt/vendor/persist ext4 noatime,nosuid,nodev,discard wait,check,formattable
/dev/block/platform/bootdevice/by-name/boot /boot emmc defaults defaults
/dev/block/platform/bootdevice/by-name/recovery /recovery emmc defaults defaults
/dev/block/platform/bootdevice/by-name/dtbo /dtbo emmc defaults defaults
/dev/block/platform/bootdevice/by-name/vbmeta /vbmeta emmc defaults defaults
/dev/block/platform/bootdevice/by-name/vbmeta_system /vbmeta_system emmc defaults defaults
/dev/block/platform/bootdevice/by-name/vbmeta_vendor /vbmeta_vendor emmc defaults defaults
/dev/block/platform/bootdevice/by-name/super /super emmc defaults defaults
EOF

# --- twrp.flags: display/backup/flash flags for TWRP GUI ---
cat > "$DT/recovery/root/system/etc/twrp.flags" <<'EOF'
/boot emmc /dev/block/platform/bootdevice/by-name/boot flags=display="Boot";backup=1;flashimg=1
/recovery emmc /dev/block/platform/bootdevice/by-name/recovery flags=display="Recovery";backup=1;flashimg=1
/dtbo emmc /dev/block/platform/bootdevice/by-name/dtbo flags=display="DTBO";backup=1;flashimg=1
/vbmeta emmc /dev/block/platform/bootdevice/by-name/vbmeta flags=display="VBMeta";backup=1;flashimg=1
/vbmeta_system emmc /dev/block/platform/bootdevice/by-name/vbmeta_system flags=display="VBMeta System";backup=1;flashimg=1
/vbmeta_vendor emmc /dev/block/platform/bootdevice/by-name/vbmeta_vendor flags=display="VBMeta Vendor";backup=1;flashimg=1
/super emmc /dev/block/platform/bootdevice/by-name/super flags=display="Super";backup=1;flashimg=1
/system_root ext4 system flags=display="System";logical;backup=1;readonly
/vendor ext4 vendor flags=display="Vendor";logical;backup=1;readonly;mounttodecrypt
/product ext4 product flags=display="Product";logical;backup=1;readonly
/my_product ext4 my_product flags=display="My Product";logical;backup=1;readonly
/odm ext4 my_odm flags=display="ODM";logical;backup=1;readonly
/data f2fs /dev/block/platform/bootdevice/by-name/userdata flags=display="Data";backup=1;fileencryption=aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized;metadata_encryption=aes-256-xts;keydirectory=/metadata/vold/metadata_encryption
/metadata ext4 /dev/block/platform/bootdevice/by-name/md_udc flags=display="Metadata";backup=1;mounttodecrypt
/mnt/vendor/persist ext4 /dev/block/platform/bootdevice/by-name/persist flags=display="Persist";backup=1;mounttodecrypt
/cache ext4 /dev/block/platform/bootdevice/by-name/cache flags=display="Cache";backup=1;wipeingui
/external_sd vfat /dev/block/mmcblk1p1 flags=display="MicroSD";storage;wipeingui;removable
/usb-otg vfat /dev/block/sda1 flags=display="USB-OTG";storage;wipeingui;removable
EOF

# --- init rc: canonical by-name paths, by-name symlink, brightness ---
INIT_RC="$DT/recovery/root/init.recovery.mt6765.rc"
if [ -f "$INIT_RC" ]; then
  sed -i 's|/dev/block/by-name/|/dev/block/platform/bootdevice/by-name/|g' "$INIT_RC"
  if ! grep -q 'CPH2269 Renaldi test fixes' "$INIT_RC"; then
cat >> "$INIT_RC" <<'EOF'

# CPH2269 Renaldi test fixes: /dev/block/by-name did not exist, so
# userdata/persist lookups failed. Point it at the bootdevice tree,
# and raise backlight to the 2047-scale default early.
on early-init
    symlink /dev/block/platform/bootdevice/by-name /dev/block/by-name
    symlink /dev/block/platform/bootdevice /dev/block/bootdevice

on init
    write /sys/class/leds/lcd-backlight/brightness 1024
EOF
  fi
fi

# --- device.mk: FBE v2 properties ---
if ! grep -q 'CPH2269 Renaldi test fixes' "$DT/device.mk"; then
cat >> "$DT/device.mk" <<'EOF'

# CPH2269 Renaldi test fixes: FBE v2 + metadata encryption props.
PRODUCT_PROPERTY_OVERRIDES += \
    ro.crypto.volume.filenames_mode=aes-256-cts \
    ro.crypto.metadata.enabled=true \
    ro.crypto.state=encrypted \
    ro.crypto.type=file
EOF
fi

if [ -d "$DT/recovery/root/vendor" ] && [ ! -L "$DT/recovery/root/vendor" ]; then mkdir -p "$DT/recovery/root/system/vendor"; cp -a "$DT/recovery/root/vendor/." "$DT/recovery/root/system/vendor/"; rm -rf "$DT/recovery/root/vendor"; ln -s system/vendor "$DT/recovery/root/vendor"; fi; test -L "$DT/recovery/root/vendor"; test -f "$DT/recovery/root/system/vendor/bin/mcDriverDaemon"; test -f "$DT/recovery/root/system/vendor/bin/hw/android.hardware.gatekeeper@1.0-service"; test -d "$DT/recovery/root/system/vendor/app/mcRegistry"; ls -la "$DT/recovery/root"; find "$DT/recovery/root/system/vendor" -type f | sort; test -s "$DT/prebuilt/dtb.img"; cp -f "$DT/prebuilt/dtb.img" "$DT/prebuilt/dtb.dtb"; test -s "$DT/prebuilt/dtb.dtb"; cmp "$DT/prebuilt/dtb.img" "$DT/prebuilt/dtb.dtb"; ls -lh "$DT/prebuilt/"; sha256sum "$DT/prebuilt/dtb.img" "$DT/prebuilt/dtb.dtb"; # --- verify the fixes are really in the tree ---
grep -q 'TW_MAX_BRIGHTNESS := 2047' "$DT/BoardConfig.mk"
grep -q 'TW_DEFAULT_BRIGHTNESS := 1024' "$DT/BoardConfig.mk"
grep -q 'BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST := system vendor product$' "$DT/BoardConfig.mk"
grep -q 'TW_INCLUDE_FBE_METADATA_DECRYPT := true' "$DT/BoardConfig.mk"
grep -q 'wait,logical,first_stage_mount' "$DT/recovery.fstab"
grep -q 'metadata_encryption=aes-256-xts' "$DT/recovery.fstab"
grep -q 'keydirectory=/metadata/vold/metadata_encryption' "$DT/recovery.fstab"
grep -q '/mnt/vendor/persist' "$DT/recovery.fstab"
if grep -qE '^/persist[[:space:]]' "$DT/recovery.fstab"; then echo 'stale /persist entry'; exit 1; fi
echo '=== BoardConfig.mk (tail) ==='; tail -n 30 "$DT/BoardConfig.mk"
echo '=== recovery.fstab ==='; cat "$DT/recovery.fstab"
echo '=== twrp.flags ==='; cat "$DT/recovery/root/system/etc/twrp.flags"
echo 'CPH2269 fixes applied OK'
