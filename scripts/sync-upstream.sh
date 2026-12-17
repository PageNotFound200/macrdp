#!/usr/bin/env bash
# (our-fork 44) Upstream sync helper for the macrdp fork.
#
# Read-only by default: fetch upstream, show what upstream/main has that HEAD
# does not, list this branch's (our-fork N) commits, and run the IronRDP pin
# check. --merge is the only mode that changes this repository: it runs
# `git merge --no-edit upstream/main` and stops on conflicts.
#
# The script never pushes and never resolves or aborts a merge. See
# docs/upstream-sync.md for the full runbook.
#
# Usage: scripts/sync-upstream.sh [--merge] [--skip-pin] [--ironrdp] [--help]

set -euo pipefail

program="$(basename "$0")"

usage() {
    cat <<'EOF'
Usage: scripts/sync-upstream.sh [--merge] [--skip-pin] [--ironrdp] [--help]

Read-only by default: fetch upstream, show upstream/main commits missing from
this branch, list this branch's (our-fork N) commits, and run
scripts/check-ironrdp-pin.sh.

  --merge      Merge upstream/main into the current branch (git merge --no-edit).
               Stops with a non-zero exit on conflicts and leaves the merge for
               you to resolve (or abort). Re-runs the pin check after a clean
               merge. Needs a clean working tree and a branch (not a detached
               HEAD).
  --skip-pin   Skip scripts/check-ironrdp-pin.sh (no fetch of the IronRDP fork).
  --ironrdp    Also fetch the sibling IronRDP checkout's upstream and list
               upstream/master commits missing from its macrdp* branch.
               Read-only unless combined with --merge. Default checkout:
               <main checkout>/../ironrdp; override with IRONRDP_DIR (and
               IRONRDP_BRANCH, default macrdp-fc998f1c).

Never pushes. Bash 3.2 (macOS).
EOF
}

do_merge=0
skip_pin=0
do_ironrdp=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --merge)
            do_merge=1
            ;;
        --skip-pin)
            skip_pin=1
            ;;
        --ironrdp)
            do_ironrdp=1
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            echo "$program: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

root="$(git rev-parse --show-toplevel)"
cd "$root"

branch="$(git rev-parse --abbrev-ref HEAD)"

if [ "$do_merge" = 1 ]; then
    if [ "$branch" = "HEAD" ]; then
        echo "$program: --merge needs a branch, not a detached HEAD" >&2
        exit 1
    fi
    if [ -n "$(git status --porcelain)" ]; then
        echo "$program: --merge needs a clean working tree; commit or stash first" >&2
        git status --short >&2
        exit 1
    fi
fi

if ! git remote get-url upstream >/dev/null 2>&1; then
    echo "$program: no 'upstream' remote. Add it: git remote add upstream https://github.com/clintcan/macrdp.git" >&2
    exit 1
fi

echo "==> git fetch upstream"
if ! git fetch upstream; then
    echo "$program: git fetch upstream failed" >&2
    exit 1
fi

if ! git rev-parse --verify -q 'refs/remotes/upstream/main^{commit}' >/dev/null; then
    echo "$program: upstream/main is missing after the fetch" >&2
    exit 1
fi

echo
echo "==> branch: $branch (HEAD $(git rev-parse --short HEAD))"
ahead="$(git rev-list --count HEAD..upstream/main)"
echo "==> upstream/main commits not on HEAD: $ahead"
if [ "$ahead" = 0 ]; then
    echo "    (none; HEAD already contains upstream/main)"
else
    if [ "$ahead" -gt 40 ]; then
        echo "    (showing the newest 40 of $ahead)"
        git log --oneline -n 40 HEAD..upstream/main | sed 's/^/    /'
    else
        git log --oneline HEAD..upstream/main | sed 's/^/    /'
    fi
fi

echo
ours="$(git log --oneline -F --grep='(our-fork ' upstream/main..HEAD)"
echo "==> (our-fork N) commits not on upstream/main:"
if [ -z "$ours" ]; then
    echo "    (none)"
else
    printf '%s\n' "$ours" | sed 's/^/    /'
    max="$(printf '%s\n' "$ours" | grep -E -o '\(our-fork [0-9]+\)' | tr -cd '0-9\n' | sort -n | tail -1 || true)"
    if [ -n "$max" ]; then
        echo "    highest single number in those subjects: (our-fork $max)"
    fi
fi

pin_status=0
if [ "$skip_pin" = 1 ]; then
    echo
    echo "==> scripts/check-ironrdp-pin.sh: skipped (--skip-pin)"
else
    echo
    echo "==> scripts/check-ironrdp-pin.sh"
    if [ ! -f scripts/check-ironrdp-pin.sh ]; then
        echo "$program: scripts/check-ironrdp-pin.sh not found" >&2
        pin_status=1
    elif [ -x scripts/check-ironrdp-pin.sh ]; then
        scripts/check-ironrdp-pin.sh || pin_status=1
    else
        bash scripts/check-ironrdp-pin.sh || pin_status=1
    fi
    if [ "$pin_status" != 0 ]; then
        echo "$program: the IronRDP pin check failed (see above)" >&2
    fi
fi

ironrdp_status=0
if [ "$do_ironrdp" = 1 ]; then
    echo
    echo "==> IronRDP fork (read-only)"
    common_dir="$(git rev-parse --git-common-dir)"
    case "$common_dir" in
        /*) ;;
        *) common_dir="$root/$common_dir" ;;
    esac
    main_root="$(cd "$(dirname "$common_dir")" && pwd)"
    ironrdp_dir="${IRONRDP_DIR:-$main_root/../ironrdp}"
    ironrdp_branch="${IRONRDP_BRANCH:-macrdp-fc998f1c}"

    if ! git -C "$ironrdp_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "$program: no IronRDP checkout at $ironrdp_dir (set IRONRDP_DIR)" >&2
        ironrdp_status=1
    elif ! git -C "$ironrdp_dir" remote get-url upstream >/dev/null 2>&1; then
        echo "$program: $ironrdp_dir has no 'upstream' remote (add clintcan/IronRDP as upstream)" >&2
        ironrdp_status=1
    else
        echo "    checkout: $ironrdp_dir  (fork branch: $ironrdp_branch)"
        if ! git -C "$ironrdp_dir" fetch upstream; then
            echo "$program: git -C $ironrdp_dir fetch upstream failed" >&2
            ironrdp_status=1
        else
            origin_ref="refs/remotes/origin/$ironrdp_branch"
            upstream_ref="refs/remotes/upstream/master"
            if ! git -C "$ironrdp_dir" rev-parse --verify -q "$origin_ref" >/dev/null; then
                echo "$program: no $origin_ref in that checkout; fetch origin or set IRONRDP_BRANCH" >&2
                ironrdp_status=1
            elif ! git -C "$ironrdp_dir" rev-parse --verify -q "$upstream_ref" >/dev/null; then
                echo "$program: no $upstream_ref in that checkout after the fetch" >&2
                ironrdp_status=1
            else
                base="$(git -C "$ironrdp_dir" merge-base "$origin_ref" "$upstream_ref" || true)"
                if [ -n "$base" ]; then
                    echo "    upstream base: $(git -C "$ironrdp_dir" log -1 --format='%h %s' "$base")"
                fi
                count="$(git -C "$ironrdp_dir" rev-list --count "$origin_ref..$upstream_ref")"
                fork_count="$(git -C "$ironrdp_dir" rev-list --count "$upstream_ref..$origin_ref")"
                echo "    upstream/master commits not on origin/$ironrdp_branch: $count"
                if [ "$count" != 0 ]; then
                    if [ "$count" -gt 30 ]; then
                        echo "    (showing the newest 30)"
                    fi
                    git -C "$ironrdp_dir" log --oneline -n 30 "$origin_ref..$upstream_ref" | sed 's/^/      /'
                fi
                echo "    fork commits not on upstream/master: $fork_count"
                echo "    (move the fork's macrdp* branch onto the new upstream, then bump the pin and re-run the pin check)"
            fi
        fi
    fi
fi

if [ "$do_merge" = 1 ]; then
    if [ "$pin_status" != 0 ]; then
        echo
        echo "$program: the pin check failed before the merge; nothing merged. Fix the pins or pass --skip-pin." >&2
        exit 1
    fi
    echo
    echo "==> git merge --no-edit upstream/main"
    if ! git merge --no-edit upstream/main; then
        echo >&2
        echo "$program: merge stopped. The conflicts are left in the working tree for you to resolve." >&2
        echo "  - Review:  git status" >&2
        echo "  - Resolve, then:  git add <files> && git commit    (or: git merge --continue)" >&2
        echo "  - Start over:  git merge --abort" >&2
        echo "  - Pin conflicts usually mean upstream changed its IronRDP URL or rev: keep PageNotFound200/IronRDP (our-fork 1)" >&2
        echo "    at a rev that is on a macrdp* branch of the fork, then re-run scripts/check-ironrdp-pin.sh." >&2
        exit 1
    fi
    echo "    merged; HEAD is now $(git rev-parse --short HEAD)"
    if [ "$skip_pin" != 1 ]; then
        echo
        echo "==> scripts/check-ironrdp-pin.sh (after merge)"
        if [ -x scripts/check-ironrdp-pin.sh ]; then
            scripts/check-ironrdp-pin.sh || pin_status=1
        else
            bash scripts/check-ironrdp-pin.sh || pin_status=1
        fi
        if [ "$pin_status" != 0 ]; then
            echo "$program: the pin check failed after the merge. Update the pins (our-fork 1), then re-run scripts/check-ironrdp-pin.sh before building." >&2
            exit 1
        fi
    fi
fi

echo
if [ "$ironrdp_status" != 0 ] || [ "$pin_status" != 0 ]; then
    echo "$program: finished with errors (see above). Nothing was pushed."
    exit 1
fi
echo "$program: OK. Nothing was pushed."
