# RTW88 Mainline Kernel Upstream Integration Roadmap

This document outlines the architectural roadmap for upstreaming native **mac80211** driver support for the **SmartChip S9082C / S9082xs (02E7:9082)** and **Realtek RTL8189ES** into the mainline Linux kernel's `drivers/net/wireless/realtek/rtw88/` subsystem.

Following upstream discussion on `linux-wireless@vger.kernel.org` with Realtek maintainer Ping-Ke Shih (`pkshih@realtek.com`), `rtw88` is the designated upstream driver supporting SDIO interfaces.

---

## 1. Architectural Gap: Vendor Stack vs. mac80211 / rtw88

| Component | Vendor Out-of-Tree Driver (`s9082c.ko`) | Mainline `rtw88` (`rtw88_core.ko` + `rtw88_sdio.ko`) |
| :--- | :--- | :--- |
| **MAC Layer** | Proprietary hybrid FullMAC/SoftMAC stack in `core/` | Upstream Linux `mac80211` subsystem |
| **Bus Interface** | Custom SDIO wrapper in `os_dep/linux/sdio_intf.c` | Standardized `rtw88_sdio.c` (`struct rtw_bus_ops`) |
| **802.11 Protocol** | Internal station/AP state machine | Handled entirely by `cfg80211` and `mac80211` |
| **Firmware** | Pre-packaged array / vendor blob | Loaded via `request_firmware()` (`linux-firmware`) |
| **Register Tables** | Hardcoded C header arrays (`hal/rtl8189e/`) | Structured chip ops (`struct rtw_chip_info`) |

---

## 2. Required Upstream Components in `rtw88`

To support S9082C and RTL8189ES natively in `rtw88`, the following modular components must be created:

### A. Chip Ops Module: `rtw88/rtw8189e.c` and `rtw88/rtw8189e.h`
* Define `struct rtw_chip_info rtw8189e_hw_spec`:
  * `ops`: power on/off, read/write EFUSE, set channel, read RF/BB registers.
  * `tx_desc_size` / `rx_desc_size`: 8189E 802.11n descriptor structures.
  * `band`: `RTW_BAND_2G` only (1T1R, single-stream 802.11b/g/n, 20/40 MHz).

### B. SDIO ID Registration in `rtw88/rtw88_sdio.c`
Register the SDIO vendor and device IDs:
```c
static const struct sdio_device_id rtw_sdio_id_table[] = {
    /* Standard Realtek ID */
    { SDIO_DEVICE(0x024c, 0x8179), .driver_data = (kernel_ulong_t)&rtw8189e_hw_spec },
    /* SmartChip S9082C / S9082xs */
    { SDIO_DEVICE(0x02e7, 0x9082), .driver_data = (kernel_ulong_t)&rtw8189e_hw_spec },
    { }
};
MODULE_DEVICE_TABLE(sdio, rtw_sdio_id_table);
```

### C. Silicon-Specific Quirks (S9082C vs. RTL8189ES)
Inside `rtw8189e_phy_bb_init()`:
```c
if (rtwdev->sdio_device_id == 0x9082 && rtwdev->sdio_vendor_id == 0x02e7) {
    /* S9082C RF synthesizer PLL offset fix:
     * Overrides PLL register 0x4026 with 0xac82 to eliminate the +25 MHz
     * LO frequency offset that causes 802.11 authentication timeouts.
     */
    rtw_write32(rtwdev, 0x4026, 0xac82);
}
```

Inside `rtw8189e_read_efuse()`:
```c
if (is_s9082c(rtwdev)) {
    /* S9082C OTP content is stored inverted (1s-complement / bitwise NOT) */
    for (i = 0; i < EFUSE_SIZE; i++)
        efuse_buf[i] = ~efuse_buf[i];
}
```

---

## 3. Staged Development Milestones

1. **Milestone 1 (Specification & Header Extraction):**
   * Extract PHY baseband (`bb_table`), RF (`rf_table`), and AGC tables from the vendor codebase into clean `rtw88` array format.
2. **Milestone 2 (Driver Skeleton in Out-of-Tree rtw88 branch):**
   * Implement `rtw8189e.c` against `pkshih/rtw.git` tree.
   * Verify SDIO enumeration and firmware load on Amlogic S905W test hardware.
3. **Milestone 3 (RFC Patch to linux-wireless):**
   * Submit `[RFC PATCH 0/3] wifi: rtw88: add support for RTL8189ES and S9082C SDIO` to `linux-wireless@vger.kernel.org`.
