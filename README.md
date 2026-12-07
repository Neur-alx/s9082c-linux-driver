# Linux Kernel Driver for SmartChip S9082C / S9082xs Wi-Fi (`02E7:9082` SDIO)

[![Linux Kernel 5.10 - 6.12+](https://img.shields.io/badge/Kernel-5.10%20--%206.12%2B-brightgreen.svg)](https://kernel.org)
[![License: GPL v2](https://img.shields.io/badge/License-GPL%20v2-blue.svg)](LICENSE)
[![Architecture: ARM / ARM64](https://img.shields.io/badge/Arch-ARM%20%7C%20ARM64-orange.svg)]()
[![Platform: Amlogic S905X / S905W](https://img.shields.io/badge/SoC-Amlogic%20S905X%2FS905W-red.svg)]()

Production-grade, out-of-tree Linux kernel driver for the **SmartChip S9082C / S9082xs / Tilk9082x** SDIO wireless chipset (SDIO ID: `02E7:9082`), widely integrated into budget Amlogic single-board computers and TV boxes (S905X, S905W, S905L, S905D).

---

## Background & Technical Context

The SmartChip S9082C has historically lacked functional open-source Linux kernel support. Chip vendors only distributed proprietary binary object blobs (`9082xs_obj.o`) targeted at legacy Android 3.14 BSP kernels.

When standard community distributions (such as Armbian, CoreELEC, and LibreELEC) were deployed on hardware utilizing this chipset (e.g., TX3 Mini, X96 Mini, Tanix TX3), the wireless interface either failed to initialize or experienced persistent 802.11 association timeouts and severe packet loss.

Through binary analysis of the vendor blob, hardware signal tracing, and RF baseband register analysis, the root causes of these failures were pinpointed to hardware-specific crystal capacitor register states and register bit inversions, allowing functional support to be implemented for modern Linux kernels.

---

## Technical Analysis & Hardware Quirks

While the S9082C shares architectural similarities with Realtek RTL8189ES / RTL8188EU silicon, it incorporates proprietary SmartChip register behaviors that require explicit handling:

### 1. RF Synthesizer Frequency Offset (`0x4026 = 0xac82`)
* **Symptom:** Inconsistent beacon reception and persistent WPA2 authentication/association timeouts (`association took too long`, `ssid-not-found`) despite high signal strength.
* **Mechanism:** During baseband initialization, crystal capacitor control register `0x4024` left upper bits in an invalid state (`0xbc19`), causing the RF frequency synthesizer phase-locked loop (PLL) to lock **+25 MHz above the intended 2.4 GHz channel** (e.g., channel 11 locking onto channel 16 frequencies).
* **Resolution:** Explicitly programming `rtw_write16(Adapter, 0x4026, 0xac82)` in the baseband configuration sequence forces the synthesizer PLL to lock to center frequencies with zero offset (`ch_offset = 0`).

### 2. OTP EFUSE Bit-Reversal & Factory MAC Extraction
* S9082C EFUSE OTP memory reading mandates a 16-bit bit-reversal pattern. Implementing this transformation enables direct extraction of factory-calibrated MAC addresses and crystal capacitor calibration values (`0x0c`) directly from chip OTP memory, eliminating reliance on randomized fallback MAC addresses.

### 3. Register & BSSID Inversions
* Corrected 32-bit register inversions in `REG_HMETFR` (`0x41cc`) and BSSID unicast filter matching (`0x4618`), preventing frame timestamp corruption and dropped unicast RX frames.

### 4. Dynamic Rate Adaptation (PHYDM) & RRSR Sync
* Dynamic rate adaptation and real-time channel estimation are integrated (`rtw_s9082_disable_phydm=0`), allowing modulation scaling between MCS0 and MCS7 based on signal quality.
* `HW_VAR_BASIC_RATE` explicitly syncs PHYDM `rrsr_val_init` (`hal/hal_com.c`), preventing `phydm_rrsr_mask()` from periodically overwriting `REG_RRSR` (`0x0440`) with mismatched response rates.

### 5. Microcode Implementation (Blob-Free with Zero-Dependency Fallback)
* The proprietary S9082C firmware blob (`hal8188e_s9082c_fw.c/.h`) has been completely removed. At load time, the driver requests the standard upstream `rtlwifi/rtl8188eufw.bin` image via `request_firmware()`, validates its 32-byte header (`0x88E0`), and performs an on-the-fly payload nibble-swap in `_BlockWrite()` without mutating the source buffer.
* If `/lib/firmware/rtlwifi/rtl8188eufw.bin` is absent on minimal images, the driver automatically falls back to the embedded standard Realtek RTL8188EU firmware (`hal/rtl8188e/hal8188e_t_fw.c`), preserving zero-dependency DKMS builds.

### 6. Power-Down Sequence, SDIO CMD52 Hardening & TX FIFO Deadlock Fix
* **Clean Card Disable Flow (`s9082c_card_disable_flow`):** Implements the full S9082C power-off sequence in `hal_poweroff_8188es()` (skipping `REG_RSV_CTRL=0x0E` and using CMD52 on `0x2086`), enabling reliable `ip link set wlan0 down/up`, `modprobe -r`/`modprobe`, and warm-reboot `mmc0` SDIO re-initialization.
* **Hardened SDIO CMD52 Rules:** Enforces CMD52 for SDIO-Local (`0x2000..0x2fff`), FW-Window (`0x15000..0x15fff`), and low-MAC (`< 0x100`) accesses while preserving CMD53 for BB/RF-SIPI (`0x14100..0x14eff`).
* **Bus-Error Guards & MGMT TX Reports:** Adds `0xffffffff` poll-abort guards in EFUSE/FWDL polling loops and enables the MGMT CCX TX report bit (`REG_FWHW_TXQ_CTRL + 1 = 0xf8`).
* **TX FIFO Deadlock Fix (`v1.1.1`):** Disables unsupported `SDIO_HISR_AVAL` interrupt waits (`CONFIG_SDIO_TX_ENABLE_AVAL_INT`) while keeping `SDIO_FREE_XMIT_BUF_SEMA` active and using stepped TX polling backoff (`50/150/500 µs`) in `_dequeue_writeport()`, eliminating `alloc xmitbuf fail` stalls under sustained RX load.

---

## Verified Benchmarks & CI

* **Hardware-verified on Amlogic S905X (ARM64, Linux 6.12, `v1.1.1`)**, associated with a 2.4 GHz WPA2-CCMP access point (isolated `wlan0` traffic):

| Metric | Measured Value | Details |
| :--- | :--- | :--- |
| **Sustained TCP Throughput** | **~25 – 27 MBit/s RX / up to ~45 MBit/s TX** | Isolated `iperf3` (stable 75 s sustained RX @ ~25–27 MBit/s, TX up to ~45.1 MBit/s, 0 TX-FIFO stalls) |
| **PHY Rate** | **72.2 MBit/s** | 802.11n Wi-Fi 4 (20 MHz bandwidth, MCS7, SGI) |
| **Round-Trip Latency** | **~9 – 12 ms** | Average ICMP ping over isolated `wlan0` |
| **Packet Loss** | **0.0%** | 0% ping loss across `down/up`, `modprobe -r`/`modprobe`, and warm reboots |
| **SDIO Bus Configuration** | **4-Bit @ 50 MHz** | SDIO High-Speed mode (200 MBit/s link capacity) |

* **Armbian DKMS CI:** Automated builds in [`armbian/s9082c-linux-driver`](https://github.com/armbian/s9082c-linux-driver) verify clean DKMS compilation (`s9082c.ko`) against official Armbian `current-meson64` and `edge-meson64` kernel headers.

---

## Supported Hardware & Platforms

The S9082C chipset (identifiable via `lsmod` / `dmesg` as SDIO ID `02E7:9082`) is commonly deployed in:

* **TX3 Mini** (Amlogic S905W / S905X)
* **X96 Mini / X96W** (Amlogic S905W)
* **Tanix TX3 Max / TX3 Mini**
* **MXQ Pro 4K** (Amlogic S905X variants)
* **H96 Mini / H96 Pro**
* **Sunvell T95X / T95N**
* Custom embedded platforms incorporating the SmartChip S9082C / S9082xs SDIO module

---

## Installation & Deployment

### Option 1: Armbian Integration & Debian/Ubuntu DKMS Package (.deb)
An official Armbian mirror is maintained at [`armbian/s9082c-linux-driver`](https://github.com/armbian/s9082c-linux-driver) and integrated into [`armbian/build`](https://github.com/armbian/build) via the [`extensions/s9082c-dkms.sh`](https://github.com/armbian/build/blob/main/extensions/s9082c-dkms.sh) DKMS extension.

To build and install a standalone `.deb` DKMS package on Debian, Ubuntu, or Armbian:

```bash
# 1. Clone repository and build DKMS .deb package
git clone https://github.com/Neur-alx/s9082c-linux-driver.git
cd s9082c-linux-driver
./packaging/build-deb.sh

# 2. Install package (automatically triggers DKMS build for current kernel)
sudo dpkg -i s9082c-dkms_1.1.1_all.deb
sudo apt-get install -f

# 3. Load driver
sudo modprobe s9082c
```

### Option 2: DKMS Installation from Source
DKMS automatically rebuilds and stages the driver across kernel upgrades:

```bash
# 1. Install build prerequisites
sudo apt update
sudo apt install -y build-essential dkms git bc

# 2. Clone repository
git clone https://github.com/Neur-alx/s9082c-linux-driver.git
cd s9082c-linux-driver

# 3. Install module via DKMS
sudo make dkms_install

# 4. Deploy modprobe configuration
sudo cp s9082c.conf /etc/modprobe.d/

# 5. Load kernel module
sudo modprobe s9082c
```

### Option 3: Arch Linux ARM / Manjaro ARM (PKGBUILD)

A standalone `PKGBUILD` is available under [`packaging/PKGBUILD`](packaging/PKGBUILD) for `makepkg`:

```bash
cd packaging
makepkg -si
```

### Option 4: Manual Build & Installation

```bash
cd s9082c-linux-driver

# Build module (outputs s9082c.ko)
make -j$(nproc)

# Install into /lib/modules/$(uname -r)/
sudo make install

# Deploy modprobe configuration
sudo cp s9082c.conf /etc/modprobe.d/

# Load driver
sudo modprobe s9082c
```

### Option 5: Android 9 (Linux 4.9.y ARM32)
For Amlogic Android 9 targets running vendor `4.9.y` (`armeabi-v7a`) kernels, see [docs/ANDROID_SLIMBOX_4.9.md](docs/ANDROID_SLIMBOX_4.9.md) for cross-compilation (`USER_MODULE_NAME=8189es`), HAL SDIO ID patching (`scripts/patch-slimbox-hal.sh`), and SELinux-safe deployment notes.

---

## Module Configuration (`/etc/modprobe.d/s9082c.conf`)

For predictable latency and optimal throughput, the following parameters are recommended:

```ini
# /etc/modprobe.d/s9082c.conf
options s9082c rtw_s9082_disable_phydm=0 rtw_power_mgnt=0
```

* `rtw_s9082_disable_phydm=0`: Enables real-time PHY rate adaptation.
* `rtw_power_mgnt=0`: Disables power management states to avoid latency degradation.

---

## Diagnostics & Verification

Confirm successful driver initialization via `dmesg`:

```text
Identified SmartChip S9082C / 9082xs (SDIO 02E7:9082)!
S9082C RF Path Switch set to Main (0x404e=0x08)
S9082C LCK done (tmpreg=0x00, lc_cal=0xac820 restored=0xac820)
S9082C IQK done: cand=0 e94=0x100 e9c=0x0 ea4=0x100 eac=0x0
wlan0: IPv6: ADDRCONF(NETDEV_CHANGE): link becomes ready
```

Network association can be verified with standard Linux networking utilities (`nmcli`, `iw`, or `wpa_supplicant`):

```bash
nmcli dev wifi connect "YourSSID" password "YourPassword"
```

---

## Mainline Linux (`rtw88`) Upstream Architecture

While this out-of-tree repository provides immediate compatibility via DKMS, long-term upstream kernel integration targets the mainline `rtw88` mac80211 framework (`drivers/net/wireless/realtek/rtw88/`). See [docs/RTW88_UPSTREAM_ROADMAP.md](docs/RTW88_UPSTREAM_ROADMAP.md) for the complete architectural roadmap.

* **Upstream Status:** `[PATCH rtw-next v1 0/8]` has been submitted to `linux-wireless@vger.kernel.org` — see the [lore.kernel.org thread](https://lore.kernel.org/linux-wireless/010001a24b236dcc-2fd75adb-7f89-4008-85ef-d63251ae478d-000000@email.amazonses.com/).

Key considerations for porting S9082C support into `rtw88`:
1. **Framework Differences:** `rtw88` utilizes mac80211 for MLME, scan, and rate control, whereas vendor out-of-tree drivers maintain their own internal 802.11 state machine.
2. **RF Synthesizer Initialization:** The `0x4026` (`0xac82`) register write must be integrated into the baseband PLL power-up sequence for the S9082C SDIO ID (`02E7:9082`).
3. **EFUSE Transformation:** The 16-bit OTP bit-reversal routines documented in this repository provide the basis for parsing factory calibration tables within mac80211 calibration paths.
4. **Firmware Decoupling:** Uses standard `rtlwifi/rtl8188eufw.bin` from `linux-firmware` with on-the-fly nibble-swapping, eliminating the need for any new proprietary firmware blob in `linux-firmware`.

---

## Distribution Integration & Packaging

Contributions, validation reports on additional hardware models, and packaging files for distributions (Armbian, CoreELEC, LibreELEC, EmuELEC) are welcome via issue reports and pull requests.

---

## License

This project is licensed under the **GNU General Public License v2.0 (GPLv2)**. Refer to [LICENSE](LICENSE) for full terms.
