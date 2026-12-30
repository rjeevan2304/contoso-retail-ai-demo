#!/usr/bin/env python3
"""Makes the signed-in identity the owner of the PoC's Unity Catalog objects, so a workflow can update a deployment that
a person built by hand. Objects that don't exist, or that it owns already, are skipped. Needs metastore admin.

  python databricks/adopt.py
"""
import sys

import dbx
from databricks.sdk.errors import DatabricksError, NotFound, PermissionDenied

UC = "/api/2.1/unity-catalog"
OWN = ["demand_forecast", "supply_chain"]           # catalogs with schemas, tables, views, functions and volumes
FOREIGN = ["snowflake_core", "snowflake_commercial"]              # their content belongs to Snowflake
LOCATIONS = ["landing_storage", "demand_forecast_storage", "supply_chain_storage", "metadata_cache_storage", "snowflake_core_storage", "snowflake_commercial_storage"]


def main() -> None:
    w = dbx.workspace()
    me = w.current_user.me().user_name
    changed = 0

    def adopt(kind: str, name: str) -> bool:
        nonlocal changed
        try:
            current = w.api_client.do("GET", f"{UC}/{kind}/{name}")
            if current.get("owner") != me:
                w.api_client.do("PATCH", f"{UC}/{kind}/{name}", body={"owner": me})
                print(f"    {kind}/{name}: owner changed")
                changed += 1
            return True
        except NotFound:
            return False

    try:
        adopt("storage-credentials", dbx.CREDENTIAL)
        for name in LOCATIONS:
            adopt("external-locations", name)
        adopt("connections", dbx.CONNECTION)
        for catalog in FOREIGN:
            adopt("catalogs", catalog)
        for catalog in OWN:
            if not adopt("catalogs", catalog):
                continue
            for schema in w.schemas.list(catalog):
                if schema.name == "information_schema":
                    continue
                adopt("schemas", schema.full_name)
                for table in w.tables.list(catalog, schema.name):
                    adopt("tables", table.full_name)
                for function in w.functions.list(catalog, schema.name):
                    adopt("functions", function.full_name)
                for volume in w.volumes.list(catalog, schema.name):
                    adopt("volumes", volume.full_name)
    except PermissionDenied as e:
        sys.exit(f"::error::Databricks refused an ownership change: {str(e).splitlines()[0]} Make the deployment's service "
                 "principal metastore admin (account console > Catalog > your East US 2 metastore > Metastore Admin).")
    except DatabricksError as e:
        sys.exit(f"::error::{str(e).splitlines()[0]}")
    print(f"    {changed} object(s) adopted" if changed else "    nothing to adopt")


if __name__ == "__main__":
    main()
