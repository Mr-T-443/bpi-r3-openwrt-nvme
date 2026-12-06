# 07 — High-Performance Samba4 NAS, Aria2 + AriaNg, Wake-on-LAN & Monitoring

## 1. Samba4 High-Performance NVMe NAS (`/etc/config/samba4` & `/etc/samba/smb.conf.template`)

### Share Paths & Dual-Stack Access
| Share | NVMe Path | Windows Path | Linux / macOS Path |
|---|---|---|---|
| **Main NAS** | `/srv/share` | `\\bpir3.lan\share` (or `\\bpir3.local\share`) | `smb://bpir3.lan/share` |
| **Downloads (Aria2)** | `/srv/downloads` | `\\bpir3.lan\downloads` | `smb://bpir3.lan/downloads` |

* **Automatic IPv4 + IPv6 Connectivity:** `smbd` binds `lo br-lan` on TCP port `445` for both IPv4 (`192.168.1.1`) and all IPv6 LAN addresses (permanent ULA + delegated global prefix). `net.ipv6.ip_nonlocal_bind = 1` prevents boot-time IPv6 DAD bind failures, and `/etc/hotplug.d/iface/95-samba4-ipv6` reloads `smbd` whenever BSNL updates your dynamic IPv6 prefix.
* **Zero-Config Discovery:** `wsdd2` advertises `bpir3` to Windows Explorer Network; `smbd` built-in Avahi support advertises `_smb._tcp` (`bpir3.local:445`) to Linux, macOS, and iOS. WAN access to port `445` is blocked by `firewall4`.
* **Performance & Integrity Tuning:**
  * **Protocol:** SMB2/SMB3 only (`server min protocol = SMB2_02`, `server max protocol = SMB3`, `server multi channel support = yes`), legacy NetBIOS (`nmbd` / port 139) disabled.
  * **I/O & RAM:** Kernel `io_uring` VFS module (`vfs objects = io_uring`), `aio read/write size = 1`, zero-copy `min receivefile size = 16384` (`splice()`), `use sendfile = yes`, `getwd cache = yes`, `stat cache = yes`, `samba_nice = -5`. Samba's lock/state/cache TDBs live on OpenWrt's RAM `tmpfs` (`/var`), while `smbpasswd`/`secrets.tdb` stay persistent on NVMe (`/etc/samba`).
  * **Multi-Client Integrity:** `strict locking = auto`, `oplocks = yes`, `level2 oplocks = yes`, **`fake oplocks = no`** (never risks file corruption during simultaneous writes).
  * **Shared Permissions:** Group `nas` (`GID 1000`) owns `/srv/share` (`root:nas`, `2775`) and `/srv/downloads` (`aria2:nas`, `2775`) with `force group = +nas` and `valid users = @nas`, so Samba users and `aria2c` read/write seamlessly without using `root`.

### Managing Samba User Credentials (Run Manually on `bpir3`)
No Samba passwords are stored in this repository. Both shares allow members of the shared `nas` group (`GID 1000`, which includes `aria2` and `root` so Aria2 downloads and Samba R/W work seamlessly):
```bash
ssh root@bpir3.lan
# Option A: Enable Samba access for 'root' (already in 'nas' group)
smbpasswd -a root
smbpasswd -e root

# Option B: Or add a dedicated no-login NAS user
echo 'myuser:x:1001:1000:NAS User:/srv/share:/bin/false' >> /etc/passwd
sed -i 's/^\(nas:[^:]*:[^:]*:[^[:space:]]\+\)$/\1,myuser/' /etc/group
smbpasswd -a myuser

/etc/init.d/samba4 reload
```

### Client Automation Scripts (`client-scripts/`)
* **Windows (PowerShell):** `client-scripts/windows/Mount-BpiR3-Samba.ps1`
  ```powershell
  # Map 'share' to Z: (auto-discovers IPv4/IPv6 hostname, stores creds in Windows Credential Manager)
  powershell -ExecutionPolicy Bypass -File .\Mount-BpiR3-Samba.ps1

  # Map both 'share' (Z:) and 'downloads' (Y:) + logon reconnect task
  powershell -ExecutionPolicy Bypass -File .\Mount-BpiR3-Samba.ps1 -Share both -CreateStartupTask
  ```
* **Linux (Universal — Debian/Ubuntu/Fedora/Arch/openSUSE/Alpine):** `client-scripts/linux/mount-bpir3-samba.sh`
  ```bash
  # Install cifs-utils, save root-only /etc/samba/credentials-bpir3, configure systemd automounts
  sudo ./mount-bpir3-samba.sh --share both
  ```

---

## 2. Aria2 (`aria2c`) + AriaNg Web UI
* **Web UI (Zero Background RAM):** Open **`http://bpir3.lan/ariang/`** (or `http://192.168.1.1/ariang/`) — static frontend served directly by `uhttpd`, automatically talks to `aria2c` JSON-RPC on port `6800` (LAN-only, WAN blocked by `fw4`).
* **NVMe & RAM Optimization (`/etc/config/aria2`):**
  * Download directory: `/srv/downloads` (shared immediately over Samba at `\\bpir3.lan\downloads`)
  * Persistent session & DHT/DHT6 state: `/srv/data/aria2` (survives reboots & rootfs upgrades)
  * `file_allocation 'falloc'` (instant zero-fragmentation allocation on ext4 NVMe)
  * `disk_cache '64M'` (RAM buffer to reduce SSD write amplification)
  * `event_poll 'epoll'`, `max_concurrent_downloads '5'`, `max_connection_per_server '16'`, `split '16'`, `umask=0002`
* **Optional RPC Secret Token (Recommended if untrusted guests share your LAN):**
  ```bash
  uci set aria2.main.rpc_auth_method='token'
  uci set aria2.main.rpc_secret='YOUR_STRONG_TOKEN'
  uci commit aria2 && /etc/init.d/aria2 restart
  ```
  Then enter the same token in **AriaNg → AriaNg Settings → RPC → Aria2 RPC Secret Token**.

---

## 3. Wake-on-LAN (`etherwake`, `luci-app-wol` & `bpi-r3-wol.sh`)
* **Web UI:** **LuCI → Services → Wake on LAN** (pre-configured for `br-lan` with broadcast enabled).
* **CLI Helper (`/usr/local/bin/bpi-r3-wol.sh`):**
  ```bash
  bpi-r3-wol.sh list                        # List saved targets, DHCP leases & LAN MACs
  bpi-r3-wol.sh add gamingpc AA:BB:CC:DD:EE:FF  # Save target (also shows in LuCI)
  bpi-r3-wol.sh wake gamingpc               # Wake by saved name, DHCP hostname, or MAC
  ```

---

## 4. Lightweight Monitoring & Admin Utilities
* **`vnstat2` + `luci-app-vnstat2`:** Persistent hourly/daily/monthly bandwidth history stored on NVMe (`/srv/data/vnstat`, `SaveInterval 15`). View in **LuCI → Status → vnStat Traffic Monitor** or CLI `vnstat`.
* **`nlbwmon` + `luci-app-nlbwmon`:** Per-device LAN traffic accounting persisted on NVMe (`/srv/data/nlbwmon`, `commit_interval 1h`).
* **`btop` & `htop`:** Interactive CPU, RAM, NVMe I/O, and network monitors.
* **`ncdu`:** Fast terminal disk-usage analyzer for the 500 GB NVMe (`ncdu /srv`).
* **Service Hygiene:** `ser2net` and `pbr` remain installed for on-demand use but disabled at boot so zero idle resources are wasted.
