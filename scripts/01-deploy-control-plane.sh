#!/usr/bin/env bash
# Deploys the ARM control plane: sandbox group + user-assigned managed identity +
# "Container Apps SandboxGroup Data Owner" role for you, then scopes that identity's
# Azure RBAC to the single playground resource group (never the subscription).
#
# Prerequisites:
#   - A dedicated Azure subscription has been created and `az account set --subscription <id>` points to it.
#   - `az login` has been run.
#   - main.bicepparam has principalId filled in (az ad signed-in-user show --query id -o tsv).
set -euo pipefail

HOST_RG="rg-blog-sandbox-host"
LOCATION="japaneast"

echo "== Creating host resource group: $HOST_RG =="
az group create --name "$HOST_RG" --location "$LOCATION"

echo "== Deploying sandbox group + UAMI (main.bicep) =="
az deployment group create \
  --resource-group "$HOST_RG" \
  --template-file ../main.bicep \
  --parameters ../main.bicepparam

UAMI_PRINCIPAL_ID=$(az deployment group show \
  --resource-group "$HOST_RG" \
  --name main \
  --query properties.outputs.uamiPrincipalId.value -o tsv)

echo "UAMI principal id: $UAMI_PRINCIPAL_ID"
echo "Fill this into playground-rbac.bicepparam as uamiPrincipalId, then run:"
echo "  az deployment sub create --location $LOCATION --template-file ../playground-rbac.bicep --parameters ../playground-rbac.bicepparam"
