"""Download the pretrained MobileNet V1 TFLite models (float32 and uint8 quantised) and labels.

The same files are used on the server (backend/models/) and copied into the Flutter app
(mobile_app/assets/models/) so that on-device and server results are directly comparable.

Usage:  python backend/scripts/download_models.py
        python scripts/download_models.py --out /srv/models     (inside the Docker build)
"""
import argparse
import shutil
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BACKEND_MODELS = ROOT / "backend" / "models"
APP_MODELS = ROOT / "mobile_app" / "assets" / "models"

BASE = "https://storage.googleapis.com/download.tensorflow.org/models"
ARCHIVES = {
    "mobilenet_v1_1.0_224.tgz": (f"{BASE}/mobilenet_v1_2018_08_02/mobilenet_v1_1.0_224.tgz",
                                 "mobilenet_v1_1.0_224.tflite", "mobilenet_float.tflite"),
    "mobilenet_v1_1.0_224_quant.tgz": (f"{BASE}/mobilenet_v1_2018_08_02/mobilenet_v1_1.0_224_quant.tgz",
                                       "mobilenet_v1_1.0_224_quant.tflite", "mobilenet_quant.tflite"),
}
LABELS_URL = f"{BASE}/mobilenet_v1_1.0_224_frozen.tgz"  # contains labels.txt (1001 classes)


def download(url: str, dest: Path) -> None:
    if dest.exists():
        print(f"  already have {dest.name}")
        return
    print(f"  downloading {url}")
    with urllib.request.urlopen(url) as r, open(dest, "wb") as f:
        shutil.copyfileobj(r, f)


def extract_member(archive: Path, member_suffix: str, out: Path) -> None:
    with tarfile.open(archive) as tar:
        for m in tar.getmembers():
            if m.isfile() and m.name.endswith(member_suffix):
                src = tar.extractfile(m)
                with open(out, "wb") as f:
                    shutil.copyfileobj(src, f)
                return
    raise FileNotFoundError(f"{member_suffix} not found in {archive.name}")


def main() -> None:
    global BACKEND_MODELS
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", help="output folder (used inside Docker); skips copying to the app")
    args = ap.parse_args()
    if args.out:
        BACKEND_MODELS = Path(args.out)

    BACKEND_MODELS.mkdir(parents=True, exist_ok=True)
    tmp = BACKEND_MODELS / "_downloads"
    tmp.mkdir(exist_ok=True)

    for archive_name, (url, member, out_name) in ARCHIVES.items():
        if (BACKEND_MODELS / out_name).exists():
            print(f"  already have {out_name}")
            continue
        archive = tmp / archive_name
        download(url, archive)
        extract_member(archive, member, BACKEND_MODELS / out_name)
        print(f"  -> {out_name}")

    if (BACKEND_MODELS / "labels.txt").exists():
        print("  already have labels.txt")
    else:
        labels_archive = tmp / "labels.tgz"
        download(LABELS_URL, labels_archive)
        extract_member(labels_archive, "labels.txt", BACKEND_MODELS / "labels.txt")
        print("  -> labels.txt")

    shutil.rmtree(tmp)

    # Copy into the Flutter app assets if the app folder exists
    if not args.out and (ROOT / "mobile_app").exists():
        APP_MODELS.mkdir(parents=True, exist_ok=True)
        for name in ("mobilenet_float.tflite", "mobilenet_quant.tflite", "labels.txt"):
            shutil.copy2(BACKEND_MODELS / name, APP_MODELS / name)
        print(f"  copied models to {APP_MODELS.relative_to(ROOT)}")

    for p in sorted(BACKEND_MODELS.iterdir()):
        print(f"{p.name:28s} {p.stat().st_size / 1e6:6.2f} MB")


if __name__ == "__main__":
    main()
