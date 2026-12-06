#!/usr/bin/env python3
"""Verify every NTS (TCP/4460 ALPN ntske/1) and non-NTS (UDP/123) server in chrony.conf."""
import concurrent.futures, re, socket, ssl, sys, time

CONF = sys.argv[1] if len(sys.argv) > 1 else "/home/shuhaib/openwrt/files/etc/chrony/chrony.conf"

nts_hosts, udp_hosts = [], []
with open(CONF) as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        m = re.match(r"^(server|pool)\s+(\S+)(.*)$", line)
        if not m:
            continue
        host, opts = m.group(2), m.group(3)
        if " nts" in opts or opts.endswith("nts"):
            nts_hosts.append(host)
        else:
            udp_hosts.append(host)

def check_nts(host):
    t0 = time.monotonic()
    try:
        ctx = ssl.create_default_context()
        ctx.set_alpn_protocols(["ntske/1"])
        with socket.create_connection((host, 4460), timeout=3.0) as sock:
            with ctx.wrap_socket(sock, server_hostname=host) as ssock:
                ms = (time.monotonic() - t0) * 1000
                ok = ssock.selected_alpn_protocol() == "ntske/1"
                return (ok, ms, host, ssock.selected_alpn_protocol() or "no-alpn")
    except Exception as e:
        return (False, 9999.0, host, f"{type(e).__name__}: {str(e)[:40]}")

def check_udp(host):
    pkt = b"\x1b" + 47 * b"\0"
    t0 = time.monotonic()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.settimeout(3.0)
        s.sendto(pkt, (host, 123))
        data, addr = s.recvfrom(1024)
        ms = (time.monotonic() - t0) * 1000
        return (1 <= data[1] <= 4, ms, host, f"Stratum {data[1]} ({addr[0]})")
    except Exception as e:
        return (False, 9999.0, host, f"{type(e).__name__}: {str(e)[:40]}")

with concurrent.futures.ThreadPoolExecutor(max_workers=20) as ex:
    r_nts = sorted(ex.map(check_nts, nts_hosts), key=lambda x: x[1])
    r_udp = sorted(ex.map(check_udp, udp_hosts), key=lambda x: x[1])

ok_nts = sum(1 for r in r_nts if r[0])
ok_udp = sum(1 for r in r_udp if r[0])
print(f"=== NTS SERVERS: {ok_nts}/{len(r_nts)} OK ===")
for ok, ms, h, info in r_nts:
    print(f"  [{'OK  ' if ok else 'FAIL'}] {ms:6.1f} ms | {h:28s} | {info}")
print(f"\n=== NON-NTS FALLBACKS: {ok_udp}/{len(r_udp)} OK ===")
for ok, ms, h, info in r_udp:
    print(f"  [{'OK  ' if ok else 'FAIL'}] {ms:6.1f} ms | {h:28s} | {info}")
