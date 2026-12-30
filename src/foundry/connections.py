#!/usr/bin/env python3
"""README step F2 without the portal: creates the custom-OAuth MCP connection for every data-product MCP server that
exists, and adds the redirect URLs Foundry generates to the MCP client app. Existing connections are kept; only a direct
target that moved (for example a new Genie space) is updated.

  python foundry/connections.py
"""
import json
import os
import subprocess
import time

import fdy
import gateway
import requests
from azure.identity import AzureCliCredential
from azure.keyvault.secrets import SecretClient

pc = fdy.pc
DATABRICKS = "2ff814a6-3304-4ab8-85cb-cd0e6f879c1d"


def az(*args: str) -> str:
    cmd = (["cmd", "/c"] if os.name == "nt" else []) + ["az", *args, "--only-show-errors"]
    return subprocess.run(cmd, capture_output=True, text=True, check=True).stdout


def get(s: requests.Session, path: str) -> dict | None:
    r = s.get(gateway.ARM + path, params={"api-version": gateway.CONNECTIONS_API}, timeout=60)
    if r.status_code == 404:
        return None
    r.raise_for_status()
    return json.loads(r.content.decode("utf-8-sig"))["properties"]


def main() -> None:
    fdy.endpoint()  # project exists, personal tenant
    st, names = pc.state(), pc.settings()["foundry"]["connections"]
    cred = AzureCliCredential()
    secret = SecretClient(vault_url=st["keyVaultUri"], credential=cred).get_secret("foundry-mcp-client-secret").value
    s = requests.Session()
    s.headers["Authorization"] = "Bearer " + cred.get_token(gateway.ARM + "/.default").token
    login = f"https://login.microsoftonline.com/{st['tenantId']}/oauth2/v2.0"
    redirects = []

    pc.banner("Foundry MCP connections (OAuth identity passthrough)")
    for key, spec in fdy.tool_specs().items():
        name = names[key]
        if not spec["url"]:
            print(f"    {name}: its MCP server doesn't exist yet - skipped")
            continue
        path = f"{st['foundryProjectId']}/connections/{name}"
        current = get(s, path)
        scope = f"{st['snowflakeResourceAppIdUri']}/session:role-any" if spec["snowflake"] else f"{DATABRICKS}/user_impersonation"
        # A target on azure-api.net is the AI gateway: foundry/gateway.py manages that one.
        if current and (current.get("target") == spec["url"] or "azure-api.net" in (current.get("target") or "")):
            print(f"    {name}: exists")
        else:
            gateway.arm(s, "PUT", path, gateway.CONNECTIONS_API, {"properties": {
                "authType": "OAuth2", "category": "RemoteTool", "target": spec["url"], "peRequirement": "NotRequired",
                "credentials": {"clientId": st["foundryClientAppId"], "clientSecret": secret},
                "authorizationUrl": f"{login}/authorize", "tokenUrl": f"{login}/token", "refreshUrl": f"{login}/token",
                "scopes": [scope, "offline_access"], "isSharedToAll": True}})
            print(f"    {name}: {'updated' if current else 'created'}")
        for _ in range(12):
            current = get(s, path) or {}
            if current.get("redirectUrl"):
                break
            time.sleep(5)
        if not current.get("redirectUrl"):
            raise SystemExit(f"::error::Foundry returned no redirect URL for {name}. Create it in the portal (README step F2), then re-run.")
        redirects.append(current["redirectUrl"])

    pc.banner("Redirect URLs on the MCP client app")
    app = st["foundryClientAppId"]
    have = json.loads(az("ad", "app", "show", "--id", app, "--query", "web.redirectUris", "-o", "json") or "[]") or []
    wanted = sorted(set(have) | set(redirects))
    if set(wanted) != set(have):
        az("ad", "app", "update", "--id", app, "--web-redirect-uris", *wanted)
    print(f"    {len(set(redirects) - set(have))} added, {len(wanted)} in total")
    if redirects:
        pc.update_state({"foundryOAuthRedirectUri": redirects[0], "foundryOAuthRedirectUris": wanted})


if __name__ == "__main__":
    main()
