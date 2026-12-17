# EasyTier deployments

<!-- (our-fork 40) Fork-only guide: the EasyTier presets, the 0.0.0.0:3390 security
     boundary, UDP verification and fallback, troubleshooting and known limits.
     Linked from docs/user-manual.md ("Using EasyTier") and docs/upstream-sync.md. -->

> **Fork-only guide.** The EasyTier `config.env` presets and the preset installer
> (`packaging/presets/`, `packaging/install-easytier-preset.sh`, our-fork 20–22) are
> this fork's additions; upstream macrdp has no EasyTier files. The server features
> they switch on (network binding, UDP multitransport, AAC, adaptive bitrate) are
> upstream's and are documented in [Configuration](configuration.md) and
> [CLI](cli.md).

The scenario: a Windows PC running `mstsc` reaches this Mac over an EasyTier virtual
network at `<easytier-ip>:3390`. There is no port-forward and no public listener.
This guide covers the preset interface, the security boundary of that bind, how to
verify the UDP transport and fall back to TCP, troubleshooting, and known limits.

## Before you start

- A Mac on Apple silicon, macOS 14+, with macrdp installed and the LaunchAgent set
  up. [packaging/README.md](../packaging/README.md) covers the build, the app, the
  controller and the LaunchAgent; [user-manual.md](user-manual.md) covers the first
  start.
- EasyTier running on the Mac and on the Windows client, both joined to the same
  network, and confirmed mutually reachable (`ping <easytier-ip>` from both ends).
  The RDP connection relies on the mesh being up; starting macrdp does not start
  EasyTier.
- The Mac account's user name and password. Clients log in through NLA/PAM as a Mac
  account; the server reads the password from the Keychain item `macrdp` when
  `USE_KEYCHAIN=1`.
- Windows 10/11 with Remote Desktop Connection (`mstsc`). In this repo's testing
  `mstsc` is the client that negotiates the RDP UDP transport; FreeRDP and the
  Windows App connect over TCP. See
  [UDP multitransport](rdp-udp-multitransport-feasibility.md).

## Configuration interface

| Path | What it is |
|---|---|
| `packaging/presets/easytier-direct.env` | `config.env` fragment for a low-loss direct peer path: RDP UDP multitransport, EGFX migration, lossy AAC audio, adaptive bitrate, Ctrl→Cmd, Keychain. (our-fork 20) |
| `packaging/presets/easytier-relay.env` | `config.env` fragment for a relayed, lossy or high-latency path: the three UDP keys forced to `0`, plus AAC, adaptive bitrate, Ctrl→Cmd, Keychain. (our-fork 21) |
| `packaging/install-easytier-preset.sh` | Merges one preset into `config.env`: backup, `--dry-run`, `--config`, `--restart`. (our-fork 22) |

The installer:

- targets `~/Library/Application Support/macrdp/config.env` by default and seeds a
  missing file from `packaging/config.env.example`;
- rewrites only the keys named in the preset; every other line (comments, blank
  lines, other keys, file order) stays as it was;
- is idempotent, and before a real write copies the previous file to
  `<config>.bak` (then `.bak.1`, `.bak.2`, …; an older backup is never overwritten);
- with `--dry-run` prints each key's old → new value and touches no file;
- with `--config PATH` targets another file (a staging copy); `--restart` is then
  skipped because the LaunchAgent does not read that file;
- with `--restart` restarts the LaunchAgent for the default config path; without it
  the kickstart command is only printed.

Apply a preset, store the password once, restart:

```bash
cd /path/to/macrdp

# 1. Manual, once: put the Mac account password in the login Keychain under the
#    "macrdp" service. Neither the preset installer nor the server writes it.
#    Add -U to replace an existing item.
security add-generic-password -s macrdp -a "$(id -un)" -w 'YOUR_PASSWORD'

# 2. Merge one preset into ~/Library/Application Support/macrdp/config.env.
packaging/install-easytier-preset.sh direct        # or: relay

# 3. Restart the LaunchAgent so the server reads the new config.
launchctl kickstart -k gui/$(id -u)/com.clintcan.macrdp
```

`packaging/install-easytier-preset.sh direct --restart` does steps 2 and 3 in one
call. The label comes from `BUNDLE_PREFIX` (default `com.clintcan`); if you built
the app under another prefix, use that label. Keep `EXTRA_FLAGS` free of
`--enable-udp-multitransport`, `--udp-migrate-egfx` and `--enable-lossy-audio`:
flags there override the preset's dedicated keys, so leftover UDP flags keep UDP
on even when the relay preset sets the keys to `0`.

The controller GUI edits the same `config.env`; its "Allow connections from the
network" switch is the GUI side of `BIND` (it only toggles
`127.0.0.1:<port>` ↔ `0.0.0.0:<port>`, so using it after binding a specific
EasyTier address replaces that address). A changed config takes effect only after
the LaunchAgent restarts.

## Preset parameters

| `config.env` key | CLI equivalent | direct | relay | Effect |
|---|---|---|---|---|
| `BIND` | `--bind` | `0.0.0.0:3390` | `0.0.0.0:3390` | Listen on every interface: TCP, and UDP on the same port when multitransport is on. |
| `ENABLE_UDP_MULTITRANSPORT` | `--enable-udp-multitransport` | `1` | `0` | Offer MS-RDPEMT UDP multitransport to clients that advertise it. |
| `UDP_MIGRATE_EGFX` | `--udp-migrate-egfx` | `1` | `0` | Move EGFX (H.264) onto the reliable UDP tunnel (experimental). |
| `ENABLE_AAC` | `--enable-aac` | `1` | `1` | AAC audio; required by lossy audio and useful on any link. |
| `ENABLE_LOSSY_AUDIO` | `--enable-lossy-audio` | `1` | `0` | Audio over a lossy UDP/DTLS tunnel with 1+1 redundancy; implies multitransport. |
| `ADAPTIVE_BITRATE` | `--adaptive-bitrate` | `1` | `1` | Congestion-responsive H.264 rate control on the TCP and UDP paths. |
| `MAP_CTRL_TO_CMD` | `--map-ctrl-to-cmd` | `1` | `1` | Map Ctrl to Cmd for Mac shortcuts. |
| `USE_KEYCHAIN` | `--keychain` | `1` | `1` | Read the account password from the Keychain. |

`ENABLE_H264=1` is the default; EGFX migration and lossy audio both require it.
The relay preset sets the three UDP keys to `0` explicitly so it also overrides an
earlier `direct` application. The presets leave all other keys (audit, connection
guard, display, audio, …) alone. The full key reference is
[Configuration](configuration.md); the comments in
[packaging/config.env.example](../packaging/config.env.example) remain authoritative.

## Security boundary of `0.0.0.0:3390`

`BIND="0.0.0.0:3390"` puts the listener on every interface of the Mac: Ethernet,
Wi-Fi and the EasyTier interface. Any host that can reach the Mac on 3390 sees RDP,
not only EasyTier peers. That is the trade for an address that may change. If the
Mac's EasyTier address is stable, bind it directly instead
(`BIND="<easytier-ip>:3390"` in `config.env`); if that address changes later, the
listener has to be updated and restarted.

What protects the port once it is reachable:

- **RDP TLS.** The server generates a self-signed certificate on first run at
  `~/Library/Application Support/macrdp/cert.pem` (plus `key.pem`). Clients ask you
  to trust it once; compare the fingerprint the client shows with
  `openssl x509 -in "$HOME/Library/Application Support/macrdp/cert.pem" -noout -fingerprint -sha256`.
  An operator certificate can be supplied with `--cert`/`--key`
  (`TLS_CERT`/`TLS_KEY`).
- **NLA/CredSSP and PAM.** Clients authenticate as a Mac account and the server
  checks that account's password through PAM. With `USE_KEYCHAIN=1` the password
  comes from the Keychain item `macrdp` / your user name; `PASSWORD_FILE` points at
  a mode-600 file instead.
- **Connection guard.** `CONN_GUARD=1` (default) rate-limits connection attempts per
  source IP (`GUARD_RL_MAX=10` per `GUARD_RL_WINDOW_SECS=60`) and locks an address
  out after `GUARD_FAIL_THRESHOLD=5` failed logons, starting at
  `GUARD_COOLDOWN_BASE_SECS=30` and doubling per extra failure up to
  `GUARD_COOLDOWN_MAX_SECS=900` (15 min). The lockout expires by itself and an
  accepted logon resets the count. `GUARD_MAX_PENDING=3` caps logins in progress per
  address. Loopback is exempt only while `BIND` is a loopback address and
  `RELAY_SOCKET` is off, so with `0.0.0.0` every address is counted.
- **Audit.** `AUDIT_LOG=1` (default) writes an accept / reject / disconnect line per
  connection, tagged `macrdp::audit` in `~/Library/Logs/macrdp.log`. For a
  machine-readable stream opt in with `AUDIT_FILE=/path` or `MACRDP_AUDIT_JSON=1`
  (default `~/Library/Logs/macrdp-audit.log`, one JSON object per line, rotation at
  10 MiB with 5 archives). See [Audit log](audit-log.md) and
  [SIEM forwarding](siem-forwarding.md).
- **EasyTier.** The mesh encrypts traffic between its peers, adding a transport
  layer under RDP's own TLS. It does not replace account access control: anyone
  admitted to the EasyTier network can reach port 3390. Treat membership in that
  network as access, keep its network name and secret private, and keep the Mac's
  EasyTier node off untrusted networks.
- **Network exposure.** Do not forward 3390 at the router or publish the Mac's
  EasyTier node publicly. The built-in macOS application firewall decides per
  application, not per interface or port, so it does not scope the listener to the
  EasyTier interface; when that scope is required, use a packet filter or a separate
  network. If the firewall prompts for `macrdp.app`, allow it when mesh clients
  should connect.

## Verifying the UDP transport

The direct preset asks for two RDP UDP flows: the reliable flow (`UdpFecR` in the
MS-RDPEMT request) carries the migrated EGFX tunnel, the lossy flow (`UdpFecL`)
carries audio. Input and clipboard stay on TCP. Not every client asks for UDP:
`mstsc` does; FreeRDP and the Windows App connect over TCP. The server also gates
the offer on the connection's measured TCP RTT: at or above
`MACRDP_UDP_OFFER_MAX_RTT_MS` (default 80 ms; `0` disables the gate) it does not
offer UDP and runs plain TCP from the first byte. A relayed EasyTier path often
crosses that gate, so UDP there is expected to be absent.

1. Capture on the Mac before the client connects and keep capturing through the
   login so the SYN handshake is included. In Wireshark pick the EasyTier interface
   (or any) and filter `udp.port == 3390`; the tcpdump equivalent is
   `sudo tcpdump -i any -s 0 -w /tmp/rdpudp.pcap 'udp and port 3390'`. Connect with
   `mstsc`, use the desktop and play some audio for ~30 s, then stop.
2. Check the negotiation. `rdpudp.flags.synex == 1` shows the SYNEX of both sides;
   in this codebase `mstsc` negotiates version `0x0101` (RDPUDP2, which Wireshark
   labels UDPv2). `rdpudp.flags.synlossy == 1` marks the lossy flow;
   `rdpudp.flags.data == 1` and `ack == 1` mark data and acknowledgements. The quick
   summary is `scripts/fec-scan.sh /tmp/rdpudp.pcap 3390` (needs `tshark` from
   `brew install wireshark`); it prints the negotiated version, data/ack counts,
   syn-lossy flows and FEC packets. Expect FEC packets to be `0`: RDPUDP2 has no
   FEC, a structural result documented in the
   [feasibility study](rdp-udp-multitransport-feasibility.md).
3. Confirm the request itself in the TCP stream: filter `tcp.port == 3390` and look
   for the MS-RDPEMT Initiate Multitransport Request naming `UdpFecR` / `UdpFecL`,
   and `rdpudp` packets after it.
4. Read the server log for the offer gates:
   `multitransport offer WITHHELD (link RTT above the offer gate)` or
   `multitransport offer SUPPRESSED (tunnel-death cooldown)` in
   `~/Library/Logs/macrdp.log`. Either line means that connection ran plain TCP.
   For more detail, add `ironrdp_server::mt::listener=debug` to `RUST_LOG` in the
   LaunchAgent's `EnvironmentVariables` (the plist template ships `RUST_LOG=info`)
   and restart the agent. To decrypt the capture, start the server with
   `SSLKEYLOGFILE=/path/keylog.txt` and point Wireshark's TLS preferences at the
   file: that covers the TCP connection and the reliable UDP flow, not the lossy
   flow's DTLS. Set it only while debugging; the key log exposes the session.

How to read the result:

| What you see | Verdict |
|---|---|
| RDPUDP data and acks in the capture, session smooth, no gate line in the log | UDP negotiated; the direct preset is doing its job. Record the version and whether both `UdpFecR` and `UdpFecL` appeared. |
| TCP only; log shows `WITHHELD (link RTT above the offer gate)` | The link's RTT is at or above 80 ms. Expected on relay paths; stay on relay (TCP) or accept TCP with the direct preset. |
| TCP only; log shows `SUPPRESSED (tunnel-death cooldown)` | A tunnel was declared dead less than 10 minutes ago. The cooldown is in-process state; a server restart clears it. |
| TCP only; neither log line | The client did not ask for UDP (use `mstsc`), the UDP keys are off (relay preset, or UDP flags absent), or UDP is filtered on the EasyTier path/firewall. |

Record the outcome (date, path, RTT, negotiated version, flows, verdict, preset)
with the release notes. The acceptance checklist is in
[easytier-zh.md](easytier-zh.md).

## Tunnel-death fallback and automatic degradation

The built-in bounds when a UDP path goes away after it was accepted:

- **RTT gate at connect.** A link measured at or above
  `MACRDP_UDP_OFFER_MAX_RTT_MS` (80 ms default, `0` disables) is never offered UDP
  and runs plain TCP from the first byte.
- **Tunnel death.** After ~30 s of inbound silence on a bound tunnel whose owning
  TCP session is still alive, the server declares the tunnel dead: audio falls back
  to TCP at once and multitransport offers pause for a cooldown (10 min default), so
  at most one client reset happens before the reconnect lands on a stable plain-TCP
  session. The tunables are environment-only: `MACRDP_UDP_TUNNEL_DEAD_SECS=30` and
  `MACRDP_UDP_MT_COOLDOWN_SECS=600` in the LaunchAgent's `EnvironmentVariables`,
  not keys in `config.env`. The cooldown is in-process state: a server restart
  clears it and one fresh offer follows.
- **EGFX watchdog.** While EGFX is migrated, ~3 s of silent EGFX acks make the
  server de-migrate EGFX back to TCP (one-way per session); the session keeps
  running.
- **Lossy audio.** Each datagram is sent twice and the client dedups, so an
  independent-loss link of rate p drops an audio payload at p² rather than p.

The reliable UDP tunnel is ordered, so under loss it head-of-line-blocks exactly
like TCP. The upstream feature notes call these UDP paths a clean-link / LAN/WiFi
feature and warn against overlay links. The RTT gate and tunnel-death handling bound
the damage, and the relay preset avoids the risk. On an EasyTier path, treat UDP as
something to measure, not to assume.

To run pure TCP: apply the relay preset
(`packaging/install-easytier-preset.sh relay --restart`), or set
`ENABLE_UDP_MULTITRANSPORT=0`, `UDP_MIGRATE_EGFX=0` and `ENABLE_LOSSY_AUDIO=0` in
`config.env` (and remove the matching UDP flags from `EXTRA_FLAGS`), then kickstart
the agent. AAC and adaptive bitrate stay on.

## Troubleshooting

**`launchctl kickstart` does not find the service.** Check
`launchctl print gui/$(id -u)/com.clintcan.macrdp`. If it is absent, install the
agent with `packaging/install-launchagent.sh` (same `APP_DIR`/`BUNDLE_PREFIX` as the
app; see [packaging/README.md](../packaging/README.md)). The controller's menu-bar
status is the other quick check.

**A config change has no effect.** `config.env` silently ignores unknown keys, so a
typo looks like "no effect"; compare against `config.env.example`. Flags in
`EXTRA_FLAGS` override the preset's keys. Confirm the running bundle reads
`~/Library/Application Support/macrdp/config.env` and restart with kickstart after
editing.

**The client times out or the connection is rejected.** In order: is the server
running (controller menu); is the listener up
(`lsof -nP -iTCP:3390 -sTCP:LISTEN`); does `BIND` match the address you connect to;
can the Windows client reach the Mac over EasyTier (`ping <easytier-ip>`, then
PowerShell `Test-NetConnection <easytier-ip> -Port 3390`); was the macOS firewall
prompt declined (System Settings › Network › Firewall); is a second RDP server
holding 3390.

**Port 3390 is already in use.** The packaging LaunchAgent and `dist/install.sh`
both default to 3390; run one of them. Find the owner with
`lsof -nP -iTCP:3390 -sTCP:LISTEN` (a UDP listener from multitransport shares the
same port). Change `BIND` and the client's `<ip>:<port>` together if needed.

**Logins fail or are locked out.** Clients log in with the Mac account's user name
and password through PAM. After five failed logons an address is locked out,
starting at 30 s and doubling to 15 min; the lockout expires by itself and a
successful logon resets the count. Check the audit lines in
`~/Library/Logs/macrdp.log` for the reason and source address. "Not authorized"
errors with a correct password usually mean Screen Recording permission is missing
(see [user-manual.md](user-manual.md#troubleshooting)). After a rebuild, TCC grants
can disappear when the code identity changed.

**UDP works on the LAN but not over EasyTier.** Normal: check the gate lines and the
RTT as above. Direct peer routes under 80 ms can negotiate UDP; relayed routes
usually stay TCP.

**The session stutters on the direct preset.** Apply the relay preset. In the log,
check for the tunnel-death or watchdog lines and whether EGFX was de-migrated. The
adaptive bitrate (`ADAPTIVE_BITRATE=1`) stays useful on TCP.

**Where to look.** `~/Library/Logs/macrdp.log` (rotating; the controller's **Open
Logs**), `~/Library/Logs/macrdp.err.log` (stderr and panics before the logger is
up), audit lines with `grep 'macrdp::audit' ~/Library/Logs/macrdp.log`, the optional
JSON audit file at `AUDIT_FILE`, and the controller's **Status** panel. `LOG_DIR`
moves the logs when set.

## Known limitations

- The lock screen and login window are not virtual displays: macOS gives no public
  API to capture them, so macrdp does not synthesize them. After a
  FileVault-protected restart somebody has to log in locally once.
- One session at a time: macOS keeps one desktop per user, so a second client takes
  the first one over; the public APIs offer no per-client concurrent virtual
  sessions.
- DRM-protected content and password-manager windows (Netflix, 1Password, …) are
  excluded from capture by macOS and show black; there is no bypass.
- Audio stays at 44.1 kHz. 48 kHz overfills the `mstsc` audio path into a
  multi-second backlog, which is why macrdp keeps 44.1 kHz.
- `mstsc` reconnects sometimes come up blank. The server heals them in place
  (~1–2 s); if a client still shows a blank window, close and reopen it.
- AVC444 has no hardware path; the lossless-text pass (ClearCodec resends, on by
  default) mitigates blurred colored text.
- Port 3389 needs a privileged (root) server; non-root macrdp uses 3390, and so do
  the presets.
- TCC grants survive rebuilds only with a stable code-signing identity; ad-hoc
  rebuilds lose Screen Recording / Accessibility and need re-approval.

Limits specific to this EasyTier setup:

- The UDP features need `mstsc`, the direct preset, and a connect RTT under 80 ms.
- `BIND=0.0.0.0:3390` exposes the port on every interface of the Mac (see above).
- The presets and the installer live in this fork; upstream does not ship them.
- EasyTier has to be running and joined on both ends; macrdp does not manage it.

## Related

- [User manual](user-manual.md) · [Configuration](configuration.md) · [CLI reference](cli.md)
- [Features](features.md) — the UDP transport and its caveats
- [UDP multitransport feasibility](rdp-udp-multitransport-feasibility.md) — FEC NO-GO, soak results, offer gates
- [Two UDP tunnels](udp-two-tunnels-design.md) — reliable + lossy tunnel design
- [Audit log](audit-log.md) · [SIEM forwarding](siem-forwarding.md)
- [Packaging README](../packaging/README.md) — build, install, LaunchAgent
- [EasyTier admin handbook (简体中文)](easytier-zh.md) · [Upstream sync](upstream-sync.md)
