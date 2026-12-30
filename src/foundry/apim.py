#!/usr/bin/env python3
"""The AI gateway without the Foundry portal: an API Management instance with one route per data-product MCP server.

  python foundry/apim.py create   # starts it (Developer tier, billed by the hour until deleted; ready in 30-60 minutes)
  python foundry/apim.py routes   # waits until it is ready, then creates or refreshes the four routes

Each route passes the caller's Authorization header through, so Snowflake and Databricks still see the person. Routes are
named and tagged the way foundry/gateway.py looks them up. To switch one agent off, open its API in the portal
(APIs > the agent > Policies) and add <return-response><set-status code="403" reason="Blocked" /></return-response>
at the top of <inbound>. Running 'routes' again restores the standard policy.
"""
import sys
import time
from urllib.parse import urlsplit

import fdy
import gateway
import requests
from azure.identity import AzureCliCredential

pc = fdy.pc
API = gateway.APIM_API
POLICY = """<policies>
  <inbound>
    <base />
    <rate-limit-by-key calls="120" renewal-period="60" counter-key="@(context.Request.Headers.GetValueOrDefault("Authorization","none"))" />
    <set-backend-service base-url="{host}" />
    <rewrite-uri template="{path}" />
  </inbound>
  <backend><forward-request timeout="230" buffer-response="false" /></backend>
  <outbound><base /></outbound>
  <on-error><base /></on-error>
</policies>"""


def session() -> requests.Session:
    s = requests.Session()
    s.headers["Authorization"] = "Bearer " + AzureCliCredential().get_token(gateway.ARM + "/.default").token
    return s


def service_id() -> str:
    st = pc.state()
    return (f"{st['foundryAccountId'].split('/providers/')[0]}/providers/Microsoft.ApiManagement/service/"
            f"{pc.settings()['prefix']}-ai-gateway-{st['suffix']}")


def status(s: requests.Session, sid: str) -> str | None:
    r = s.get(gateway.ARM + sid, params={"api-version": API}, timeout=60)
    if r.status_code == 404:
        return None
    r.raise_for_status()
    return r.json()["properties"]["provisioningState"]


def create() -> None:
    s, sid, cfg = session(), service_id(), pc.settings()
    state = status(s, sid)
    if state:
        print(f"    {sid.rsplit('/', 1)[1]}: {state}")
        return
    gateway.arm(s, "PUT", sid, API, {
        "location": cfg["location"], "sku": {"name": "Developer", "capacity": 1}, "tags": {"project": "contoso-demo"},
        "properties": {"publisherName": "Contoso Retail Demo", "publisherEmail": cfg["budget"]["alertEmail"]}})
    print(f"    {sid.rsplit('/', 1)[1]}: started (Developer tier)")


def routes() -> None:
    s, sid = session(), service_id()
    for n in range(100):
        state = status(s, sid)
        if state == "Succeeded":
            break
        if state in (None, "Failed", "Canceled"):
            sys.exit(f"::error::The API Management instance is {state or 'missing'}. Run: python foundry/apim.py create")
        if n % 5 == 0:
            print(f"    API Management: {state} - waiting", flush=True)
        time.sleep(60)
    else:
        sys.exit("::error::API Management still isn't ready. Re-run the failed job later.")

    pc.banner("AI gateway routes")
    gateway.arm(s, "PUT", f"{sid}/tags/agent", API, {"properties": {"displayName": "agent"}})
    specs = fdy.tool_specs()
    for key in gateway.ROUTED:
        spec = specs[key]
        if not spec["url"]:
            print(f"    {spec['label']}: its MCP server doesn't exist yet - skipped")
            continue
        url, api = urlsplit(spec["url"]), f"{sid}/apis/{spec['label']}"
        host = f"{url.scheme}://{url.netloc}"
        gateway.arm(s, "PUT", api, API, {"properties": {
            "displayName": spec["label"], "description": spec["description"], "path": spec["label"], "protocols": ["https"],
            "serviceUrl": host, "subscriptionRequired": False}})
        for _ in range(24):  # creating an API is asynchronous
            if s.get(gateway.ARM + api, params={"api-version": API}, timeout=60).status_code == 200:
                break
            time.sleep(5)
        for method in ("POST", "GET", "DELETE"):  # MCP Streamable HTTP
            gateway.arm(s, "PUT", f"{api}/operations/mcp-{method.lower()}", API, {"properties": {
                "displayName": f"MCP {method}", "method": method, "urlTemplate": "/"}})
        gateway.arm(s, "PUT", f"{api}/policies/policy", API, {"properties": {
            "format": "rawxml", "value": POLICY.format(host=host, path=url.path)}})
        saved = s.get(f"{gateway.ARM}{api}/policies/policy", params={"api-version": API, "format": "rawxml"}, timeout=60)
        if saved.status_code != 200 or url.path not in saved.text or "set-backend-service" not in saved.text:
            sys.exit(f"::error::{spec['label']}: the route's policy wasn't saved (HTTP {saved.status_code}).")
        gateway.arm(s, "PUT", f"{api}/tags/agent", API)
        print(f"    {spec['label']} -> {url.path}")


if __name__ == "__main__":
    actions = {"create": create, "routes": routes}
    if len(sys.argv) != 2 or sys.argv[1] not in actions:
        sys.exit(__doc__)
    actions[sys.argv[1]]()
