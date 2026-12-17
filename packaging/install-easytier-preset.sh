#!/bin/bash
# (our-fork 22) Install an EasyTier config.env preset into macrdp's config.env.
#
# Usage: packaging/install-easytier-preset.sh <direct|relay> [--config PATH]
#            [--dry-run] [--restart] [--help]
#
# Merges packaging/presets/easytier-<preset>.env into the target config: a key
# named in the preset replaces its existing line, or is appended if absent.
# Every other line (comments, blank lines, other keys) and the file order are
# kept. Idempotent. The previous file is backed up before a real write.
#
# Env overrides:
#   BUNDLE_PREFIX=com.clintcan   LaunchAgent label prefix (as install-launchagent.sh)
#   REPO_ROOT=/path/to/macrdp    repo root, when this script is run from elsewhere
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -n "${REPO_ROOT:-}" ]; then
    PKG_DIR="$REPO_ROOT/packaging"
elif [ -f "$SCRIPT_DIR/config.env.example" ]; then
    PKG_DIR="$SCRIPT_DIR"
else
    PKG_DIR="$(cd "$SCRIPT_DIR/.." && pwd)/packaging"
fi
EXAMPLE="$PKG_DIR/config.env.example"
PRESETS_DIR="$PKG_DIR/presets"

BUNDLE_PREFIX="${BUNDLE_PREFIX:-com.clintcan}"
LABEL="$BUNDLE_PREFIX.macrdp"
UID_NUM="$(id -u)"
DEFAULT_CONFIG="$HOME/Library/Application Support/macrdp/config.env"

usage() {
    cat <<'EOF'
Usage: install-easytier-preset.sh <direct|relay> [--config PATH] [--dry-run] [--restart] [--help]

Merge an EasyTier preset into macrdp's config.env.

  direct     EasyTier direct-link profile: UDP multitransport + EGFX migration
             + lossy AAC audio + adaptive bitrate (+ bind, Ctrl->Cmd, Keychain)
  relay      EasyTier relay / high-latency profile: TCP only (the UDP keys are
             explicitly set to 0) + AAC + adaptive bitrate (+ bind, Ctrl->Cmd,
             Keychain)

Options:
  --config PATH   Target file (default: ~/Library/Application Support/macrdp/config.env).
                  A missing target is seeded from packaging/config.env.example first.
  --dry-run       Print each key's old -> new value; change nothing on disk.
  --restart       Restart the LaunchAgent after applying. Only applies to the
                  default config path; with --config it is skipped. Without it
                  the kickstart command is only printed.
  --help          Show this help and exit.

Only the keys listed in the preset are rewritten; the rest of the file is kept
verbatim (comments, blank lines, order). Before writing, the previous file is
copied to <config>.bak (then .bak.1, .bak.2, ... -- old backups are never
overwritten). Re-applying the same preset changes nothing.

Env overrides: BUNDLE_PREFIX (LaunchAgent label prefix, default com.clintcan),
REPO_ROOT (repo root when this script is run from outside packaging/).
EOF
}

PRESET=""
CONFIG="$DEFAULT_CONFIG"
DRY_RUN=0
RESTART=0

[ "$#" -gt 0 ] || { usage >&2; exit 2; }

while [ "$#" -gt 0 ]; do
    case "$1" in
        direct|relay)
            if [ -n "$PRESET" ]; then
                echo "Error: preset given twice ($PRESET, $1)" >&2
                exit 2
            fi
            PRESET="$1"
            shift
            ;;
        --config)
            if [ "$#" -lt 2 ]; then
                echo "Error: --config needs a PATH" >&2
                exit 2
            fi
            CONFIG="$2"
            shift 2
            ;;
        --config=*)
            CONFIG="${1#--config=}"
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --restart)
            RESTART=1
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            echo "Error: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [ -z "$PRESET" ]; then
    echo "Error: missing preset (direct or relay)" >&2
    usage >&2
    exit 2
fi
if [ -z "$CONFIG" ]; then
    echo "Error: empty --config path" >&2
    exit 2
fi
if [ -e "$CONFIG" ] && [ ! -f "$CONFIG" ]; then
    echo "Error: not a regular file: $CONFIG" >&2
    exit 1
fi

PRESET_FILE="$PRESETS_DIR/easytier-$PRESET.env"
[ -f "$PRESET_FILE" ] || { echo "Error: preset not found: $PRESET_FILE" >&2; exit 1; }
[ -f "$EXAMPLE" ] || { echo "Error: config.env.example not found: $EXAMPLE" >&2; exit 1; }

# Print the keys of a preset fragment, one per line, in file order.
# Mirrors args_from_config's parser: trim, skip comments/blank lines, tolerate
# a leading "export ", split at the first '='.
preset_keys() {
    awk '
        {
            line = $0
            sub(/^[[:space:]]*/, "", line)
            if (line == "" || line ~ /^#/) next
            sub(/^export[[:space:]]+/, "", line)
            eq = index(line, "=")
            if (eq == 0) next
            k = substr(line, 1, eq - 1)
            sub(/^[[:space:]]+/, "", k)
            sub(/[[:space:]]+$/, "", k)
            if (k == "" || (k in seen)) next
            seen[k] = 1
            print k
        }
    ' "$1"
}

# Print the raw value (as written, quotes included) of the LAST matching line
# for KEY, like args_from_config's HashMap (later lines win).
# Exit 0 and print the value when found; exit 1 when the key is absent.
lookup_value() {
    awk -v key="$2" '
        {
            line = $0
            sub(/^[[:space:]]*/, "", line)
            if (line == "" || line ~ /^#/) next
            sub(/^export[[:space:]]+/, "", line)
            eq = index(line, "=")
            if (eq == 0) next
            k = substr(line, 1, eq - 1)
            sub(/^[[:space:]]+/, "", k)
            sub(/[[:space:]]+$/, "", k)
            if (k != key) next
            v = substr(line, eq + 1)
            sub(/^[[:space:]]+/, "", v)
            sub(/[[:space:]]+$/, "", v)
            val = v
            found = 1
        }
        END {
            if (!found) exit 1
            print val
        }
    ' "$1"
}

# Write PRESET merged over TARGET to OUTPUT (TARGET is never modified here).
# Preset keys replace every matching key line in place; keys absent from TARGET
# are appended in preset order. Everything else is copied verbatim.
merge_config() {
    awk '
        FNR == NR {
            line = $0
            sub(/^[[:space:]]*/, "", line)
            if (line == "" || line ~ /^#/) next
            sub(/^export[[:space:]]+/, "", line)
            eq = index(line, "=")
            if (eq == 0) next
            k = substr(line, 1, eq - 1)
            v = substr(line, eq + 1)
            sub(/^[[:space:]]+/, "", k)
            sub(/[[:space:]]+$/, "", k)
            sub(/^[[:space:]]+/, "", v)
            sub(/[[:space:]]+$/, "", v)
            if (k == "") next
            if (!(k in pval)) order[++n] = k
            pval[k] = v
            next
        }
        {
            raw = $0
            t = raw
            sub(/^[[:space:]]*/, "", t)
            if (t == "" || t ~ /^#/) { print raw; next }
            sub(/^export[[:space:]]+/, "", t)
            eq = index(t, "=")
            if (eq == 0) { print raw; next }
            k = substr(t, 1, eq - 1)
            sub(/^[[:space:]]+/, "", k)
            sub(/[[:space:]]+$/, "", k)
            if (k in pval) {
                print k "=" pval[k]
                seen[k] = 1
                next
            }
            print raw
        }
        END {
            for (i = 1; i <= n; i++) {
                k = order[i]
                if (!(k in seen)) print k "=" pval[k]
            }
        }
    ' "$1" "$2" > "$3"
}

# First free backup name: <config>.bak, then .bak.1, .bak.2, ...
backup_path() {
    local base="$1"
    local candidate="${base}.bak"
    local n=1
    while [ -e "$candidate" ]; do
        candidate="${base}.bak.${n}"
        n=$((n + 1))
    done
    printf '%s\n' "$candidate"
}

is_default_config() {
    [ "$CONFIG" = "$DEFAULT_CONFIG" ] && return 0
    if [ -e "$CONFIG" ] && [ -e "$DEFAULT_CONFIG" ] && [ "$CONFIG" -ef "$DEFAULT_CONFIG" ]; then
        return 0
    fi
    return 1
}

TMP=""
cleanup() {
    if [ -n "$TMP" ] && [ -f "$TMP" ]; then
        rm -f "$TMP"
    fi
}
trap cleanup EXIT

KEYS="$(preset_keys "$PRESET_FILE")"
if [ -z "$KEYS" ]; then
    echo "Error: no keys found in preset: $PRESET_FILE" >&2
    exit 1
fi

SEEDED=0
if [ ! -f "$CONFIG" ]; then
    if [ "$DRY_RUN" = 1 ]; then
        echo "Target does not exist: $CONFIG"
        echo "  (a real run would seed it from $EXAMPLE)"
    else
        mkdir -p "$(dirname "$CONFIG")"
        cp "$EXAMPLE" "$CONFIG"
        SEEDED=1
        echo "Seeded $CONFIG from $EXAMPLE"
    fi
fi

# Compare against the pre-merge file; when the target is still missing (dry
# run), the example is what a real run would start from.
if [ -f "$CONFIG" ]; then
    BASE="$CONFIG"
else
    BASE="$EXAMPLE"
fi

echo "Preset: $PRESET ($PRESET_FILE)"
echo "Config: $CONFIG"
echo "Changes:"

total=0
replaced=0
added=0
unchanged=0
while IFS= read -r key; do
    [ -n "$key" ] || continue
    total=$((total + 1))
    new="$(lookup_value "$PRESET_FILE" "$key")" || {
        echo "Error: key $key vanished from $PRESET_FILE" >&2
        exit 1
    }
    old_set=1
    if ! old="$(lookup_value "$BASE" "$key")"; then
        old_set=0
        old=""
    fi
    if [ "$old_set" = 0 ]; then
        added=$((added + 1))
        printf '  %-26s (unset) -> %s\n' "$key" "$new"
    elif [ "$old" = "$new" ]; then
        unchanged=$((unchanged + 1))
        printf '  %-26s %s (unchanged)\n' "$key" "$old"
    else
        replaced=$((replaced + 1))
        printf '  %-26s %s -> %s\n' "$key" "$old" "$new"
    fi
done <<< "$KEYS"

echo "Summary: $replaced replaced, $added added, $unchanged unchanged ($total preset keys)."

if [ "$DRY_RUN" = 1 ]; then
    echo "Dry run: no files were changed, no backup made, LaunchAgent not restarted."
    if [ "$RESTART" = 1 ]; then
        echo "Dry run: --restart ignored."
    fi
    exit 0
fi

# Merge into a same-directory temp file, then atomically replace on change.
TMP="$(mktemp "$(dirname "$CONFIG")/.config.env.XXXXXX")"
chmod "$(stat -f '%Lp' "$CONFIG")" "$TMP"
merge_config "$PRESET_FILE" "$CONFIG" "$TMP"

if cmp -s "$TMP" "$CONFIG"; then
    echo "No effective change: $CONFIG left untouched, no backup made."
    if [ "$SEEDED" = 1 ]; then
        echo "It was just seeded from $EXAMPLE, and already matches the preset."
    fi
else
    BACKUP="$(backup_path "$CONFIG")"
    cp -p "$CONFIG" "$BACKUP"
    mv -f "$TMP" "$CONFIG"
    TMP=""
    echo "Backup:  $BACKUP"
    echo "Applied preset '$PRESET' to $CONFIG ($replaced replaced, $added added, $unchanged unchanged)."
fi

if is_default_config; then
    if [ "$RESTART" = 1 ]; then
        echo "Restarting LaunchAgent $LABEL ..."
        if launchctl kickstart -k "gui/$UID_NUM/$LABEL"; then
            echo "Restarted gui/$UID_NUM/$LABEL."
        else
            echo "Warning: launchctl kickstart failed (is the LaunchAgent installed? see packaging/install-launchagent.sh)." >&2
        fi
    else
        echo "Next step (apply the new config):"
        echo "  launchctl kickstart -k gui/\$(id -u)/$LABEL"
        echo "  (or re-run this script with --restart)"
    fi
else
    if [ "$RESTART" = 1 ]; then
        echo "Note: --restart skipped: $CONFIG is not the default config path, so the LaunchAgent does not read it."
    fi
    echo "Next step: start macrdp with this file, e.g. macrdp --config \"$CONFIG\""
fi
