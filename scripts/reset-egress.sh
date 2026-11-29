#!/usr/bin/env bash
# Reapply egress-policy.yaml as-is, discarding any temporary rules added by
# add-egress-host.sh. Run this as yourself (the human) once a verification
# task that needed an extra host is done.
set -euo pipefail

SANDBOX_LABEL="${ACA_SANDBOX_LABEL:-name=blog-verify-01}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
POLICY_FILE="$SCRIPT_DIR/../egress-policy.yaml"
SUBSCRIPTION_ID="$(az account show --query id -o tsv)"

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

sed "s#<YOUR_SUBSCRIPTION_ID>#$SUBSCRIPTION_ID#" "$POLICY_FILE" > "$TMP"
aca sandbox egress apply -l "$SANDBOX_LABEL" --file "$TMP"

echo
echo "Egress policy reset to the egress-policy.yaml baseline."
