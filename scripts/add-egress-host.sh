#!/usr/bin/env bash
# Temporarily allow one more egress host on the live sandbox, without editing
# egress-policy.yaml. Run this as yourself (the human), never from inside the
# sandbox — the harness SP's custom role is deliberately denied this action.
#
# This is a convenience for ad-hoc verification work (e.g. a new storage
# account's blob endpoint). It does NOT persist to the repo: run
# reset-egress.sh afterwards to fall back to the egress-policy.yaml baseline.
set -euo pipefail

HOST="${1:?Usage: $0 <host> [rule-name]}"
NAME="${2:-$(echo "$HOST" | tr '.' '-')}"
SANDBOX_LABEL="${ACA_SANDBOX_LABEL:-name=blog-verify-01}"

TMP="$(mktemp --suffix=.json)"
trap 'rm -f "$TMP"' EXIT

aca sandbox egress show -l "$SANDBOX_LABEL" -o json \
  | jq --arg host "$HOST" --arg name "$NAME" \
      '.rules += [{name: $name, match: {host: $host}, action: {type: "Allow"}}]' \
  > "$TMP"

aca sandbox egress apply -l "$SANDBOX_LABEL" --file "$TMP"

echo
echo "Allowed '$HOST' (rule: $NAME) on the live sandbox. This is NOT saved to egress-policy.yaml."
echo "Once you're done, run: scripts/reset-egress.sh"
