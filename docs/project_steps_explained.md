# How the project was built: step by step

This guide walks through the whole project, from reading the brief (step 1) to the final write-up (step 15). For each step it says what was done, which files came out of it, **why** it was done that way, and the numbers or problems that came up. Use it to prepare for the individual Q&A: each of you must be able to explain every step, not only your own half.

| Step | Topic | Main files | Commit |
|---|---|---|---|
| 1 | Plan, brief, repo structure | `CLAUDE.md`, `.gitignore`, folders | 579290f |
| 2 | Pretrained models | `backend/scripts/download_models.py` | 579290f |
| 3 | Inference server (FastAPI + LiteRT) | `backend/app/` | 579290f |
| 4 | Docker image = edge server | `backend/Dockerfile` | 579290f |
| 5 | Flutter app + on-device inference | `mobile_app/lib/services/local_classifier.dart` | 2e586ad |
| 6 | Offloading, network probe, Auto mode | `remote_classifier.dart`, `network_probe.dart`, `auto_decider.dart` | 2e586ad |
| 7 | App UI, tests, run on emulator | `home_screen.dart`, `settings_sheet.dart`, `test/` | 2e586ad |
| 8 | Benchmark mode (CSV logging) | `benchmark_runner.dart`, `benchmark_screen.dart` | ab4da39 |
| 9 | Labelled 100-image test set | `experiments/scripts/build_testset.py` | c7077ea |
| 10 | Cloud deployment (Render) | `render.yaml` | f2afed2, f6c80ef |
| 11 | Experiment runner + analysis scripts | `run_experiments.ps1`, `analyze.py` | 660ecbf, 518311d |
| 12 | Full experiment run (11,760 runs) | `experiments/results/` | a41574d |
| 13 | Architecture diagram | `docs/diagrams/architecture.py` | 50c0b00 |
| 14 | Report (Markdown + Word) | `docs/report.md`, `docs/report.docx` | 50c0b00 |
| 15 | Slides, demo clips, video script, project info | slides artifact, `docs/demo_clips/`, `project_info.txt` | 50c0b00 |

---

## Step 1: Plan the project and set up the repository

**What we did**
- Read the assignment brief (PDF) and checked the plan in `CLAUDE.md` against it.
- Fixed the folder layout to match section 7 of the brief: `mobile_app/`, `backend/`, `experiments/{scripts,data,results}/`, `docs/`, `README.md`.
- Wrote down the requirements that are easy to miss: submit the repo link at the start, both members commit regularly, the 13 report sections, the final tag `v1.0-final`.
- Added `.gitignore` so large or generated files stay out of Git: the `.tflite` models, Flutter build folders, test images, `.env` secrets.

**Why:** most of the marks are for experiment design and analysis, not the app itself. So the plan was fixed first: four modes (device / edge / cloud / Auto), two models (float32 / uint8) and five experiments (E1–E5), each with measures chosen up front.

---

## Step 2: Get the pretrained models

**What we did:** wrote `backend/scripts/download_models.py`. It downloads **MobileNet V1 1.0 224** from Google's hosted TFLite models in two versions:

| File | Size | Type |
|---|---|---|
| `mobilenet_float.tflite` | 16.9 MB | float32 |
| `mobilenet_quant.tflite` | 4.3 MB | uint8 post-training quantised |
| `labels.txt` | – | 1001 classes (index 0 = background) |

The script copies the **same files** into both the backend and the Flutter app (`mobile_app/assets/models/`).

**Why:** we do not train anything. That is out of scope and not what the module is about. Using identical model files on the phone and on the servers means that **only the location changes** between modes, so the latency comparison is fair. MobileNet was designed for mobile, and it has an official quantised version, which gives us experiment E2 for free.

---

## Step 3: Build the inference server (FastAPI + LiteRT)

**What we did:** wrote `backend/app/`:
- `classifier.py` loads a `.tflite` model with **LiteRT** (the new name for TensorFlow Lite). It resizes the image to 224×224, normalises it (float32 → [-1, 1]; uint8 → raw 0–255), runs inference and returns the top-5 with class indices.
- The API is split into three layers (refactored on 21 Dec):
  - `main.py` builds the app and loads both models once;
  - `routes.py` holds the HTTP endpoints and maps errors to 400/413/422;
  - `service.py` (`ClassificationService`) validates the upload, runs the model and returns the result and timings.

  The endpoints are:

| Endpoint | Purpose |
|---|---|
| `GET /health` | Liveness check (used by Render and the app's *Test* button) |
| `GET /ping` | Empty response, used to measure **RTT** |
| `POST /bandwidth` | Receives a blob and discards it, used to measure **upload bandwidth** |
| `POST /classify?model=float\|quant` | Classifies an uploaded image and returns the label, top-5 and **server timings** (decode, inference, total) |

**Problems and fixes**
- An older LiteRT version crashed on load. We pinned **LiteRT 2.4.1** in `requirements.txt`.
- `labels.txt` contains entries like `653:military uniform`. The server strips the number.

**Automated tests:** `backend/tests/test_api.py` has 5 tests covering health and probes, float32 and uint8 responses, bad requests, the size limit and the error handling. Run them with `cd backend; pip install -r requirements-test.txt; python -m unittest discover -s tests -v`.

**Test:** the standard Grace Hopper photo gives *military uniform*: float32 0.890 (4–6 ms inference), quant 0.898 (2.6–3.6 ms).

**Why the server reports its own timings:** the app can then split the total time into **network time = total − server time**. That split is what lets us check the Lecture 10 time model later.

---

## Step 4: Package the server in Docker (this is the edge server)

**What we did:** wrote `backend/Dockerfile` (`python:3.11-slim`, installs the requirements, downloads the models at build time, runs `uvicorn` on `$PORT`). Built and ran it on the laptop:

```
docker build -t mc-offload-server backend
docker run -d --name mc-edge -p 8000:8000 mc-offload-server
```

**Why:** the edge server is "a server one hop away on the LAN", in other words a cloudlet (Lecture 10). Docker gives **one identical image** that we later deploy unchanged to the cloud (step 10). The only difference between edge and cloud is then the **network distance**, which is exactly the variable we want to study.

---

## Step 5: Flutter app and on-device inference

**What we did**
- Created the Flutter project in `mobile_app/` with these packages: `tflite_flutter`, `image`, `image_picker`, `dio`, `path_provider`.
- Android setup: internet permission, plain `http://` allowed for the LAN edge server, and the minimum SDK that tflite_flutter needs.
- `local_classifier.dart` runs TFLite **in a background isolate**. It decodes the image, resizes it to 224×224, runs the model and returns the top-5 plus timings (preprocess, inference).

**Why an isolate:** inference takes tens to hundreds of milliseconds. On the main (UI) thread it would freeze the screen and drop frames. Lecture 5 covers the main thread and isolates.

---

## Step 6: Offloading, network probing and Auto mode

**What we did**
- `remote_classifier.dart` uploads the image to the edge or cloud with **Dio** (multipart POST). It supports **retry with exponential backoff** (Lecture 4), and it records the bytes uploaded and the network time.
- **Upload format option:** *Original* (the photo as is) or *224px JPEG* (resized and compressed on the phone before upload). This option is experiment E3.
- `network_probe.dart` measures the network: **5 pings → median RTT**, plus a **64 KB upload to `/bandwidth` → upload bandwidth B**. The result is cached for 30 s so that Auto doesn't probe before every photo.
- `auto_decider.dart` implements the **Lecture 10 time model**:

  ```
  T_offload = D / B + T_server + RTT      (D = bytes to upload)
  offload if T_offload < T_local
  ```

  T_local and T_server are learned from past runs with an **EWMA (α = 0.3)**, so the estimates follow changes without jumping around.
- `classification_engine.dart` runs the chosen mode and records every timing in a `result.dart` object.

**Why this design:** Auto is the "adaptive" part of the title. Network-aware selection also makes it context-aware. Using the lecture's formula means we can **measure how good the formula is** (E4, E5), not just use it.

---

## Step 7: User interface, tests, and running on the emulator

**What we did**
- `image_service.dart` loads the sample or picks a photo from the gallery or camera. `widgets/classification_result_card.dart` draws the result card. Both were split out of the home screen on 21 Dec.
- `home_screen.dart`: choose an image (sample, gallery or camera), choose where to run (On-device / Edge / Cloud / Auto), the model and the upload format, then Classify. The result card shows the label, confidence, total time, inference time, preprocessing, server time, network time, bytes uploaded, the probe time and Auto's predicted times.
- `settings_sheet.dart`: the edge and cloud URLs, with a *Test* button that shows RTT and upload speed.
- `test/auto_decider_test.dart`: unit tests for the decision formula (all pass; `flutter analyze` is clean).
- Ran the app on the Android emulator. On-device, Edge and Auto worked end to end. Cloud waited for step 10.

**Important emulator detail:** the emulator reaches the laptop as `10.0.2.2`, but that path **bypasses the emulator's network shaping**. For shaped experiments, the edge must be reached through the laptop's **LAN IP** (`http://192.168.1.4:8000`).

---

## Step 8: Benchmark mode (CSV logging)

**What we did**
- `benchmark_runner.dart`:
  - loads the test set from a folder on the phone (pushed with `adb push`), with a `manifest.csv` listing each image's correct class;
  - does **warm-up runs that are not logged**, so cold starts don't distort the means;
  - **interleaves** the runs: for each image, every mode/model/format combination runs back to back in random order, so all modes face the same network conditions;
  - writes **one CSV row per classification (35 columns)**: mode, model, format, network label, every timing, bytes, correctness, Auto's decision and its predictions, and any error;
  - logs failures as error rows and carries on.
- `benchmark_screen.dart`: the UI for choosing combinations, repetitions and the network label, with live progress and a mean / p95 / accuracy table.
- The top-5 now keeps class indices, so top-1 and top-5 correctness can be checked against the manifest.

**Lesson learned:** a debug build is about **10× slower** than a release build. All benchmarks use the **release** APK.

**Why:** the brief rewards **measurement**. One CSV format feeds every experiment (E1–E5), and interleaving plus warm-up are what make the comparison fair.

---

## Step 9: Labelled test set (100 images)

**What we did:** wrote `experiments/scripts/build_testset.py`. It downloads 100 real ImageNet photos (**every 10th class** of the 1000, so animals, objects, food and scenes are all covered). It matches each photo to its class index in `labels.txt` and checks the names, downloads 8 at a time with retries, and writes `experiments/data/testset/manifest.csv`. Images are 2–429 KB, 101 KB on average. The images themselves are git-ignored, since the script can rebuild them.

**First accuracy check (edge):** float32 82/100, uint8 80/100.

**Why:** accuracy (E2) needs ground-truth labels. A fixed set means every mode classifies exactly the same images.

---

## Step 10: Deploy the cloud server (Render)

**What we did**
- `render.yaml` (a Render blueprint) deploys the **same Dockerfile** as a free web service in the **Singapore** region (the closest to Sri Lanka), with health check `/health` and auto-deploy off.
- The cloud URL `https://mc-offload-cloud.onrender.com` became the app's default cloud URL.
- Measured: **cloud RTT about 77 ms**. The free tier **sleeps after 15 min idle**, and the first request after that takes about 27 s (cold start).

**Findings for the report**
- The free-tier cold start: warm-up runs in benchmark mode wake the server before logging starts.
- **Connection reuse:** back-to-back cloud requests took about 204 ms, but about 1 s after a few seconds idle, because the emulator's NAT closes the keep-alive connection and a new DNS + TCP + TLS handshake is needed.

**Why:** "cloud" must be genuinely far away (a real internet round trip with TLS) to contrast with the one-hop edge.

---

## Step 11: Experiment runner and analysis scripts

**What we did**
- `experiments/scripts/run_experiments.ps1` automates the whole benchmark over five network profiles. It sets the emulator network with `adb emu network speed/delay`, starts the benchmark through intent extras, waits, and pulls the CSV:

  | Profile | Emulator speed | Delay | Wi-Fi | Images |
  |---|---|---|---|---|
  | wifi | full | none | on | 100 |
  | 4g | lte | none | off | 100 |
  | hspa | hsdpa | umts | off | 50 |
  | 3g | umts | umts | off | 20 |
  | edge | edge | edge | off | 10 |

  Cellular profiles **switch the emulator's Wi-Fi off**, because shaping applies only to the mobile-data path. Slow profiles use fewer images so a run finishes in reasonable time.
- `experiments/scripts/analyze.py` (pandas + matplotlib) reads all CSVs and produces tables, figures and `summary.md` for E1–E5. It reports mean, p95 and 95% confidence intervals, accuracy, bytes, break-even bandwidth and Auto's decision accuracy.
- **Probe fix:** the bandwidth probe now uses a 64 KB blob, and the server time is not subtracted.

**Why scripts:** experiments must be **repeatable**. Anyone can re-run `run_experiments.ps1` and `analyze.py` and get the same tables.

---

## Step 12: Run the full experiment

**What we did:** ran all five profiles on 16 Dec 2026, from 21:04 to 22:44 (1 h 40 min):

- 14 combinations per image: device ×2 models, edge ×2 models ×2 formats, cloud ×2×2, auto ×2×2;
- 3 repetitions per image;
- **11,760 classifications** in total (wifi 4200, 4g 4200, hspa 2100, 3g 840, edge 420);
- 2 errors (3G → cloud "connection reset by peer"), excluded and listed in `tables/errors.csv`.

Then we ran `analyze.py` and checked every figure visually. We improved several figures: the E1 breakdown faceted per network, a log scale for E3, staggered E4 labels, value labels on the bars.

**Main results**

| Experiment | Result |
|---|---|
| **E1 Latency** | Edge was fastest on Wi-Fi/4G (about 2× faster than the device). On 3G/EDGE the device was about **100× faster** (65–69 ms vs 5.7–7.9 s): the upload took almost all of the time. **The cloud was never the fastest.** |
| **E2 Models** | uint8 was **3.9× smaller** with the same accuracy (top-1 about 82%, 95% the same top-1 as float32), but **slower on the emulator**: x86 has no fast int8 path (572 ms vs 54 ms). |
| **E3 Network cost** | 224px JPEG cut uploaded bytes by **82%** (101 → 18.5 KB) and 3G offload latency by 74–83%. It cost 4.2 points of top-1 for float32. |
| **E4 Break-even** | The edge float32 break-even was **B\* ≈ 10–13 Mbps**. The time model was **always optimistic, by 10–38%**. |
| **E5 Auto** | Auto picked the fastest location in **89–99%** of runs. On slow links, though, the **probe cost 1.7–3.1 s**, more than the decision saved. |

**Emulator caveats (for the limitations section):** the hspa shaping had no effect (it measured about 64 Mbps, like 4g); 3g and edge were both about 0.2 Mbps; the delay settings barely changed RTT; 4G was faster than Wi-Fi (the emulator's Wi-Fi path adds overhead); and the edge server shares the laptop's CPU with the emulator.

---

## Step 13: Architecture diagram

**What we did:** wrote `docs/diagrams/architecture.py` (matplotlib), which draws `docs/figures/architecture.png` and `.svg`. It shows the Flutter app (UI, Auto decider, network probe, local TFLite in an isolate, benchmark/CSV), the edge server on the LAN and the cloud server on Render (the same Docker image), and the analysis pipeline. The arrows are labelled "image + probes ↑" and "JSON ↓ label, top-5, server timings".

**Why generated by code:** it can be regenerated if the design changes, and it is version-controlled like everything else.

---

## Step 14: Report

**What we did:** wrote `docs/report.md` (about 5,500 words) with all 13 sections the brief asks for, plus an abstract, references (the lecture notes, Kumar & Lu 2010, Satyanarayanan 2009, MAUI 2010, MobileNets 2017, Jacob et al. 2018, the LiteRT and emulator documentation) and a reproduction appendix. Every number was cross-checked against the result tables. It also includes an **energy estimate** using the Kumar & Lu power values, because we couldn't measure energy on an emulator.

Converted it to **`docs/report.docx`** (20 A4 pages) with a cover page, table of contents, shaded table headers, embedded figures and page numbers. The contents table was updated through Word.

---

## Step 15: Slides, demo video material, project info

**What we did**
- **Slides:** a 20-slide deck (claude.ai) covering the problem, objectives, concepts, architecture, stack, Auto mode, demo, setup, measures, E1–E5, limitations, conclusions, future work and questions. Every slide has **speaker notes with the presenter split**: Student 1 covers app, Auto, E2, E4, E5; Student 2 covers backend, setup, E1, E3.
- **Demo clips:** 8 silent screen recordings from the emulator in `docs/demo_clips/`. They cover server settings; device, edge and cloud; edge with JPEG; Auto on Wi-Fi (chose edge); device uint8; and Auto on 3G (chose device).
- **Video script:** `docs/demo_video_script.md` is a 6-minute shot list with narration lines for both of you.
- **`project_info.txt`:** title, names, IDs, repo link and the video link (to fill in).

**Demo video (unlisted):** https://youtu.be/3yQhwETrs-U

---

## Questions you are likely to be asked

- **Why is the cloud never fastest?** Its RTT plus server time (110–128 ms) was already longer than on-device inference (about 54 ms for float32), before any upload time.
- **Why is uint8 slower on the device?** The emulator runs on an x86 CPU without fast int8 kernels. On a real ARM phone, int8 is usually faster. On the edge server (also x86, but with optimised kernels) uint8 *was* faster.
- **Why do device and server confidences differ for the same photo?** They resize differently (the Dart `image` package vs Pillow), so the 224×224 input differs slightly.
- **Why is the time model optimistic?** It ignores connection setup, TCP slow start, the HTTP/multipart overhead and server queueing, and the probe's 64 KB upload overestimates the bandwidth a larger upload gets.
- **What would you change?** Use a real phone (energy measurement, real int8 speed); probe passively from previous uploads instead of active probes; compress adaptively only on slow links; use TLS and authentication on the edge server.
