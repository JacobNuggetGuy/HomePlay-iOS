import os
import pathlib
import plistlib
import subprocess
import tempfile

original = pathlib.Path("Info.plist").read_bytes()
with tempfile.TemporaryDirectory(dir=".build") as directory:
    path = pathlib.Path(directory) / "Info.plist"
    for client in ("", "broken", "123-test.apps.googleusercontent.com"):
        path.write_bytes(original)
        result = subprocess.run(
            ["python3", "scripts/configure-google.py", str(path)],
            env=dict(os.environ, GOOGLE_IOS_CLIENT_ID=client),
            capture_output=True,
        )
        assert (result.returncode == 0) == (client != "broken")
        if not client or client == "broken":
            assert path.read_bytes() == original
        else:
            data = plistlib.loads(path.read_bytes())
            assert data["GIDClientID"] == client
            assert data["CFBundleURLTypes"][0]["CFBundleURLSchemes"] == ["com.googleusercontent.apps.123-test"]
            assert data["CFBundleIdentifier"] == "com.jacobnuggetguy.homeplay"
print("Google configuration checks passed.")
