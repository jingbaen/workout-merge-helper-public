"""Ensure the signed app has primary icon files for both iPhone scales."""

import plistlib
import shutil
import struct
import sys
from pathlib import Path


def verify_png(path: Path, pixels: int) -> None:
    with path.open("rb") as image:
        if image.read(8) != b"\x89PNG\r\n\x1a\n":
            raise ValueError(f"Invalid PNG signature: {path}")
        chunk = image.read(8)
        # Xcode's optimized PNGs put a CgBI chunk ahead of the normal header.
        if chunk == b"\x00\x00\x00\x04CgBI":
            image.read(8)
            chunk = image.read(8)
        if chunk != b"\x00\x00\x00\rIHDR":
            raise ValueError(f"Invalid PNG image header: {path}")
        size = image.read(8)
    if len(size) != 8 or struct.unpack(">II", size) != (pixels, pixels):
        raise ValueError(f"Expected {pixels}x{pixels} icon: {path}")


def verify_app_icons(app: Path, icon_set: Path) -> None:
    with (app / "Info.plist").open("rb") as plist:
        primary = plistlib.load(plist)["CFBundleIcons"]["CFBundlePrimaryIcon"]
    if "AppIcon60x60" not in primary["CFBundleIconFiles"]:
        raise ValueError("Compiled primary icon is missing the AppIcon60x60 entry")

    for scale in (2, 3):
        target = app / f"AppIcon60x60@{scale}x.png"
        if not target.exists():
            source = icon_set / f"AppIcon-60@{scale}x.png"
            verify_png(source, 60 * scale)
            shutil.copyfile(source, target)
        verify_png(target, 60 * scale)
    print("Primary iPhone icon references and 2x/3x PNGs verified")


if __name__ == "__main__":
    verify_app_icons(Path(sys.argv[1]), Path(sys.argv[2]))
