#!/bin/zsh
set -euo pipefail
[[ $# -eq 2 ]] || { print -u2 "usage: sign-update.sh <zip> <ed25519-private-key.pem>"; exit 2; }
zip_path="$1"; key_path="$2"
openssl pkeyutl -sign -rawin -inkey "$key_path" -in "$zip_path" -out "${zip_path}.sig"
print "Wrote ${zip_path}.sig"
