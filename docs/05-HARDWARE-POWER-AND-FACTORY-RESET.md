# 05 — Hardware Power Controls, Connectors, RTC & Safe Factory Reset

## 1. BPI-R3 Onboard 12V / 5V Power Connectors & Controllable Outputs

> **SAFETY WARNING:** The 26-pin GPIO header is strictly **3.3V logic**. Never apply 5V directly to GPIO, I2C (`SDA`/`SCL`), SPI, UART, or `SQW` pins. Always use a bidirectional 5V↔3.3V level shifter for 5V I2C devices (like the DS1307 RTC).

| Hardware Header / Output | Electrical Design | Software Control |
|---|---|---|
| **CN34 (`XH2.54` 4-pin 5V/12V)** & **VH3.96 (2-pin 12V DC)** | Hardwired directly to the board's `5V` and `12V` (`dcin`) DC rails | **Always-on in hardware** (no internal MOSFET/GPIO switch). To switch a 5V or 12V load from OpenWrt, wire an external 3.3V-logic MOSFET or relay module to any free GPIO on `gpiochip0`. |
| **CN23 (3-pin PWM Fan)** & **CN22 (2-pin Fan)** | `5V` default (`R317`) or `12V` (0 Ω moved to `R318`), controlled by `PWM0` (`pwm-fan`) | **Software-controlled** via `bpi-r3-hwctl.sh fan <full|high|med|low|off|0-255>` (note: PWM is inverted in hardware — `0`=full, `255`=off). |
| **26-Pin Header Pin 7 (`PWM1`)** | `3.3V` hardware PWM channel 1 (`/sys/class/pwm/pwmchip0`) | **Software-controlled** via `bpi-r3-hwctl.sh pwm1 <on [period_ns duty_ns]|off>`. |
| **26-Pin Header GPIOs (`gpiochip0`, 101 lines)** | `3.3V` digital I/O (`gpiod-tools`) | **Software-controlled** via `bpi-r3-hwctl.sh gpio <info|get|set>`. |
| **Onboard LEDs (`green:power`, `blue:status`)** | GPIO 69 & GPIO 86 | **Software-controlled** via `bpi-r3-hwctl.sh led <green|blue> <on|off|heartbeat>`. |
| **I2C / SPI / UART / 1-Wire** | `i2c-0` (`i2c-mt65xx` header), `i2c-1/2` (SFP1/2), `spi1`, `ttyS0–S2`, `w1-gpio` | `i2cdetect -l`, `ls /dev/spidev*`, `picocom`, `ser2net`. |

### Hardware Control Examples
```bash
bpi-r3-hwctl.sh status               # Show CPU & NVMe temps, fan PWM, trip points, I2C/GPIO/PWM/RTC
bpi-r3-hwctl.sh fan high             # Run PWM fan at high speed (pwm1=48)
bpi-r3-hwctl.sh fan full             # Max cooling (pwm1=0)
bpi-r3-hwctl.sh pwm1 on 100000 50000 # 10 kHz 50% duty cycle on 26-pin Pin 7
bpi-r3-hwctl.sh gpio info            # List all 101 lines and labels on gpiochip0
bpi-r3-hwctl.sh led blue heartbeat   # Set blue status LED to heartbeat
```

---

## 2. Hardware RTC Guide (Running Without RTC, DS1307, and Future DS3231 Upgrade)

### A. Running Without Any Hardware RTC (Default Safe Mode)
The router operates cleanly with **no RTC attached**:
* `/etc/init.d/ds1307-rtc` probes I2C `0x68`, logs one info message if absent, and exits cleanly.
* `/usr/local/bin/bpi-r3-rtc-sync.sh` checks `[ -c /dev/rtc0 ] || exit 0` and skips silently.
* `chronyd` boots with `nocerttimecheck 1` (NTS TLS handshakes succeed even from a cold clock) and `dnsmasq-full` uses `proxydnssec='1'` (zero cold-boot DNSSEC clock deadlock).
* **Outage-Aware Monday 6:00 AM Reboot (`/usr/local/bin/bpi-r3-safe-reboot.sh`):** If the internet is down at Monday 6:00 AM, the script automatically delays the reboot (rechecking every 5 minutes up to 12 hours) until internet connectivity returns and stabilizes for 60 seconds, then writes `/etc/sysfixtime.stamp` and reboots. This ensures the router never reboots into an outage without an RTC and keeps serving accurate `local stratum 8` time to LAN/IoT nodes.

### B. Option 1 — DS1307 RTC Wiring (5V Chip — Level Shifter Required)
1. Power OFF the BPI-R3 completely.
2. Connect DS1307 `VCC` → Pin 2 (`5V`), `GND` → Pin 6 (`GND`).
3. Connect DS1307 `SDA` & `SCL` **through a bidirectional 5V↔3.3V level shifter** → Pin 3 (`I2C0_SDA`) & Pin 5 (`I2C0_SCL`).
4. Optional 1 Hz PPS: Connect DS1307 `SQW` with a **4.7k–10k pull-up resistor to Pin 1 (`3.3V` ONLY)** to a free GPIO pin (`mt7986a-bananapi-bpi-r3-pps-sqw.dtso` in `/home/shuhaib/bpi-r3-nvme-out/`).
5. Boot up and verify:
   ```bash
   i2cdetect -y 0
   hwclock -r -u
   ```

### C. Option 2 — Upgrading to a DS3231 RTC (Recommended — Native 3.3V, ±2 ppm TCXO)
No new packages or firmware rebuilds are required (`kmod-rtc-ds1307` natively supports `ds3231` at address `0x68`).

> **ZS-042 MODULE BATTERY WARNING:** Many inexpensive blue ZS-042 DS3231 breakout boards include a trickle-charging diode + 200 Ω resistor intended for a rechargeable **LIR2032** cell. If you install a standard non-rechargeable **CR2032** coin cell, desolder/remove that charging diode (or the 200 Ω resistor next to it) before powering the board.

1. **Direct 3.3V Wiring (No Level Shifter Needed):** Power OFF the BPI-R3 and wire directly:
   * `VCC` → Pin 1 (`3.3V`)
   * `GND` → Pin 6 (`GND`)
   * `SDA` → Pin 3 (`I2C0_SDA`)
   * `SCL` → Pin 5 (`I2C0_SCL`)
   * Optional 1 Hz `SQW` → Free GPIO pin (pull-up to Pin 1 `3.3V` if the breakout doesn't already have one).
2. **Apply the 2-Line Software Switch on `bpir3`** (unlocks DS3231 Oscillator Stop Flag, built-in temperature sensor in `/sys/class/hwmon`, and DS3231's 1 Hz SQW control register `0x0E`):
   ```bash
   sed -i 's/echo "ds1307 /echo "ds3231 /' /etc/init.d/ds1307-rtc
   sed -i 's/0x07 0x10/0x0e 0x00/' /etc/init.d/ds1307-rtc
   /etc/init.d/ds1307-rtc restart
   ```
3. **Mirror the Same 2 Lines on `minipc`** (so future rebuilds default to DS3231 automatically):
   ```bash
   sed -i 's/echo "ds1307 /echo "ds3231 /' /home/shuhaib/bpi-r3-nvme-out/configs/etc/init.d/ds1307-rtc
   sed -i 's/0x07 0x10/0x0e 0x00/' /home/shuhaib/bpi-r3-nvme-out/configs/etc/init.d/ds1307-rtc
   ```
4. **Verify DS3231 Operation:**
   ```bash
   cat /sys/bus/i2c/devices/0-0068/name        # Should print: ds3231
   /usr/local/bin/bpi-r3-rtc-sync.sh           # Writes Chrony UTC time to DS3231
   hwclock -r -u                               # Should print current UTC date & time
   ```

---

## 3. Safe Native-NVMe Factory Reset (`bpi-r3-factory-reset.sh`)
Because native NVMe boots directly on writable `ext4` (not SquashFS `/rom` + `/overlay`), standard OpenWrt `firstboot` is not applicable. Instead, our image automatically captures pristine snapshots on first boot in `/usr/share/bpi-r3/`:
* `/usr/share/bpi-r3/pristine-etc-config.tar.gz` — stock freshly-built `/etc/config/*`
* `/usr/share/bpi-r3/golden-files.tar.gz` — baked `chrony.conf`, `mosquitto.conf`, `mosquitto/passwd`, `adguardhome/adguardhome.yaml`, `avahi-daemon.conf`, `sshd_config`, `99-bpi-r3-opt.conf`, `crontabs/root`, `90-dscp-qos.nft`.

### Running a Clean Factory Reset
```bash
# Standard clean factory reset (preserves SSH authorized_keys, ubootenv, and MQTT credentials; leaves PPPoE untouched)
bpi-r3-factory-reset.sh

# Factory reset while also preserving your /etc/wireguard keys & peer profiles
bpi-r3-factory-reset.sh --keep-wg
```
What happens:
1. Preserves `/root/.ssh/authorized_keys` (so OpenSSH port 22 never locks you out) and `/etc/config/ubootenv`.
2. Restores pristine `/etc/config/*` and regenerates fresh `network` + `system` via `/bin/config_generate` (WAN resets to default DHCP; PPPoE untouched).
3. Restores all baked golden service files and re-runs `/usr/local/bin/bpi-r3-apply-baseline.sh`.
4. Reboots cleanly into a fully optimized, SSH-reachable, MQTT/DoH/Chrony-verified router.
