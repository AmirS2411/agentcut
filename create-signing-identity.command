#!/bin/bash
# One-time setup: creates a local code-signing identity "AgentCut Local Signing" in your login keychain.
# With it, every AgentCut build has the same signature, so macOS keeps the Screen Recording and
# Accessibility permissions instead of asking again after each rebuild.
set -e
cd "$(dirname "$0")"
NAME="AgentCut Local Signing"
if security find-identity -p codesigning | grep -q "$NAME"; then
  echo "$NAME already exists."
else
  TMP=$(mktemp -d)
  cat > "$TMP/cfg" <<CFG
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
CFG
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 -config "$TMP/cfg"
  /usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:agentcut -name "$NAME"
  security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P agentcut -T /usr/bin/codesign
  rm -rf "$TMP"
  echo "Created $NAME."
fi
touch Package.swift   # the dev watcher rebuilds and re-signs AgentCut with the new identity
echo "Done. Now grant AgentCut Screen Recording + Accessibility once more; it will stick from now on."
