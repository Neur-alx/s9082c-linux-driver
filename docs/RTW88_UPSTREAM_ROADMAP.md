# RTW88 Mainline Kernel Upstream Integration Roadmap

This document outlines the architecture and current status of the mainline **mac80211** `rtw88` port for **SmartChip S9082C / S9082xs (`02E7:9082`)** in `drivers/net/wireless/realtek/rtw88/`.

Following upstream discussion on `linux-wireless@vger.kernel.org` with Realtek maintainer Ping-Ke Shih (`pkshih@realtek.com`), `rtw88` is the designated upstream driver for SDIO-based chips. The upstream port is scoped strictly to SmartChip S9082C (`02E7:9082`); Realtek RTL8189ES (`024C:8179`) is not part of this series.

---

## 1. Architectural Gap: Vendor Stack vs. mac80211 / rtw88

| Component | Vendor Out-of-Tree Driver (`s9082c.ko`) | Mainline `rtw88` (`rtw88_s9082c.ko` + `rtw88_s9082cs.ko`) |
| :--- | :--- | :--- |
| **MAC Layer** | Proprietary hybrid stack in `core/` | Upstream Linux `mac80211` subsystem |
| **Bus Interface** | Custom SDIO wrapper in `os_dep/linux/sdio_intf.c` | `rtw88_sdio.c` with `struct rtw_chip_ops` SDIO hooks |
| **802.11 Protocol** | Internal station/AP state machine | Handled by `cfg80211` and `mac80211` |
| **Firmware** | `request_firmware("rtlwifi/rtl8188eufw.bin")` + embedded 8188EU fallback | `request_firmware("rtlwifi/rtl8188eufw.bin")` (on-the-fly nibble-swap) |
| **Register Tables** | `hal/rtl8188e/hal8188e_s9082c_tables.c` | `rtws9082c_table.c` / `rtws9082c_table.h` |

---

## 2. Upstream Components in `rtw88` (`rtw-s9082c` Branch)

The prepared patch series on `rtw-s9082c` (8 bisectable commits on top of `upstream/rtw-next`) consists of:

### A. Core Hooks (Commits 1–5)
* **BT coexistence guards:** `rtw_coex_supported()` in `coex.h`/`coex.c`/`main.c`, plus `NULL` guards in `rtw_load_table()` and `rtw_phy_pwr_track()`.
* **Bit-reversed MAC register helpers:** `select BITREV` for `RTW88_CORE`, `mac_reg_bitrev` in `struct rtw_chip_info`, and `rtw_mac_{read,write}*` in `hci.h` for runtime MAC registers (`RCR`, `TCR`, `CAM`/`SECCFG`, `EDCA`, `RRSR`, `BSSID` upper bytes, `AID`, beacon/control, `TXOP`, `TXPAUSE`).
* **Efuse, FW, TRX, H2C hooks:** `dump_physical_efuse`, `download_fw`, `init_trx_cfg`, `send_h2c_cmd` in `struct rtw_chip_ops`.
* **TX/RX descriptor & report hooks:** `fill_txdesc`, `query_rx_desc`, `rx_rpt_handle` in `struct rtw_chip_ops`, `rpt_sel` in `struct rtw_rx_pkt_stat`, and `rtw_tx_report_ack()` in `tx.c`.
* **SDIO hooks & RX alignment:** `sdio_to_bus_offset`, `sdio_get_tx_addr`, `sdio_check_tx_credits`, `sdio_fixup_val`, `sdio_enable_rx_agg` in `struct rtw_chip_ops`, and `sdio_rx_align` in `struct rtw_chip_info`.

### B. S9082C Tables, Core, and SDIO Glue (Commits 6–8)
* **`rtws9082c_table.c` / `rtws9082c_table.h`:** MAC, PHY, AGC, RF init sequences, BB power gain, and TX power limit tables.
* **`rtws9082c.c` / `rtws9082c.h`:** Chip core (`rtw88_s9082c.ko`, `RTW_CHIP_TYPE_S9082C`, `s9082c_hw_spec`, `RTW_BAND_2G`).
* **`rtws9082cs.c`:** SDIO driver (`rtw88_s9082cs.ko`) matching `SDIO_DEVICE(0x02e7, 0x9082)`.

### C. Silicon-Specific Quirks
* **Bit-reversed registers:** `mac_reg_bitrev = true` for MAC registers; `s9082c_read_bbreg()` / `s9082c_write_bbreg()` with `s9082c_is_nd_bbreg()` exceptions for BB/RF.
* **SDIO quirks:** 4-bit nibble permutation (`s9082c_sdio_fixup_val()`), local bus offset `0x2000` / MAC offset `0x4000` (`s9082c_sdio_to_bus_offset()`), and `sdio_rx_align = 128`.
* **PLL & Firmware:** `VAL_S9082C_PLL_FIX` (`0xac82`) written to `REG_AFE_XTAL_CTRL + 2`; standard `rtlwifi/rtl8188eufw.bin` loaded with 32-byte header validation and on-the-fly nibble-swap; 32-byte TX / 24-byte RX descriptors with `TX_REPORT1`/`TX_REPORT2` handling.

---

## 3. Development Milestones

1. **Milestone 1 — Table Extraction & `rtw88` Port (Done):**
   * Extracted S9082C tables and implemented `rtw88_s9082c` + `rtw88_s9082cs` on `rtw-s9082c`.
   * Verified bisectability, `W=1 C=1` `sparse`, `arm64` cross-compile, `checkpatch.pl --strict`, and `no-s9082c` config matrix in CI.
2. **Milestone 2 — Hardware Verification (Done):**
   * Verified on Amlogic S905X (ARM64) hardware (probe, `rtlwifi/rtl8188eufw.bin` load, WPA2 association, isolated bidirectional `iperf3` ~28 MBit/s RX / ~25 MBit/s TX, `down/up`, `modprobe -r`/`modprobe`).
3. **Milestone 3 — Upstream Submission (Done — `[PATCH rtw-next v1 0/8]`):**
   * Addressed RFC review feedback and submitted the 8-patch series to `linux-wireless@vger.kernel.org`: [lore.kernel.org thread](https://lore.kernel.org/linux-wireless/010001a24b236dcc-2fd75adb-7f89-4008-85ef-d63251ae478d-000000@email.amazonses.com/).
