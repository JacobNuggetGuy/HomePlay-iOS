"""Check the release ZIP itself, independently of the staging directory."""
import os
import plistlib
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as ipa:
    info = plistlib.loads(ipa.read("Payload/HomePlay.app/Info.plist"))

client = os.environ["GOOGLE_IOS_CLIENT_ID"].strip()
if not client or info.get("GIDClientID") != client:
    sys.exit("Packaged Google client ID missing or incorrect")
if info["CFBundleIdentifier"] != "com.jacobnuggetguy.homeplay":
    sys.exit("Unexpected HomePlay bundle ID")
callback = "com.googleusercontent.apps." + client.split(".")[0]
if not any(callback in item["CFBundleURLSchemes"] for item in info.get("CFBundleURLTypes", [])):
    sys.exit("Google callback scheme missing")
print("::notice::Verified Google client ID, bundle identifier and callback scheme in the IPA.")
