"""Check the release ZIP itself, independently of the staging directory."""
import plistlib
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as ipa:
    info = plistlib.loads(ipa.read("Payload/HomePlay.app/Info.plist"))
    binary = ipa.read("Payload/HomePlay.app/HomePlay")

if info["CFBundleIdentifier"] != "com.jacobnuggetguy.homeplay":
    sys.exit("Unexpected HomePlay bundle ID")

# The Roku-mirroring backend must be in the build: the TV pairing endpoint,
# the decipher service and the TV client context.
for needle in (
    b"o/oauth2/device/code",
    b"playlet-v8556.ondigitalocean.app",
    b"TVHTML5",
    b"hlsManifestUrl",
):
    if needle not in binary:
        sys.exit(f"Roku backend marker missing from the binary: {needle!r}")

# The old Google OAuth client must NOT be configured anymore.
if info.get("GIDClientID"):
    sys.exit("Legacy Google OAuth client ID still present")
if info.get("CFBundleURLTypes"):
    sys.exit("Legacy Google OAuth callback scheme still present")

print("::notice::Verified bundle identifier and the TV pairing backend in the IPA.")
