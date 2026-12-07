"""Verify the ad-hoc signature advertises HealthKit before packaging on macOS.

This is a capability request template, not an Apple-issued device signature.
The local sideloader must provision HealthKit and replace this signature.
"""
import plistlib
from pathlib import Path
import subprocess
import sys

app = Path(sys.argv[1])
output = Path(sys.argv[2])
result = subprocess.run(
    ["/usr/bin/codesign", "--display", "--entitlements", ":-", str(app)],
    check=True, capture_output=True,
)
raw = result.stdout
start = raw.find(b"<?xml")
if start < 0:
    start = raw.find(b"<plist")
if start < 0:
    raise RuntimeError("codesign did not return entitlement XML")
entitlements = plistlib.loads(raw[start:])
assert entitlements.get("com.apple.developer.healthkit") is True
assert "application-identifier" not in entitlements, "Do not embed an Apple account identity in cloud builds"
assert not (app / "embedded.mobileprovision").exists(), "Cloud build must not contain an Apple provisioning profile"
output.write_bytes(plistlib.dumps(entitlements))
info = plistlib.loads((app / "Info.plist").read_bytes())
icons = info.get("CFBundleIcons", {}).get("CFBundlePrimaryIcon", {}).get("CFBundleIconFiles", [])
assert icons, "Missing primary app icon declaration"
assert (app / "Assets.car").is_file(), "Missing compiled asset catalog"
assert any(list(app.glob(icon + "*.png")) for icon in icons), "Missing app icon bitmap"
print("PASS: primary app icon declaration and compiled bitmap present")
print("PASS: embedded HealthKit capability template; still requires local Apple provisioning and signing")
