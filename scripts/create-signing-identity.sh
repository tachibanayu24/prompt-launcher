#!/bin/zsh
# Creates the self-signed certificate that build-app.sh signs with, in the login keychain of this Mac. With it
# every build has the same signature, so macOS keeps the permissions given to the app. Safe to run again.
set -euo pipefail

NAME="Local Code Signing"
if security find-certificate -c "$NAME" >/dev/null 2>&1; then
    echo "“$NAME” is already in the keychain"
    exit 0
fi

DIR="$(mktemp -d)"
trap 'rm -rf "${DIR:?}"' EXIT
cat > "$DIR/openssl.cnf" <<CNF
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = $NAME
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
# The system's LibreSSL: `security` can't read what newer OpenSSL versions export by default.
export P12_PASSWORD="$(/usr/bin/openssl rand -hex 24)"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$DIR/openssl.cnf" \
    -keyout "$DIR/key.pem" -out "$DIR/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$DIR/key.pem" -in "$DIR/cert.pem" \
    -out "$DIR/identity.p12" -passout env:P12_PASSWORD
# The key can't be exported again, and only codesign may use it without asking.
security import "$DIR/identity.p12" -k "$(security login-keychain | tr -d ' "')" -P "$P12_PASSWORD" -x -T /usr/bin/codesign >/dev/null
echo "Created “$NAME”"
