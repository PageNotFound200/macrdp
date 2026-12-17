#!/bin/bash
# smoke-local.sh — local port + TLS smoke probe for an RDP server binary.
# (our-fork 50)
#
# Scope: prove a macrdp binary can start from a --config file, bind a TCP
# listener, and complete an RDP TLS handshake. It deliberately stops before
# NLA/CredSSP: no real credential is read, no login is attempted, no TCC
# permission is requested or changed, and no system/user directory is touched.
#
# Usage:
#   scripts/acceptance/smoke-local.sh <macrdp-binary> [--port N] [--timeout S] [--keep] [--help]
#
#   --port N      TCP port to bind (127.0.0.1 only). Default: a free ephemeral
#                 port chosen with python3; an explicitly given port that is
#                 already listening is refused.
#   --timeout S   Seconds to wait for the listener (default 30).
#   --keep        Keep the mktemp work directory (config, logs, TLS probe
#                 output) instead of deleting it; its path is printed.
#   --help        Print this text.
#
# What the probe does (all inside a mktemp -d directory, HOME redirected there):
#   1. writes a throwaway mode-600 password file with a random fake password;
#   2. writes a minimal config.env with BIND=127.0.0.1:<port>, USE_KEYCHAIN=0,
#      PASSWORD_FILE=<temp>, USERNAME=<current user>, LOG_DIR=<temp> and
#      EXTRA_FLAGS="--skip-auth";
#   3. starts "<binary> --config <temp>/config.env" in the background, waits
#      for that PID to LISTEN on the port (lsof);
#   4. sends a minimal RDP X.224 Connection Request (RDP_NEG_REQ offering
#      SSL|HYBRID|HYBRID_EX; v0.19.0 requires NLA) and does a TLS handshake
#      with python3 ssl, verification disabled, then prints the peer
#      certificate subject and SHA-256 fingerprint — no CredSSP token is sent;
#   5. prints the log tails, kills the process, and cleans up unless --keep.
#
# The fake password is rejected by macrdp's startup PAM account check (v0.19.0
# validates the password against the Mac account before it starts listening,
# and when stdout is not a TTY it parks and never listens). To keep this smoke
# test free of real credentials, the temp config appends "--skip-auth" through
# the documented EXTRA_FLAGS escape hatch. --skip-auth only skips the PAM
# check; the bind stays loopback (macrdp itself refuses --skip-auth on a
# non-loopback address), and no NLA/CredSSP login is performed here.
#
# Verdict / exit codes:
#   0  port was LISTENING for this PID and the TLS handshake succeeded
#   1  PORTS or TLS failed (the log tails and the process exit code are printed;
#      a binary that exits early — e.g. on a missing Screen Recording grant or
#      a startup error — lands here with "EXIT: process exited")
#   2  usage error
#   3  environment error (binary not executable, port occupied, mktemp/lsof/
#      python3 missing)
#
# Intended for the whole team: bash 3.2 (macOS /bin/bash), no GNU-only flags.

set -u
umask 077

PROG="${0##*/}"

usage() {
    cat <<'EOF'
Usage: scripts/acceptance/smoke-local.sh <macrdp-binary> [--port N] [--timeout S] [--keep] [--help]

Local port + TLS smoke probe. Starts <macrdp-binary> --config <temp config>
on 127.0.0.1:<port>, waits for the listener, performs an RDP X.224 negotiation
followed by a TLS handshake (certificate verification off), prints the peer
certificate subject and SHA-256 fingerprint plus log tails, then stops the
process and cleans up.

  --port N      TCP port (default: free ephemeral port; 1024-65535)
  --timeout S   seconds to wait for the listener (default 30)
  --keep        keep the temp work directory and print its path
  --help        show this help

Exit codes: 0 = port listening + TLS ok, 1 = port/TLS failed, 2 = usage,
3 = environment error. No NLA login, no real credential, no TCC change.
EOF
}

is_uint() {
    case "${1:-}" in
        ''|*[!0-9]*) return 1 ;;
    esac
    return 0
}

BIN=""
PORT=""
TIMEOUT=30
KEEP=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --port)
            [ "$#" -ge 2 ] && is_uint "$2" || { echo "$PROG: --port needs a numeric value" >&2; exit 2; }
            PORT="$2"; shift 2 ;;
        --timeout)
            [ "$#" -ge 2 ] && is_uint "$2" || { echo "$PROG: --timeout needs a numeric value" >&2; exit 2; }
            TIMEOUT="$2"; shift 2 ;;
        --keep)
            KEEP=1; shift ;;
        --help|-h)
            usage; exit 0 ;;
        --)
            shift; break ;;
        -*)
            echo "$PROG: unknown option: $1" >&2
            usage >&2
            exit 2 ;;
        *)
            if [ -z "$BIN" ]; then
                BIN="$1"; shift
            else
                echo "$PROG: unexpected argument: $1" >&2
                usage >&2
                exit 2
            fi ;;
    esac
done

[ -n "$BIN" ] || { echo "$PROG: missing <macrdp-binary>" >&2; usage >&2; exit 2; }
[ -x "$BIN" ] || { echo "$PROG: not executable: $BIN" >&2; exit 2; }
[ "$TIMEOUT" -gt 0 ] || { echo "$PROG: --timeout must be > 0" >&2; exit 2; }
if [ -n "$PORT" ]; then
    [ "$PORT" -ge 1024 ] && [ "$PORT" -le 65535 ] || {
        echo "$PROG: --port must be 1024-65535 (non-root)" >&2; exit 2
    }
fi

for tool in lsof python3; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "$PROG: required tool not found in PATH: $tool" >&2; exit 3
    }
done

port_listening() {
    lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
}

own_listening() {
    lsof -nP -a -p "$1" -iTCP:"$2" -sTCP:LISTEN >/dev/null 2>&1
}

if [ -z "$PORT" ]; then
    attempt=0
    while [ "$attempt" -lt 10 ]; do
        candidate="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()' 2>/dev/null || true)"
        if is_uint "$candidate" && [ "$candidate" -ge 1024 ] && ! port_listening "$candidate"; then
            PORT="$candidate"
            break
        fi
        attempt=$((attempt + 1))
    done
    [ -n "$PORT" ] || { echo "$PROG: could not find a free ephemeral port" >&2; exit 3; }
fi
if port_listening "$PORT"; then
    echo "$PROG: port $PORT is already listening — pick another with --port" >&2
    exit 3
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/macrdp-smoke.XXXXXX")" || {
    echo "$PROG: mktemp failed" >&2; exit 3
}
# A real HOME has ~/Library/Application Support; creating it up front keeps the
# binary's permissions monitor from failing (ENOENT) on a bare temp HOME.
mkdir -p "$WORK/home/Library/Application Support" "$WORK/logs"

PWFILE="$WORK/password"
RAND=""
if command -v openssl >/dev/null 2>&1; then
    RAND="$(openssl rand -hex 16 2>/dev/null || true)"
fi
if [ -z "$RAND" ]; then
    RAND="$(uuidgen 2>/dev/null | tr -d '-' | tr 'A-Z' 'a-z')"
fi
[ -n "$RAND" ] || RAND="smoke-$(date +%s)-$$"
printf '%s\n' "$RAND" > "$PWFILE"
chmod 600 "$PWFILE"

# USERNAME only selects the account PAM would check; --skip-auth skips that
# check, so the current login name is used and no password is ever supplied
# for it. Override with MSTSC_SMOKE_USER if a different label is wanted.
SMOKE_USER="${MSTSC_SMOKE_USER:-$(id -un)}"

cat > "$WORK/config.env" <<EOF
# Throwaway config generated by scripts/acceptance/smoke-local.sh (our-fork 50).
BIND="127.0.0.1:${PORT}"
USERNAME="${SMOKE_USER}"
USE_KEYCHAIN=0
PASSWORD_FILE="${PWFILE}"
LOG_DIR="${WORK}/logs"
# Fake password + startup PAM check would park (headless) before listening;
# --skip-auth is loopback-only and stops at PAM. No NLA login is attempted.
EXTRA_FLAGS="--skip-auth"
EOF
chmod 600 "$WORK/config.env"

cat > "$WORK/tls_probe.py" <<'PY'
# Minimal RDP TLS probe: X.224 Connection Request with an RDP_NEG_REQ asking
# for TLS, then a TLS handshake with certificate verification disabled.
import hashlib
import os
import socket
import ssl
import sys
import tempfile

HOST = "127.0.0.1"

def fail(msg):
    sys.stderr.write("TLS_FAIL: %s\n" % msg)
    sys.exit(1)

port = int(sys.argv[1])
timeout = float(sys.argv[2]) if len(sys.argv) > 2 else 10.0

# TPKT (19 bytes total) + X.224 Connection Request + RDP_NEG_REQ.
# RDP_NEG_REQ.requestedProtocols offers SSL | HYBRID | HYBRID_EX (0x0000000B):
# macrdp v0.19.0 requires NLA and answers a TLS-only offer with
# failureCode 0x5 (HYBRID_REQUIRED_BY_SERVER). Offering HYBRID still puts the
# TLS handshake right after the Connection Confirm, and this probe stops at
# that TLS handshake — no CredSSP token is ever sent.
CONN_REQ = bytes((
    0x03, 0x00, 0x00, 0x13,
    0x0E, 0xE0, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x01, 0x00, 0x08, 0x00,
    0x0B, 0x00, 0x00, 0x00,
))

sock = socket.create_connection((HOST, port), timeout=timeout)
sock.settimeout(timeout)
try:
    sock.sendall(CONN_REQ)
    resp = b""
    while len(resp) < 19:
        chunk = sock.recv(19 - len(resp))
        if not chunk:
            break
        resp += chunk
    if len(resp) < 11 or resp[0] != 0x03 or resp[5] != 0xD0:
        fail("unexpected X.224 reply (%d bytes: %s)" % (len(resp), resp.hex()))
    if len(resp) < 19:
        fail("server did not send an RDP_NEG_RSP (no TLS negotiated); reply=%s" % resp.hex())
    if resp[11] == 0x03:
        code = int.from_bytes(resp[15:19], "little")
        fail("server refused the negotiation (failureCode=0x%08x)" % code)
    if resp[11] != 0x02:
        fail("unexpected negotiation response type 0x%02x" % resp[11])
    selected = int.from_bytes(resp[15:19], "little")
    if not (selected & 0x0B):
        fail("server selected none of SSL/Hybrid/HybridEx (selected=0x%08x)" % selected)

    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    with ctx.wrap_socket(sock, server_hostname="localhost") as tls:
        der = tls.getpeercert(binary_form=True)
        if not der:
            fail("TLS handshake produced no peer certificate")
        fp = ":".join("%02X" % b for b in hashlib.sha256(der).digest())
        subject = "?"
        alt = ""
        path = None
        try:
            fd, path = tempfile.mkstemp(prefix="macrdp-smoke-cert-", suffix=".pem")
            with os.fdopen(fd, "w") as fh:
                fh.write(ssl.DER_cert_to_PEM_cert(der))
            info = ssl._ssl._test_decode_cert(path)
            subject = ",".join("%s=%s" % (k, v) for rdn in info.get("subject", ()) for k, v in rdn) or "?"
            alt = ",".join("%s:%s" % (k, v) for k, v in info.get("subjectAltName", ()))
        except Exception as exc:  # noqa: BLE001 - diagnostic string only
            subject = "unparsable(%s)" % exc
        finally:
            if path:
                try:
                    os.unlink(path)
                except OSError:
                    pass
        print("TLS_OK subject=[%s] alt=[%s] sha256=%s protocol=%s selected=0x%08x"
              % (subject, alt, fp, tls.version(), selected))
finally:
    try:
        sock.close()
    except OSError:
        pass
PY

PID=""
cleanup() {
    if [ -n "${PID:-}" ] && kill -0 "$PID" 2>/dev/null; then
        kill "$PID" 2>/dev/null || true
        i=0
        while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 50 ]; do
            sleep 0.1
            i=$((i + 1))
        done
        if kill -0 "$PID" 2>/dev/null; then
            kill -9 "$PID" 2>/dev/null || true
        fi
    fi
    if [ "$KEEP" -eq 1 ]; then
        echo "workdir kept: $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "== macrdp local smoke (our-fork 50) =="
echo "binary : $BIN"
echo "port   : $PORT"
echo "timeout: ${TIMEOUT}s"
echo "workdir: $WORK"

HOME="$WORK/home" RUST_LOG="${RUST_LOG:-info}" \
    "$BIN" --config "$WORK/config.env" >"$WORK/stdout.log" 2>&1 &
PID=$!

LISTENING=0
started="$(date +%s)"
while :; do
    if ! kill -0 "$PID" 2>/dev/null; then
        break
    fi
    if own_listening "$PID" "$PORT"; then
        LISTENING=1
        break
    fi
    now="$(date +%s)"
    if [ $((now - started)) -ge "$TIMEOUT" ]; then
        break
    fi
    sleep 1
done

TLS_OK=0
if [ "$LISTENING" -eq 1 ]; then
    if python3 "$WORK/tls_probe.py" "$PORT" 10 >"$WORK/tls-probe.out" 2>&1; then
        TLS_OK=1
    fi
fi

PROCESS_STATE="running"
EXIT_CODE=""
if ! kill -0 "$PID" 2>/dev/null; then
    wait "$PID" 2>/dev/null
    EXIT_CODE=$?
    PROCESS_STATE="exited"
fi

echo
echo "---- macrdp.log tail ----"
if [ -f "$WORK/logs/macrdp.log" ]; then
    tail -n 25 "$WORK/logs/macrdp.log"
else
    echo "(no $LOG_DIR/macrdp.log; see stdout/stderr below)"
fi
echo "---- stdout/stderr tail ----"
if [ -f "$WORK/stdout.log" ]; then
    tail -n 25 "$WORK/stdout.log"
else
    echo "(no stdout.log)"
fi
echo "---- TLS probe output ----"
if [ -f "$WORK/tls-probe.out" ]; then
    cat "$WORK/tls-probe.out"
else
    echo "(not attempted: port never listened)"
fi

TLS_LINE=""
if [ -f "$WORK/tls-probe.out" ]; then
    TLS_LINE="$(grep '^TLS_OK' "$WORK/tls-probe.out" | head -1)"
fi

echo
echo "---- verdict ----"
if [ "$LISTENING" -eq 1 ]; then
    echo "PORTS: PASS (127.0.0.1:$PORT listening, pid $PID)"
else
    echo "PORTS: FAIL (no listener for pid $PID within ${TIMEOUT}s; process $PROCESS_STATE)"
fi
if [ "$TLS_OK" -eq 1 ]; then
    echo "TLS: PASS (${TLS_LINE})"
else
    echo "TLS: FAIL (see probe output above)"
fi
if [ -n "$EXIT_CODE" ]; then
    echo "EXIT: process exited early (exit=$EXIT_CODE)"
else
    echo "EXIT: process still running when judged"
fi

if [ "$LISTENING" -eq 1 ] && [ "$TLS_OK" -eq 1 ]; then
    echo "RESULT: PASS"
    exit 0
else
    echo "RESULT: FAIL"
    exit 1
fi
