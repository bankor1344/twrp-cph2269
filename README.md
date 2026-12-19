# TWRP `3.7.0_11-BANKOR` for OPPO A16 (CPH2269)

Custom **TWRP `3.7.0_11-BANKOR`** (`twrp-11`) device tree, staged patches, dan workflow **GitHub Actions** untuk **OPPO A16 (`CPH2269` / `oppo6765` / `mt6765`)**.

> **Download langsung (tanpa login / tanpa run workflow):**  
> [Releases → `v1.0-BANKOR`](https://github.com/bankor1344/twrp-cph2269/releases/tag/v1.0-BANKOR) (`recovery.img` + `recovery.img.sha256`)

---

## Spesifikasi Perangkat

| Komponen | Detail |
|---|---|
| Perangkat | OPPO A16 (`CPH2269`) |
| SoC / Platform | MediaTek Helio G35 (`mt6765`) |
| Arsitektur | `arm64-v8a` (32-bit `armeabi-v7a`) |
| OS / SPL target | Android 11 (`RP1A.200720.011`, SPL `2021-08-05`) |
| Layar | `720×1600`, `portrait_hdpi`, backlight max `2047` |
| Kernel | Prebuilt stock `4.19.127+` (`Image.gz`, header v2 + DTBO) |
| Partisi | Dedicated `/recovery` (`102760448` byte), non-A/B, Dynamic Partitions (`super`) |
| Enkripsi | FBE v2 (`aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized`) + metadata (`md_udc`) |
| TEE / Security | Trustonic Kinibi (`mcDriverDaemon`, Keymaster 4.0, Gatekeeper 1.0) |

---

## Status Fitur

| Fitur | Status | Catatan |
|---|---|---|
| Boot ke menu TWRP | ✅ Jalan | Sejak Stage 15; diperbaiki lagi di Stage 18 setelah regresi Stage 17 |
| Layar sentuh & brightness | ✅ Jalan | `TW_MAX_BRIGHTNESS := 2047` |
| Mount partisi logis (`system`, `vendor`, `product`, `odm`, `my_product`) | ✅ Jalan | `ext4`, `fsflags=ro` (kernel stock tidak mengaktifkan EROFS) |
| Android normal tetap boot | ✅ Jalan | Tidak merusak `/data` maupun `/metadata` |
| Decrypt `/metadata` (`/dev/block/dm-13`) & mount `/data` | ✅ Jalan | Dual-fstab (Stage 19) + Trustonic Keymaster 4.0 |
| `fscrypt` session keyring & load DE keys | ✅ Jalan | `install_keyring` (Stage 21) |
| Decrypt FBE User 0 (PIN/Password/Tanpa Password) | ✅ Jalan | Terverifikasi live (Stage 22/23/24): `*.tlbin`/`*.tabin` di `/system/app/mcRegistry/`, `keystore_auth`, `keystore /tmp/misc/keystore` |
| USB ADB | ✅ Jalan | ConfigFS `musb-hdrc` |
| USB MTP (`mtp.gs0`) | ✅ Jalan | ConfigFS `mtp.gs0`, VID/PID universal `0x18d1:0x4ee1` / `0x4ee2` (plug-and-play Windows) |
| Install & Internal Storage | ✅ Jalan | Semua file & folder `/data/media/0/` tampil normal setelah decrypt |
| Backup & Restore | ✅ Jalan | Halaman `restore_keymaster` di tema bawaan tampak kosong (cukup geser *Swipe to Continue*) |
| `logd` / `logcat` | ✅ Jalan | Aktif sejak Stage 20 (`TWRP_INCLUDE_LOGCAT := true`) |
| Branding build | ✅ Jalan | `TW_DEVICE_VERSION := BANKOR` → tampil **`3.7.0_11-BANKOR`** |

---

## Ringkasan Perbaikan Penting (Stage)

Seluruh perubahan diterapkan secara bertahap lewat [`patches/apply-cph2269-fixes.sh`](patches/apply-cph2269-fixes.sh) dan divalidasi otomatis lewat [`patches/validate-cph2269.sh`](patches/validate-cph2269.sh).

| Stage | Perubahan Utama |
|---|---|
| `1–4` | Base menu, brightness `2047`, layout `system/vendor` + symlink `/vendor` |
| `5–7` | Revert logical ke `ext4`, `/persist` jadi `emmc`, `fsflags=ro`, relokasi HAL ke `/system/vendor` |
| `8–15` | SPL stock `2021-08-05`, Trustonic TEE + `hidl_memory` allocator & VINTF manifest |
| `18` | Membuang overwrite `/system/lib64/` & stock `vold` dari Stage 17 (penyebab stuck logo Oppo), menambah stock `fstab.mt6765` |
| `19` | **Dual-fstab permanen** (`/etc/recovery.fstab` = stock `fs_mgr`, `/etc/twrp.fstab` = format TWRP) + crypto props Android 11 → `/metadata` decrypt & `/dev/block/dm-13` mount sukses |
| `20` | ConfigFS MTP (`mtp.gs0`, Oppo VID/PID `0x22d9:0x2765`) + `TWRP_INCLUDE_LOGCAT := true` & `TARGET_USES_LOGD := true` |
| `21` | `install_keyring` di `on init` (fix `Unable to find device keyring` → 3 kunci `fscrypt` terpasang) + pindah `mkdir mtp.gs0` ke `on boot` (`/dev/mtp_usb` aktif) |
| `22` | Salin `*.tlbin`/`*.tabin` ke `/system/app/mcRegistry/` (fix `TlcTeeGatekeeper` `mcOpenSession 0x10`), tambah `service keystore_auth`, tambah `libMcTeeSoter.so` |
| `23` | **Fix `service keystore` → `/tmp/misc/keystore`** (full FBE decrypt `User 0 Decrypted Successfully`), MTP universal `0x18d1:0x4ee1`/`0x4ee2`, hentikan spam `soter-1-0` |
| `24` | Branding final **`TW_DEVICE_VERSION := BANKOR`** (`3.7.0_11-BANKOR`) |

---

## Cara Build (GitHub Actions)

1. Buka tab **Actions** → pilih workflow **Build TWRP CPH2269**.
2. Klik **Run workflow**.
3. Pilih nilai **`stage`** (disarankan stage terbaru yang sudah terverifikasi).
4. Tunggu build selesai (~10–14 menit).
5. Unduh artifact `twrp-CPH2269-recovery-stage<N>`, ekstrak, lalu verifikasi checksum:
   ```powershell
   Get-FileHash recovery.img -Algorithm SHA256
   Get-Content recovery.img.sha256
   ```

---

## Cara Flash & Test

> [!WARNING]
> Pastikan **bootloader sudah unlocked** dan kamu memiliki backup stock `boot.img`, `recovery.img`, serta `vbmeta*.img` sebelum mem-flash.

### Opsi A — Via Fastboot (Bootloader)
```bash
fastboot flash recovery recovery.img
fastboot reboot recovery
```

### Opsi B — Via ADB (Saat sudah berada di TWRP)
```bash
adb push recovery.img /tmp/recovery.img
adb shell "sha256sum /tmp/recovery.img"
adb shell "dd if=/tmp/recovery.img of=/dev/block/by-name/recovery bs=4M && sync"
adb shell "sha256sum /dev/block/by-name/recovery"
```
Pastikan kedua hasil `sha256sum` sama persis, lalu reboot normal dulu ke Android atau langsung ke recovery (`Reboot → Recovery`).

---

## Catatan Penggunaan & FAQ

- **Apakah bisa dipakai user lain dengan PIN/password berbeda?**  
  Ya. Tidak ada PIN/password yang di-hardcode. Dekripsi bekerja generik menggunakan Trustonic Keymaster 4.0 + Gatekeeper 1.0 sesuai kunci di perangkat masing-masing.
- **Bagaimana kalau HP tidak memakai PIN/password?**  
  TWRP otomatis mencoba `default_password` saat boot sehingga `/data` langsung terbuka tanpa layar input password.
- **Menu *Restore* tampak kosong dan hanya ada *Swipe to Continue*?**  
  Itu adalah halaman peringatan **`restore_keymaster`** bawaan `twrp-11` (`3.7.0_11-0`) yang teksnya belum tampil rapi di tema ini. Cukup geser **Swipe to Continue** untuk masuk ke daftar backup (tindakan ini tidak me-restore atau menghapus file apa pun).
- **MTP di Windows muncul tanda tanya (`?`)?**  
  Di Device Manager, klik kanan perangkat → **Update driver** → **Browse my computer** → **Let me pick** → pilih **MTP USB Device**.

---

## Struktur Repository

```text
.github/workflows/       Workflow build & inspect device tree
patches/
  apply-cph2269-fixes.sh Script patch bertahap (Stage 1..22)
  validate-cph2269.sh    Validasi otomatis sebelum & sesudah repo sync
  stage13-blobs/         Blob Trustonic TEE / Soter
  stage15-blobs/         Blob hidl_memory allocator & manifest
  stage16-blobs/         Blob keymaster attestation (arsip)
  stage17-blobs/         Blob vold/kmsetkey (arsip, tidak dipakai di Stage >=18)
  stage18-fstab/         Salinan asli fstab.mt6765 (format fs_mgr)
twrp-device-tree-CPH2269.zip   Base device tree CPH2269
FIXES.md                 Catatan riwayat regresi awal
```
