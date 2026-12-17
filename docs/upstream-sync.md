# Upstream sync and fork accounting

<!-- (our-fork 43) Two-repo fork layout, the IronRDP pin rules, the upstream sync
     runbook (scripts/sync-upstream.sh), the (our-fork N) ledger, and the release
     dual-rev record. Companion script: scripts/sync-upstream.sh (our-fork 44). -->

Two GitHub repositories carry this fork, each with its own upstream:

| Layer | Our fork | Upstream | What we control |
|---|---|---|---|
| App: server, tools, packaging, docs | `PageNotFound200/macrdp` (default branch `main`) | `clintcan/macrdp` (default branch `main`) | the IronRDP rev (our-fork 1) and every fork change |
| Protocol: `ironrdp-*` crates | `PageNotFound200/IronRDP` (branch `macrdp-fc998f1c`) | `clintcan/IronRDP` (default branch `master`) | the `macrdp-*` branches that carry macrdp's divergences |

GitHub serves any commit in the fork network through either repository URL, so the
URL alone does not choose a repository. The pin uses our fork's URL so that the
rev's branch and the repository ruleset sit in the repository we control; the
upstream repositories stay untouched.

## Current baseline

Verified 2026-12-17 against the GitHub API and the local checkouts.

| Item | State |
|---|---|
| App `main` | Fork `main` after the four workstreams merged (`6ec8ab6`; `(our-fork 1–54)`); upstream base `9ad9af4` (`upstream/main` at the last fetch). Diff against upstream: 29 files — the six pin files from `(our-fork 1)` plus build/signing scripts, presets, docs, and acceptance tooling. |
| Upstream release | `v0.19.0` (2026-12-15) |
| IronRDP fork branch | `origin/macrdp-fc998f1c`, based on upstream `Devolutions/IronRDP@fc998f1c`; fork tip `ea42b9bd` (2026-12-08), two auto-detect commits after the pinned rev |
| Pinned IronRDP rev | `1977020023ba4ce8cbfb9322d1b56bc78cee983d` — on the `macrdp-fc998f1c` **history**, not its tip; the same rev upstream macrdp pins at `clintcan/IronRDP` |
| Pin check | `scripts/check-ironrdp-pin.sh` prints `ok: 31 IronRDP pins, all 1977020023ba4ce8cbfb9322d1b56bc78cee983d, on a macrdp* branch of https://github.com/PageNotFound200/IronRDP.git`, then the not-the-tip note |
| Local IronRDP clone | sibling of the main checkout (`<main checkout>/../ironrdp`): origin `PageNotFound200/IronRDP`, upstream `clintcan/IronRDP` |
| Protocol fork Actions | disabled (`repos/PageNotFound200/IronRDP/actions/permissions` → `enabled: false`) |
| Protocol branch protection | ruleset `protect-macrdp-branches`, enforcement active: `refs/heads/macrdp` and `refs/heads/macrdp-*`; rules `deletion` and `non_fast_forward` |
| App fork Actions | enabled, `allowed_actions: all`, default workflow permissions `read`; workflows `ci`, `release`, `security` are active; no workflow run exists on the fork at the time of writing |

App fork automation details: `ci` runs on pushes to `main` and on pull requests;
`security` runs on dependency-path pushes, pull requests and its schedule;
`release` runs only for `v*` tags and manual dispatch. If the fork should run no
upstream automation at all, disable Actions in the fork's Settings and record the
decision here. Do not push `v*` tags to the fork unless a fork release is intended.

## Pin rules (our-fork 1)

- Every `ironrdp-*` git dependency in every tracked `Cargo.toml` comes from
  `https://github.com/PageNotFound200/IronRDP.git` at a full 40-hex `rev`, and all
  of them use one rev. No branch, no tag, no other fork.
- `Cargo.lock`: every IronRDP source is that commit from that URL.
- `vendor/macrdp-rdpeudp/Cargo.toml` and `vendor/macrdp-rdpeudp/fuzz/Cargo.toml` pin
  `ironrdp-core` at the same rev.
- `deny.toml` `allow-git` lists only `https://github.com/PageNotFound200/IronRDP.git`.
- `scripts/check-ironrdp-pin.sh` enforces all of the above and fetches the fork's
  `macrdp*` branch heads to confirm the rev is on one; it prints a note when the
  rev is not a tip. Use `--checkout DIR` to leave the pinned commit checked out.
- `[patch."https://github.com/clintcan/macrdp"] macrdp-rdpeudp = { path = "vendor/macrdp-rdpeudp" }`
  stays as it is. It is not an IronRDP pin: the pinned `ironrdp-server`'s optional
  `multitransport` feature depends on
  `macrdp-rdpeudp = { git = "https://github.com/clintcan/macrdp", rev = "cfaf8042…" }`,
  and Cargo's patch key is that dependency's source URL without the rev. Keeping
  the key is what makes Cargo use the vendored copy — one copy of the RDPEUDP
  code, one set of types. A different key would leave the dependency unpatched and
  pull a second copy. The vendored crate's own `ironrdp-core` pin is covered by
  the rule above.

Bumping the rev: pick the commit on a `macrdp*` branch of
`PageNotFound200/IronRDP` (move a branch there first when the commit is new),
update the manifests, let `cargo` regenerate `Cargo.lock`, then run
`scripts/check-ironrdp-pin.sh`, `cargo build` and a smoke test. A pin that lags
the branch tip is deliberate while it is the rev upstream also pins; record that
choice in the release note.

## Sync cadence and procedure

Every 2–4 weeks, and before any release build. The app layer is merged (not
rebased) so the `(our-fork N)` commits and their history stay intact; the IronRDP
layer is re-based per upstream base (next section).

```bash
# 1. Read-only survey: fetch upstream, show upstream/main commits missing from
#    HEAD, list this branch's (our-fork N) commits, run the pin check.
scripts/sync-upstream.sh

# 2. The same plus the IronRDP fork's missing upstream/master commits
#    (read-only fetch in <main checkout>/../ironrdp).
scripts/sync-upstream.sh --ironrdp

# 3. Merge upstream/main into the current branch (clean tree, pin check passing).
#    Conflicts stop the script with a non-zero exit and are left for you.
scripts/sync-upstream.sh --merge
```

The script never pushes. `--merge` stops when the tree is dirty, the HEAD is
detached, or the pre-merge pin check fails (`--skip-pin` bypasses the check, for a
network problem). After a clean merge it re-runs the pin check. On conflicts:
resolve, `git add <files>`, `git commit` (or `git merge --continue`), or
`git merge --abort`; the script does neither.

What the conflict usually is: upstream changed its IronRDP URL or rev in
`Cargo.toml` / `Cargo.lock`, or touched the vendored manifests. Keep
`PageNotFound200/IronRDP` and a rev on a `macrdp*` branch of the fork (our-fork
1). If the new upstream rev exists on no `macrdp*` branch of the fork yet, bring
that branch over first (separate, reviewed change); the new rev can also need
porting work (next section).

After the merge:

1. `scripts/check-ironrdp-pin.sh` prints ok. The not-the-tip note is informational;
   decide whether to move the pin.
2. `cargo build` and a smoke test. Use a temporary `--config` / staging directory,
   not the installed config; when the acceptance branch is merged, run
   `scripts/acceptance/smoke-local.sh <macrdp-binary>` (our-fork 50–59) and a
   real client login. For an EasyTier- or UDP-relevant sync, repeat the UDP
   verification in [easytier.md](easytier.md).
3. Commit; the maintainer pushes.

## IronRDP rebase and pin bumps

Upstream macrdp pins its own IronRDP. When that pin moves, decide whether the fork
takes the new rev:

1. Fetch `clintcan/IronRDP`; create a `macrdp-<upstream-base7>` branch from the
   new base (current branch: `macrdp-fc998f1c`, base `fc998f1c`; older:
   `macrdp-79e763a0`, `macrdp`).
2. Port each divergence as one commit whose subject names the crate and the
   divergence number. [ironrdp-divergences.md](ironrdp-divergences.md) is the
   ledger: use "Rebase onto fc998f1c", "Retired at fc998f1c", "Retired at
   79e763a0", "Retired at e258f6a0" and "Porting notes for the next rebase" to see
   what upstream absorbed and what macrdp calls instead. Mark newly retired
   divergences in the same doc.
3. Push the branch to `PageNotFound200/IronRDP`. The ruleset covers `macrdp*`
   branches: no force-push, no delete; a new branch is additive. Never delete,
   rename or restrict `clintcan/IronRDP`.
4. Bump the app pin (previous section), run the pin check, `cargo build` and the
   smoke test.

## `(our-fork N)` ledger

The app repo has two number streams: upstream's `(macrdp N)` and this fork's
`(our-fork N)`. Fork-added or fork-modified code and docs carry a `(our-fork N)`
marker in a file header or HTML comment; the fork's commits use
`type(fork): (our-fork N) …` as the subject. One number per change unit. Find the
current maximum before taking the next one:

```bash
git log --all --oneline --fixed-strings --grep='(our-fork '
git grep -n -E '\(our-fork [0-9]+\)'
```

| Range | Area | Allocated at the time of writing |
|---|---|---|
| 1 | IronRDP pin: `Cargo.toml`, `Cargo.lock`, `deny.toml`, `scripts/check-ironrdp-pin.sh`, the two `vendor/macrdp-rdpeudp` manifests | 1 |
| 2–19 | Build, signing, packaging, controller helpers | 2–12 (2 `make-dev-cert.sh`; 3–7, 10–12 `make-app.sh`, `make-dmg.sh`, `make-tray-app.sh`, make-audio/make-camera/hud/shield helpers; 8–9 `packaging/README.md`, `docs/fork-signing.md`) |
| 20–39 | EasyTier presets, installer, their doc pointers | 20–24 (20–21 presets, 22 installer, 23 packaging README, 24 configuration pointer) |
| 40–49 | Documentation and upstream sync | 40–44 (40 `docs/easytier.md`, 41 `docs/easytier-zh.md`, 42 user-manual/README links, 43 `docs/upstream-sync.md`, 44 `scripts/sync-upstream.sh`) |
| 50–59 | Acceptance | 50–54 (50 `scripts/acceptance/smoke-local.sh`; 51 baseline report; 52 acceptance matrix; 53–54 exec bit + P0 scope) |

Ranges are reservation zones, not exclusive permissions, and the table is a
snapshot: update the Allocated column when a workstream lands.

## Release record: dual revs

Every fork release records both layers. Copy this template into the release notes
or the release pull request:

```markdown
## macrdp vX.Y.Z — fork build N (YYYY-MM-DD)

- App: PageNotFound200/macrdp @ <40-hex app commit> (branch main; tag <tag>)
- Upstream base: clintcan/macrdp @ <40-hex upstream/main commit>
  (the upstream/main merged into this build)
- (our-fork) commits in this build: <N> — `git log --oneline -F --grep='(our-fork '`
- IronRDP: PageNotFound200/IronRDP @ <40-hex rev>
  - branch: macrdp-<base7>; rev on its history, tip @ <tip7> at build time
  - pin check: `scripts/check-ironrdp-pin.sh` → ok, all <rev>, on a macrdp* branch
  - divergences: <N> in <crates>; retired in this bump: <none / list>
- Build: rustc <version>, macOS <version>, `cargo build` clean; `cargo deny check` <result>
- Artifacts: <names> and SHA256SUMS
- Verification: smoke (our-fork 50–59), mstsc login, clipboard/audio/file,
  EasyTier UDP verdict (preset, version, flows) or "TCP only"
- Notes: upstream changes included; fork-only risks
```

## Also see

- [ironrdp-divergences.md](ironrdp-divergences.md) — the divergence ledger and its
  Retired / Porting notes
- [easytier.md](easytier.md) · [easytier-zh.md](easytier-zh.md)
- [scripts/check-ironrdp-pin.sh](../scripts/check-ironrdp-pin.sh) ·
  [scripts/sync-upstream.sh](../scripts/sync-upstream.sh)
