#!/usr/bin/env python3
"""Checks the key-pair sign-in to Snowflake. If it fails, prints the one statement to run in Snowsight."""
import os
import sys

import sf

pc = sf.pc


def main() -> None:
    try:
        conn = sf.connect()
        conn.close()
    except Exception as e:  # noqa: BLE001
        user, key = pc.settings()["snowflake"]["adminUser"], pc.state().get("snowflake_admin_public_key")
        statement = f"ALTER USER {user} SET RSA_PUBLIC_KEY='{key}';"
        print(f"Snowflake sign-in failed: {str(e).splitlines()[0]}\n\nRun this once in a Snowsight worksheet:\n\n{statement}\n")
        summary = os.environ.get("GITHUB_STEP_SUMMARY")
        if summary:
            with open(summary, "a", encoding="utf-8") as f:
                f.write("## One step needed in Snowflake\nSign in to Snowsight as your admin user, run this once in a "
                        f"worksheet, then choose **Re-run failed jobs**. It holds a public key, not a secret.\n\n"
                        f"```sql\n{statement.replace(user, '<your admin user>', 1)}\n```\n")
        sys.exit("::error::Snowflake doesn't know this deployment's key yet. See the run summary for the one statement to run.")
    print("Snowflake sign-in works.")


if __name__ == "__main__":
    main()
