# SmartChip S9082C on Amlogic Android 9 (SlimBOX / Linux 4.9.y ARM32)

Out-of-tree build and deployment guide for **Android 9 (`armeabi-v7a`, 32-bit ARMv7 kernel `4.9.y`)** targets such as SlimBOX ATV `9.21` (`S905X_V311_P_20190722-1419`) using `s9082c-linux-driver`.

> **Important:** Stock/SlimBOX Android 9 images on S905X run a **32-bit ARM (`ARCH=arm`, ELF32 ARMv7)** kernel even though the SoC is ARM64-capable. Never compile Android 9 modules as `arm64`.

---

## 1. Prerequisites & Kernel ABI Matching

1. **Compiler:** Use **Linaro GCC `6.3-2017.02`** (`arm-linux-gnueabihf-gcc 6.3.1 20170109`), matching the Android 9 kernel banner.
2. **Kernel Source & Config (`4.9.113`):**
   - Extract `IKCONFIG` (`android.config`) and `vmlinux.raw` from the box's `boot` partition (`uImage` payload).
   - Prepare a public Amlogic Android 9 `4.9.113` tree (e.g. `khadas/linux` `khadas-vims-pie`) with `SUBLEVEL = 113` (produces `UTS_RELEASEY = "4.9.y"` and `vermagic: 4.9.y SMP preempt mod_unload modversions ARMv7 ` when `CONFIG_LOCALVERSION_AUTO` is disabled).
   - Apply the core Amlogic Pie ABI adjustments in `KSRC`:
     * `include/linux/sched.h` & `include/linux/mm_types.h`: `u32 vmacache_seqnum;`
     * `include/linux/mmc/host.h`: remove `int wifi_down_f;` (`struct mmc_host->max_blk_size` at offset `0x204`)
     * Keep forced `default y` vendor debug configs absent from `android.config` (`CONFIG_AMLOGIC_SLAB_TRACE`, `CONFIG_AMLOGIC_WATCHPOINT`, `CONFIG_AMLOGIC_DEBUG_ATRACE`, `CONFIG_AMLOGIC_DEBUG_FTRACE_PSTORE`, `CONFIG_AMLKARAOKE`, `CONFIG_KHADAS_*`) disabled before `make modules_prepare`.
3. **Ground-Truth `Module.symvers` (`CONFIG_MODVERSIONS=y`):**
   - **Do NOT trust prebuilt Realtek vendor `.ko` CRCs** in SlimBOX (`/vendor/lib/modules/8189es.ko` has stale 2019 CRCs). Extract all exported symbol CRCs directly from `vmlinux.raw` (`__ksymtab`/`__kcrctab`) into `$(KSRC)/Module.symvers`.
   - If `$(KSRC)/vmlinux` exists on disk from an earlier full build, **move/rename it away (`mv vmlinux vmlinux.bak`)** before building external `.ko`s so `scripts/Makefile.modpost` (`$(wildcard vmlinux)`) does not overwrite `Module.symvers` CRCs during stage-2 `MODPOST`.

---

## 2. Building `8189es.ko`

Use `USER_MODULE_NAME=8189es` so the module name matches Entry 12 in Amlogic's `libwifi-hal-common-ext.so` (`/vendor/lib/modules/8189es.ko` + `rmmod 8189es`):

```bash
make -j"$(nproc)" \
  ARCH=arm \
  CROSS_COMPILE=/path/to/gcc-linaro-6.3.1-2017.02-x86_64_arm-linux-gnueabihf/bin/arm-linux-gnueabihf- \
  KSRC=/path/to/kernel-4.9 \
  CONFIG_PLATFORM_I386_PC=n \
  CONFIG_PLATFORM_AML_S905=y \
  USER_MODULE_NAME=8189es
```

Verify the resulting module before deploying:
- `file` / `readelf -h`: `ELF 32-bit LSB relocatable, ARM, EABI5`
- `modinfo -F vermagic 8189es.ko`: exact `'4.9.y SMP preempt mod_unload modversions ARMv7 '`
- `nm -u 8189es.ko`: imports `extern_wifi_set_enable` and `sdio_reinit`
- `/sbin/modprobe --dump-modversions 8189es.ko`: **100% match** against `vmlinux.raw` CRCs (`0` missing, `0` mismatches).

---

## 3. HAL Patch & SELinux-Safe Installation on `vendor`

Amlogic's `/vendor/lib/libwifi-hal-common-ext.so` maps SDIO ID `"8179"` (Entry 12 at `.data.rel.ro` `0x16758`, string at `0x11f86`) to `/vendor/lib/modules/8189es.ko` (`ifname=wlan0 if2name=p2p0`). Use the helper script to patch `"8179"` → `"9082"` without shifting any ELF offsets:

```bash
./scripts/patch-slimbox-hal.sh libwifi-hal-common-ext.so libwifi-hal-common-ext.so.patched
```

> **SELinux Warning:** Always back up originals first and overwrite existing files on `vendor` **in-place** (`cat new > target` or `--in-place`) rather than `mv`/`rm`, so inode, UID/GID (`0:0`), mode (`0644`), and `security.selinux` (`u:object_r:vendor_file:s0`) are preserved. Optionally place `rtl8188eufw.bin` (`15,262` B) under `/vendor/firmware/rtlwifi/rtl8188eufw.bin` with `u:object_r:vendor_file:s0` (otherwise the built-in nibble-swapped fallback firmware is used automatically).

---

## 4. Amlogic 4.9 Driver Quirks & Fixes

Two platform-specific adjustments in `s9082c-linux-driver` (scoped to `CONFIG_PLATFORM_AML_S905` / `CONFIG_PLATFORM_ANDROID`) are required for full-rate 50 MHz operation and clean Wi-Fi toggles on Amlogic Android 9 (`4.9.y`):

1. **SDIO TX Polling (`include/autoconf.h`, `hal/rtl8188e/sdio/rtl8189es_xmit.c`):** `CONFIG_SDIO_TX_ENABLE_AVAL_INT` is now disabled globally because S9082C does not generate `SDIO_HISR_AVAL` interrupts (preventing TX FIFO deadlocks under sustained RX load), while `SDIO_FREE_XMIT_BUF_SEMA` remains enabled on all platforms to avoid `RTWHALXT` busy-spinning, paired with stepped TX polling backoff (`50/150/500 µs`).
2. **50 MHz Toggle Recovery (`os_dep/linux/sdio_intf.c`, `platform/platform_aml_s905_sdio.c`):**
   - `platform_wifi_power_on()` skips the redundant second `sdio_reinit()` since `libwifi-hal-common-ext.so` already toggles `/dev/wifi_power`.
   - On `svc wifi disable`, `rtw_dev_remove()` issues a CCCR F0 soft-reset (`SDIO_CCCR_ABORT` `0x08`).
   - Because Amlogic's `4.9` `sdio_reset_comm()` only calls `sdio_reset()` for SDIO vendors `0x024c`/`0x037a` and aborts with `-22` for `0x02e7` (leaving the MMC host clock at `400 kHz`), `sdio_init()` restores `host->ios` (`50 MHz`, `MMC_TIMING_SD_HS`, 4-bit, `MMC_POWER_ON`) and verifies CCCR 4-bit / High-Speed bits whenever `host->ios.clock < 50000000`.

---

## 5. Verified Test Results (SlimBOX ATV 9.21, Kernel `4.9.113`)

- **Auto-Probe & Cold Boot:** Loaded cleanly at boot via patched `libwifi-hal-common-ext.so`, detected `SDIO 02E7:9082`, read factory MAC `b4:04:18:4f:30:a3`, initialized SDIO at **`50000000 Hz`** (`sd high-speed`, 4-bit), downloaded `rtlwifi/rtl8188eufw.bin` (`FWDL success` in **`1052 ms`**), **0 Wi-Fi SELinux `avc: denied`** entries, **0 SDIO errors**.
- **Isolated `wlan0` Latency & 32 MB TCP Throughput:**
  - **Ping (`20` packets):** **20/20 (0% loss)**, RTT min/avg/max `1.790 / 5.260 / 21.032 ms`.
  - **32 MB RX:** **`39.57 MBit/s`** (`6.784 s`, `free_xmitbuf_cnt=16`, `PUBQ=119`).
  - **32 MB TX:** **`45.36 MBit/s`** (`5.918 s`, `REG_RRSR 0x0440 = 0x000000f8`, `free_xmitbuf_cnt=16`, `PUBQ=119`).
- **Toggle Stress Test (`svc wifi disable` → `svc wifi enable`):**
  - Clean module unload (`s9082c_card_disable_flow`), followed by automatic SDIO clock recovery from `400 kHz` back to **`50000000 Hz`** (`FWDL success` in **`532 ms`**).
  - Post-toggle verification: **10/10 ping (0% loss, avg `8.455 ms`)** and **`36.35 MBit/s` RX** (32 MB in `7.385 s`, `free_xmitbuf_cnt=16`, `PUBQ=119`).
