#!/usr/bin/env bash
# Builds the whole demo from Azure Cloud Shell, without GitHub Actions: the same steps as .github/workflows/deploy.yml.
#
#   bash src/deploy-cloud-shell.sh AZURE_TENANT_ID=... AZURE_SUBSCRIPTION_ID=... OWNER_UPN=... SNOWFLAKE_ACCOUNT=... \
#        SNOWFLAKE_ADMIN_USER=... DATABRICKS_ACCOUNT_ID=... NAME_SUFFIX=... [GATEWAY=yes]
#
# You sign in once and run one statement in Snowsight at the start; the rest runs on its own. If it stops, run
# 'bash src/deploy-cloud-shell.sh' again without values: finished steps are skipped. Never run it while the workflow runs.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
GATEWAY=no
for pair in "$@"; do
  [[ "$pair" =~ ^[A-Z_]+=[^[:space:]]*$ ]] || { echo "Not a NAME=value pair: $pair"; exit 1; }
  declare "$pair"
done
unset GITHUB_ACTIONS
export AZURE_CONFIG_DIR="$HOME/.azure-contoso-demo" UNATTENDED=1
mkdir -p state/steps state/logs

if [[ ! -f config/settings.json || -n "${AZURE_TENANT_ID:-}" ]]; then
  for name in AZURE_TENANT_ID AZURE_SUBSCRIPTION_ID OWNER_UPN SNOWFLAKE_ACCOUNT SNOWFLAKE_ADMIN_USER DATABRICKS_ACCOUNT_ID NAME_SUFFIX; do
    [[ -n "${!name:-}" ]] || read -rp "$name: " "$name"
  done
  AZURE_CLIENT_ID=unused AZURE_TENANT_ID="$AZURE_TENANT_ID" AZURE_SUBSCRIPTION_ID="$AZURE_SUBSCRIPTION_ID" \
    OWNER_UPN="$OWNER_UPN" SNOWFLAKE_ACCOUNT="$SNOWFLAKE_ACCOUNT" SNOWFLAKE_ADMIN_USER="$SNOWFLAKE_ADMIN_USER" \
    DATABRICKS_ACCOUNT_ID="$DATABRICKS_ACCOUNT_ID" NAME_SUFFIX="$NAME_SUFFIX" \
    python3 scripts/ci/make_settings.py | grep -v '^::' || exit 1
  [[ -f config/settings.json ]] || exit 1
  echo "$NAME_SUFFIX" > state/suffix
fi
NAME_SUFFIX="$(cat state/suffix)"; export NAME_SUFFIX
setting() { python3 -c 'import json,sys; print(json.load(open("config/settings.json"))[sys.argv[1]])' "$1"; }

# step ID COUNT DELAY "TITLE" command...   Skips finished steps; retries COUNT times, DELAY seconds apart.
step() {
  local id=$1 count=$2 delay=$3 title=$4 n; shift 4
  if [[ -f "state/steps/$id" ]]; then echo "[done]  $title"; return; fi
  for ((n = 1; n <= count; n++)); do
    echo; echo "[$(date +%H:%M)] $title$([[ $n -gt 1 ]] && echo " (attempt $n of $count)")"
    if "$@" 2>&1 | tee "state/logs/$id.log"; then touch "state/steps/$id"; return; fi
    ((n < count)) && { echo "    not ready - trying again in $delay s"; sleep "$delay"; }
  done
  echo; echo "STOPPED at: $title"
  echo "Send the lines above to Claude. To continue later: bash $PWD/deploy-cloud-shell.sh"
  exit 1
}
# check: like step, but a failed check doesn't stop the build.
check() { ( step "$@" ) || echo "    CHECK FAILED - carrying on; look at it afterwards."; }

tenant=$(setting tenantId)
if [[ "$(az account show --query tenantId -o tsv 2>/dev/null)" != "$tenant" ]] || ! az account get-access-token -o none 2>/dev/null; then
  echo "Sign in with your ADMIN user ($(python3 -c 'import json; print(json.load(open("config/settings.json"))["entra"]["domain"])'))."
  az login --tenant "$tenant" --use-device-code --only-show-errors -o none || exit 1
fi
az account set --subscription "$(setting subscriptionId)" --only-show-errors || exit 1

step 00 2 20 "Check tools and Azure services" pwsh -NoProfile scripts/00-preflight.ps1
export PATH="$PWD/.venv/bin:$PATH"
if [[ ! -f state/steps/snowflake-key ]]; then
  python snowflake/keys.py > state/logs/keys.log || { cat state/logs/keys.log; exit 1; }
  until python snowflake/check_login.py; do read -rp "After you ran it in Snowsight, press Enter here... " _ || exit 1; done
  touch state/steps/snowflake-key
fi
echo; echo "Everything from here runs on its own. Press Enter every 10 minutes or so: Cloud Shell closes after 20 idle minutes."

step 10 3 60 "1 Azure: storage, Key Vault, monitoring" pwsh -NoProfile scripts/10-azure-foundation.ps1
pwsh -NoProfile scripts/ci/key-vault-access.ps1 || exit 1    # every time: the public IP address changes between sessions
step keys 5 60 "1 Azure: save the Snowflake keys in Key Vault" python snowflake/keys.py
step 30 4 60 "1 Azure: demo data" pwsh -NoProfile scripts/30-upload-landing.ps1
step 40 3 45 "1 Entra: users, groups, apps" pwsh -NoProfile scripts/40-entra-identity.ps1
step 45 3 60 "1 Foundry: project and model" pwsh -NoProfile scripts/45-foundry.ps1
[[ "$GATEWAY" == yes ]] && step apim 2 60 "1 Gateway: start API Management" python foundry/apim.py create

step sf10 1 0 "2 Snowflake: warehouses, roles, storage links" python snowflake/run_snowflake.py --only 00 10
step sfinfo 2 20 "2 Snowflake: read its Azure app" python snowflake/azure_consent_info.py
step 50 3 60 "2 Snowflake: access to the storage" pwsh -NoProfile scripts/50-snowflake-consent.ps1
step sf20 30 60 "2 Snowflake: silver tables (waits for storage access)" python snowflake/run_snowflake.py --only 20
step sf30 1 0 "2 Snowflake: gold tables, access rules, users" python snowflake/run_snowflake.py --only 30 40 50 60
step sf70 1 0 "2 Snowflake: semantic views, search, agents" python snowflake/run_snowflake.py --from 70
check sfcheck 1 0 "2 Snowflake: check the answers" python snowflake/check_answers.py

step 55 3 60 "3 Databricks: workspace" pwsh -NoProfile scripts/55-databricks-workspace.ps1
step db1 4 90 "3 Databricks: warehouse, storage, Snowflake link" python databricks/setup_platform.py
step db2 4 60 "3 Databricks: access for the groups" python databricks/setup_account.py
step db3 3 60 "3 Databricks: tables and row filters" python databricks/run_databricks.py
step db4 4 60 "3 Databricks: Genie agents" python databricks/setup_genie.py
check dbcheck 4 60 "3 Databricks: check the answers" python databricks/check_answers.py

step fconn 4 60 "4 Foundry: connections" python foundry/connections.py
step fsec 2 30 "4 Foundry: connection secrets" pwsh -NoProfile scripts/foundry-oauth-secret.ps1
step fagent 4 60 "4 Foundry: orchestrators" python foundry/agents.py
if [[ "$GATEWAY" == yes ]]; then
  step routes 4 60 "5 Gateway: routes (waits for API Management)" python foundry/apim.py routes
  step gwconn 3 60 "5 Gateway: send the calls through it" python foundry/gateway.py
  step gwagent 3 60 "5 Gateway: update the orchestrator" python foundry/agents.py --only contoso-orchestrator
fi
# Shares the list of finished steps with the GitHub workflow, so either one can carry on from here.
pwsh -NoProfile scripts/ci/state.ps1 push || echo "Could not save the progress for the GitHub workflow."
echo; echo "ALL DONE. Open https://ai.azure.com > project contoso-agents > contoso-orchestrator."
