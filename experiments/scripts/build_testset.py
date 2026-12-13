"""Build the labelled test set used by the benchmark (experiments E1-E5).

Source: https://github.com/EliSchwartz/imagenet-sample-images
  one real ImageNet image per class, 1000 files named <wnid>_<class_name>.JPEG.
  Sorted by WordNet id they follow the standard ImageNet class order, which is
  the order of backend/models/labels.txt (after line 0 = "background").

We take every k-th class (default: 100 classes spread over the whole label
space: animals, objects, food, scenes) and write:
  experiments/data/testset/<NNN>_<name>.jpg
  experiments/data/testset/manifest.csv     filename,class_index,label

Every image's label is checked against labels.txt by name before it is accepted.

Usage:
  python experiments/scripts/build_testset.py            # 100 images
  python experiments/scripts/build_testset.py --count 50
Then push to the emulator:
  adb push experiments/data/testset /sdcard/Android/data/lk.cmb.mcs4302.offload_classifier/files/
"""
import argparse
import csv
import json
import re
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LABELS = ROOT / "backend" / "models" / "labels.txt"
OUT = ROOT / "experiments" / "data" / "testset"
REPO = "EliSchwartz/imagenet-sample-images"
TREE_URL = f"https://api.github.com/repos/{REPO}/git/trees/master"
RAW_URL = f"https://raw.githubusercontent.com/{REPO}/master/"


def norm(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", s.lower())


def load_labels() -> list[str]:
    lines = LABELS.read_text(encoding="utf-8").splitlines()
    return [l.split(":", 1)[1] if ":" in l else l for l in lines]


def matches(file_name_part: str, label: str) -> bool:
    """Filename 'great_white_shark' vs label 'great white shark, white shark, ...'."""
    f = norm(file_name_part)
    return any(norm(alias) == f or norm(alias).startswith(f) or f.startswith(norm(alias))
               for alias in label.split(",")) or f in norm(label)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--count", type=int, default=100)
    args = ap.parse_args()

    labels = load_labels()
    assert len(labels) == 1001, f"expected 1001 labels, got {len(labels)}"

    tree = json.load(urllib.request.urlopen(TREE_URL))
    files = sorted(x["path"] for x in tree["tree"] if x["path"].lower().endswith((".jpeg", ".jpg")))
    assert len(files) == 1000, f"expected 1000 images, got {len(files)}"

    step = 1000 // args.count
    OUT.mkdir(parents=True, exist_ok=True)
    rows, mismatches, jobs = [], [], []

    for pos in range(0, 1000, step)[: args.count]:
        fname = files[pos]
        class_index = pos + 1  # +1: labels.txt line 0 is "background"
        name_part = fname.split("_", 1)[1].rsplit(".", 1)[0]
        label = labels[class_index]
        if not matches(name_part, label):
            mismatches.append((fname, class_index, label))
            continue
        out_name = f"{class_index:04d}_{norm(name_part)[:30]}.jpg"
        rows.append((out_name, class_index, label.split(",")[0]))
        jobs.append((RAW_URL + fname, OUT / out_name))

    def fetch(job) -> str:
        url, dest = job
        if dest.exists():
            return f"have {dest.name}"
        for attempt in range(1, 4):
            try:
                with urllib.request.urlopen(url, timeout=60) as r:
                    data = r.read()
                tmp = dest.with_suffix(".part")
                tmp.write_bytes(data)
                tmp.replace(dest)  # only complete files get the final name
                return f"got  {dest.name} ({len(data) / 1024:.0f} KB)"
            except Exception as e:  # network hiccup: retry
                err = e
        raise RuntimeError(f"failed {url}: {err}")

    with ThreadPoolExecutor(max_workers=8) as pool:
        for i, msg in enumerate(pool.map(fetch, jobs), 1):
            print(f"[{i:3d}/{len(jobs)}] {msg}", flush=True)

    with open(OUT / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["filename", "class_index", "label"])
        w.writerows(rows)

    sizes = [(OUT / r[0]).stat().st_size for r in rows]
    print(f"\n{len(rows)} images written to {OUT.relative_to(ROOT)}")
    print(f"size: min {min(sizes)/1024:.0f} KB, mean {sum(sizes)/len(sizes)/1024:.0f} KB, "
          f"max {max(sizes)/1024:.0f} KB")
    if mismatches:
        print("\nSKIPPED (filename does not match label, check manually):")
        for m in mismatches:
            print("  ", m)


if __name__ == "__main__":
    main()
