"""Configure the staged iPhone bundle. Never place credentials in source control."""
import os
import pathlib
import plistlib
import re
import sys

path = pathlib.Path(sys.argv[1])
bundle = plistlib.loads(path.read_bytes())
client = os.environ.get("GOOGLE_IOS_CLIENT_ID", "").strip()
if client:
    if not re.fullmatch(r"[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com", client):
        sys.exit("Invalid GOOGLE_IOS_CLIENT_ID. Use the public iOS client ID.")
    bundle["GIDClientID"] = client
    bundle.setdefault("CFBundleURLTypes", []).append({
        "CFBundleURLName": "Google OAuth",
        "CFBundleURLSchemes": [".".join(reversed(client.split(".")))],
    })
    path.write_bytes(plistlib.dumps(bundle))
    print("::notice::Google sign-in configured for the iPhone bundle.")
else:
    print("::notice::No GOOGLE_IOS_CLIENT_ID configured. Google sign-in requires self-hosted setup.")
