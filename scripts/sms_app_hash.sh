#!/usr/bin/env bash
# Computes the 11-character SMS Retriever app hash for an Android signing
# certificate. The hash differs per certificate: debug, upload and the
# Play App Signing ("app signing key") certificate all give different values.
#
# Usage:
#   From a keystore:     scripts/sms_app_hash.sh keystore <keystore> <alias> [package]
#   From a certificate:  scripts/sms_app_hash.sh cert <file.der|file.pem> [package]
#
# Examples:
#   scripts/sms_app_hash.sh keystore ~/.android/debug.keystore androiddebugkey   # pass: android
#   scripts/sms_app_hash.sh keystore android/app/upload-keystore.jks upload
#   scripts/sms_app_hash.sh cert ~/Downloads/deployment_cert.der                 # Play Console
set -euo pipefail

DEFAULT_PACKAGE="com.lb_partner"

die() { echo "$*" >&2; exit 1; }

cert_hex() {
  case "$1" in
    keystore)
      [[ $# -ge 3 ]] || die "usage: $0 keystore <keystore> <alias> [package]"
      keytool -exportcert -keystore "$2" -alias "$3" | xxd -p | tr -d '[:space:]'
      ;;
    cert)
      [[ $# -ge 2 ]] || die "usage: $0 cert <file.der|file.pem> [package]"
      if grep -q "BEGIN CERTIFICATE" "$2" 2>/dev/null; then
        openssl x509 -in "$2" -outform der | xxd -p | tr -d '[:space:]'
      else
        xxd -p "$2" | tr -d '[:space:]'
      fi
      ;;
    *) die "first argument must be 'keystore' or 'cert'" ;;
  esac
}

mode="${1:-}"
if [[ "$mode" == "keystore" ]]; then package="${4:-$DEFAULT_PACKAGE}"; else package="${3:-$DEFAULT_PACKAGE}"; fi

hex="$(cert_hex "$@")"
hash="$(printf '%s %s' "$package" "$hex" \
  | shasum -a 256 | cut -d' ' -f1 | xxd -r -p | base64 | cut -c1-11)"

echo "package: $package"
echo "hash:    $hash"
