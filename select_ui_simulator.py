"""Select an available iPhone simulator on the ephemeral macOS CI runner."""
import json
import os
import subprocess

result = subprocess.run(["xcrun", "simctl", "list", "devices", "available", "--json"], check=True, capture_output=True, text=True)
devices = json.loads(result.stdout)["devices"]
candidates = [(runtime, item) for runtime, items in devices.items() if ".iOS-" in runtime
              for item in items if item.get("isAvailable") and item["name"].startswith("iPhone")]
if not candidates:
    raise SystemExit("No available iPhone simulator runtime on this runner")
runtime, selected = sorted(candidates, key=lambda pair: pair[0], reverse=True)[0]
with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as stream:
    stream.write(f'IOS_SIMULATOR_ID={selected["udid"]}\n')
print(f'Selected {selected["name"]} ({runtime}) for cold-start UI checks')
