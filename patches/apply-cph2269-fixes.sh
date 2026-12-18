#!/usr/bin/env bash
# Staged CPH2269 fixes. Default stage 1 is the safe, menu-first build.
#
# Why staged: build #6 (57fd3e8, first successful build) reached the TWRP
# menu with working touch. Build #11 (9dd3b77) stuck on the TeamWin splash
# after all of these landed at once: erofs logical fstab + twrp.flags with
# mounttodecrypt, vendor blobs moved to recovery/root/system/vendor with
# recovery/root/vendor -> system/vendor, a by-name symlink and a brightness
# write in init, a trimmed dynamic-partition list and a dtb.img->dtb.dtb
# copy. Any one of the mount/decrypt steps can block TWRP startup before
# the GUI, so they are now opt-in, one stage at a time:
#
#   1  safe/menu only: device tree exactly as build #6 (original
#      BoardConfig/fstab/init, vendor blobs excluded, dtb.img as-is)
#   2  + brightness (TW_MAX_BRIGHTNESS + init write)
#   3  + mount: logical partitions ext4 -> erofs in recovery.fstab
#      (single line per partition, no mounttodecrypt)
#   4  + vendor HAL blobs in the AOSP ramdisk layout
#      (recovery/root/system/vendor, vendor -> system/vendor) and the
#      by-name symlink. No mounttodecrypt yet: mounting the vendor
#      partition over /vendor covers those HAL blobs, so that is the
#      last, separately testable step.
#   5  + decrypt: twrp.flags with mounttodecrypt on /vendor
#
# Flash a stage, confirm the menu still opens, only then try the next.
# If stage 5 hangs, the HALs must move out from under the /vendor
# mountpoint (into system/bin + system/lib64) before mounttodecrypt.
set -euo pipefail

DEVICE_DIR="${1:?usage: apply-cph2269-fixes.sh <device-dir>}"
STAGE="${CPH2269_STAGE:-1}"
case "$STAGE" in
  1|2|3|4|5) ;;
  *) echo "ERROR: CPH2269_STAGE must be 1..5, got '$STAGE'" >&2; exit 1 ;;
esac

BOARD="$DEVICE_DIR/BoardConfig.mk"
FSTAB="$DEVICE_DIR/recovery.fstab"
ROOT="$DEVICE_DIR/recovery/root"
INIT="$ROOT/init.recovery.mt6765.rc"
for f in "$BOARD" "$FSTAB" "$INIT" "$DEVICE_DIR/prebuilt/dtb.img"; do
  [ -f "$f" ] || { echo "ERROR: missing $f" >&2; exit 1; }
done
echo "CPH2269 stage $STAGE: applying to $DEVICE_DIR"

# Stages 1-3 must not ship the vendor HAL blobs (build #6 excluded them;
# missing HALs fail fast to the menu, broken HALs hang on the splash).
if [ "$STAGE" -lt 4 ]; then
  rm -rf "$ROOT/vendor" "$ROOT/system/vendor"
fi
# mounttodecrypt forces a vendor mount during startup: stage 5 only.
if [ "$STAGE" -lt 5 ]; then rm -f "$ROOT/system/etc/twrp.flags"; fi

if [ "$STAGE" -eq 1 ]; then
  echo "Stage 1: no BoardConfig/fstab/init changes (build #6 behaviour)."
fi

# --- Stage 2: brightness only -------------------------------------------
if [ "$STAGE" -ge 2 ]; then
  grep -q '^TW_BRIGHTNESS_PATH' "$BOARD" || \
    echo 'TW_BRIGHTNESS_PATH := "/sys/class/leds/lcd-backlight/brightness"' >> "$BOARD"
  sed -i '/^TW_MAX_BRIGHTNESS/d' "$BOARD"
  echo 'TW_MAX_BRIGHTNESS := 2047' >> "$BOARD"
  if ! grep -q 'cph2269-stage2-brightness' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage2-brightness
on boot
    write /sys/class/leds/lcd-backlight/brightness 1024
EOF
  fi
fi

# --- Stage 3: mount (erofs logical partitions, no decrypt forcing) -----
if [ "$STAGE" -ge 3 ]; then
  python3 - "$FSTAB" <<'PY'
import re, sys
path = sys.argv[1]
lines = open(path).read().splitlines()
out, seen = [], set()
for line in lines:
    m = re.match(r'(/dev/block/mapper/(\S+)\s+(\S+)\s+)(ext4|erofs)(\s.*)?$', line)
    if m:
        mount = m.group(3)
        if mount in seen:
            continue
        seen.add(mount)
        line = m.group(1) + 'erofs' + (m.group(5) or '')
    out.append(line)
open(path, 'w').write('\n'.join(out) + '\n')
print('logical partitions now erofs:', ', '.join(sorted(seen)))
PY
fi

# --- Stage 4: vendor HAL blobs (AOSP layout) + by-name symlink ----------
if [ "$STAGE" -ge 4 ]; then
  if [ -d "$ROOT/vendor" ] && [ ! -L "$ROOT/vendor" ]; then
    mkdir -p "$ROOT/system"
    rm -rf "$ROOT/system/vendor"
    mv "$ROOT/vendor" "$ROOT/system/vendor"
  fi
  ln -sfn system/vendor "$ROOT/vendor"
  for f in "$ROOT/system/vendor/bin/mcDriverDaemon" \
           "$ROOT/system/vendor/bin/hw/android.hardware.gatekeeper@1.0-service"; do
    [ -f "$f" ] || { echo "ERROR: stage 4 needs $f (workflow must not exclude vendor/)" >&2; exit 1; }
  done
  if ! grep -q 'cph2269-stage4-byname' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage4-byname
on init
    symlink /dev/block/platform/bootdevice/by-name /dev/block/by-name
EOF
  fi
fi

# --- Stage 5: decrypt (mount vendor before decrypt) ---------------------
if [ "$STAGE" -ge 5 ]; then
  mkdir -p "$ROOT/system/etc"
  cat > "$ROOT/system/etc/twrp.flags" <<'EOF'
/system_root erofs /dev/block/mapper/system flags=display="System";logical;backup=1
/vendor erofs /dev/block/mapper/vendor flags=display="Vendor";logical;backup=1;mounttodecrypt
/product erofs /dev/block/mapper/product flags=display="Product";logical;backup=1
/data f2fs /dev/block/by-name/userdata flags=display="Data";backup=1
/metadata ext4 /dev/block/by-name/metadata flags=display="Metadata";backup=1
EOF
fi

echo "CPH2269 stage $STAGE: done"
