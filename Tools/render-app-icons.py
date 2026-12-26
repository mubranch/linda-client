#!/usr/bin/env python3
"""Draws the app icons a person can pick in Settings › Appearance from Tools/AppIcons/*.svg into the asset catalog.

    python3 Tools/render-app-icons.py [path to a Chromium browser's binary]

Each SVG is a full 1024 × 1024 square with no rounding (the system rounds it). A Chromium browser draws them,
headless, since Quick Look and sips get gradients, patterns and <use> wrong. Needs Pillow. Per icon it writes:
  AppIconArt-<id>.imageset    256 px, the picture in Settings on every device
  AppIcon-<id>.appiconset     1024 px, iPhone and iPad's alternate icon (not for "original", the app's own icon)
  AppIconDock-<id>.imageset   1024 px, the Mac only, which Linda puts in the Dock inside the Mac's icon shape
Tools/AppIcons/icons.json lists them in the order Settings shows them; AppIconChoice.all in the app and the
alternate icon names in the project's build settings must list the same ids.
"""
import json, pathlib, subprocess, sys, tempfile
from PIL import Image

root = pathlib.Path(__file__).resolve().parent.parent
source = root / "Tools/AppIcons"
catalog = root / "Linda/Resources/Assets.xcassets/AppIcons"
browsers = ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
            "/Applications/Chromium.app/Contents/MacOS/Chromium"]
browser = sys.argv[1] if len(sys.argv) > 1 else next((b for b in browsers if pathlib.Path(b).exists()), None)
if not browser:
    sys.exit("No Chromium browser found: pass the path to one.")

def write(folder, contents, image, name):
    folder.mkdir(parents=True, exist_ok=True)
    image.save(folder / name, optimize=True)
    (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")

info = {"author": "xcode", "version": 1}
catalog.mkdir(parents=True, exist_ok=True)
(catalog / "Contents.json").write_text(json.dumps({"info": info}, indent=2) + "\n")
with tempfile.TemporaryDirectory() as scratch:
    for icon in json.loads((source / "icons.json").read_text()):
        name = icon["id"]
        shot = pathlib.Path(scratch) / f"{name}.png"
        subprocess.run([browser, "--headless=new", "--disable-gpu", f"--user-data-dir={scratch}/profile", "--hide-scrollbars",
                        "--force-device-scale-factor=1", "--window-size=1024,1024", f"--screenshot={shot}",
                        (source / f"{name}.svg").as_uri()], check=True, capture_output=True)
        # No alpha: an app icon must be opaque.
        art = Image.open(shot).convert("RGB")
        assert art.size == (1024, 1024), f"{name}: {art.size}"
        write(catalog / f"AppIconArt-{name}.imageset", {"images": [{"filename": "art.png", "idiom": "universal"}], "info": info},
              art.resize((256, 256), Image.LANCZOS), "art.png")
        if name == "original":
            continue
        write(catalog / f"AppIcon-{name}.appiconset",
              {"images": [{"filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], "info": info}, art, "icon.png")
        write(catalog / f"AppIconDock-{name}.imageset", {"images": [{"filename": "art.png", "idiom": "mac"}], "info": info}, art, "art.png")
        print(name)
