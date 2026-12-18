# CPH2269 TWRP fixes (2026-12-18)

On-device test by Renaldi: touchscreen works, brightness dark,
`/vendor`, `/system_root`, `/odm`, `/my_product`, `/product` mount
`Invalid argument`, `/data` `No such file or directory`,
`cannot decrypt adopted storage`, `unable to mount storage`,
`/persist` busy.

Fixes live in `patches/apply-cph2269-fixes.sh`, applied by
`.github/workflows/build.yml` to the extracted device tree
(`twrp-device-tree-CPH2269.zip`) before building:

- Brightness: `TW_BRIGHTNESS_PATH=/sys/class/leds/lcd-backlight/brightness`,
  secondary leds-mt65xx path, `TW_MAX_BRIGHTNESS=2047`,
  `TW_DEFAULT_BRIGHTNESS=1024` (mt6765 backlight is 0..2047, not 0..255).
- Dynamic partitions: `recovery.fstab` rewritten in fs_mgr format;
  logical `system`(/system_root), `vendor`, `product`, `my_product`,
  `my_odm`(/odm) get `ro,barrier=1` + `wait,logical,first_stage_mount`
  (ext4 stock, erofs fallback lines); BOARD_DYNAMIC_PARTITIONS_PARTITION_LIST stays system/vendor/product only (AOSP rejects my_product/my_odm there); Oppo partitions are handled via fstab/twrp.flags only, not
  `my_product my_odm`.
- Data / FBE v2: `/data` f2fs with
  `fileencryption=aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized`,
  `keydirectory=/metadata/vold/metadata_encryption`,
  `metadata_encryption=aes-256-xts`; `/metadata` (md_udc)
  `first_stage_mount`; `TW_INCLUDE_CRYPTO_FBE`,
  `TW_INCLUDE_FBE_METADATA_DECRYPT`, `BOARD_USES_METADATA_PARTITION`,
  crypto blkdev/mnt/fs options, FBE props in device.mk.
- Persist: single mount at `/mnt/vendor/persist` (init already mounts
  it there); stale `/persist` fstab entry removed; `mounttodecrypt`
  in `twrp.flags`.
- Block devices: canonical `/dev/block/platform/bootdevice/by-name/*`
  everywhere plus `/dev/block/by-name` symlink in init rc
  (`/dev/block/by-name/userdata` did not exist).
- `recovery/root/system/etc/twrp.flags` added for backup/flash/display
  flags, readonly logical partitions, vendor/metadata/persist
  `mounttodecrypt`.

Build: GitHub Actions `Build TWRP CPH2269` (twrp-11), artifact
`twrp-CPH2269-recovery` with `recovery.img` + `recovery.img.sha256`.
