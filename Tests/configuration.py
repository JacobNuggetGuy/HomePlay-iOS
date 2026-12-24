"""Static configuration checks: the app pairs with the YouTube TV device
flow, so no Google OAuth client ID or callback scheme may be configured."""
import plistlib

with open("Info.plist", "rb") as handle:
    info = plistlib.load(handle)

assert info["CFBundleIdentifier"] == "com.jacobnuggetguy.homeplay"
assert info["MinimumOSVersion"] == "17.0"
assert "GIDClientID" not in info, "legacy Google OAuth client ID in Info.plist"
assert "CFBundleURLTypes" not in info, "legacy Google OAuth callback in Info.plist"
assert "NSLocalNetworkUsageDescription" in info, "Roku remote needs the local network key"
print("Configuration checks passed.")
