#!/bin/bash
# Usage: scripts/create-dev-certificate.sh [--yes]
# Creates a self-signed code-signing identity "zonepad-dev" in the login keychain. User-run only.
# Without --yes it only prints what it would do and exits 0 without touching anything.
set -euo pipefail
YES=0
for arg in "$@"; do
  case "$arg" in
    --yes) YES=1 ;;
    *) echo "unknown argument: $arg" >&2; echo "usage: scripts/create-dev-certificate.sh [--yes]" >&2; exit 64 ;;
  esac
done
NAME="zonepad-dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
# The system LibreSSL writes a PKCS#12 that 'security import' reads. An OpenSSL 3 found first on PATH
# (conda, Homebrew) defaults to AES-256/PBKDF2 PKCS#12, which 'security import' rejects; without
# /usr/bin/openssl, ask for the legacy SHA1-3DES encoding explicitly.
if [ -x /usr/bin/openssl ]; then
  OPENSSL=/usr/bin/openssl
  P12_COMPAT=()
else
  OPENSSL="$(command -v openssl)"
  P12_COMPAT=(-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1)
fi
cat <<TXT
This script will:
  1. generate an RSA key and a self-signed certificate with $OPENSSL in a temporary directory
     (CN=$NAME, extendedKeyUsage=codeSigning, validity 10 years)
  2. import the key and certificate into the login keychain ($KEYCHAIN)
     with 'security import ... -T /usr/bin/codesign'
  3. delete the temporary directory
Afterwards you may need to open Keychain Access, double-click "$NAME" and set
Trust > Code Signing to "Always Trust" so that 'security find-identity -v -p codesigning' lists it.
Keeping this identity and the bundle ID dev.zonepad.Zonepad is what is reported to let the
Accessibility grant survive rebuilds (unverified, developer reports only).
TXT
if [ "$YES" != 1 ]; then
  echo
  echo "dry run: nothing created. Re-run with --yes to proceed."
  exit 0
fi
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$NAME\""; then
  echo "identity $NAME already exists; nothing to do"; exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/openssl.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/openssl.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem"
# one-time passphrase for the temporary .p12, handed to openssl through the environment (not argv)
export ZONEPAD_P12_PASS="zonepad-$("$OPENSSL" rand -hex 8)"
"$OPENSSL" pkcs12 -export ${P12_COMPAT[@]+"${P12_COMPAT[@]}"} -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/id.p12" -passout env:ZONEPAD_P12_PASS
# 'security import' only takes the passphrase as an argument (-P); it protects nothing after this script
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$ZONEPAD_P12_PASS" -T /usr/bin/codesign
unset ZONEPAD_P12_PASS
echo "imported $NAME. If it is not listed by 'security find-identity -v -p codesigning',"
echo "trust it for Code Signing in Keychain Access (see above)."
