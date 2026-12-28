#!/usr/bin/env python3
"""
Sync 1,000 HD pose assets + Poses.json + HappyCamera app icon from the iOS workspace
into 安卓/app/src/main/assets/poses/ and mipmap-* folders cleanly (zero macOS ._* files).
"""
import argparse
import json
from pathlib import Path
import shutil
import sys
from PIL import Image, ImageDraw

ANDROID_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ANDROID_ROOT.parent
IOS_RES = REPO_ROOT / "Qushi" / "Resources"
IOS_ICON = REPO_ROOT / "Qushi" / "Assets.xcassets" / "AppIcon.appiconset" / "HappyCamera.png"
ASSETS_POSES = ANDROID_ROOT / "app" / "src" / "main" / "assets" / "poses"
ANDROID_RES = ANDROID_ROOT / "app" / "src" / "main" / "res"


def clean_appledouble(root: Path) -> int:
    removed = 0
    if not root.exists():
        return 0
    for p in root.rglob("._*"):
        try:
            p.unlink()
            removed += 1
        except OSError:
            pass
    for p in root.rglob(".DS_Store"):
        try:
            p.unlink()
            removed += 1
        except OSError:
            pass
    return removed


def sync_icons():
    if not IOS_ICON.exists():
        print(f"WARNING: Missing icon {IOS_ICON}")
        return
    sizes = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    with Image.open(IOS_ICON) as src:
        src_rgba = src.convert("RGBA")
        for folder, px in sizes.items():
            out_dir = ANDROID_RES / folder
            out_dir.mkdir(parents=True, exist_ok=True)
            resized = src_rgba.resize((px, px), Image.Resampling.LANCZOS)
            resized.save(out_dir / "ic_launcher.png", format="PNG", optimize=True)

            # Circular variant for roundIcon
            mask = Image.new("L", (px, px), 0)
            draw = ImageDraw.Draw(mask)
            draw.ellipse((0, 0, px - 1, px - 1), fill=255)
            rounded = Image.new("RGBA", (px, px), (0, 0, 0, 0))
            rounded.paste(resized, (0, 0), mask)
            rounded.save(out_dir / "ic_launcher_round.png", format="PNG", optimize=True)
    print("Synced Android launcher icons (mdpi -> xxxhdpi).")


def sync_poses(verify_only: bool = False):
    catalog_src = IOS_RES / "Poses.json"
    entries = json.loads(catalog_src.read_text(encoding="utf-8"))
    assert len(entries) == 1000, f"Expected 1000 poses, got {len(entries)}"

    if not verify_only:
        ASSETS_POSES.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(catalog_src, ASSETS_POSES / "Poses.json")

    copied = 0
    skipped = 0
    missing = []
    for e in entries:
        for key in ("image", "mask"):
            fname = e.get(key)
            if not fname:
                continue
            src = IOS_RES / fname
            dst = ASSETS_POSES / fname
            if verify_only:
                if not dst.exists() or dst.stat().st_size == 0:
                    missing.append(fname)
            else:
                if not src.exists():
                    missing.append(fname)
                    continue
                if dst.exists() and dst.stat().st_size == src.stat().st_size:
                    skipped += 1
                else:
                    shutil.copyfile(src, dst)
                    copied += 1

    cleaned = clean_appledouble(ANDROID_ROOT / "app" / "src")
    if missing:
        print(f"ERROR: Missing {len(missing)} asset files: {missing[:10]}", file=sys.stderr)
        return 1
    if verify_only:
        print(f"VERIFY OK: {len(entries)} poses, all image/mask files present, cleaned {cleaned} AppleDouble files.")
    else:
        sync_icons()
        cleaned += clean_appledouble(ANDROID_ROOT / "app" / "src")
        print(f"SYNC OK: {len(entries)} poses (copied={copied}, up_to_date={skipped}, cleaned={cleaned} hidden files).")
    return 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    return sync_poses(verify_only=args.verify)


if __name__ == "__main__":
    sys.exit(main())
