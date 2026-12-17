# Packaging — `macrdp.app` (personal use)

Wraps the `macrdp` binary in a stably-signed `.app` bundle and runs it as a
per-user **LaunchAgent**. The point is not double-click UX (macrdp is a
flag-driven server) — it's a **stable signed identity at a fixed path** so the
Screen Recording / Accessibility TCC grants survive rebuilds, plus
non-interactive autostart via the Keychain.

The LaunchAgent runs the **signed binary directly** as
`macrdp --config <config.env>` — the binary parses the same `key=value` file the
menu-bar controller edits. (There used to be an unsigned `macrdp-launch` shell
wrapper here; it was removed because macOS Background Task Management re-flagged
it as a new "background item" on every rebuild — a signed Mach-O launch target
is approved once and stays approved.)

This layout is also GUI-ready: the menu-bar controller drives the same
LaunchAgent and edits the same `config.env` — no re-permissioning.

> **vs. `dist/install.sh`:** the repo's other auto-start path installs a *bare
> binary* to `~/.local/bin/macrdp` under the launchd label `com.user.macrdp`.
> This `packaging/` path instead produces a real `.app` bundle under the label
> `com.clintcan.macrdp`. They share the `macrdp` Keychain entry and both bind
> `:3390`, so they're **mutually exclusive** — pick one. Use `dist/install.sh`
> for the lightweight binary; use `packaging/` when you want a stable bundle
> identity and a path a future GUI can build on. The build is staged in
> `target/macrdp.app` (gitignored) before install.

## Files

| File | Role |
|------|------|
| `Info.plist` | Bundle metadata template (`__VERSION__` filled from `Cargo.toml`); `LSUIElement` agent, `NSAppleEventsUsageDescription`. |
| `config.env.example` | Seed for `~/Library/Application Support/macrdp/config.env`. The signed binary reads this directly via `macrdp --config`. |
| `launchagent.plist.template` | LaunchAgent template (`__LABEL__`/`__APP_DIR__`/`__HOME__` filled at install). |
| `make-app.sh` | Build → assemble bundle → co-sign helper + bundle (incl. the embedded smart-card IFD handler and "macrdp Microphone" driver) → install. |
| `make-dev-cert.sh` | (our-fork 8) Idempotently create the local self-signed `macrdp-dev` codeSigning certificate in the login keychain — the stable identity the signing scripts prefer. |
| `install-launchagent.sh` | Seed config, render plist, bootstrap the agent. |
| `presets/easytier-direct.env`, `presets/easytier-relay.env` | (our-fork 20, 21) EasyTier `config.env` fragments — direct (RDP UDP + EGFX migration + lossy AAC) and relay (TCP-only). See [EasyTier presets](#easytier-presets). |
| `install-easytier-preset.sh` | (our-fork 22) Merge one EasyTier preset into `config.env`: only the preset's keys are rewritten, idempotent, `.bak` before writing, `--dry-run` / `--config` / `--restart`. |
| `ifd-Info.plist` | Info.plist template for the embedded `ifd-macrdp.bundle` (smart-card IFD handler); `__VERSION__`/`__BUNDLE_ID__` filled by `make-app.sh`. |
| `install-ifd-handler.sh` | Privileged install of the IFD handler into `/usr/local/libexec/SmartCardServices/drivers` (one GUI admin prompt). Run interactively it offers the USB-trigger picker below. Also embedded in the app at `Contents/Resources/`. |
| `make-audio-plugin.sh` | Build the "macrdp Microphone" CoreAudio plug-in (`macrdp-mic.driver`, no Xcode). `make-app.sh` runs it to embed the driver in the app. |
| `install-audio-plugin.sh` | Privileged install of `macrdp-mic.driver` into `/Library/Audio/Plug-Ins/HAL` + a coreaudiod restart (one GUI admin prompt); `--uninstall` removes it. Embedded in the app next to the driver; the menu-bar controller runs it. |
| `select-usb-trigger.sh` | List attached USB devices and pick one as the IFD-handler load trigger; prints its `VID PID` (and a ready-to-paste `IFD_VID=.. IFD_PID=..` install line). Invoked by `install-ifd-handler.sh` interactively; runnable standalone. Embedded in the app next to the installer. |
| `notarize.sh` | Notarize + staple a `.app`/`.dmg`/`.pkg` (used by the build scripts). |
| `make-dmg.sh` | Wrap signed apps into a signed + notarized distribution DMG (styled icon layout; `SKIP_DMG_LAYOUT=1` (our-fork 7) skips the Finder/AppleScript step for non-interactive builds). |
| `make-icns.sh` | Build `AppIcon.icns` from a square PNG (used by the build scripts). |

### App icon & DMG styling

With the supplied `packaging/icon.png`, the controller follows the system
appearance while running. Xcode 26 or newer also builds the light and dark
variants into both apps for Finder. Set `ICON_DEVELOPER_DIR` to select a
different Xcode for this step. Older tools still produce the static ICNS.

The renderer uses coordinates specific to the supplied artwork.
Replacing the shared PNG or using a per-app override skips that renderer.
To use a custom icon, drop a square **`packaging/icon.png`** into the tree.
The build bakes it into
both bundles' `AppIcon.icns` + `CFBundleIconFile`. Per-app overrides:
`packaging/macrdp.png` (server) and `packaging/macrdpController.png` (controller);
each falls back to `icon.png`. No icon file → bundles use the default (generic) icon.

`make-dmg.sh` lays out the DMG window (positioned app + controller + `/Applications`
drop-link) via Finder automation — **best-effort**: if the build process lacks
Finder automation permission it falls back to an unstyled but functional DMG.
Optional **`packaging/dmg-background.png`** sets a window background.

## One-time setup

```bash
# 0. (our-fork 8) One-time: create the local self-signed "macrdp-dev"
#    codeSigning certificate so TCC grants survive rebuilds. Idempotent;
#    the signing scripts prefer it automatically when it exists (else ad-hoc).
packaging/make-dev-cert.sh

# 1. Build + install the bundle to /Applications. Without CODESIGN_IDENTITY
#    the scripts sign with macrdp-dev when present.
#    Use APP_DIR=$HOME/Applications to avoid sudo.
packaging/make-app.sh

# 2. Store the macOS account password so launchd can start headless.
security add-generic-password -s macrdp -a "$(id -un)" -w 'YOUR_PASSWORD'

# 3. Install + load the LaunchAgent.
packaging/install-launchagent.sh

# 4. First launch will need TCC grants. Grant macrdp.app under
#    System Settings -> Privacy & Security -> Screen Recording AND Accessibility,
#    then: launchctl kickstart -k gui/$(id -u)/com.clintcan.macrdp
```

## Day to day

```bash
tail -f ~/Library/Logs/macrdp.log                       # logs
launchctl print gui/$(id -u)/com.clintcan.macrdp        # status (state/pid)
$EDITOR "$HOME/Library/Application Support/macrdp/config.env"
launchctl kickstart -k gui/$(id -u)/com.clintcan.macrdp # apply config change
launchctl bootout    gui/$(id -u)/com.clintcan.macrdp   # stop entirely
```

Edit feature toggles (H.264, AAC, HiDPI, un-minimize-on-Cmd+Tab), the headless virtual display
(`VIRTUAL_DISPLAY`/`PRIMARY_MODE`/`VD_WIDTH`/`VD_HEIGHT`), bind address, and
an `EXTRA_FLAGS` escape hatch in `config.env`. It's outside the bundle, so edits
never disturb the code signature or the TCC grants.

> **How `EXTRA_FLAGS` interacts with the dedicated keys.** Its tokens are appended to
> argv *after* every dedicated key, which has three outcomes:
> - **On/off flags in `EXTRA_FLAGS` override their dedicated key silently.** For example,
>   `ALT_TAB_SWITCH=0` plus `EXTRA_FLAGS="--alt-tab-switch"` leaves Alt+Tab **on**.
> - **A flag that takes a value can't appear in both.** macrdp refuses to start
>   (`the argument '--bind <BIND>' cannot be used multiple times`).
> - **`BITRATE` always wins** over a `--bitrate` in `EXTRA_FLAGS`, which is dropped.
>
> Unrecognised keys are silently ignored (for forward compatibility), so a typo or an
> older installed binary also fails quietly. If a setting seems to have no effect,
> check `EXTRA_FLAGS` first.

<!-- (our-fork 23) EasyTier scenario presets + the merge installer. -->
## EasyTier presets

Two `config.env` fragments for running macrdp over an EasyTier L3 network
(Windows `mstsc` -> `<easytier-virtual-ip>:3390`):

- `presets/easytier-direct.env` — direct peer path: `BIND="0.0.0.0:3390"`, RDP UDP
  multitransport + EGFX migration, lossy AAC audio, adaptive bitrate, Ctrl->Cmd,
  Keychain.
- `presets/easytier-relay.env` — relay / high-latency path: same bind, AAC,
  adaptive bitrate, Ctrl->Cmd and Keychain, with the UDP keys explicitly forced
  to `0` (TCP-only). On a relay link the reliable UDP tunnel
  head-of-line-blocks under loss/jitter like TCP, so AAC + adaptive bitrate are
  the win there.

Apply one — only the keys named in the preset are rewritten; every other line
(comments, blank lines, other keys) and the file order are kept, and applying
the same preset twice changes nothing:

```bash
packaging/install-easytier-preset.sh direct            # apply, print the kickstart step
packaging/install-easytier-preset.sh relay --restart   # apply + kickstart the LaunchAgent
packaging/install-easytier-preset.sh direct --dry-run  # old -> new per key, no writes
packaging/install-easytier-preset.sh direct --config /tmp/macrdp-config.env
```

The target defaults to `~/Library/Application Support/macrdp/config.env` and is
seeded from `config.env.example` first if it does not exist. Before a real write
the previous file is copied to `config.env.bak` (then `.bak.1`, `.bak.2`, ... —
an older backup is never overwritten). `--restart` runs the
`launchctl kickstart -k gui/$(id -u)/com.clintcan.macrdp` for the default config
path only; with `--config` it is skipped, and without it the command is just
printed. The presets only set dedicated keys: a UDP flag left in `EXTRA_FLAGS`
wins over them (see the `EXTRA_FLAGS` note above), so clear any
`--enable-udp-multitransport` / `--udp-migrate-egfx` / `--enable-lossy-audio`
from `EXTRA_FLAGS` when switching to `relay`.

**Security:** `BIND="0.0.0.0:3390"` listens on every interface, so any host that
can reach this Mac (not only EasyTier peers) sees the RDP port; it still
requires NLA/CredSSP and is covered by the default rate-limit/lockout. Keep the
Mac on the EasyTier / trusted network, never port-forward 3390 to the internet,
and restrict inbound 3390 in the macOS firewall if you need a tighter scope.

**UDP fallback:** RDP UDP inside the EasyTier tunnel is UDP-in-UDP and not yet
field-verified. If the UDP tunnel does not come up or the session stutters,
apply `relay` (or set `ENABLE_UDP_MULTITRANSPORT=0`, `UDP_MIGRATE_EGFX=0`,
`ENABLE_LOSSY_AUDIO=0`): TCP always works, and AAC + adaptive bitrate stay on.

## Smart-card redirection (optional)

Lets the connecting client's smart-card reader be used by macOS apps. The
macOS-side virtual reader is a PC/SC IFD handler that `make-app.sh` builds and
**embeds in the app** (`Contents/Resources/ifd-macrdp.bundle`); it ships in the
DMG. It must be installed once into the system driver directory (root-owned), so
it needs a one-time admin prompt and **isn't** done by drag-to-Applications:

```bash
# Install the IFD handler (GUI admin prompt; no manual sudo). From a checkout:
packaging/install-ifd-handler.sh
# …or from an installed app (e.g. a DMG install):
/Applications/macrdp.app/Contents/Resources/install-ifd-handler.sh

# Bind the USB device that triggers the driver load (macOS loads IFD drivers
# only on a matching USB hotplug — a headless server needs a permanent dongle):
IFD_VID=0x2174 IFD_PID=0x2100 packaging/install-ifd-handler.sh

# Uninstall:
packaging/install-ifd-handler.sh --uninstall
```

Then set `ENABLE_SMARTCARD_REDIRECTION=1` in `config.env` (and have the client
redirect its reader: mstsc → Local Resources → More → Smart cards). Verify the
reader registered with `system_profiler SPSmartCardsDataType`.

## Microphone redirection (optional)

Presents the connecting client's microphone to macOS apps as **"macrdp
Microphone"**. The device is a CoreAudio plug-in that `make-app.sh` builds and
**embeds in the app** (`Contents/Resources/macrdp-mic.driver`). Like the IFD
handler, it must be installed once into a root-owned system directory, so it
needs an admin prompt and isn't done by drag-to-Applications. Installing restarts
coreaudiod, which briefly interrupts sound.

The easy way: the menu-bar controller → Settings → **Redirection** → Microphone →
**Install macrdp Microphone…** (it shows **Update…** when the app bundles a newer
driver than the installed one, and **Remove…** once installed). Or by hand:

```bash
# From an installed app (e.g. a DMG install):
/Applications/macrdp.app/Contents/Resources/install-audio-plugin.sh
# …or from a checkout (after packaging/make-audio-plugin.sh):
packaging/install-audio-plugin.sh
# Uninstall:
packaging/install-audio-plugin.sh --uninstall
```

Then set `ENABLE_MICROPHONE_REDIRECTION=1` (the controller's toggle) and have the
client redirect its mic (mstsc → Local Resources → Remote audio → Settings →
*Record from this computer*; FreeRDP `/microphone`). Other local accounts on the
Mac can listen to a live stream — see the trust note in `docs/macos-gotchas.md`.

## Notes & limits

- **Bundle-ID prefix is configurable** via `BUNDLE_PREFIX` (default `com.clintcan`):
  the app becomes `$BUNDLE_PREFIX.macrdp`, the LaunchAgent label the same, and the
  controller `$BUNDLE_PREFIX.macrdp.controller`. **Set the *same* `BUNDLE_PREFIX`
  for `make-app.sh`, `install-launchagent.sh`, and `gui/make-tray-app.sh`** — the
  controller derives the agent label from its own bundle id, so a mismatch makes
  it drive the wrong (or no) agent. Pick this before your first public build (it's
  what publishes under your company's reverse-DNS). The launchctl examples below
  use the default label; substitute yours if you changed the prefix.

  ```bash
  BUNDLE_PREFIX="com.acme" packaging/make-app.sh
  BUNDLE_PREFIX="com.acme" packaging/install-launchagent.sh
  BUNDLE_PREFIX="com.acme" gui/make-tray-app.sh
  ```
- **Ad-hoc signing is local-only.** `make-app.sh` ad-hoc signs by default
  (`CODESIGN_IDENTITY=-`), which is fine for your own machine but Gatekeeper
  quarantines it on anyone else's. For distribution, sign with a Developer ID
  and notarize:

  ```bash
  # one-time: store notary credentials in the keychain
  xcrun notarytool store-credentials macrdp-notary \
    --apple-id you@example.com --team-id TEAMID --password <app-specific-pw>

  # build signed + notarized + stapled (secure timestamp is automatic for a real ID)
  CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
    NOTARIZE=1 NOTARY_PROFILE=macrdp-notary packaging/make-app.sh
  ```

  `packaging/notarize.sh` (zip → `notarytool submit --wait` → `stapler staple`)
  runs on the staged app so the ticket travels with the install copy.
  **Note:** the Mac App Store is not a viable channel — macrdp uses the private
  `CGVirtualDisplay` API and system-wide `CGEventPost`/ScreenCaptureKit, which
  the MAS sandbox forbids. Ship a notarized direct download (DMG/zip).

- **Distribution DMG.** Once the app(s) are signed + notarized, wrap them into a
  download-ready DMG (with an `/Applications` drop-link), then sign + notarize
  the DMG itself so it passes Gatekeeper offline:

  ```bash
  # build + notarize both apps first (NOTARIZE=1 as above), then:
  CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
    NOTARIZE=1 NOTARY_PROFILE=macrdp-notary packaging/make-dmg.sh
  # -> target/macrdp-<version>.dmg  (pass explicit App.app paths to override)
  ```

  Verifying a notarized DMG: `xcrun stapler validate <dmg>` is definitive;
  `spctl` needs `--type open --context context:primary-signature` or it reports
  a misleading "Insufficient Context".

- **The release DMG (`macrdp-<version>-usb.dmg`) needs three provisioning
  profiles, and both apps built with them.** USB redirection needs the server's
  `com.apple.developer.usb.host-controller-interface` entitlement, and camera
  redirection needs the controller to carry the camera system extension and the
  `com.apple.developer.system-extension.install` entitlement. Leave either out
  and that feature fails on every user's Mac: the v0.11.2 DMG shipped a
  controller without the camera extension (#319), and "Enable macrdp Camera"
  failed with "Missing entitlement". `make-dmg.sh` now refuses a controller
  without it (`ALLOW_NO_CAMERA=1` overrides). Build into a staging folder, not
  `/Applications` and not `target/`:

  ```bash
  ID="Developer ID Application: Your Name (TEAMID)"
  STAGE=/path/to/release-stage            # an empty folder
  # 1. Server: the USB entitlement + its profile (macrdp.entitlements).
  CODESIGN_IDENTITY="$ID" NOTARIZE=1 NOTARY_PROFILE=macrdp-notary \
    PROVISION_PROFILE=/path/to/macrdp.provisionprofile \
    APP_DIR="$STAGE" packaging/make-app.sh
  # 2. Controller: the camera system extension, with the controller's and the
  #    extension's profiles (docs/camera-extension-setup.md).
  CODESIGN_IDENTITY="$ID" NOTARIZE=1 NOTARY_PROFILE=macrdp-notary \
    CAMERA_EXTENSION=1 \
    PROVISION_PROFILE=/path/to/macrdp-controller.provisionprofile \
    CAMERA_PROVISION_PROFILE=/path/to/macrdp-camera.provisionprofile \
    APP_DIR="$STAGE" gui/make-tray-app.sh
  # 3. The DMG.
  CODESIGN_IDENTITY="$ID" NOTARIZE=1 NOTARY_PROFILE=macrdp-notary \
    DMG_NAME="macrdp-<version>-usb.dmg" \
    packaging/make-dmg.sh "$STAGE/macrdp.app" "$STAGE/macrdpController.app"
  ```

  Build it **after** tagging the release, so `macrdp --version` reports the tag
  and not a `git describe` string. Then check the DMG itself, mounted, before
  publishing it:

  ```bash
  M=$(hdiutil attach -nobrowse -readonly macrdp-<version>-usb.dmg | tail -1 | awk -F'\t' '{print $NF}')
  xcrun stapler validate macrdp-<version>-usb.dmg              # notarized
  for a in macrdp macrdpController; do
    spctl -a -vv "$M/$a.app"                                   # accepted, Notarized Developer ID
    codesign --verify --deep --strict "$M/$a.app" && echo ok
    codesign -d --entitlements - "$M/$a.app"                   # see below
  done
  ls "$M/macrdpController.app/Contents/Library/SystemExtensions"
  hdiutil detach "$M"
  ```

  Expect the server to list `usb.host-controller-interface`, the controller
  `system-extension.install`, both apps an `embedded.provisionprofile`, and the
  controller a `…controller.camera.systemextension`. The helpers inside
  `macrdp.app/Contents/Resources` (smart-card bundle, microphone driver,
  `macrdphud`, `macrdpshield`) need no entitlements, only the Developer ID
  signature and hardened runtime that `make-app.sh` gives them.
- **(our-fork 8) Personal fork DMG (no Developer ID, no Apple profiles).**
  The self-signed `macrdp-dev` identity produces a DMG that installs and keeps
  TCC grants across rebuilds *on the machine that built it*, but it is not
  notarized and cannot carry Apple's restricted entitlements. Build into a
  staging folder and pass `ALLOW_NO_CAMERA=1` (no camera system extension)
  and `SKIP_DMG_LAYOUT=1` (skip the Finder AppleScript so no Automation
  prompt can block the build):

  ```bash
  packaging/make-dev-cert.sh                      # once, idempotent
  APP_DIR=/path/to/stage packaging/make-app.sh
  APP_DIR=/path/to/stage gui/make-tray-app.sh
  CODESIGN_IDENTITY=macrdp-dev ALLOW_NO_CAMERA=1 SKIP_DMG_LAYOUT=1 \
    DMG_NAME="macrdp-<version>-fork.dmg" \
    packaging/make-dmg.sh /path/to/stage/macrdp.app /path/to/stage/macrdpController.app
  ```

  Camera and USB redirection need the provisioning profiles described above
  (and therefore a Developer ID), so neither is in this DMG; the server's
  embedded IFD handler / microphone driver / HUD / shield helpers are still
  built and signed with `macrdp-dev`. On other Macs the DMG is quarantined:
  right-click → Open (or clear the quarantine attribute) once. Full
  build/sign/DMG pipeline, verification commands and limits:
  [docs/fork-signing.md](../docs/fork-signing.md).
- **TCC is keyed to the binary.** The grants attach to `Contents/MacOS/macrdp`
  (the process that calls ScreenCaptureKit / CGEventPost) — which is exactly the
  process launchd now runs. Keep the install path stable and the grants persist.
- **Re-signing on rebuild** keeps the same identity as long as the bundle ID,
  install path, and signing identity are unchanged — so re-running
  `make-app.sh` for an update does not reset permissions. **CAVEAT: this is
  only true with a real certificate identity — ad-hoc signing (`-`) can NOT
  keep TCC grants across rebuilds.** An ad-hoc signature has no certificate,
  so its designated requirement degrades to `cdhash H"<hash of the binary>"`
  (verify with `codesign -d -r- macrdp.app`) — TCC keys the grant to that
  exact binary hash, and every rebuild changes it, invalidating the grant
  (confirmed live 2026-07-05: three consecutive ad-hoc rebuilds each required
  re-granting Screen Recording + Accessibility). The zero-cost fix is a
  **self-signed code-signing certificate named `macrdp-dev`** in the login
  keychain — `make-app.sh` auto-prefers it when `CODESIGN_IDENTITY` is unset —
  which makes the requirement `identifier "com.clintcan.macrdp" and
  certificate leaf = H"<cert hash>"`, stable across rebuilds. Create it once
  via Keychain Access → Certificate Assistant → Create a Certificate →
  type "Code Signing", or with the scripted flow (our-fork 8):
  ```bash
  packaging/make-dev-cert.sh
  ```
  The script wraps the `openssl req -x509` / `openssl pkcs12 -export
  -legacy` / `security import -T /usr/bin/codesign` / `security
  add-trusted-cert -p codeSign` sequence (self-signed, keyUsage
  digitalSignature, EKU codeSigning, basicConstraints CA:FALSE, 10 years) and
  skips when a valid `macrdp-dev` identity already exists. (`-legacy`
  matters: macOS `security` can't read OpenSSL 3's default PKCS12.) `make-app.sh`,
  `gui/make-tray-app.sh`, the HUD/shield helper scripts, the audio plug-in and
  camera-extension builders, and `make-dmg.sh` all prefer `macrdp-dev` when
  `CODESIGN_IDENTITY` is unset (our-fork 3–7) and sign without a secure
  timestamp for it. One re-grant after switching identities, then grants persist.
- Login-window / lock-screen / secure-input contexts still can't receive
  synthetic input — an OS limitation, unchanged by packaging.
