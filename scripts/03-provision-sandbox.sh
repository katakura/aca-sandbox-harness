#!/usr/bin/env bash
# Data-plane setup, verified end-to-end against aca CLI 1.0.0-preview.5.
# Run after 01-deploy-control-plane.sh and 02-build-and-push-image.sh.
set -euo pipefail

HOST_RG="rg-blog-sandbox-host"
SANDBOX_GROUP="sbg-blog-verify"
LOCATION="japaneast"
ACR_NAME="${1:?Usage: $0 <acr-name-used-in-step-02>}"
SUBSCRIPTION_ID=$(az account show --query id -o tsv)

UAMI_ID="/subscriptions/${SUBSCRIPTION_ID}/resourceGroups/${HOST_RG}/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-blog-sandbox"
UAMI_PRINCIPAL_ID=$(az identity show -g "$HOST_RG" -n id-blog-sandbox --query principalId -o tsv)
ACR_ID=$(az acr show --name "$ACR_NAME" --query id -o tsv)

echo "== aca CLI config =="
aca config set -s "$SUBSCRIPTION_ID" -g "$HOST_RG" --region "$LOCATION"
aca config sandbox set --group "$SANDBOX_GROUP"
aca doctor

echo "== Grant AcrPull on the ACR to the sandbox's UAMI =="
az role assignment create \
  --assignee-object-id "$UAMI_PRINCIPAL_ID" \
  --assignee-principal-type ServicePrincipal \
  --role "AcrPull" \
  --scope "$ACR_ID"

echo "== Attach the UAMI to the sandbox group (needed for credential injection) =="
aca sandboxgroup identity assign --user-assigned "$UAMI_ID"

echo "== Register the ACR image as a private disk image =="
DISK_ID=$(aca sandboxgroup disk create \
  --image "${ACR_NAME}.azurecr.io/blog-verify:latest" \
  --name blog-verify \
  --identity "$UAMI_ID" \
  -o json | python3 -c "import json,sys;print(json.load(sys.stdin)['id'])")
echo "Disk image id: $DISK_ID"

echo "== Create the sandbox (baseline default-deny egress) =="
aca sandbox create \
  --disk-id "$DISK_ID" \
  --cpu 1000m --memory 2048Mi \
  --label name=blog-verify-01 \
  --egress-default Deny

echo "== Apply the full egress allow-list (edit egress-policy.yaml's identityResourceId first!) =="
aca sandbox egress apply -l name=blog-verify-01 --file ../egress-policy.yaml

echo "== Smoke test =="
aca sandbox exec -l name=blog-verify-01 -c \
  "az version --output table && terraform version && helm version && python3 --version && gh --version && kubectl version --client"

echo ""
echo "== Remaining manual step (do NOT automate — never put a PAT in a script/shell history) =="
echo "Run this yourself, in your own terminal, to store the GitHub fine-grained PAT:"
echo "  aca sandboxgroup secret set --name github --key PAT"
echo "(It prompts with a hidden input — nothing is echoed or logged.)"
echo "Then edit egress-policy.yaml: change the github-api rule's action from"
echo "Allow to a Transform that injects 'Authorization: Bearer {value}' from secretRef { secretId: github, secretKey: PAT },"
echo "and re-run: aca sandbox egress apply -l name=blog-verify-01 --file ../egress-policy.yaml"
