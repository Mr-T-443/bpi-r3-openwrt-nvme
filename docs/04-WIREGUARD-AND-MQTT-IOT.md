# 04 — WireGuard VPN (Server & Client) & MQTT IoT Broker

## 1. WireGuard VPN (Server + Client + Policy-Based Routing)
Installed packages: `wireguard-tools`, `kmod-wireguard`, `luci-proto-wireguard`, `qrencode`, `luci-lib-uqr`, `pbr`, `luci-app-pbr`.
Managed via **LuCI (`Network -> Interfaces`, `Services -> Policy Routing`)** or the built-in CLI helper **`/usr/local/bin/bpi-r3-wg.sh`**.

### Why MTU `1380` & `rp_filter=2` Are Baked In
* **MTU `1380`:** Safe headroom inside BSNL FTTH PPPoE (`1492`) + IPv6 (`40` B) + UDP (`8` B) + WireGuard (`32` B) = zero packet fragmentation on both IPv4 and IPv6 endpoints.
* **`net.ipv4.conf.*.rp_filter=2`:** Loose reverse-path filtering prevents the kernel from silently dropping asymmetric packets when running WireGuard Client + Policy-Based Routing (`pbr`).
* **WAN/PPPoE Untouched:** `bpi-r3-wg.sh` never modifies `network.wan` or `network.wan6`.

### Setting Up WireGuard Server (Remote Access to Home LAN / Full Tunnel)
```bash
# 1. Initialize server on UDP/51820 (10.66.0.1/24 + fd66:66::1/64) + firewall rules
bpi-r3-wg.sh server-init 51820

# 2. Add a client peer (generates Curve25519 keys + PresharedKey + terminal QR code!)
#    Use 'full' for all internet via home, or 'lan' for home LAN-only split tunnel
bpi-r3-wg.sh server-add-peer phone your-ddns.example.com full
bpi-r3-wg.sh server-add-peer laptop your-ddns.example.com lan
```
Peer `.conf` profiles are saved (`chmod 600`) in `/etc/wireguard/peers/` and automatically preserved in `/etc/sysupgrade.conf`.

### Setting Up a WireGuard Client (Commercial VPN / Remote Site)
```bash
# Import a provider's wg.conf WITHOUT hijacking default route (route_all=0 -> use PBR for selective devices/domains)
bpi-r3-wg.sh client-import proton /tmp/proton.conf 0

# OR import as full-tunnel default route (route_all=1)
bpi-r3-wg.sh client-import proton /tmp/proton.conf 1

# Enable Policy-Based Routing (PBR) for per-device / per-domain split tunneling
uci set pbr.config.enabled='1' && uci commit pbr && /etc/init.d/pbr enable && /etc/init.d/pbr start
```
Then open **LuCI → Services → Policy Routing** to route specific LAN IPs, subnets, or domains through `wg_proton` while keeping gaming/IoT direct on `wan`.

### Verification
```bash
bpi-r3-wg.sh status
wg show
```

---

## 2. IoT-Optimized MQTT Broker (TCP `1883` + WebSockets `9001` + Auth)
Installed packages: `mosquitto-ssl` (`libwebsockets` + `OpenSSL` + `mosquitto_passwd`), `mosquitto-client-ssl`.

### Connection Parameters
* **TCP MQTT (ESP8266 / ESP32 / Home Automation):** `bpir3.lan:1883`, `bpir3.local:1883`, `192.168.1.1:1883`, or IPv6 ULA `:1883`
* **MQTT over WebSockets (Web Dashboards / Apps):** `ws://bpir3.lan:9001`, `ws://bpir3.local:9001`, `ws://192.168.1.1:9001`
* **Authentication:** Strict salted PBKDF2-SHA512 credentials stored in `/etc/mosquitto/passwd` (`chmod 600`, `mosquitto:mosquitto`, excluded from Git). Create on the router or before building with:
  ```bash
  mosquitto_passwd -b -c /etc/mosquitto/passwd <YOUR_MQTT_USER> '<YOUR_MQTT_PASSWORD>'
  chown mosquitto:mosquitto /etc/mosquitto/passwd && chmod 600 /etc/mosquitto/passwd
  /etc/init.d/mosquitto reload
  ```
* **WAN Isolation:** `firewall4` `input_wan` drops all external traffic to `1883` and `9001`; Avahi broadcasts `_mqtt._tcp` (1883) and `_mqtt-ws._tcp` (9001) on `br-lan` only.

### IoT Reliability & Performance Tuning (`/etc/mosquitto/mosquitto.conf`)
* `per_listener_settings false` + `allow_anonymous false`: Uniform authentication across TCP and WebSockets.
* `set_tcp_nodelay true`: Disables Nagle's algorithm so tiny ESP sensor/relay frames transmit immediately.
* `max_connections 256`, `max_keepalive 300`, `persistent_client_expiration 7d`, `nofile 4096`: Handles bursty Wi-Fi IoT fleets cleanly and purges dead sessions automatically.
* `memory_limit 67108864` (64 MiB), `max_packet_size 262144` (256 KiB), `max_inflight_messages 40`, `max_queued_messages 1000` (8 MiB), `queue_qos0_messages true`.
* `persistence true` (`/etc/mosquitto/data/mosquitto.db`), `autosave_interval 300`, `autosave_on_changes false`: Crash-safe retained state on NVMe with minimal write amplification.

### Managing Users & Verifying MQTT
```bash
# Add another IoT user
mosquitto_passwd -b /etc/mosquitto/passwd esp_kitchen '<DEVICE_PASSWORD>'
/etc/init.d/mosquitto reload

# Verify auth enforcement & publish
mosquitto_pub -h bpir3.lan -t test/anon -m fail                                         # Must fail (not authorised)
mosquitto_pub -h bpir3.lan -u <YOUR_MQTT_USER> -P '<YOUR_MQTT_PASSWORD>' -t test/ok -m 1 # Must succeed
```
