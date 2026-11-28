#!/usr/bin/env bash
# Builds docker/Dockerfile.verify-image and pushes it to an Azure Container Registry
# so it can be referenced as a Sandboxes disk image. Creates a small Basic-tier ACR
# in the host RG (cheap; Sandboxes pulls a custom image from here).
set -euo pipefail

HOST_RG="rg-blog-sandbox-host"
ACR_NAME="${1:?Usage: $0 <globally-unique-acr-name, 5-50 alnum chars>}"

echo "== Creating ACR: $ACR_NAME =="
az acr create --resource-group "$HOST_RG" --name "$ACR_NAME" --sku Basic

echo "== Building and pushing image via ACR Tasks (no local docker needed) =="
az acr build \
  --registry "$ACR_NAME" \
  --image blog-verify:latest \
  --file ../docker/Dockerfile.verify-image \
  ../docker

echo "Image: ${ACR_NAME}.azurecr.io/blog-verify:latest"
echo "Use this as the --disk reference when creating a sandbox (see 03-provision-sandbox.sh)."
