#!/bin/bash
# (our-fork 2) Idempotently create the local self-signed code-signing
# certificate "macrdp-dev" in the login keychain.
#
# Why: TCC (Screen Recording / Accessibility) keys its grants to the binary's
# designated requirement. An ad-hoc signature has no certificate, so the
# requirement degrades to cdhash H"<binary hash>" and every rebuild asks for the
# grants again. With a self-signed codeSigning certificate the requirement is
#   identifier "<bundle id>" and certificate leaf = H"<cert hash>"
# which is stable across rebuilds (packaging/README.md, "TCC is keyed to the
# binary").
#
# Idempotent: if a valid "macrdp-dev" codesigning identity already exists, the
# script prints it and exits 0 without touching the keychain. Existing
# certificates are never deleted or replaced.
#
# Env:
#   CERT_CN=macrdp-dev   certificate common name
#   CERT_DAYS=3650       validity in days (10 years)
#   KEYCHAIN=$HOME/Library/Keychains/login.keychain-db
#   OPENSSL=<path>       openssl binary (default: an OpenSSL 3 on PATH, else
#                        /usr/bin/openssl / LibreSSL)
#
# Usage:
#   packaging/make-dev-cert.sh
set -euo pipefail

CN="${CERT_CN:-macrdp-dev}"
DAYS="${CERT_DAYS:-3650}"
KC="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"

# OpenSSL 3 writes AES-256-CBC/SHA-256 PKCS#12 by default, which macOS
# `security import` cannot read; only OpenSSL 3 has `-legacy` to write the
# legacy (RC2/3DES) form `security` does understand. LibreSSL (the stock
# /usr/bin/openssl) writes the legacy form already and has no -legacy flag.
if [ -z "${OPENSSL:-}" ]; then
    if command -v openssl >/dev/null 2>&1 && openssl version 2>/dev/null | grep -q '^OpenSSL [3-9]'; then
        OPENSSL="$(command -v openssl)"
    elif [ -x /opt/homebrew/opt/openssl@3/bin/openssl ]; then
        OPENSSL=/opt/homebrew/opt/openssl@3/bin/openssl
    elif [ -x /usr/local/opt/openssl@3/bin/openssl ]; then
        OPENSSL=/usr/local/opt/openssl@3/bin/openssl
    elif [ -x /usr/bin/openssl ]; then
        OPENSSL=/usr/bin/openssl
    else
        echo "error: no openssl binary found (set OPENSSL=...)" >&2
        exit 1
    fi
fi
[ -x "$OPENSSL" ] || { echo "error: OPENSSL=$OPENSSL is not executable" >&2; exit 1; }
PKCS12_FLAGS=()
if "$OPENSSL" version | grep -q '^OpenSSL [3-9]'; then
    PKCS12_FLAGS+=(-legacy)
fi

[ -f "$KC" ] || { echo "error: keychain not found: $KC" >&2; exit 1; }

show_cert() {
    "$OPENSSL" x509 -noout -subject -dates -fingerprint -sha1 2>/dev/null || true
}

# Already done? A valid identity needs the certificate, its private key, and a
# codeSigning trust setting.
if security find-identity -v -p codesigning "$KC" 2>/dev/null | grep -qF "\"$CN\""; then
    echo "==> '$CN' is already a valid codesigning identity — nothing to do"
    security find-identity -v -p codesigning "$KC" | grep -F "\"$CN\"" | sed 's/^/    /'
    echo
    echo "    $("$OPENSSL" version)"
    security find-certificate -c "$CN" -p "$KC" 2>/dev/null | show_cert | sed 's/^/    /'
    exit 0
fi
if security find-certificate -c "$CN" "$KC" >/dev/null 2>&1; then
    echo "error: a certificate named '$CN' already exists in $KC," >&2
    echo "       but it is not a valid codesigning identity (missing private key or trust)." >&2
    echo "       Inspect: security find-certificate -c '$CN' -p '$KC' | openssl x509 -noout -subject -dates" >&2
    echo "       Trust:   security add-trusted-cert -p codeSign -k '$KC' cert.pem" >&2
    echo "       This script does not delete or replace existing certificates." >&2
    exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/macrdp-dev-cert.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
chmod 700 "$TMP"

echo "==> generating self-signed codeSigning certificate '$CN' ($DAYS days)"
"$OPENSSL" req -x509 -newkey rsa:2048 -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
    -days "$DAYS" -nodes -subj "/CN=$CN" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:FALSE" 2>/dev/null

P12_PASS="$("$OPENSSL" rand -hex 16)"
"$OPENSSL" pkcs12 -export ${PKCS12_FLAGS[@]+"${PKCS12_FLAGS[@]}"} -out "$TMP/cert.p12" \
    -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -passout "pass:$P12_PASS" 2>/dev/null

echo "==> importing into $KC (private-key use restricted to /usr/bin/codesign)"
security import "$TMP/cert.p12" -k "$KC" -P "$P12_PASS" -T /usr/bin/codesign >/dev/null

echo "==> trusting for codeSigning (security add-trusted-cert -p codeSign)"
security add-trusted-cert -p codeSign -k "$KC" "$TMP/cert.pem"

if ! security find-identity -v -p codesigning "$KC" 2>/dev/null | grep -qF "\"$CN\""; then
    echo "error: imported '$CN', but it is not listed as a valid codesigning identity." >&2
    echo "       Is $KC locked? Unlock it in Keychain Access and re-run." >&2
    exit 1
fi

echo
echo "Done. codesigning identity:"
security find-identity -v -p codesigning "$KC" | grep -F "\"$CN\"" | sed 's/^/    /'
echo "    $("$OPENSSL" version)"
show_cert < "$TMP/cert.pem" | sed 's/^/    /'
echo
echo "Next: packaging/make-app.sh  (prefers macrdp-dev when CODESIGN_IDENTITY is unset)"
