#!/bin/bash
# Usage: scripts/create-dev-certificate.sh [--yes]
# Creates a self-signed code-signing identity "zonepad-dev" in the login keychain. User-run only.
# Without --yes it only prints what it would do and exits 0 without touching anything.
set -euo pipefail
NAME="zonepad-dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
cat <<TXT
This script will:
  1. generate an RSA key and a self-signed certificate with openssl in a temporary directory
     (CN=$NAME, extendedKeyUsage=codeSigning, validity 10 years)
  2. import the key and certificate into the login keychain ($KEYCHAIN)
     with 'security import ... -T /usr/bin/codesign'
  3. delete the temporary directory
Afterwards you may need to open Keychain Access, double-click "$NAME" and set
Trust > Code Signing to "Always Trust" so that 'security find-identity -v -p codesigning' lists it.
Keeping this identity and the bundle ID dev.zonepad.Zonepad is what is reported to let the
Accessibility grant survive rebuilds (unverified, developer reports only).
TXT
if [ "${1:-}" != "--yes" ]; then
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
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/openssl.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem"
PASS="zonepad-$(openssl rand -hex 8)"
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/id.p12" -passout "pass:$PASS"
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
echo "imported $NAME. If it is not listed by 'security find-identity -v -p codesigning',"
echo "trust it for Code Signing in Keychain Access (see above)."
