# Deploy with GitHub

The **Deploy everything** workflow builds the whole demo in Azure, Microsoft Entra, Snowflake, Azure Databricks and Microsoft Foundry. You set it up once, then run it with one button. It is safe to run again: it updates what exists.

Use a personal or sandbox tenant only. The workflow creates users and apps, and it costs money until you delete what it built.

## What it builds

| Job | What it creates |
|---|---|
| 1 · Azure, Entra and Foundry base | Storage, Key Vault, monitoring, budget alerts, demo data, Ava/Ben/Cara and their groups, sign-in apps, Foundry project and model |
| 2 · Snowflake | Warehouses, roles, tables, access rules, semantic views, search, two agents, three MCP servers |
| 3 · Databricks | Workspace, SQL warehouse, Snowflake federation, tables, row filters, two Genie agents |
| 4 · Foundry agents | Five MCP connections and the three orchestrators |
| 5 · AI gateway | API Management (Developer tier) with one route per agent, and the orchestrator pointed at it |

## What it can't do

- **Create your Snowflake or Databricks account.** Both must exist first. Snowflake must be an Enterprise account on Azure East US 2 with a payment card added.
- **Sign in as a person.** Ava, Ben and Cara each set up MFA and approve the connections the first time they ask a question.
- **Run two copies side by side.** Snowflake, Databricks and Entra objects have fixed names, so one tenant holds one copy.

## One-time setup

### 1. Create the workflow's identity
1. Azure portal → **Microsoft Entra ID** → **App registrations** → **New registration**. Name it `github-thr985-deploy`. Copy the **Application (client) ID**.
2. **Certificates & secrets** → **Federated credentials** → **Add credential** → **Other issuer**:

| Field | Value |
|---|---|
| Issuer | `https://token.actions.githubusercontent.com` |
| Subject identifier | `repo:OWNER@OWNER_ID/REPO@REPO_ID:environment:thr985` |
| Name | `github-thr985` |
| Audience | Keep the default |

GitHub adds the two ID numbers for repositories created after July 15, 2026. Older repositories use `repo:OWNER/REPO:environment:thr985`. If the value is wrong, the first run fails and prints the exact one to use.

### 2. Give it access
1. **Microsoft Entra ID** → **Roles and administrators** → assign **User Administrator** and **Application Administrator** to `github-thr985-deploy`.
2. **Subscriptions** → your subscription → **Access control (IAM)** → **Add role assignment** → **Privileged administrator roles** → **Owner** → select the app. Under **Conditions**, allow it to assign all roles.
3. [Databricks account console](https://accounts.azuredatabricks.net) → **User management** → **Service principals** → **Add service principal** → **Microsoft Entra ID managed** → paste the client ID. On its **Roles** tab, turn on **Account admin**.
4. Only if you already built the demo by hand: **Catalog** → your East US 2 metastore → **Metastore Admin** → **Edit** → select the service principal. The workflow then takes over ownership of the demo's Databricks objects.

This identity is powerful. Only the `thr985` environment on your deployment branch can use it, so don't give anyone else write access to the repository.

### 3. Set up GitHub
1. **Settings** → **General** → **Default branch**: choose the branch that contains this workflow. The **Run workflow** button only appears for the default branch.
2. **Settings** → **Environments** → **New environment** → `thr985`. Under **Deployment branches and tags**, choose **Selected branches and tags** and add only that branch.
3. In the environment, add these **secrets**:

| Secret | Value |
|---|---|
| `AZURE_CLIENT_ID` | The app's client ID |
| `AZURE_TENANT_ID` | Your tenant ID |
| `AZURE_SUBSCRIPTION_ID` | Your subscription ID |
| `OWNER_UPN` | Your admin user in the tenant, such as `admin@yourtenant.onmicrosoft.com`. It gets the same access as the workflow. |
| `ALERT_EMAIL` | Where budget alerts go |
| `SNOWFLAKE_ACCOUNT` | Account identifier, `ORGNAME-ACCOUNTNAME` |
| `SNOWFLAKE_ADMIN_USER` | Your Snowflake admin user name |
| `DATABRICKS_ACCOUNT_ID` | From the account console's user menu |

4. Add this environment **variable**: `NAME_SUFFIX`, 3-8 lowercase letters or digits. It makes resource names unique. To update an existing copy, use the ending of its resource names, such as `abc123` from `kv-contoso-abc123`.
5. Open the **Actions** tab and enable workflows. GitHub turns them off in a new fork.

Optional variables: `FOUNDRY_MODEL` and `FOUNDRY_MODEL_VERSION` (default `gpt-4.1-mini`, `2025-04-14`), `CORTEX_AGENT_MODEL` (default `openai-gpt-5-mini`) and `DATABRICKS_SKU` (`trial` or `premium`, default `trial`).

## Run it

**Actions** → **Deploy everything** → **Run workflow**.

The first time, job 2 may stop and show one `ALTER USER` statement in the run summary. Run it in Snowsight, then select **Re-run failed jobs**. It registers the workflow's public key with Snowflake. The private key stays in Key Vault.

If a job fails for another reason, fix the cause and select **Re-run failed jobs**. The jobs that passed don't run again.

## After the first run

1. Get each demo user's password from Key Vault: `entra-ava-password`, `entra-ben-password` and `entra-cara-password`. Your network must be on the Key Vault's firewall list.
2. In a private window, sign in to [Foundry](https://ai.azure.com) as Ava and set up MFA.
3. Open `contoso-orchestrator`, ask a question, and approve each connection.
4. Repeat for Ben and Cara.

## Costs and clean-up

The AI gateway and the Databricks workspace cost money every day, even when idle. Clear the gateway checkbox when you run the workflow if you don't need it. Databricks compute stops when its 14-day trial ends, until you upgrade the workspace.

To remove everything, follow [Clean up](README.md#clean-up). The workflow never deletes anything.
