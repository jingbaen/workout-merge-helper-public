"""Export only the four screenshots attached by our cold-start UI test."""
import json
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parent
bundle = (root / "build" / "ColdStart.xcresult").resolve()
output = (root / "build" / "ui-coldstart").resolve()
assert bundle.is_relative_to(root / "build") and output.is_relative_to(root / "build")
output.mkdir(parents=True, exist_ok=True)
names = {"01-merge-initial", "02-save-before-preview", "03-undo-empty-history", "04-permissions-before-selection"}

def read_object(identifier=None):
    args = ["--path", str(bundle), "--format", "json"]
    if identifier:
        args += ["--id", identifier]
    for prefix in (["get", "--legacy"], ["get"]):
        result = subprocess.run(["xcrun", "xcresulttool", *prefix, *args], capture_output=True, text=True)
        if result.returncode == 0:
            return json.loads(result.stdout)
    raise RuntimeError("Could not read xcresult object")

def value(obj):
    return obj.get("_value") if isinstance(obj, dict) else None

queue = [None]
visited = set()
attachments = {}
while queue:
    identifier = queue.pop()
    if identifier in visited:
        continue
    visited.add(identifier)
    data = read_object(identifier)
    def walk(item):
        if isinstance(item, list):
            for child in item:
                walk(child)
        elif isinstance(item, dict):
            for key in ("testsRef", "summaryRef"):
                if key in item:
                    ref = value(item[key].get("id", {}))
                    if ref and ref not in visited:
                        queue.append(ref)
            name = value(item.get("name", {}))
            if name in names and "payloadRef" in item:
                attachments[name] = value(item["payloadRef"].get("id", {}))
            for child in item.values():
                if isinstance(child, (dict, list)):
                    walk(child)
    walk(data)

for name, identifier in sorted(attachments.items()):
    path = output / f"{name}.png"
    if path.exists():
        raise SystemExit("Refuse to overwrite screenshot")
    for prefix in (["export", "object", "--legacy"], ["export", "object"], ["export"]):
        result = subprocess.run(["xcrun", "xcresulttool", *prefix, "--type", "file", "--path", str(bundle), "--id", identifier, "--output-path", str(path)], capture_output=True, text=True)
        if result.returncode == 0 and path.exists() and path.stat().st_size:
            break
    else:
        raise RuntimeError(f"Could not export {name}")
print(f"Exported {len(attachments)}/4 cold-start screenshots")
if len(attachments) != 4:
    sys.exit(1)
