# Fork build, signing and DMG pipeline

(our-fork 9) This document describes how the `PageNotFound200/macrdp` fork is
built, signed and wrapped into a DMG without an Apple Developer ID. It is the
fork-specific companion to [`packaging/README.md`](../packaging/README.md)
(the upstream packaging manual still applies) and to the plan in
`macos-rdp-server-plan.md` §8–§9.

The fork keeps every crate from `PageNotFound200/IronRDP` at the rev pinned in
`Cargo.toml` (`[patch.crates-io]`, our-fork 1); `scripts/check-ironrdp-pin.sh`
checks that pin. The first build of a fresh checkout fetches that rev from
GitHub, so it needs network access.

## Prerequisites

- macOS on Apple silicon (verified on macOS 27.3 arm64).
- Command Line Tools only — no full Xcode. The Swift helpers and the
  controller build with SwiftPM (`swift build -c release`).
- Rust 1.96 (stable), Swift 6.4.
- `openssl`. Homebrew's OpenSSL 3 is preferred (the script passes `-legacy` to
  `openssl pkcs12` so `security import` can read the file); the stock
  `/usr/bin/openssl` (LibreSSL) also works because it already writes the
  legacy PKCS#12 format.
- No Developer ID certificate, no notary profile, no provisioning profiles.

## Signing identity

Every packaging script resolves its identity the same way (our-fork 3–7):

1. an explicit `CODESIGN_IDENTITY` value;
2. otherwise `macrdp-dev` when `security find-identity -v -p codesigning`
   lists it (created once by `packaging/make-dev-cert.sh`, our-fork 2);
3. otherwise `-` (ad-hoc).

| Script | Resolution | Notes |
|---|---|---|
| `packaging/make-app.sh` | upstream rule | server app + nested IFD handler, microphone driver, `macrdphud`, `macrdpshield` |
| `gui/make-tray-app.sh` | our-fork 3 | controller app |
| `gui/make-hud-helper.sh`, `gui/make-shield-helper.sh` | our-fork 4 | standalone helper builds |
| `packaging/make-audio-plugin.sh` | our-fork 5 | `macrdp-mic.driver` |
| `packaging/make-camera-extension.sh` | our-fork 6 | assembles only; a self-signed system extension can't activate |
| `packaging/make-dmg.sh` | our-fork 7 | signs the DMG when the identity isn't `-` |

Ad-hoc (`-`) and `macrdp-dev` are signed with `--timestamp=none`: neither can
reach Apple's timestamp authority, and the self-signed certificate has no
chain to it. Only a real Developer ID gets `--timestamp`. `NOTARIZE=1` and
`PROVISION_PROFILE` refuse `-` and `macrdp-dev` (our-fork 10) because
notarization and Apple-issued entitlements need a Developer ID.

### Creating the `macrdp-dev` certificate

```bash
packaging/make-dev-cert.sh
```

The script is idempotent and safe to re-run. When a valid `macrdp-dev`
codesigning identity already exists it prints it and exits 0 without touching
the keychain. It never deletes or replaces certificates. If a certificate
with that name exists but is not a valid identity (missing private key or
trust), it explains how to inspect/trust it and exits non-zero.

What it creates (the scripted form of the flow in `packaging/README.md`):

- RSA 2048 self-signed certificate, `CN=macrdp-dev`, valid 3650 days;
- `keyUsage=critical,digitalSignature`,
  `extendedKeyUsage=critical,codeSigning`,
  `basicConstraints=critical,CA:FALSE`;
- PKCS#12 exported with `-legacy` on OpenSSL 3, imported into
  `~/Library/Keychains/login.keychain-db` with
  `security import … -T /usr/bin/codesign`;
- trusted for code signing with `security add-trusted-cert -p codeSign`.

Env overrides: `CERT_CN` (default `macrdp-dev`), `CERT_DAYS` (default 3650),
`KEYCHAIN`, `OPENSSL`.

Check the result:

```bash
security find-identity -v -p codesigning
#   1) <40 hex digits> "macrdp-dev"
security find-certificate -c macrdp-dev -p \
  | openssl x509 -noout -subject -dates -fingerprint -sha1
```

A code signature from this certificate has the designated requirement

```
identifier "<bundle id>" and certificate leaf = H"<certificate SHA-1>"
```

(instead of the `cdhash H"…"` an ad-hoc signature gets). That certificate
leaf requirement is what lets the Screen Recording / Accessibility grants
survive a rebuild, provided the bundle ID, install path and certificate stay
the same.

## Build

```bash
cargo build --release
target/release/macrdp --version
target/release/macrdp --help
```

`target/` may be a symlink to a scratch SSD directory; keep it in place.
`--keychain` is a real CLI flag (the default password source, mirrored by
`USE_KEYCHAIN=1` in `config.env`), so `--help` lists it; the controller
writes the password with `security add-generic-password -s macrdp`.

`--version` reports the `Cargo.toml` version plus the git state captured by
`build.rs` at compile time (for example `0.19.0 (v0.19.0-5-g2d13f86-dirty)`).
Build from a clean tagged tree when the reported suffix matters.

### Command Line Tools and the SwiftUI `@State` macro

With a Command Line Tools-only install (no full Xcode), the macOS 27 SDK
declares SwiftUI's `@State` as a macro implemented by the `SwiftUIMacros`
plugin, which is not shipped in the Command Line Tools toolchain. The
controller then fails to compile with:

```
error: external macro implementation type 'SwiftUIMacros.StateMacro' could not be found for macro 'State()'; plugin for module 'SwiftUIMacros' not found
```

`gui/make-tray-app.sh` (our-fork 12) checks whether the active toolchain has
`libSwiftUIMacros.dylib`; when it doesn't, the script builds the controller
with the newest installed SDK whose SwiftUI still declares `@State` as a
property wrapper (here `MacOSX26.5.sdk`) via `swift build --sdk <path>`. The
resulting binary keeps the package's macOS 13 deployment target and runs on
macOS 27. Set `MACRDP_SWIFT_SDK=/path/to/MacOSX.sdk` to choose an SDK
explicitly, or `MACRDP_SWIFT_SDK=-` to force the default SDK. The HUD/shield
helpers don't use SwiftUI and build with the default SDK.

## Stage and sign the apps

Use a staging folder, never `/Applications` and not `target/` (the scripts
stage their own copies under `target/` first and then copy to `APP_DIR`):

```bash
STAGE=/path/to/artifacts/stage
APP_DIR="$STAGE" packaging/make-app.sh          # macrdp.app
APP_DIR="$STAGE" gui/make-tray-app.sh           # macrdpController.app
```

`packaging/make-app.sh` builds the server binary, the IFD handler cdylib
(`ifd-handler/`), the microphone CoreAudio driver and the Swift helpers, embeds
them in the bundle, and signs every nested item and the outer bundle with the
chosen identity. `gui/make-tray-app.sh` builds `macrdptray` and signs the
controller bundle. With `CODESIGN_IDENTITY` unset both pick
`macrdp-dev` once the certificate exists.

The install copy uses `ditto --norsrc --noextattr` instead of `cp -R`
(our-fork 11). Copying a bundle onto an SMB share can leave a transient
`com.apple.ResourceFork` (AppleDouble) on a nested Mach-O, and the
`codesign --verify --strict` right after the copy then fails with
"resource fork, Finder information, or similar detritus not allowed". `ditto`
keeps the signature intact and omits xattrs, so a staging folder on a network
volume works.

## DMG

`packaging/make-dmg.sh` requires a controller that carries the camera system
extension and its provisioning profile by default. The personal fork build
has neither, so pass `ALLOW_NO_CAMERA=1` — do not try to fake Apple's
restricted entitlements. Use `SKIP_DMG_LAYOUT=1` for a non-interactive build:
it skips the Finder/AppleScript icon layout, which otherwise may raise an
Automation consent dialog and block when no one is there to answer it.

```bash
CODESIGN_IDENTITY=macrdp-dev ALLOW_NO_CAMERA=1 SKIP_DMG_LAYOUT=1 \
  OUT_DIR=/path/to/artifacts DMG_NAME=macrdp-0.19.0-fork.dmg \
  packaging/make-dmg.sh "$STAGE/macrdp.app" "$STAGE/macrdpController.app"
```

The DMG contains both apps, an `/Applications` drop-link, and is signed with
`macrdp-dev` (no secure timestamp). `SKIP_DMG_LAYOUT=1` is our-fork 7.

## Verify

```bash
codesign --verify --deep --strict "$STAGE/macrdp.app"
codesign --verify --deep --strict "$STAGE/macrdpController.app"
codesign -dv --verbose=4 "$STAGE/macrdp.app"      # Authority=macrdp-dev, flags=…runtime
codesign -d -r- "$STAGE/macrdp.app"               # designated requirement
```

Expected in `codesign -d -r-`: the requirement names the bundle identifier
and `certificate leaf = H"<SHA-1 of macrdp-dev>"`. If it still says
`cdhash H"…"`, the ad-hoc identity was used.

DMG checks (same shape as the release checklist in `packaging/README.md`):

```bash
hdiutil verify macrdp-0.19.0-fork.dmg
shasum -a 256 macrdp-0.19.0-fork.dmg > SHA256SUMS
M=$(hdiutil attach -nobrowse -readonly macrdp-0.19.0-fork.dmg | tail -1 | awk -F'\t' '{print $NF}')
codesign --verify --deep --strict "$M/macrdp.app"
codesign --verify --deep --strict "$M/macrdpController.app"
codesign -d -r- "$M/macrdp.app"
hdiutil detach "$M"
```

`SHA256SUMS` should cover deliverables only (the DMG and any app zip), not
staging folders.

## Known limits

- **No notarization, no Developer ID, no stapling.** The DMG and apps are
  self-signed; Gatekeeper will quarantine them on another Mac. The first
  launch needs right-click → Open (or clearing `com.apple.quarantine`), and
  `spctl` will not report an accepted Developer ID. Nothing here is a
  substitute for the Developer ID + notarization flow in
  `packaging/README.md`.
- **No restricted entitlements.** USB redirection needs
  `com.apple.developer.usb.host-controller-interface` and camera redirection
  needs `com.apple.developer.system-extension.install` plus provisioning
  profiles; Apple only issues those to a Developer ID. The personal DMG
  therefore has no camera system extension and no USB entitlement, which is
  why `ALLOW_NO_CAMERA=1` is required. `CAMERA_EXTENSION=1` with
  `macrdp-dev` assembles but will not activate; `PROVISION_PROFILE` with
  `macrdp-dev` stops immediately.
- **TCC is still per-machine state.** The certificate-stable designated
  requirement is what keeps Screen Recording / Accessibility grants across
  rebuilds, but switching from an ad-hoc build to `macrdp-dev` needs one
  re-grant, and the install path and bundle ID must stay fixed. Granting the
  permissions is an interactive step (System Settings → Privacy & Security)
  and is not done by the scripts.
- **The certificate is local.** It lives only in this Mac's login keychain;
  other machines see an untrusted signer and would have to trust the
  certificate themselves. Losing/expiring it means a new identity and a
  re-grant. `make-dev-cert.sh` defaults to 10 years.
- **Unstyled DMG when `SKIP_DMG_LAYOUT=1`.** Functional, but no Finder icon
  layout/background. Without the bypass the layout step runs Finder
  AppleScript and may prompt for Automation permission.
- **Not covered here:** live TCC prompting and persistence (interactive),
  lock-screen/login-window behaviour, notarization (needs a Developer ID), and
  connections from a Windows client. Those are separate acceptance steps.
