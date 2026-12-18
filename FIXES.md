# CPH2269 TWRP fixes — staged (2026-12-18)

## Regression

- Build #6 (`57fd3e8`, first successful build): TWRP menu opens, touch works.
  Brightness dark, logical partitions fail to mount, `/data` cannot decrypt.
- Build #11 (`9dd3b77`): stuck on TeamWin splash, never reaches menu.

Between them, all at once: `recovery.fstab` rewritten from TWRP format to
fs_mgr format with erofs logical partitions, `twrp.flags` with
`mounttodecrypt`, vendor blobs moved to `recovery/root/system/vendor`
(`vendor -> system/vendor`), by-name symlink + brightness write in init,
dynamic-partition list, `dtb.img -> dtb.dtb` copy. Any mount/decrypt step
can block TWRP startup before the GUI — notably mounting the vendor
partition over `/vendor` covers the HAL blobs under `system/vendor`.

## Staged builds (workflow input `stage`, default 1)

Flash in order; only move up when the menu still opens.

| Stage | Adds | Expect |
|---|---|---|
| 1 | nothing — tree exactly as build #6, vendor blobs excluded | menu + touch (safe fallback) |
| 2 | brightness: `TW_MAX_BRIGHTNESS=2047` + init write 1024 | brighter menu |
| 3 | mount: logical partitions ext4 -> erofs in original TWRP-format fstab | `/system_root` `/vendor` `/product` `/my_*` mount |
| 4 | vendor HAL blobs (`system/vendor`, `vendor -> system/vendor`) + by-name symlink | decrypt attempt with real gatekeeper/mobicore; MTP internal storage if decrypt works |
| 5 | decrypt: FBE metadata flag + `twrp.flags` `mounttodecrypt` | last step; if this hangs, HALs must move out from under `/vendor` into `system/bin`+`system/lib64` first |

MTP is not excluded (`TARGET_USE_CUSTOM_LUN_FILE_PATH` set); internal-storage
MTP needs `/data` decrypted, external SD/USB-OTG MTP does not.
Metadata partition is `md_udc` (`/metadata`), not `metadata`.

## Fast validation

`patches/validate-cph2269.sh` runs in the workflow before the repo sync
(throwaway extraction) and is stage-aware: stages <5 must contain no
`mounttodecrypt`/`twrp.flags`, stages <4 no vendor HAL blobs, stage <3 no
erofs logical lines, fstab stays TWRP format at every stage. All five
stages pass locally against the extracted device tree.

Artifacts are named `twrp-CPH2269-recovery-stage<N>`.
