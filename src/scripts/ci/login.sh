#!/usr/bin/env bash
# Signs the workflow in to Azure with a short-lived GitHub token (no stored password), in the PoC's own CLI profile.
set -euo pipefail
export AZURE_CONFIG_DIR="$HOME/.azure-contoso-demo"
if [[ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]]; then echo "::error::No GitHub sign-in token: the job needs 'permissions: id-token: write'."; exit 1; fi
for name in AZURE_CLIENT_ID AZURE_TENANT_ID AZURE_SUBSCRIPTION_ID; do
  if [[ -z "${!name:-}" ]]; then echo "::error::Secret $name is missing from the 'contoso-demo' environment."; exit 1; fi
done
token=$(curl -sSf --retry 3 -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=api://AzureADTokenExchange" | jq -r .value)
echo "::add-mask::$token"
if ! message=$(az login --service-principal -u "$AZURE_CLIENT_ID" --tenant "$AZURE_TENANT_ID" --federated-token "$token" -o none 2>&1); then
  subject=$(python3 -c 'import base64,json,sys; p=sys.argv[1].split(".")[1]; print(json.loads(base64.urlsafe_b64decode(p+"="*(-len(p)%4)))["sub"])' "$token")
  echo "$message"
  echo "::error::Azure sign-in failed. The federated credential's subject identifier must be exactly: $subject"
  exit 1
fi
az account set --subscription "$AZURE_SUBSCRIPTION_ID" --only-show-errors
az config set extension.use_dynamic_install=yes_without_prompt --only-show-errors 2>/dev/null || true
