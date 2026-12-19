#!/usr/bin/env bash
# Staged CPH2269 fixes. Default stage 1 is the safe, menu-first build.
#
# Why staged: build #6 (57fd3e8, first successful build) reached the TWRP
# menu with working touch. Build #11 (9dd3b77) stuck on the TeamWin splash
# after all of these landed at once: recovery.fstab rewritten from TWRP
# format to fs_mgr format with erofs logical partitions, twrp.flags with
# mounttodecrypt, crypto/FBE BoardConfig flags, vendor blobs moved to
# recovery/root/system/vendor with vendor -> system/vendor, a by-name
# symlink and brightness write in init, a dynamic-partition list and a
# dtb.img->dtb.dtb copy. Any mount/decrypt step can block TWRP startup
# before the GUI, so they are now opt-in, one stage at a time:
#
#   1  safe/menu only: device tree exactly as build #6 (original
#      BoardConfig/fstab/init, vendor blobs excluded, dtb.img as-is)
#   2  + brightness (TW_MAX_BRIGHTNESS + init write)
#   3  + mount: logical partitions ext4 -> erofs in the original
#      TWRP-format recovery.fstab (no format rewrite, no mounttodecrypt)
#   4  + vendor HAL blobs in the AOSP ramdisk layout
#      (recovery/root/system/vendor, vendor -> system/vendor) and the
#      by-name symlink. No crypto flags / mounttodecrypt yet: mounting
#      the vendor partition over /vendor covers those HAL blobs, so
#      decrypt is the last, separately testable step.
#   5  + decrypt: crypto/FBE flags + twrp.flags mounttodecrypt
#
# Flash a stage, confirm the menu still opens, only then try the next.
# If stage 5 hangs, the HALs must move out from under the /vendor
# mountpoint (into system/bin + system/lib64) before mounttodecrypt.
set -euo pipefail

DEVICE_DIR="${1:?usage: apply-cph2269-fixes.sh <device-dir>}"
STAGE="${CPH2269_STAGE:-1}"
case "$STAGE" in
  1|2|3|4|5|6|7|8|9|10|11|12|13|14|15|16|17|18|19|20|21|22|23|24) ;;
  *) echo "ERROR: CPH2269_STAGE must be 1..24, got '$STAGE'" >&2; exit 1 ;;
esac

BOARD="$DEVICE_DIR/BoardConfig.mk"
FSTAB="$DEVICE_DIR/recovery.fstab"
ROOT="$DEVICE_DIR/recovery/root"
INIT="$ROOT/init.recovery.mt6765.rc"
for f in "$BOARD" "$FSTAB" "$INIT" "$DEVICE_DIR/prebuilt/dtb.img"; do
  [ -f "$f" ] || { echo "ERROR: missing $f" >&2; exit 1; }
done
echo "CPH2269 stage $STAGE: applying to $DEVICE_DIR"
# Idempotent re-apply for stage >= 19: after the first pass replaces
# recovery.fstab with stock fs_mgr format, stages 3..10 must not try to
# rewrite it again.
if [ "$STAGE" -ge 19 ] && grep -q 'first_stage_mount' "$FSTAB"; then
  if [ "$STAGE" -lt 20 ] || grep -q 'cph2269-stage20-mtp-logcat' "$INIT"; then
    if [ "$STAGE" -lt 21 ] || grep -q 'cph2269-stage21-keyring-mtp' "$INIT"; then
      if [ "$STAGE" -lt 22 ] || grep -q 'cph2269-stage22-keystore-auth' "$INIT"; then
        if [ "$STAGE" -lt 23 ] || grep -q 'cph2269-stage23-final' "$INIT"; then
          if [ "$STAGE" -lt 24 ] || grep -q '^TW_DEVICE_VERSION := BANKOR' "$BOARD"; then
            echo "CPH2269 stage $STAGE: already applied (dual-fstab in place), done."
            exit 0
          fi
        fi
      fi
    fi
  fi
fi
# Build-required at every stage: mkbootimg needs a non-empty DTB
# (run #13 failed: ValueError: DTB image must not be empty).
cp -f "$DEVICE_DIR/prebuilt/dtb.img" "$DEVICE_DIR/prebuilt/dtb.dtb"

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

# --- Stage 3: mount (erofs logical partitions, TWRP fstab format) ------
# Original lines look like:
#   /vendor   ext4   vendor   flags=display="Vendor";logical
if [ "$STAGE" -ge 3 ]; then
  python3 - "$FSTAB" <<'PY'
import re, sys
path = sys.argv[1]
out, changed = [], []
for line in open(path).read().splitlines():
    m = re.match(r'^(\S+)(\s+)ext4(\s+\S+\s+flags=.*logical.*)$', line)
    if m:
        line = m.group(1) + m.group(2) + 'erofs' + m.group(3)
        changed.append(m.group(1))
    out.append(line)
if not changed and not any(chr(101)+"rofs" in l and "logical" in l for l in out):
    sys.exit('ERROR: no logical ext4 lines found in recovery.fstab')
open(path, 'w').write('\n'.join(out) + '\n')
print('logical partitions now erofs:', ', '.join(changed))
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

# --- Stage 5: ext4 revert + complete decrypt chain (2026-12-19) -------
# Stage 4 test (build #17): menu/brightness/SD ok, but every logical
# mount failed "Invalid argument", decrypt password always failed,
# /persist EBUSY, no MTP. Root causes found offline:
#  * Stock kernel has NO erofs (# CONFIG_EROFS_FS is not set) and every
#    stock fstab (recovery + boot) lists the logical partitions ext4.
#    Stage 3's ext4->erofs conversion is therefore wrong; revert it.
#  * keymaster-4-0 could not start: libkeymaster4.so (and its
#    libpuresoftkeymasterdevice.so) never made it into the tree, and
#    gatekeeperd + libgatekeeper_aidl.so were missing too. Those four
#    stock blobs must be added under recovery/root/system/{bin,lib64}
#    (see stage5/blobs in the handoff); fail the build if absent.
#  * init already mounts persist at /mnt/vendor/persist for the
#    Trustonic mcRegistry, so TWRP mounting /persist again gets EBUSY.
#    Make /persist an emmc image entry (backup/flash, no mount).
#  * No twrp.flags / mounttodecrypt yet: mounting the vendor partition
#    over the /vendor -> system/vendor symlink covers the HAL blobs.
#    Crypto BoardConfig flags already exist in the original tree, so
#    the old stage-5 block (duplicate flags, erofs twrp.flags,
#    mounttodecrypt, wrong BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST)
#    is removed. Relocating HALs out of system/vendor + mounttodecrypt
#    is stage 6, only if stage 5 decrypt still fails.
if [ "$STAGE" -ge 5 ]; then
  python3 - "$FSTAB" <<'PYEOF'
import re, sys
path = sys.argv[1]
out = []
for line in open(path).read().splitlines():
    # logical partitions back to ext4 (kernel has no erofs)
    line = re.sub(r'^(\S+\s+)erofs(\s+\S+\s+flags=.*logical.*)$', r'\1ext4\2', line)
    # persist: image entry, init already mounts it for mcRegistry
    line = re.sub(r'^/persist\s+ext4\s+(/dev/block/by-name/persist)\s+flags=.*$',
                  r'/persist        emmc    \1          flags=display="Persist";backup=1;flashimg=1', line)
    out.append(line)
open(path, 'w').write('\n'.join(out) + '\n')
print('stage5: logical partitions ext4, /persist emmc image')
PYEOF
  for f in "$ROOT/system/bin/gatekeeperd" \
           "$ROOT/system/lib64/libkeymaster4.so" \
           "$ROOT/system/lib64/libpuresoftkeymasterdevice.so" \
           "$ROOT/system/lib64/libgatekeeper_aidl.so"; do
    [ -f "$f" ] || { echo "ERROR: stage 5 needs stock blob $f" >&2; exit 1; }
  done
  if ! grep -q 'cph2269-stage5-gatekeeperd' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage5-gatekeeperd (stock service, was missing)
service gatekeeperd /system/bin/gatekeeperd /data/misc/gatekeeper
    seclabel u:r:recovery:s0
EOF
  fi
fi

# --- Stage 6: ro logical mounts + vendor mountpoint (2026-12-19) ------
# Stage 5 device test over ADB (Windows adb server via Tailscale):
#  * mount -t ext4 -o ro /dev/block/dm-1 works, contents readable.
#    GUI mount still "Invalid argument": TWRP mounts logical rw, OEM
#    logical ext4 (shared_blocks/verity) refuses rw with EINVAL.
#    Fix: fsflags=ro on every logical partition.
#  * keymaster/gatekeeper/mobicore/cryptoeng all running in stage 5,
#    but /vendor in the ramdisk became an EMPTY directory: TWRP
#    replaced the vendor -> system/vendor symlink with its mountpoint
#    folder, hiding manifest + HAL blobs under /vendor. Metadata
#    decrypt still produced block device 'error'.
#    Fix: mount the vendor partition at /vendor_root so /vendor stays
#    the symlink to the ramdisk HAL blobs.
#  * gatekeeperd was restarting: /data/misc/gatekeeper did not exist.
#    Creating it manually made gatekeeperd stay running.
#    Fix: mkdir it in init before services start.
if [ "$STAGE" -ge 6 ]; then
  python3 - "$FSTAB" <<'PYEOF'
import re, sys
path = sys.argv[1]
out = []
for line in open(path).read().splitlines():
    if 'logical' in line and 'flags=' in line and 'fsflags=ro' not in line:
        line = line.rstrip() + ';fsflags=ro'
    # vendor partition mounts at /vendor_root, /vendor stays symlink
    line = re.sub(r'^/vendor(\s+ext4\s+vendor\s+flags=)', r'/vendor_root\1', line)
    out.append(line)
open(path, 'w').write('\n'.join(out) + '\n')
print('stage6: logical fsflags=ro, vendor at /vendor_root')
PYEOF
  if ! grep -q 'cph2269-stage6-gatekeeper-dir' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage6-gatekeeper-dir
on init
    mkdir /data/misc 0771 root root
    mkdir /data/misc/gatekeeper 0770 root root
EOF
  fi
fi

# --- Stage 7: HAL relocation out of /vendor (2026-12-19) ---------------
# Stage 6 device test: system/product/odm/my_product/metadata/cache
# mount (fsflags=ro works), but vendor_root failed "Block device
# required" - TWRP prepares logical partitions by mountpoint name,
# so vendor must mount at /vendor. Metadata decrypt still produced
# block device 'error' with every HAL service running: TWRP replaces
# the /vendor -> system/vendor symlink with its mountpoint folder,
# so /vendor/app/mcRegistry trustlets and the vendor VINTF manifest
# vanish before keymaster opens its TEE session for the metadata key.
# Fix: vendor back to /vendor (fsflags=ro kept), and every HAL path
# the decrypt chain needs moves under /system/vendor, which no
# mountpoint covers. VINTF manifest also copied to system/etc/vintf
# where hwservicemanager always reads it.
if [ "$STAGE" -ge 7 ]; then
  python3 - "$FSTAB" "$INIT" <<'PYEOF'
import re, sys
fstab, init = sys.argv[1], sys.argv[2]
out = []
for line in open(fstab).read().splitlines():
    line = re.sub(r'^/vendor_root(\s+ext4\s+vendor\s+flags=)', r'/vendor\1', line)
    out.append(line)
open(fstab, 'w').write('\n'.join(out) + '\n')
txt = open(init).read()
# Idempotent: workflow applies fixes twice. Bare /vendor paths move
# under /system/vendor; already-relocated paths must not double.
txt = txt.replace('/system/system/vendor/', '/system/vendor/')
txt = re.sub(r'(?<!/system)/vendor/bin/mcDriverDaemon',
             '/system/vendor/bin/mcDriverDaemon', txt)
txt = re.sub(r'(?<!/system)/vendor/app/mcRegistry/',
             '/system/vendor/app/mcRegistry/', txt)
txt = re.sub(r'(?<!/system)/vendor/bin/hw/android.hardware.gatekeeper@1.0-service',
             '/system/vendor/bin/hw/android.hardware.gatekeeper@1.0-service', txt)
assert '/system/system/vendor' not in txt, 'double system prefix in init rc'
open(init, 'w').write(txt)
print('stage7: vendor at /vendor, HAL paths under /system/vendor')
PYEOF
  mkdir -p "$ROOT/system/etc/vintf"
  cp -f "$ROOT/system/vendor/etc/vintf/manifest.xml" \
        "$ROOT/system/etc/vintf/manifest.xml"
  for f in "$ROOT/system/vendor/bin/mcDriverDaemon" \
           "$ROOT/system/vendor/etc/vintf/manifest.xml" \
           "$ROOT/system/etc/vintf/manifest.xml"; do
    [ -f "$f" ] || { echo "ERROR: stage 7 needs $f" >&2; exit 1; }
  done
fi

# --- Stage 8: stock security patch level (2026-12-19) ------------------
# Stage 7 device test: vendor mounts, decrypt still fails with every
# HAL running. BoardConfig used the common TWRP trick SPL 2099-12-31;
# Trustonic keymaster on MTK can refuse to unwrap the metadata key
# when recovery SPL does not match the SPL the key was created with
# (prepdecrypt on other devices rewrites props to stock values).
# Stock A.05 SPL confirmed on device: 5 August 2021.
if [ "$STAGE" -ge 8 ]; then
  python3 - "$BOARD" <<'PYEOF'
import re, sys
board = sys.argv[1]
txt = open(board).read()
txt = re.sub(r'^PLATFORM_SECURITY_PATCH\s*:=.*$',
             'PLATFORM_SECURITY_PATCH := 2021-08-05', txt, flags=re.M)
txt = re.sub(r'^VENDOR_SECURITY_PATCH\s*:=.*$',
             'VENDOR_SECURITY_PATCH := 2021-08-05', txt, flags=re.M)
open(board, 'w').write(txt)
print('stage8: SPL set to stock 2021-08-05')
PYEOF
fi

# --- Stage 9: fix double /system prefix, ext4 data fallback -----------
# Live ADB diag stage8 (2026-12-19): init rc had /system/system/vendor
# paths because stage7 replace ran twice in the workflow and was not
# idempotent; mobicore + gatekeeper HAL never started, metadata key
# unwrap always failed. Stage7 replace is now idempotent (above).
# Format Data reformats userdata as ext4 while fstab expects f2fs, so
# add an ext4 /data fallback line for post-format mounting.
if [ "$STAGE" -ge 9 ]; then
  python3 - "$FSTAB" "$INIT" <<'PYEOF'
import sys
fstab, init = sys.argv[1], sys.argv[2]
txt = open(init).read()
txt = txt.replace('/system/system/vendor/', '/system/vendor/')
assert '/system/system/vendor' not in txt
open(init, 'w').write(txt)
lines = open(fstab).read().splitlines()
if not any(l.startswith('/data') and ' ext4 ' in l for l in lines):
    lines.append('/data ext4 /dev/block/by-name/userdata flags=display="Data";backup=1')
    open(fstab, 'w').write('\n'.join(lines) + '\n')
print('stage9: init paths fixed, ext4 data fallback added')
PYEOF
fi

# --- Stage 10: metadata encryption bundle (2026-12-19) ----------------
# Stage9 live diag: every HAL running, SPL correct, metadata key
# unwrap still returns error. Bundle everything known at once instead
# of one variable per build:
# 1. fstab /data gets metadata_encryption=aes-256-xts flag (stock
#    vold does not need it, TWRP reads it to drive metadata decrypt).
# 2. BoardConfig crypto flags asserted present.
# 3. ro.crypto.metadata.enabled=true set on init.
# 4. HAL chain (re)started when hwservicemanager is running, so
#    registration cannot race the service manager.
if [ "$STAGE" -ge 10 ]; then
  python3 - "$FSTAB" "$BOARD" "$INIT" <<'PYEOF'
import re, sys
fstab, board, init = sys.argv[1], sys.argv[2], sys.argv[3]
out = []
for line in open(fstab).read().splitlines():
    if line.startswith('/data') and ' f2fs ' in line and 'metadata_encryption=' not in line:
        line = line.replace('keydirectory=/metadata/vold/metadata_encryption',
                            'metadata_encryption=aes-256-xts;keydirectory=/metadata/vold/metadata_encryption')
    out.append(line)
open(fstab, 'w').write('\n'.join(out) + '\n')
txt = open(board).read()
for flag in ['TW_INCLUDE_CRYPTO := true',
             'TW_INCLUDE_CRYPTO_FBE := true',
             'TW_INCLUDE_FBE_METADATA_DECRYPT := true',
             'BOARD_USES_METADATA_PARTITION := true',
             'TW_USE_FSCRYPT_POLICY := 2']:
    name = flag.split(' ')[0]
    if not re.search(r'^' + name + r'\s*[:?]?=', txt, flags=re.M):
        txt += '\n' + flag + '\n'
open(board, 'w').write(txt)
txt = open(init).read()
if 'cph2269-stage10-metadata' not in txt:
    txt += '''
# cph2269-stage10-metadata
on init
    setprop ro.crypto.metadata.enabled true

on property:init.svc.hwservicemanager=running
    start mobicore
    start keymaster-4-0
    start vendor.gatekeeper-1-0
    start hal_cryptoeng_oppo
    start gatekeeperd
'''
open(init, 'w').write(txt)
print('stage10: metadata bundle applied')
PYEOF
fi

# --- Stage 11: Gemini bundle (2026-12-19) -----------------------------
# Stage10 live diag + Gemini review: failure is before PIN, metadata
# unwrap. Bundle: official keystore service with its data dir, strict
# HAL order (mobicore first, then keymaster/gatekeeper/cryptoeng),
# full crypto props. metadata_encryption flag kept (stage9 without
# it also failed).
if [ "$STAGE" -ge 11 ]; then
  python3 - "$INIT" <<'PYEOF'
import sys
init = sys.argv[1]
txt = open(init).read()
if 'cph2269-stage11-gemini' not in txt:
    txt += '''
# cph2269-stage11-gemini
on init
    mkdir /data/misc/keystore 0700 root root
    setprop ro.crypto.version 2
    setprop ro.crypto.fbe.version 2
    setprop ro.build.version.release 11
    setprop ro.build.version.sdk 30

service keystore /system/bin/keystore /data/misc/keystore
    seclabel u:r:recovery:s0

on property:init.svc.mobicore=running
    start keymaster-4-0
    start vendor.gatekeeper-1-0
    start hal_cryptoeng_oppo
    start gatekeeperd
    start keystore
'''
open(init, 'w').write(txt)
print('stage11: gemini bundle applied')
PYEOF
fi

# --- Stage 12: system vold + para flag clear (2026-12-19) -------------
# Stage11 still fails metadata unwrap with every HAL + keystore
# running; manifest declares keymaster 4.0 default correctly.
# Gemini round 2: try TW_CRYPTO_USE_SYSTEM_VOLD so stock vold code
# handles MTK inlinecrypt metadata mapping. Also clear the
# boot-recovery flag in para on boot so Reboot System works like
# stock recovery (flag verified live in para, stock clears it).
if [ "$STAGE" -ge 12 ]; then
  python3 - "$BOARD" "$INIT" <<'PYEOF'
import re, sys
board, init = sys.argv[1], sys.argv[2]
txt = open(board).read()
if not re.search(r'^TW_CRYPTO_USE_SYSTEM_VOLD\s*[:?]?=', txt, flags=re.M):
    txt += '\nTW_CRYPTO_USE_SYSTEM_VOLD := true\n'
open(board, 'w').write(txt)
txt = open(init).read()
if 'cph2269-stage12-para' not in txt:
    txt += '''
# cph2269-stage12-para
on boot
    exec u:r:recovery:s0 root root -- /system/bin/sh -c "dd if=/dev/zero of=/dev/block/by-name/para bs=4096 count=1 2>/dev/null; sync"
'''
open(init, 'w').write(txt)
print('stage12: system vold + para clear applied')
PYEOF
fi

# --- Stage 13: Trustonic tee/soter services (2026-12-19) -------------
# Reference MT6761 Trustonic TWRP: order persist -> mcDriverDaemon ->
# vendor.trustonic.tee -> teeregistry -> keymaster. Our tree never had
# tee/soter services; blobs pulled from stock vendor partition into
# patches/stage13-blobs. Stock rc: service tee-1-1, class hal.
if [ "$STAGE" -ge 13 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  mkdir -p "$ROOT/system/vendor/bin/hw" "$ROOT/system/vendor/lib64"
  cp -f "$SCRIPT_DIR/stage13-blobs/hw/"* "$ROOT/system/vendor/bin/hw/"
  cp -f "$SCRIPT_DIR/stage13-blobs/lib64/"* "$ROOT/system/vendor/lib64/"
  chmod 755 "$ROOT/system/vendor/bin/hw/vendor.trustonic.tee@1.1-service" \
            "$ROOT/system/vendor/bin/hw/vendor.trustonic.soter@1.0-service"
  if ! grep -q 'cph2269-stage13-tee' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage13-tee (stock Trustonic services, were missing)
service tee-1-1 /system/vendor/bin/hw/vendor.trustonic.tee@1.1-service
    seclabel u:r:recovery:s0
    user system
    group system
    disabled

service soter-1-0 /system/vendor/bin/hw/vendor.trustonic.soter@1.0-service
    seclabel u:r:recovery:s0
    user system
    group system
    disabled

on property:init.svc.mobicore=running
    start tee-1-1
    start soter-1-0
EOF
  fi
fi

# --- Stage 14: drop system vold (build error) -------------------------
# Build #25 stage12 failed: init.recovery.vold_decrypt.rc unexpected
# LOCAL_MODULE_CLASS for prebuilts RECOVERY_EXECUTABLES. System vold
# path is incompatible with this minimal manifest; remove the flag,
# keep tee/soter from stage13 as the decrypt fix under test.
if [ "$STAGE" -ge 14 ]; then
  sed -i '/^TW_CRYPTO_USE_SYSTEM_VOLD/d' "$BOARD"
fi

# --- Stage 15: hidl memory libs for tee/soter (2026-12-19) -----------
# Stage14 live diag: tee-1-1/soter-1-0 restarting, CANNOT LINK
# libhidlmemory.so, then android.hidl.allocator/memory/token chain.
# Verified live by copying from stock system lib64 until linking
# succeeded. Blobs in patches/stage15-blobs/lib64, copied to both
# system/lib64 and system/vendor/lib64.
if [ "$STAGE" -ge 15 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  mkdir -p "$ROOT/system/lib64" "$ROOT/system/vendor/lib64"
  cp -f "$SCRIPT_DIR/stage15-blobs/lib64/"* "$ROOT/system/lib64/"
  cp -f "$SCRIPT_DIR/stage15-blobs/lib64/"* "$ROOT/system/vendor/lib64/"
  # allocator service + manifest fragments (register fix, bundled)
  mkdir -p "$ROOT/system/bin/hw" "$ROOT/system/etc/vintf/manifest" "$ROOT/system/vendor/etc/vintf/manifest"
  cp -f "$SCRIPT_DIR/stage15-blobs/hw/"* "$ROOT/system/bin/hw/"
  chmod 755 "$ROOT/system/bin/hw/android.hidl.allocator@1.0-service"
  cp -f "$SCRIPT_DIR/stage15-blobs/manifest/android.hidl.allocator@1.0-service.xml" "$ROOT/system/etc/vintf/manifest/"
  cp -f "$SCRIPT_DIR/stage15-blobs/manifest/manifest_soter.xml" "$ROOT/system/vendor/etc/vintf/manifest/"
  if ! grep -q 'cph2269-stage15-alloc' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage15-alloc (stock hidl allocator service)
service hidl_memory /system/bin/hw/android.hidl.allocator@1.0-service
    seclabel u:r:recovery:s0
    user system
    group system
    disabled

on property:init.svc.hwservicemanager=running
    start hidl_memory
EOF
  fi
fi

# --- Stage 16: keymaster attestation + soter lib (2026-12-19) --------
# Stage15: every HAL running, metadata still error. Remaining missing
# stock service: keymaster_attestation-1-1, plus vendor.qti soter lib.
if [ "$STAGE" -ge 16 ] && [ "$STAGE" -le 17 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  mkdir -p "$ROOT/system/vendor/bin/hw" "$ROOT/system/vendor/lib64" "$ROOT/system/lib64"
  cp -f "$SCRIPT_DIR/stage16-blobs/hw/"* "$ROOT/system/vendor/bin/hw/"
  chmod 755 "$ROOT/system/vendor/bin/hw/vendor.mediatek.hardware.keymaster_attestation@1.1-service"
  cp -f "$SCRIPT_DIR/stage16-blobs/lib64/"* "$ROOT/system/vendor/lib64/"
  cp -f "$SCRIPT_DIR/stage16-blobs/lib64/"* "$ROOT/system/lib64/"
  if ! grep -q 'cph2269-stage16-attest' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage16-attest (stock keymaster attestation service)
service keymaster_attestation-1-1 /system/vendor/bin/hw/vendor.mediatek.hardware.keymaster_attestation@1.1-service
    seclabel u:r:recovery:s0
    user system
    group system
    disabled

on property:init.svc.mobicore=running
    start keymaster_attestation-1-1
EOF
  fi
fi

# --- Stage 17: vold + kmsetkey bundle (2026-12-19) ------------------
# Deep audit: metadata unwrap error, no vold/prepdecrypt in ramdisk,
# kmsetkey trustonic missing. Bundle stock vold, libkeystore-engine,
# kmsetkey libs, crypto.ready prop, metadata flags.
if [ "$STAGE" -eq 17 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  mkdir -p "$ROOT/system/bin" "$ROOT/system/lib64" "$ROOT/system/vendor/lib64/hw" "$ROOT/system/vendor/lib64"
  cp -f "$SCRIPT_DIR/stage17-blobs/bin/vold" "$ROOT/system/bin/vold"
  chmod 755 "$ROOT/system/bin/vold"
  cp -f "$SCRIPT_DIR/stage17-blobs/lib64/"* "$ROOT/system/lib64/"
  cp -f "$SCRIPT_DIR/stage17-blobs/lib64/"* "$ROOT/system/vendor/lib64/"
  cp -f "$SCRIPT_DIR/stage17-blobs/hw/"* "$ROOT/system/vendor/lib64/hw/"
  for flag in 'BOARD_USES_METADATA_PARTITION := true' 'BOARD_OWNS_METADATA_PARTITION := true' 'TARGET_HW_DISK_ENCRYPTION := true'; do
    grep -q "^${flag%% *}" "$BOARD" || echo "$flag" >> "$BOARD"
  done
  if ! grep -q 'cph2269-stage17-vold' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage17-vold (stock vold + crypto.ready)
service vold /system/bin/vold
    seclabel u:r:recovery:s0
    user root
    group root system
    disabled

on property:init.svc.hwservicemanager=running
    setprop crypto.ready 1
    start vold
EOF
  fi
fi

# --- Stage 18: fix ReadDefaultFstab() + clean Stage 15 base (2026-12-19) ---
# Root causes verified live on CPH2269 (498STCONNZ7T7S65):
#  * Stage 17 hung at Oppo logo: overwrote TWRP core /system/lib64/ libs
#    (libsysutils.so, libhardware_legacy.so, libdiskconfig.so, etc.) and
#    launched stock /system/bin/vold as u:r:recovery:s0. Stage 18 builds
#    cleanly on Stage 15 (which boots to TWRP with all HALs running).
#  * Stage 15 recovery.log showed:
#      I:failed to read default fstab
#      I:Successfully decrypted metadata encrypted data partition with new block device: 'error'
#    In twrp-11 crypto/fscrypt/MetadataCrypt.cpp, ReadDefaultFstab()
#    returning false makes fscrypt_mount_metadata_encrypted() return -1,
#    which casts to bool true and leaves crypto_blkdev as 'error' before
#    Keymaster is ever called!
# Fix: ship stock fs_mgr-format fstab.mt6765 at both /fstab.mt6765 and
# /system/etc/fstab.mt6765 (never covered by /vendor mount), and set
# ro.crypto.dm_default_key.options_format.version=2 / first_api_level=30.
if [ "$STAGE" -ge 18 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  mkdir -p "$ROOT/system/etc"
  cp -f "$SCRIPT_DIR/stage18-fstab/fstab.mt6765" "$ROOT/fstab.mt6765"
  cp -f "$SCRIPT_DIR/stage18-fstab/fstab.mt6765" "$ROOT/system/etc/fstab.mt6765"
  if ! grep -q 'cph2269-stage18-default-fstab' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage18-default-fstab
on init
    setprop ro.product.first_api_level 30
    setprop ro.crypto.dm_default_key.options_format.version 2
EOF
  fi
fi

# --- Stage 19: dual-fstab layout (PROVEN LIVE) + stock crypto props ----
# Live proof on CPH2269 (Stage 18 RAM test):
#   libfs_mgr ReadDefaultFstab() reads /etc/recovery.fstab (fs_mgr format),
#   while twrp.cpp prefers /etc/twrp.fstab (TWRP format). When we put
#   stock fstab.mt6765 at /system/etc/recovery.fstab and TWRP-format fstab
#   at /system/etc/twrp.fstab, TWRP immediately decrypted metadata via
#   Trustonic Keymaster 4.0 and mounted /dev/block/dm-13 at /data!
# Also add the three missing stock crypto properties from live Android 11
# for fscrypt_initialize_systemwide_keys().
if [ "$STAGE" -ge 19 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  mkdir -p "$ROOT/system/etc"
  # Idempotent: only save TWRP-format fstab before replacing recovery.fstab.
  if ! grep -q 'first_stage_mount' "$FSTAB"; then
    cp -f "$FSTAB" "$ROOT/system/etc/twrp.fstab"
  fi
  cp -f "$SCRIPT_DIR/stage18-fstab/fstab.mt6765" "$FSTAB"
  cp -f "$SCRIPT_DIR/stage18-fstab/fstab.mt6765" "$ROOT/system/etc/recovery.fstab"
  if ! grep -q 'cph2269-stage19-crypto-props' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage19-crypto-props (from live stock Android 11 getprop)
on init
    setprop ro.crypto.uses_fs_ioc_add_encryption_key true
    setprop ro.crypto.volume.filenames_mode aes-256-cts
    setprop ro.crypto.support_metadata_encrypt true
EOF
  fi
fi

# --- Stage 20: ConfigFS MTP (mtp.gs0) + logcat for FBE diag -----------
# Live Stage 19 findings on CPH2269:
#  * /init.recovery.usb.rc still used legacy /sys/class/android_usb/android0/,
#    while stock Android 11 uses ConfigFS (/config/usb_gadget/g1/) with
#    mtp.gs0, VID 0x22d9, PID 0x2765 (mtp,adb), controller musb-hdrc.
#  * Metadata decrypt (/dev/block/dm-13) and /data mount WORK; remaining
#    failure is fscrypt_initialize_systemwide_keys() with no logcat binary
#    present in minimal twrp-11. Enable TWRP_INCLUDE_LOGCAT + TARGET_USES_LOGD
#    to read the exact FsCrypt/Keymaster LOG(ERROR) on next boot.
if [ "$STAGE" -ge 20 ]; then
  grep -q '^TWRP_INCLUDE_LOGCAT' "$BOARD" || echo 'TWRP_INCLUDE_LOGCAT := true' >> "$BOARD"
  grep -q '^TARGET_USES_LOGD' "$BOARD" || echo 'TARGET_USES_LOGD := true' >> "$BOARD"
  if ! grep -q 'cph2269-stage20-mtp-logcat' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage20-mtp-logcat (stock ConfigFS mtp.gs0 + Oppo VID/PID)
on init
    mkdir /config/usb_gadget/g1/functions/mtp.gs0 0770 shell shell
    write /config/usb_gadget/g1/functions/mtp.gs0/os_desc/interface.MTP/compatible_id "MTP"

on property:sys.usb.config=mtp && property:sys.usb.configfs=1
    write /config/usb_gadget/g1/UDC "none"
    rm /config/usb_gadget/g1/configs/b.1/f1
    rm /config/usb_gadget/g1/configs/b.1/f2
    write /config/usb_gadget/g1/idVendor 0x22d9
    write /config/usb_gadget/g1/idProduct 0x2764
    write /config/usb_gadget/g1/configs/b.1/strings/0x409/configuration "mtp"
    write /config/usb_gadget/g1/os_desc/use 1
    symlink /config/usb_gadget/g1/functions/mtp.gs0 /config/usb_gadget/g1/configs/b.1/f1
    write /config/usb_gadget/g1/UDC ${sys.usb.controller}
    setprop sys.usb.state ${sys.usb.config}

on property:sys.usb.config=mtp,adb && property:sys.usb.configfs=1
    start adbd

on property:sys.usb.ffs.ready=1 && property:sys.usb.config=mtp,adb && property:sys.usb.configfs=1
    write /config/usb_gadget/g1/UDC "none"
    rm /config/usb_gadget/g1/configs/b.1/f1
    rm /config/usb_gadget/g1/configs/b.1/f2
    write /config/usb_gadget/g1/idVendor 0x22d9
    write /config/usb_gadget/g1/idProduct 0x2765
    write /config/usb_gadget/g1/configs/b.1/strings/0x409/configuration "mtp_adb"
    write /config/usb_gadget/g1/os_desc/use 1
    symlink /config/usb_gadget/g1/functions/mtp.gs0 /config/usb_gadget/g1/configs/b.1/f1
    symlink /config/usb_gadget/g1/functions/ffs.adb /config/usb_gadget/g1/configs/b.1/f2
    write /config/usb_gadget/g1/UDC ${sys.usb.controller}
    setprop sys.usb.state ${sys.usb.config}
EOF
  fi
fi

# --- Stage 21: install_keyring (FBE fix) + move mtp.gs0 to on boot -----
# Stage 20 live logcat proved Keymaster 4.0 + metadata (/dev/block/dm-13)
# + FBE key install ALL succeeded:
#   Installed fscrypt key with ref cfbf5d449c21332e862b78335c9b9b38 to /data
# and failed ONLY on:
#   Unable to find device keyring: Required key not available
# because install_keyring was never called (/proc/keys: _ses empty).
# Also mkdir mtp.gs0 ran in on init before configfs was mounted; moving
# it to on boot creates /dev/mtp_usb (verified live on kernel).
if [ "$STAGE" -ge 21 ]; then
  if ! grep -q 'cph2269-stage21-keyring-mtp' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage21-keyring-mtp (fix fscrypt session keyring + configfs MTP timing)
on init
    install_keyring

on boot
    mkdir /config/usb_gadget/g1/functions/mtp.gs0 0770 shell shell
    write /config/usb_gadget/g1/functions/mtp.gs0/os_desc/interface.MTP/compatible_id "MTP"
EOF
  fi
fi

# --- Stage 22: trustlets in /system/app/mcRegistry + keystore_auth -----
# Stage 21 live logcat proved BOTH remaining issues down to the exact line:
#  1) TeeMcDaemon: Cannot open trustlet /data/vendor/mcRegistry/07061000...tlbin
#     and TlcTeeGatekeeper: mcOpenSession returned error=0x10.
#     mcDriverDaemon searches /system/app/mcRegistry (never covered by /vendor).
#     Verified live: copying *.tlbin and *.tabin to /system/app/mcRegistry made
#     tlTeeGatekeeper TA 100.258 open and verify PIN cleanly!
#  2) init: Could not find 'keystore_auth' for ctl.start from /system/bin/recovery.
#     /system/bin/keystore_auth already exists in twrp-11; declare its service.
# Also copy libMcTeeSoter.so into /system/lib64 so soter-1-0 stops restarting.
if [ "$STAGE" -ge 22 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  mkdir -p "$ROOT/system/app/mcRegistry" "$ROOT/system/lib64"
  cp -f "$ROOT/system/vendor/app/mcRegistry/"*.tlbin "$ROOT/system/app/mcRegistry/" 2>/dev/null || true
  cp -f "$ROOT/system/vendor/app/mcRegistry/"*.tabin "$ROOT/system/app/mcRegistry/" 2>/dev/null || true
  if [ -f "$SCRIPT_DIR/stage13-blobs/lib64/libMcTeeSoter.so" ]; then
    cp -f "$SCRIPT_DIR/stage13-blobs/lib64/libMcTeeSoter.so" "$ROOT/system/lib64/"
  fi
  if ! grep -q 'cph2269-stage22-keystore-auth' "$INIT"; then
    cat >> "$INIT" <<'EOF'

# cph2269-stage22-keystore-auth (required by TWRP FBE PIN/password decrypt)
service keystore_auth /system/bin/keystore_auth
    oneshot
    user system
    group root
    disabled
    seclabel u:r:recovery:s0
EOF
  fi
fi

# --- Stage 23: keystore /tmp/misc/keystore (FULL FBE FIX) + universal MTP ---
# Stage 22 LIVE PROOF on CPH2269:
#   TWRP copies & renames 1000_USRPKEY_synthetic_password_* -> 0_USRPKEY_*
#   into /tmp/misc/keystore/, while our Stage 11 service pointed keystore at
#   /data/misc/keystore! Switching keystore to /tmp/misc/keystore (started on
#   demand by TWRP) made `twrp decrypt 797979` print:
#     User 0 Decrypted Successfully
#     Data successfully decrypted
#   and decrypted ALL folders in /data/media/0/ (Android, DCIM, Download, ...)!
# Also:
#   - Use universal Android MTP VID/PID (0x18d1:0x4ee1 / 0x4ee2) so Windows
#     recognizes MTP out-of-the-box without a '?' unknown device warning.
#   - Remove unused soter-1-0 start (was restarting on missing qti soter lib).
if [ "$STAGE" -ge 23 ]; then
  python3 - "$INIT" <<'PYEOF'
import re, sys
path = sys.argv[1]
txt = open(path).read()

# 1. Point keystore at /tmp/misc/keystore, let TWRP start it via ctl.start.
txt = re.sub(
    r'service keystore /system/bin/keystore /data/misc/keystore\n\s*seclabel u:r:recovery:s0',
    'service keystore /system/bin/keystore /tmp/misc/keystore\n'
    '    user root\n'
    '    group root drmrpc readproc\n'
    '    disabled\n'
    '    seclabel u:r:recovery:s0',
    txt
)
txt = re.sub(r'\n\s*start keystore\b', '', txt)

# 2. Stop restarting unused soter-1-0 service (not used by Keymaster/Gatekeeper/FBE).
txt = re.sub(r'\n\s*start soter-1-0\b', '', txt)

# 3. Universal Google MTP/MTP+ADB VID/PID for plug-and-play Windows support.
txt = txt.replace('write /config/usb_gadget/g1/idVendor 0x22d9',
                  'write /config/usb_gadget/g1/idVendor 0x18d1')
txt = txt.replace('write /config/usb_gadget/g1/idProduct 0x2764',
                  'write /config/usb_gadget/g1/idProduct 0x4ee1')
txt = txt.replace('write /config/usb_gadget/g1/idProduct 0x2765',
                  'write /config/usb_gadget/g1/idProduct 0x4ee2')

if 'cph2269-stage23-final' not in txt:
    txt += '\n# cph2269-stage23-final\non init\n    mkdir /tmp/misc 0771 root root\n    mkdir /tmp/misc/keystore 0700 root root\n'

open(path, 'w').write(txt)
print('stage23: keystore -> /tmp/misc/keystore, universal MTP 0x18d1:0x4ee2, drop soter-1-0 start')
PYEOF
fi

# --- Stage 24: final branding (TW_DEVICE_VERSION := BANKOR) ------------
# Stage 23 verified 100% live on CPH2269:
#   - Normal Android boot OK (sys.boot_completed=1)
#   - Cold adb reboot recovery OK
#   - Full FBE v2 + metadata decrypt OK (User 0 Decrypted Successfully)
#   - /data/media/0/ completely decrypted (Android, DCIM, Download, ...)
#   - Universal MTP 0x18d1:0x4ee2 active (mtp,adb)
#   - Clean logs (no soter-1-0 restart spam)
if [ "$STAGE" -ge 24 ]; then
  sed -i '/^TW_DEVICE_VERSION/d' "$BOARD"
  echo 'TW_DEVICE_VERSION := BANKOR' >> "$BOARD"
fi

echo "CPH2269 stage $STAGE: done"
