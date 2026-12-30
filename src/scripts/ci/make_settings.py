#!/usr/bin/env python3
"""Writes config/settings.json for the workflow: settings.example.json plus the values stored in GitHub."""
import json
import os
import re
import sys
from pathlib import Path

CONFIG = Path(__file__).resolve().parents[2] / "config"
REQUIRED = ["AZURE_CLIENT_ID", "AZURE_TENANT_ID", "AZURE_SUBSCRIPTION_ID", "OWNER_UPN", "SNOWFLAKE_ACCOUNT",
            "SNOWFLAKE_ADMIN_USER", "DATABRICKS_ACCOUNT_ID"]


def env(name: str, default: str = "") -> str:
    return (os.environ.get(name) or default).strip()


def main() -> None:
    missing = [n for n in REQUIRED if not env(n)]
    if missing:
        sys.exit(f"::error::Missing secrets in the 'contoso-demo' environment: {', '.join(missing)}")
    if not re.fullmatch(r"[a-z0-9]{3,8}", env("NAME_SUFFIX")):
        sys.exit("::error::Set the environment variable NAME_SUFFIX to 3-8 lowercase letters or digits.")
    owner = env("OWNER_UPN")
    if "@" not in owner or "#EXT#" in owner.upper():
        sys.exit("::error::OWNER_UPN must be a user of your tenant, like admin@yourtenant.onmicrosoft.com.")

    s = json.loads((CONFIG / "settings.example.json").read_text(encoding="utf-8"))
    s["tenantId"], s["subscriptionId"] = env("AZURE_TENANT_ID"), env("AZURE_SUBSCRIPTION_ID")
    s["entra"]["domain"] = owner.split("@", 1)[1]
    s["budget"]["alertEmail"] = env("ALERT_EMAIL", owner)
    s["snowflake"].update(account=env("SNOWFLAKE_ACCOUNT"), adminUser=env("SNOWFLAKE_ADMIN_USER"),
                          cortexAgentModel=env("CORTEX_AGENT_MODEL", "openai-gpt-5-mini"))
    model = env("FOUNDRY_MODEL", "gpt-4.1-mini")
    s["foundry"].update(model=model, deploymentName=model, modelVersion=env("FOUNDRY_MODEL_VERSION", "2025-04-14"))
    s["databricks"].update(accountId=env("DATABRICKS_ACCOUNT_ID"), sku=env("DATABRICKS_SKU", "trial"))
    (CONFIG / "settings.json").write_text(json.dumps(s, indent=2), encoding="utf-8")

    # GitHub masks each secret as stored; these are the other spellings the scripts print.
    account = env("SNOWFLAKE_ACCOUNT")
    for value in {account.lower(), account.lower().replace("_", "-"), owner.lower(), s["entra"]["domain"]}:
        print(f"::add-mask::{value}")
    print("config/settings.json written")


if __name__ == "__main__":
    main()
