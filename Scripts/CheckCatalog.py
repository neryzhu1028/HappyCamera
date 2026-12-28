#!/usr/bin/env python3
"""Verify the complete personal-use pose library and its recorded inventory."""

import argparse
from collections import Counter
from pathlib import Path
import json
import math
import sys

from PIL import Image

RESOURCE_DIR = Path(__file__).resolve().parents[1] / "Qushi" / "Resources"


def inspect(catalog):
    errors = []
    known_ids = set()
    images = {}
    for template in catalog:
        key = template["id"]
        if key in known_ids:
            errors.append(f"{key} 的编号重复")
        known_ids.add(key)
        if not template.get("tags") or not template.get("direction") or not template.get("source"):
            errors.append(f"{key} 缺标签、动作说明或来源")
        manual = template.get("referenceOnly", False)
        if not manual and len(template["people"]) == 0:
            errors.append(f"{key} 缺智能识别人物")
        if manual and template["people"]:
            errors.append(f"{key} 的手动参考与关键点标记冲突")
        if template.get("visiblePeople", len(template["people"])) < len(template["people"]):
            errors.append(f"{key} 人数标记不一致")
        for person in template["people"]:
            joints = person["joints"]
            anchors = ("faceCenter",) if template.get("analysis") == "closeUp" else ("neck", "root")
            if len(joints) < 6 or not any(center in joints for center in anchors):
                errors.append(f"{key} 存在无法定位的人物")
            for joint in joints.values():
                if not all(math.isfinite(joint[axis]) and 0 <= joint[axis] <= 1 for axis in ("x", "y")):
                    errors.append(f"{key} 存在越界关键点")
        try:
            with Image.open(RESOURCE_DIR / template["image"]) as photo, Image.open(
                RESOURCE_DIR / template["mask"]
            ) as mask:
                if photo.size != mask.size or abs(photo.width / photo.height - template["aspect"]) > 0.002:
                    errors.append(f"{key} 的示范与轮廓尺寸不一致")
                if mask.getchannel("A").getextrema()[1] < 96:
                    errors.append(f"{key} 缺可见轮廓")
                signature = photo.convert("RGB").resize((48, 48)).tobytes()
                identical = images.get(signature)
                if identical:
                    errors.append(f"{key} 和 {identical} 的示范图重复")
                images[signature] = key
        except (OSError, KeyError, ValueError) as error:
            errors.append(f"{key} 无法读取照片或轮廓，{error}")
    return errors


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--expected", type=int, help="verify count against the audited reference inventory")
    expected = args.parse_args().expected
    catalog = json.loads((RESOURCE_DIR / "Poses.json").read_text(encoding="utf-8"))
    errors = inspect(catalog)
    if expected is not None and len(catalog) != expected:
        errors.append(f"预期 {expected} 组，当前 {len(catalog)} 组")
    for message in errors:
        print(message, file=sys.stderr)
    counts = Counter({0: "无人", 1: "单人", 2: "双人"}.get(len(row["people"]), "多人") for row in catalog)
    manual = sum(bool(row.get("referenceOnly")) for row in catalog)
    print(f"{len(catalog)} 组 · 智能 {len(catalog) - manual} · 手动 {manual}")
    print("关键点人数 " + " · ".join(f"{key} {value}" for key, value in counts.items()))
    return int(bool(errors))


if __name__ == "__main__":
    sys.exit(main())
