"""Validate source icons and, optionally, a compiled .app bundle."""
import argparse
import json
import plistlib
import struct
import subprocess
from pathlib import Path


def png_size(path):
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", path
    width, height, depth, color_type = struct.unpack(">IIBB", data[16:26])
    assert depth == 8 and color_type == 2, f"Icon must be opaque RGB: {path}"
    return width, height


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-bundle", type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    assets = root / "TidyAlbum/Assets.xcassets"
    expected = {"AppIcon" + name for name in ("Mint", "Sunset", "Glacier", "Aurora", "Lava", "Cosmos")}
    sets = {folder.stem: folder for folder in assets.glob("*.appiconset")}
    assert set(sets) == expected | {"AppIcon"}
    for name, folder in sets.items():
        images = json.loads((folder / "Contents.json").read_text())["images"]
        assert images
        for entry in images:
            size = float(entry["size"].split("x")[0])
            scale = float(entry.get("scale", "1x").removesuffix("x"))
            pixels = round(size * scale)
            assert png_size(folder / entry["filename"]) == (pixels, pixels), (name, entry)
        suffix = "Classic" if name == "AppIcon" else name.removeprefix("AppIcon")
        preview = assets / f"IconPreview{suffix}.imageset"
        entry = json.loads((preview / "Contents.json").read_text())["images"][0]
        assert png_size(preview / entry["filename"]) == (1024, 1024)
    print("PASS: seven source icon sets and matching previews; all declared sizes exist and contain opaque RGB PNGs")

    if args.app_bundle:
        bundle = args.app_bundle
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        # Newer Xcode versions may reference compiled icon renditions instead of loose PNGs.
        renditions = json.loads(subprocess.run(
            ["/usr/bin/assetutil", "--info", str(bundle / "Assets.car")],
            capture_output=True, text=True, check=True,
        ).stdout)
        for key in ("CFBundleIcons", "CFBundleIcons~ipad"):
            icons = info[key]
            assert icons["CFBundlePrimaryIcon"]["CFBundleIconName"] == "AppIcon"
            alternates = icons["CFBundleAlternateIcons"]
            assert set(alternates) == expected, (key, alternates)
            for name, entry in alternates.items():
                assert entry["CFBundleIconName"] == name
                for filename in entry.get("CFBundleIconFiles", []):
                    assert list(bundle.glob(filename + "*.png")), (key, filename)
                idiom = "pad" if key.endswith("~ipad") else "phone"
                matches = [item for item in renditions if item.get("Name") == name
                           and item.get("AssetType") == "Icon Image" and item.get("Idiom") == idiom]
                assert matches and all(item.get("Opaque") for item in matches), (key, name)
                required_sizes = {152, 167} if idiom == "pad" else {120, 180}
                assert required_sizes <= {item["PixelWidth"] for item in matches}, (key, name)
        print("PASS: all six alternate icons registered for iPhone and iPad with matching opaque compiled icon renditions")


if __name__ == "__main__":
    main()
