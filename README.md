# Adaptive On-Device vs Edge/Cloud Offloading for Mobile Image Classification

MCS4302 Mobile Computing group project.

A Flutter app classifies a photo with MobileNet in one of four modes:

| Mode | Where inference runs |
|---|---|
| On-device | TFLite on the phone/emulator |
| Edge | FastAPI server in Docker on the laptop / LAN |
| Cloud | The same FastAPI server on a cloud host |
| Auto | The app measures RTT and uplink bandwidth and picks the fastest location with the Lecture 10 time model: offload if `T_upload + T_server + RTT < T_local` |

Two models are compared: MobileNet V1 float32 (16.9 MB) and uint8 quantised (4.3 MB). The same `.tflite` files are used on the device and on the server.

## Repository structure

```
mobile_app/            Flutter app (on-device inference, edge/cloud client, Auto mode, benchmark mode)
backend/               FastAPI inference server + Dockerfile (used as both edge and cloud)
  app/                 server code
  models/              downloaded .tflite models (not committed)
  scripts/             download_models.py
experiments/
  scripts/             analysis scripts (pandas, matplotlib)
  data/                labelled test image set
  results/             CSV logs and charts
docs/                  problem statement, architecture, report material
```

## Quick start: backend (edge server)

```bash
python backend/scripts/download_models.py        # downloads models into backend/models/
docker build -t mc-offload-server backend
docker run -d --name mc-edge -p 8000:8000 mc-offload-server
curl http://localhost:8000/health
curl -F "file=@photo.jpg" "http://localhost:8000/classify?model=float"
```

From the Android emulator, the laptop is reachable at `http://10.0.2.2:8000`.

For the cloud server, deploy the same image and set `SERVER_ROLE=cloud`. Cloud hosts set `PORT` automatically.

### API

| Endpoint | Purpose |
|---|---|
| `GET /health` | role, loaded models, sizes |
| `GET /ping` | tiny response, used to measure RTT |
| `POST /bandwidth` | raw body upload, used to estimate uplink bandwidth |
| `POST /classify?model=float\|quant` | multipart `file` → label, confidence, top-5, `decode_ms`, `preprocess_ms`, `inference_ms`, `server_total_ms`, `bytes_received` |

### Backend structure and tests

The same application runs on the laptop and in the cloud. A classification request
passes through the following layers.

1. `backend/app/main.py` reads the environment and creates one service per worker.
2. `backend/app/routes.py` defines the FastAPI endpoints, validates the model query
   parameter and maps upload errors to HTTP responses.
3. `backend/app/service.py` checks the upload size, selects the requested model and
   returns the prediction and timings used by Flutter.
4. `backend/app/classifier.py` decodes the image, prepares the tensor, runs LiteRT
   and maps the five highest scores to labels.

The server timer starts when the service reads the parsed file. Network transfer
and multipart parsing happen before that timer starts. The 10 MiB limit applies
to the image read by the service. Empty or unreadable images return HTTP 400,
oversized images return 413 and prediction errors retain the original HTTP 400 response.

To run the backend tests from the repository root with Python 3.12, use a
virtual environment and the same downloaded models as the mobile demo.

```powershell
python backend/scripts/download_models.py
cd backend
python -m pip install -r requirements-test.txt
python -m unittest discover -s tests -v
```

## Running a benchmark (app → CSV)

Always measure with a **release** build. A debug build makes on-device decoding and preprocessing about 10× slower, which would bias every comparison.

```bash
cd mobile_app
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

1. **Test set.** Build the labelled set of 100 ImageNet images and push it to the phone:
   ```bash
   python experiments/scripts/build_testset.py
   adb push experiments/data/testset /sdcard/Android/data/lk.cmb.mcs4302.offload_classifier/files/
   ```
   The images come from [imagenet-sample-images](https://github.com/EliSchwartz/imagenet-sample-images), which has one real ImageNet image per class. The script takes every 10th class (100 classes across the whole label space) and checks each label by name against `labels.txt`. `manifest.csv` (`filename,class_index,label`) is committed; the images are not. Without a test set, the app uses its built-in sample image.
2. **Network condition.** Set it in the emulator under *Extended controls → Cellular → Network type / Signal strength*, and type the same label (`wifi`, `4g`, `3g`, `poor`) in the benchmark screen.
3. **Run.** Open the benchmark screen (speedometer icon), choose the modes, models, upload formats and repetitions, and press Run. Warm-up runs are not logged. For each image, the combinations run back to back in random order, so every location sees the same network conditions.
4. **Collect the CSV:**
   ```bash
   adb pull /sdcard/Android/data/lk.cmb.mcs4302.offload_classifier/files/results/. experiments/results/raw/
   ```

Each CSV row is one classification. The columns include the network label, the image, correctness (top-1/top-5), total, decode, preprocess, inference, server and network time, bytes uploaded, retry attempts, and for Auto mode the choice, the predicted time per location and the measured RTT and bandwidth.

### Scripted runs (all network profiles)

`run_experiments.ps1` automates steps 2–4. For each profile, it shapes the emulator network, starts the app with the benchmark settings as intent extras, waits until the app writes `results/LAST_DONE.txt`, and pulls the CSV into `experiments/results/raw/`.

```powershell
docker start mc-edge                      # edge server on the laptop, port 8000
powershell -ExecutionPolicy Bypass -File experiments/scripts/run_experiments.ps1
# options: -Profiles wifi,4g,hspa,3g,edge  -Reps 3  -MaxImages 0  -Modes device,edge,cloud,auto
#          -Models float,quant  -Formats original,compressed  -Warmup 2  -EdgeUrl http://<lan-ip>:8000
```

| Profile | Emulator speed / delay | Wi-Fi | Images |
|---|---|---|---|
| wifi | full / none | on | 100 |
| 4g | lte / none | off | 100 |
| hspa | hsdpa / umts | off | 50 |
| 3g | umts / umts | off | 20 |
| edge | edge / edge | off | 10 |

The emulator applies `network speed/delay` **only to the mobile-data link**, so the script turns emulator Wi-Fi off for the cellular profiles. The edge server is reached through the laptop's LAN IP, because `10.0.2.2` bypasses the shaping. At the end, the script restores full speed and Wi-Fi. The slow profiles take a long time, so start with `-Profiles wifi -MaxImages 5` to check the setup.

### Analysis

```bash
pip install pandas matplotlib
python experiments/scripts/analyze.py
```

The script reads every CSV in `experiments/results/raw/` and leaves out failed rows (they are listed in `tables/errors.csv`). It writes `experiments/results/tables/*.csv`, `figures/*.png` and `summary.md` for E1–E5. Trial runs are kept apart in `experiments/results/trial/`.

## Experiments

| ID | Question | Measures |
|---|---|---|
| E1 | Latency of device vs edge vs cloud under Wi-Fi / 4G / 3G / poor network | mean and p95 total latency |
| E2 | float32 vs quantised model | accuracy, model size, inference time |
| E3 | Network cost of offloading | bytes uploaded, raw vs compressed (JPEG quality / resize) |
| E4 | Break-even bandwidth | measured vs predicted by the time model |
| E5 | Auto mode | % of decisions that match the best measured option |

## Team

| Student | Responsibility |
|---|---|
| Student 1 | Flutter app, on-device TFLite, Auto mode |
| Student 2 | FastAPI backend, Docker/cloud deploy, experiment scripts and analysis |
