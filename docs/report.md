# Adaptive On-Device vs Edge/Cloud Offloading for Mobile Image Classification

**MCS4302 Mobile Computing: Group Project Report**

| | |
|---|---|
| Group members | W.T.D Winisinghe (24441181), E.R.S Niroshana (24440728) |
| Repository | https://github.com/ThusithaDeepal/MobileComputing26_24441181_24440728 (tag `v1.0-final`) |
| Demo video | https://youtu.be/3yQhwETrs-U |

---

## Abstract

A mobile app can run a neural network on the phone or send the input to a server. The server can be at the network edge or in the cloud. Which option is faster depends on the network, and the network changes all the time. We built a Flutter app that classifies photos with MobileNet V1 in four modes: on the device, on an edge server, on a cloud server, and an **Auto** mode that measures the network and picks a location with the Lecture 10 offloading time model. The edge and cloud servers run the same FastAPI/LiteRT Docker image and the same `.tflite` models as the phone, so the comparison is fair. We ran 11,760 classifications on an Android emulator under five network profiles. On Wi-Fi and fast cellular links the edge server was fastest, about 2× faster than the device (43 ms vs 81 ms on 4G). On 3G/EDGE links the device was about 100× faster than any offloading (65–69 ms vs 5.7–7.9 s), because the upload took almost all of the time. The cloud was never the fastest choice: its round trip plus server time was already longer than local inference. The uint8 model was 4× smaller than float32 with the same accuracy (top-1 about 82%). Compressing uploads to 224 px JPEG reduced bytes by 82% and offload latency on 3G by 74–83%. Auto mode chose the fastest location in 89–99% of runs. On slow links, however, re-probing the network cost more time than the decision saved. The time model was always optimistic, by 10–38%.

---

## 1. Problem and motivation

Mobile apps increasingly run deep-learning models, for example to recognise objects in a photo. A phone can execute a model in two ways:

1. **On the device.** There is no network dependency, the image never leaves the phone, and the response time is predictable. But the phone has a limited CPU, memory and battery, so large models can be slow.
2. **Offloaded to a server.** The server can be an **edge** server (a nearby cloudlet or LAN machine) or a **cloud** data centre. The server computes faster, but the phone must first upload the input. The total time then depends on the **uplink bandwidth** and **round-trip time (RTT)**, and on a mobile network both change from minute to minute.

Neither option is always best. On fast Wi-Fi close to an edge server, offloading can beat local inference. On a 3G or weak connection, uploading one photo can take seconds, much longer than computing it locally. The cloud adds a long RTT, but it is reachable from anywhere. A phone cannot know which option is fastest without measuring.

**Research question:** *When is it faster to classify an image on the phone, on an edge server or in the cloud? And can the phone choose correctly at run time by measuring the network?*

This is a central trade-off in mobile cloud and edge computing (Lecture 10). It is also a practical one: camera, AR and accessibility apps face it every day.

## 2. Objectives

1. Build a Flutter app that classifies an image with MobileNet **on the device**, on an **edge** server or on a **cloud** server. The app reports the label, confidence, total latency, inference time and bytes uploaded.
2. Build one FastAPI inference service in Docker and deploy it twice: as the **edge** server (on the LAN) and as the **cloud** server (Render, Singapore).
3. Implement an **Auto mode** that measures RTT and uplink bandwidth and picks the execution location with the Lecture 10 time model: offload if `T_upload + T_server + RTT < T_local`.
4. Compare the three locations experimentally under different emulated networks, using **latency (mean, p95)** and **bytes transferred**.
5. Compare a **float32** and a **uint8-quantised** MobileNet in **accuracy, model size and inference time**, on the device and on the servers.
6. Find the **break-even bandwidth** experimentally and compare it with the time model's prediction.
7. Measure how often Auto mode chooses the location that was actually fastest.

## 3. Relevant mobile computing concepts

| Concept (lecture) | How it is used in the project |
|---|---|
| Resource constraints of mobile devices (W1) | They motivate offloading. We measure local inference time and model size directly. |
| Mobile client-server, REST, asynchronous I/O (W4) | The app calls a REST API (`POST /classify`, multipart image upload, JSON response) with Dio, asynchronously. |
| Timeouts, retry and exponential backoff (W4) | Requests use connect/send/receive timeouts. Connection errors and HTTP 5xx are retried (up to 3 attempts) with 250 ms × 2ⁿ backoff. |
| Tail latency, p95 (W4) | Every latency result is reported as mean **and** p95. Mobile networks have heavy tails: on 3G the p95 is 3× the mean. |
| Main thread vs background isolates (W5) | On-device decoding, preprocessing and inference run in a background Dart `Isolate`, so the UI thread never blocks. Image compression also runs in an isolate. |
| Radio energy and tail energy (W5) | These are used to interpret the energy estimate in §10.5: long uploads keep the radio in its high-power state. |
| Secure API basics (W9) | The cloud endpoint uses HTTPS. The LAN edge endpoint uses plain HTTP; see Limitations. |
| Computation offloading, the time model and break-even bandwidth (W10) | These are the core of Auto mode and of experiment E4. |
| Uplink bottleneck (W10) | E1 and E3 show that the upload dominates the offload time on slow links. |
| Cloudlet/edge vs cloud (W10) | Two deployments of the same server: one LAN hop (~8 ms RTT) vs a remote region (~68–80 ms RTT). |
| On-device AI / TinyML, quantisation | E2 compares float32 and uint8 post-training-quantised MobileNet V1 on the device and on servers. |
| Context-aware computing | Auto mode adapts to the current network context, measured at run time. |

**The time model (Lecture 10).** For an input of *D* bits, uplink bandwidth *B*, round-trip time *RTT* and server compute time *T_server*:

```
T_offload = D / B + T_server + RTT
offload  ⇔  T_offload < T_local
break-even bandwidth:  B* = D / (T_local − T_server − RTT)      (only if T_local > T_server + RTT)
```

If `T_server + RTT ≥ T_local`, offloading can never win, however high the bandwidth. Experiment E4 shows this for the cloud with the float32 model.

## 4. System architecture and design

![System architecture](figures/architecture.png)

*Figure 1. System architecture. The colours match the result figures: device blue, edge orange, cloud green, Auto yellow.*

The system has four parts:

- **Mobile app (Flutter).** `ClassificationEngine` takes an image, a mode (Device / Edge / Cloud / Auto), a model (float32 / uint8) and an upload format (original / 224 px JPEG). It sends the work to `LocalClassifier` (TFLite in a background isolate) or to `RemoteClassifier` (HTTP to a server). In Auto mode it first asks `NetworkProbe` for RTT and bandwidth estimates for each server, and `AutoDecider` applies the time model. `BenchmarkRunner` runs the labelled test set and writes one CSV row per classification.
- **Edge server.** A FastAPI + LiteRT service in Docker on the laptop, reached over the LAN (HTTP, port 8000, 4 inference threads).
- **Cloud server.** The **same Docker image**, deployed to Render's free tier in Singapore, the closest region (HTTPS, 1 thread, shared vCPU).
- **Experiment pipeline.** A PowerShell script shapes the emulator network and launches each benchmark through `adb`. A Python script turns the CSVs into tables and figures.

**Design decisions:**

1. **One server image, two deployments.** Edge and cloud differ only in location and hardware, not in code. Latency differences therefore come from the network and the hosting, not from the implementation.
2. **The same `.tflite` files everywhere.** The phone and both servers load the identical MobileNet files, so accuracy comparisons are fair.
3. **Everything timed separately.** Every result records client preparation, decode, preprocess, inference, server total, request and network time (`network = request − server_total`). This lets us separate compute cost from network cost (Figure 3) and feeds the time model.
4. **Measurement-driven Auto mode.** `T_local` and `T_server` are learned from earlier runs with an exponential moving average (EWMA, α = 0.3). *B* and RTT come from an active probe that is cached for 30 s.

**Auto mode algorithm:**

```
on classify(image, model, format):
    payload ← image or 224px JPEG(image)
    for each server s in {edge, cloud}:
        if estimate(s) older than 30 s: estimate(s) ← probe(s)     # 5×/ping → median RTT, 64 KB → Mbps
    pred[device] ← EWMA_local[model]
    pred[s]      ← 8·|payload| / Mbps(s) + EWMA_server[s, model] + RTT(s)
    run at argmin(pred); update the EWMA with the observed time
```

A server that cannot be reached gets no estimate, so Auto falls back to the device.

## 5. Technology stack and justification

| Layer | Choice | Why |
|---|---|---|
| Mobile app | **Flutter / Dart** | One codebase for Android and iOS. Isolates give true background threads for inference. The team already knew it. |
| On-device ML | **tflite_flutter 0.12** (TensorFlow Lite) | The standard runtime for mobile inference. It runs the same `.tflite` file as the server. |
| HTTP client | **Dio 5** | Multipart upload, per-request timeouts and detailed error types, which the retry logic needs. |
| Model | **MobileNet V1 1.0 224**, float32 and uint8 PTQ (TF hosted models) | Designed for mobile. Pretrained on ImageNet, so no training is needed. Both variants come from the same source. |
| Server | **FastAPI + Uvicorn** (Python 3.11) | Async and lightweight, with automatic request validation. Easy to measure server-side timings. |
| Server ML runtime | **LiteRT (ai-edge-litert 2.4.1)** | The successor to the TFLite interpreter. It loads the same files as the phone without pulling in full TensorFlow (smaller image). |
| Packaging | **Docker** | One image for edge and cloud. Reproducible. |
| Cloud | **Render free tier (Singapore)** | Builds the Dockerfile straight from GitHub, gives free HTTPS, and Singapore is the closest region to Sri Lanka. |
| Experiments | **Android Emulator** + `adb emu network speed/delay` | Network conditions can be reproduced. The brief allows emulation, and its limits are discussed in §11. |
| Analysis | **Python, pandas, matplotlib** | Scripted, so every figure can be regenerated from the raw CSVs. |

## 6. Implementation

Repository layout: `mobile_app/` (Flutter), `backend/` (FastAPI and Docker), `experiments/{scripts,data,results}/`, `docs/`.

### 6.1 Mobile app (`mobile_app/lib/`)

- **`services/local_classifier.dart`**: loads the interpreter once and runs each inference in `Isolate.run` (the interpreter is passed by address). The pipeline is decode → apply the EXIF orientation → resize to 224×224 → normalise (float: `(x − 127.5)/127.5`; uint8: raw) → invoke → top-5. Decode, preprocess and inference are timed separately.
- **`services/remote_classifier.dart`**: builds the multipart body **before** starting the timer, so the measured request time is network plus server only. It sends the body with an explicit `Content-Length`. Retries use exponential backoff. One shared `Dio` instance keeps HTTP keep-alive connections open; we found that a new HTTPS connection through the emulator after idle costs about 1 s (§10.6).
- **`services/network_probe.dart`**: one warm-up ping, then 5 × `GET /ping` (median RTT), then a 64 KB `POST /bandwidth`. Uplink speed = `bits / (elapsed − RTT)`.
- **`services/auto_decider.dart`**: the time model and the EWMA estimates; it is unit-tested (`test/auto_decider_test.dart`).
- **`services/image_utils.dart`**: optional compression to 224×224 JPEG (quality 85) in an isolate, so the server receives exactly the model's input size.
- **`services/image_service.dart`**: loads the built-in sample or picks a photo from the gallery or camera. It keeps the original bytes, so upload compression stays a separate choice.
- **`screens/home_screen.dart`** + **`widgets/classification_result_card.dart`**: the main screen (mode, model and upload-format selectors) and the result card (label, confidence, every timing, bytes uploaded, probe time and Auto's predicted times).
- **`services/benchmark_runner.dart`**: loads `manifest.csv` and the test images from app storage. It runs every (mode × model × format) combination for each image in a **shuffled order**, so all locations see the same network conditions. It discards warm-up runs and writes the CSV (35 columns, including correctness, all timings, bytes and Auto's predictions). It can be started from `adb` through intent extras (`MainActivity.kt` → `MethodChannel`), which lets the whole experiment run without anyone touching the emulator.

### 6.2 Backend (`backend/`)

The backend has three layers: HTTP routes, application logic, and the model.

- **`app/main.py`**: builds the FastAPI app, adds CORS, creates one `ClassificationService` per worker (both interpreters are loaded before the first request) and mounts the router.
- **`app/routes.py`**: the HTTP layer. Endpoints `GET /health`, `GET /ping`, `POST /bandwidth` (returns bytes received and server time) and `POST /classify?model=float|quant`. `/classify` is a synchronous handler, so blocking inference runs in FastAPI's thread pool instead of on the event loop. Service errors become HTTP status codes: an empty or undecodable image gives 400, more than 10 MB gives 413, and an unknown model gives 422.
- **`app/service.py`**: `ClassificationService`, the classification logic, independent of HTTP. It checks the upload, runs the selected model and returns the label, top-5, confidence, and decode, preprocess, inference and server-total times. The server-total timer covers reading the parsed upload through to the prediction. Multipart parsing, network transfer and JSON serialisation are excluded, so `network = total − server_total` on the client stays valid.
- **`app/classifier.py`**: LiteRT interpreter with a thread lock. Preprocessing matches the app's (EXIF transpose, bilinear resize, the same normalisation). uint8 outputs are dequantised.
- **`tests/test_api.py`**: five automated API tests using FastAPI's `TestClient` with the real models and the app's sample photo:
  - health and both probe endpoints;
  - the response for float32 and uint8 (*military uniform*, class 653, top-5, consistent timings);
  - bad requests (400 and 422);
  - the 10 MB size limit (413);
  - a model failure returning the original error message.

  Run them with `python -m unittest discover -s tests -v`.
- **`Dockerfile`** + **`render.yaml`**: `python:3.11-slim`. If the models are missing, they are downloaded at build time, so the cloud build works straight from the Git repository. The `SERVER_ROLE` and `NUM_THREADS` variables distinguish edge from cloud.

### 6.3 Experiment tooling (`experiments/scripts/`)

- **`build_testset.py`**: builds a labelled set of 100 real ImageNet images (every 10th class across the 1000 classes) and checks each label against `labels.txt`.
- **`run_experiments.ps1`**: for each network profile it wakes the cloud server, sets `adb emu network speed/delay`, turns emulator Wi-Fi on or off, and launches the benchmark with intent extras. It waits for the app's completion marker and then pulls the CSV.
- **`analyze.py`**: builds the tables, figures and `summary.md` for E1–E5. Failed requests are excluded and listed separately.

### 6.4 Problems found and fixed during implementation

| Problem | Cause | Fix |
|---|---|---|
| On-device times about 10× too slow | Debug build (JIT, assertions) | All measurements use a **release** build |
| Network shaping had no effect | The emulator shapes only the **mobile-data** link | The script turns emulator Wi-Fi off for cellular profiles |
| Edge traffic was not shaped | `10.0.2.2` (the emulator's host alias) bypasses shaping | The edge server is addressed by the laptop's LAN IP |
| The probe reported 1,048 Mbps to the edge | It subtracted `server_ms`, which already included the receive time | Bandwidth = bits / (elapsed − RTT) |
| Cloud requests sometimes took ~1 s | New DNS + TCP + TLS handshake after the keep-alive connection went idle | Shared Dio client. The effect is recorded as a finding (§10.6) |
| The Render build failed (models are not in Git) | Model files are git-ignored | The Dockerfile downloads them at build time |

## 7. Experimental setup

**Hardware and software:**

| Component | Specification |
|---|---|
| Host laptop | Intel Core i7-1165G7 (4 cores / 8 threads, 2.8 GHz), 15.7 GB RAM, Windows 11 |
| Mobile device | Android Emulator, "Medium Phone" AVD, Android 17, x86_64, 4 vCPUs, 4 GB RAM. Release APK |
| Edge server | Docker container on the same laptop, LiteRT with 4 threads, reached over the LAN IP (HTTP) |
| Cloud server | Render free web service, Singapore, LiteRT with 1 thread (shared CPU), HTTPS |
| Models | MobileNet V1 1.0 224: float32 (16.9 MB) and uint8 PTQ (4.3 MB), 1001 classes |
| Test set | 100 labelled real ImageNet sample images (one per sampled class), JPEG, mean 101 KB |

**Network profiles** (set by `run_experiments.ps1`):

| Profile | `adb emu network speed` / `delay` | Emulator Wi-Fi | Images × reps | Measured uplink (probe, median) | Measured RTT edge / cloud |
|---|---|---|---|---|---|
| wifi | full / none | on | 100 × 3 | 17.4 Mbps | 8.8 / 80.8 ms |
| 4g | lte / none | off | 100 × 3 | 62.4 Mbps | 8.4 / 72.9 ms |
| hspa | hsdpa / umts | off | 50 × 3 | 64.0 Mbps | 8.1 / 67.6 ms |
| 3g | umts / umts | off | 20 × 3 | 0.18 Mbps | 55.8 / 67.2 ms |
| edge | edge / edge | off | 10 × 3 | 0.16 Mbps | 6.7 / 67.4 ms |

We used fewer images on the slow profiles because a single original upload there takes 5–40 s. Their sample sizes are smaller (n = 30–60 per cell instead of 150–300), so their confidence intervals are wider.

**Procedure.** For each profile, the script sets the network, waits 8 s, force-stops the app and starts the benchmark. Each run has two discarded warm-up rounds. Then, for every image and repetition, the 14 combinations run back to back in random order:

- device × 2 models (the upload format does not apply on the device);
- {edge, cloud, auto} × 2 models × 2 formats.

The whole run took 1 h 40 min (16 Dec 2026, 21:04–22:44) and produced **11,760 classifications**. Two of them failed (3G → cloud, "connection reset by peer"); both are excluded and listed in `tables/errors.csv`.

**Experiments:**

| ID | Question | Independent variables | Measures |
|---|---|---|---|
| E1 | Which location is fastest under each network? | location, network, model | end-to-end latency: mean, p95, stage breakdown |
| E2 | What does quantisation cost or gain? | model, location | top-1/top-5 accuracy, model size, inference time |
| E3 | How much does compressing the upload help? | upload format, network, location | bytes uploaded, latency, accuracy |
| E4 | Does the time model predict the break-even point? | bandwidth (via network) | predicted vs measured offload time, B* |
| E5 | Does Auto pick the fastest location? | network, model, format | % correct decisions, regret, probe overhead |

## 8. Evaluation measures and justification

| Measure | Definition | Why it matters |
|---|---|---|
| **End-to-end latency** (mean, **p95**) | Time from "classify" until the result is available, including image preparation, upload, server time and download | This is what the user experiences. p95 captures the tail caused by unstable mobile links (W4). |
| **Stage times** | client prep, decode, preprocess, inference, server total, network = request − server total | They separate compute from communication, explain *why* a location is slow, and provide the time-model inputs. |
| **Bytes uploaded** | Size of the multipart request body | Mobile data cost and radio energy. The uplink is the usual bottleneck (W10). |
| **Top-1 / top-5 accuracy** | The ground-truth class is the first / among the first five predictions | Quantisation and JPEG compression may cost accuracy. |
| **Model size** | `.tflite` file size | App download size, memory use and load time on the device. |
| **Auto decision accuracy and regret** | % of Auto runs where the chosen location was the fastest measured option for the same image, model and format; regret = Auto time − best time | Shows whether the adaptive strategy works and what it costs. |
| **Prediction error** | (predicted − measured) / measured offload time | Tests how good the Lecture 10 time model is in practice. |

The **fastest option** for each Auto run is the location with the lowest measured time **for the same image, repetition, model and format**. Those runs happened seconds apart, so they saw the same network conditions.

## 9. Results

All numbers below are produced by `experiments/scripts/analyze.py`. The full tables are in `experiments/results/tables/` and `summary.md`.

### 9.1 E1: Latency by location and network

![E1 latency](../experiments/results/figures/e1_latency.png)

*Figure 2. Mean end-to-end latency (bars) and p95 (ticks), original upload, log scale.*

| Network | Device float | Edge float | Cloud float | Auto float | Device uint8 | Edge uint8 | Cloud uint8 | Auto uint8 |
|---|---|---|---|---|---|---|---|---|
| wifi | 106 (p95 244) | **80** (168) | 260 (418) | 88 (153) | 647 (921) | **81** (161) | 279 (437) | 97 (201) |
| 4g | 81 (120) | **43** (72) | 201 (308) | 50 (81) | 593 (753) | **43** (78) | 223 (330) | 52 (88) |
| hspa | 82 (117) | **43** (70) | 198 (286) | 51 (84) | 591 (780) | **42** (70) | 202 (282) | 54 (98) |
| 3g | **69** (117) | 7,328 (23,667) | 6,378 (23,456) | 3,290 (15,520) | **473** (620) | 6,933 (24,379) | 5,805 (18,017) | 2,593 (11,241) |
| edge | **65** (89) | 7,925 (16,476) | 5,733 (11,212) | 2,179 (9,144) | **430** (486) | 6,196 (14,612) | 7,052 (20,945) | 2,112 (9,341) |

*Mean (p95) in ms. The fastest location in each row and model is in bold. n = 300 per cell for wifi/4g, 150 for hspa, 60 for 3g, 30 for edge. Server modes use the original upload.*

![E1 breakdown](../experiments/results/figures/e1_breakdown.png)

*Figure 3. Where the time goes (float32, original upload). Each panel has its own time scale.*

### 9.2 E2: float32 vs uint8 quantised

![E2 models](../experiments/results/figures/e2_models.png)

*Figure 4. Model size, top-1 accuracy and mean inference time.*

| | float32 | uint8 |
|---|---|---|
| Model size | 16.9 MB | **4.3 MB** (3.9× smaller) |
| Top-1, device | 82.9% | 83.6% |
| Top-1, server (original image) | 81.7% | 80.4% |
| Top-5, device / server | 97.5% / 97.5% | 97.5% / 96.8% |
| Inference, device (emulator) | **53.6 ms** | 572.0 ms |
| Inference, edge (laptop, 4 threads) | 5.5 ms | **4.5 ms** |
| Inference, cloud (Render, 1 thread) | **42.9 ms** | 67.4 ms |

On the device, the float32 and uint8 models gave the same top-1 class for **95%** of images. The device scores about 1 percentage point higher than the servers. This comes from the different resize implementations (the Dart `image` package vs Pillow), which change the 224×224 input slightly.

### 9.3 E3: Network cost of the upload

![E3 network cost](../experiments/results/figures/e3_network_cost.png)

*Figure 5. Bytes uploaded and offload latency, original vs 224 px JPEG (log scale).*

| | Original | 224 px JPEG (q85) |
|---|---|---|
| Mean upload per image | 101 KB (range 2–429 KB) | **18.5 KB** (6–32 KB), **−82%** |
| Client compression time | 0 | ~25 ms |
| Edge latency, wifi / 4g | 81 / **43** ms | **64** / 52 ms |
| Cloud latency, wifi / 4g | 269 / 212 ms | **192 / 175** ms |
| Edge latency, 3g / edge | 7,130 / 7,060 ms | **1,215 / 1,782** ms (−83% / −75%) |
| Cloud latency, 3g / edge | 6,086 / 6,392 ms | **1,581 / 1,806** ms (−74% / −72%) |
| Top-1 float / uint8 (server) | 81.7% / 80.4% | 77.5% / 81.8% |
| Top-5 float / uint8 (server) | 97.5% / 96.8% | 95.0% / 92.9% |

### 9.4 E4: Break-even bandwidth (time model vs measurement)

![E4 break-even](../experiments/results/figures/e4_breakeven.png)

*Figure 6. Predicted offload time vs uplink bandwidth (curve), on-device time (blue line), and measured offload time per network (points). float32, original upload. B\* is where the curve crosses the device line.*

| Pair | T_local | T_server + RTT | Predicted B* | Observation |
|---|---|---|---|---|
| device vs **edge**, float32 | 81–106 ms | ~14–17 ms (fast networks) | **9.5–13 Mbps** | Wi-Fi (17 Mbps) is just above B*: edge wins by 26 ms. 4G/HSPA (62–64 Mbps): edge wins by about 2×. 3G/EDGE (0.2 Mbps): device wins. |
| device vs **cloud**, float32 | 65–106 ms | 110–128 ms | **none** (`T_server + RTT > T_local`) | The cloud never beats the device at any bandwidth. Confirmed on all five networks. |
| device vs **edge**, uint8 | 430–647 ms | ~15 ms | **1.3–2.1 Mbps** | Edge wins on every fast network. |
| device vs **cloud**, uint8 | 430–647 ms | ~140 ms | **1.7–2.9 Mbps** | Cloud beats the device on fast networks (e.g. 4G: 223 vs 593 ms) but loses on 3G/EDGE. |

**Prediction accuracy:** the model underestimated the measured offload time in **every** case, by 10–38% (median about −24%). On the fast networks the error was −16% to −30%, and on 3G −27% to −38%.

### 9.5 E5: Auto mode

![E5 Auto](../experiments/results/figures/e5_auto.png)

*Figure 7. Left: share of Auto decisions that matched the fastest measured option. Right: what Auto chose vs what was actually fastest.*

| Network | Correct decision | Auto mean (float, original) | Best fixed strategy | Auto chose | Mean probe overhead per Auto run |
|---|---|---|---|---|---|
| wifi | 91% (n = 1,200) | 88 ms | edge 80 ms | edge 97%, device 3% | 16 ms |
| 4g | 98% (n = 1,200) | 50 ms | edge 43 ms | edge 100% | 9 ms |
| hspa | 99% (n = 600) | 51 ms | edge 43 ms | edge ~100% | 8 ms |
| 3g | 89% (n = 240) | 3,290 ms | device 69 ms | device 98%, cloud 2% | **3,125 ms** |
| edge | 95% (n = 120) | 2,179 ms | device 65 ms | device 99% | **1,664 ms** |

Auto never chose the cloud on the fast networks, which is correct: the cloud was never fastest there. On 3G and EDGE it chose the device almost every time. Without the probe cost, Auto's mean time on those networks would be about 0.26–0.30 s.

## 10. Comparison and analysis

### 10.1 The network decides the location

On every fast network (Wi-Fi, 4G, HSPA) the **edge** server was fastest. With the float32 model the gain over the device was 25% on Wi-Fi and 47% on 4G. With uint8 the gain was 8–14×, because uint8 is slow on the emulator (§10.3). On the slow networks (3G, EDGE) the **device** was fastest, by about **100×** (65–69 ms vs 5.7–7.9 s).

Figure 3 shows why. On 3G and EDGE more than 99% of the offload time is network time: uploading 101 KB at about 0.2 Mbps takes about 4 s before any retransmission or queueing. This is the **uplink bottleneck** from Lecture 10. Server compute (5–43 ms) does not matter on these links, so a faster server would not help. Only sending fewer bytes would (E3).

### 10.2 Edge vs cloud: RTT matters as much as compute

The edge and cloud servers run identical code. The cloud was 120–180 ms slower on the fast networks for two reasons:

- a longer RTT: about 68–80 ms vs 8 ms;
- slower compute: 1 shared vCPU, giving 43 ms float32 inference vs 5.5 ms on the laptop.

`T_server + RTT` for the cloud (110–128 ms) is already **longer than local float32 inference** (65–106 ms). The break-even analysis (E4) therefore predicts that the cloud can *never* win for float32, at any bandwidth, and the measurements confirm it on all five networks. This is the cloudlet argument from Lecture 10 in numbers: for interactive tasks taking around 100 ms, a nearby server is worth much more than a powerful but distant one.

On the slow networks the cloud was sometimes *faster* than the edge (e.g. EDGE, float32: 5.7 s vs 7.9 s). There, both paths are limited by the same shaped uplink, the variance is very high (coefficient of variation 0.5–1.1), and n is small (30–60). We therefore do not read this difference as meaningful. It is more likely an artefact of how the emulator queues traffic to two different destinations than a real property of the servers.

### 10.3 Quantisation: smaller everywhere, faster only on some hardware

uint8 quantisation shrank the model **3.9×** (16.9 → 4.3 MB) with **no meaningful accuracy loss**: top-1 within ±1.3 points, top-5 identical on the device, and the same top-1 class as float32 for 95% of images. That alone justifies it on a phone (download size, memory, load time).

Speed depends on the hardware:

- **edge laptop:** uint8 was 18% faster (5.5 → 4.5 ms);
- **cloud:** uint8 was 57% *slower* (42.9 → 67.4 ms);
- **emulator:** uint8 was **10.7× slower** (53.6 → 572 ms).

Integer inference is only faster when the runtime has optimised int8 kernels for the CPU. The laptop's host CPU has AVX-512 VNNI, and the server's LiteRT build (XNNPACK) has optimised int8 paths. The emulator's x86_64 TFLite library most likely falls back to slower kernels. On a real ARM phone, int8 MobileNet is normally faster than float (NEON dot-product instructions, NNAPI/GPU delegates), so this result **should not be generalised**. It is a limitation of the emulator, discussed in §11.

The quantised model also changed the offloading decision. Because local uint8 inference was slow, its break-even bandwidth dropped from about 10–13 Mbps (float32) to about 1.3–2.9 Mbps, and even the cloud beat the device on fast networks. **The best location depends on the model as well as on the network.**

### 10.4 Compressing the upload

Resizing to 224 px and re-encoding as JPEG (q85) cut the upload by **82%** (101 → 18.5 KB). Since the model only sees 224×224 pixels anyway, the extra pixels in the original image are useless to it. The benefit grows as the network gets slower:

- **3G/EDGE:** offload latency fell by 72–83% (e.g. edge on 3G: 7.1 s → 1.2 s), and the p95 fell even more (24.4 s → 2.6 s).
- **Cloud on fast networks:** 16–29% faster, because the cloud path has a slower, longer pipe.
- **Edge on 4G/HSPA:** compression made it *slower* (43 → 52 ms). The ~25 ms spent compressing on the phone cost more than the ~16 ms saved on a 62 Mbps link with 8 ms RTT.

So compression is itself an offloading trade-off: it spends local compute to save network time. It pays off when `bytes_saved / B > T_compress`, i.e. below about 25 Mbps for these images.

There is an accuracy cost. Double JPEG compression cost float32 4.2 points of top-1 (81.7 → 77.5%), while uint8 was unaffected (80.4 → 81.8%). A real app could compress only when the measured bandwidth is low.

### 10.5 Energy (estimated with the Lecture 10 energy model)

We could not measure energy because the emulator has no battery, so we estimated it with the Lecture 10 model: `E_local = P_c · T_local`, `E_offload = P_tr · T_network + P_idle · T_server`. We used the typical values from Kumar & Lu (2010): `P_c` = 0.9 W, `P_tr` = 1.3 W, `P_idle` = 0.3 W.

| Scenario (float32, original upload) | Local | Offload to edge | Offload to cloud |
|---|---|---|---|
| Wi-Fi | 0.9 × 0.106 = **95 mJ** | 1.3 × 0.068 + 0.3 × 0.008 = **91 mJ** | 1.3 × 0.203 + 0.3 × 0.047 = 278 mJ |
| 3G | 0.9 × 0.069 = **62 mJ** | 1.3 × 7.12 = 9.3 J (**150×**) | 1.3 × 6.02 = 7.8 J |

On Wi-Fi, offloading to the edge costs about the same energy as computing locally. On 3G it costs two orders of magnitude more, before counting the **tail energy** (W5): 3G radios stay in a high-power state for several seconds after a transfer. With compressed uploads on 3G the edge estimate falls to about 1.6 J, still 25× the local cost. **The energy analysis points the same way as the latency analysis**, more strongly. These are model estimates, not measurements (see §11).

### 10.6 How good is the time model, and is Auto mode worth it?

**The time model ranks the options correctly but is optimistic.** The predicted offload time was below the measured time in all 20 (network × model × location) cases, by 10–38%. The reasons:

- the probe measures bandwidth with one small 64 KB transfer over a warm connection, while a real upload also pays for TCP slow-start, multipart framing and HTTP headers;
- `T_server` excludes queueing and Uvicorn overhead;
- the network time includes the response download, which the model ignores.

Because the error is systematic, a constant correction factor (about ×1.3) or a learned per-location bias would remove most of it. Even so, a 20–30% error is small next to the 2× to 100× gaps between the options, so the *ranking* was usually right.

**Auto chose correctly 89–99% of the time.** Most mistakes happened when two options were close:

- On Wi-Fi, the device was sometimes faster than the edge for an individual image (11% of runs), but the average favoured the edge.
- On 3G, the cloud was occasionally fastest for a small image.

On the fast networks, Auto was within 7–8 ms (10–19%) of the best fixed strategy, and that gap is almost entirely the probe check and decision overhead (8–16 ms).

**On slow networks, measuring the network costs more than it saves.** Each run on 3G took longer than the 30 s probe cache lifetime, so almost every Auto run re-probed. The probe uploads 64 KB, which at 0.2 Mbps takes about 3 s (3G) or 1.7 s (EDGE). Auto's decisions were right (device), but its mean latency (2.2–3.3 s) was 30–50× worse than simply always running on the device. This is an important practical lesson: **an adaptive system must budget for the cost of its own measurements.** Section 13 lists cheaper alternatives.

**Connection reuse matters.** In a separate test, back-to-back HTTPS requests to the cloud averaged about 204 ms. After a few seconds idle, a request took about 1 s, because DNS, TCP and TLS had to be set up again through the emulator's NAT. Keep-alive connections (and HTTP/2 or QUIC) are therefore an important part of making offloading fast.

## 11. Limitations

1. **Emulator CPU ≠ phone CPU.** The "device" is an x86_64 emulator on a laptop i7. Its float32 inference time (54 ms) is similar to a mid-range phone, but its uint8 inference time (572 ms) is unrealistic (§10.3). Real ARM phones with NNAPI or GPU delegates would make on-device inference faster and shift every break-even point down.
2. **The edge server shares the host.** The edge container and the emulator run on the same laptop, so they compete for the same CPU, and the "LAN" hop is virtual (about 8 ms). A real cloudlet would add a physical Wi-Fi hop and would not share a CPU with the client.
3. **Network shaping is coarse.** `adb emu network` shapes only the mobile-data link, and not every setting took effect:
   - the `hsdpa` profile behaved like LTE (64 Mbps measured, where a few Mbps was expected);
   - 3G and EDGE produced almost the same uplink speed (0.16–0.18 Mbps);
   - the delay settings barely changed the RTT (e.g. 6.7 ms to the edge under the "edge" profile);
   - 4G was faster than Wi-Fi, most likely because the emulated Wi-Fi path goes through an extra virtual router.

   In practice we tested three conditions (Wi-Fi, fast cellular, slow cellular). There is no packet loss, handover, signal fading or radio-state machine (RRC tail) like on a real cellular network.
4. **Cloud variability.** The Render free tier uses a shared CPU and sleeps after 15 min idle (about 27 s cold start, which the script avoided by waking the server first). Performance depends on other tenants, and only one region (Singapore) was tested.
5. **Sample size.** Slow profiles used 10–20 images × 3 reps (n = 30–60 per cell). Their very high variance (coefficient of variation up to 1.1) means differences of less than about 2× between edge and cloud there are not significant. There is one test set of 100 images, one device model and one run per profile.
6. **Energy is modelled, not measured** (§10.5), and the power values come from the literature, not from this hardware.
7. **Security.** The edge endpoint uses plain HTTP with no authentication. Photos are sent unencrypted on the LAN. A production system would need TLS, authentication and privacy controls before offloading personal images.
8. **Retry coverage.** The two failed runs were "connection reset by peer" errors. Dio reports these as `unknown` errors, which the retry logic does not treat as retryable.

## 12. Conclusions

1. **No single location is always best.** The network decides. With float32, the **edge** was fastest on Wi-Fi and fast cellular (up to 1.9× faster than the device), and the **device** was fastest on 3G/EDGE (about 100× faster than offloading). Objectives 1, 2 and 4 were met.
2. **The uplink is the bottleneck.** On slow links more than 99% of the offload time is upload. Sending fewer bytes (224 px JPEG, −82%) cut that time by 72–83%, at a small accuracy cost for float32.
3. **Edge beats cloud for interactive inference.** The cloud's RTT plus compute (110–128 ms) is already longer than local float32 inference, so the cloud never won with float32. This is a clear quantitative case for cloudlets.
4. **Quantisation is a free size win.** uint8 is 3.9× smaller with no meaningful accuracy loss. Its speed depends on hardware support for int8, and the slow emulator result moved the break-even bandwidth from about 10–13 Mbps down to about 1.3–2.9 Mbps.
5. **The Lecture 10 time model works as a decision rule**, but it underestimated real offload time by 10–38%. Measured B* values were consistent with the observed winners on every network.
6. **Auto mode picked the fastest location 89–99% of the time.** It came within 10–19% of the best fixed strategy on fast networks. On slow networks, however, its own network probing (1.7–3.1 s per run) cost far more than the decision saved. Adaptive offloading must account for the cost of measuring the network.

## 13. Future improvements

- **Cheaper network estimation.** Estimate bandwidth passively from completed uploads, adapt the probe size to the measured RTT, stop the probe early when the first packets show a slow link, keep the cache longer when the network type has not changed (Android `ConnectivityManager`), or use the OS's link-bandwidth estimate.
- **Bias-corrected time model.** Learn a per-location correction for the time model's consistent underestimate (about ×1.3) and add the JPEG compression time and response download to the model.
- **Adaptive compression.** Compress only when `bytes_saved / B > T_compress`, and choose the JPEG quality from the measured bandwidth.
- **Energy-aware Auto mode.** Add the Lecture 10 energy model (including radio tail energy) and let the user weight time against battery.
- **Real-device validation.** Repeat on physical ARM phones with NNAPI/GPU delegates and real 4G/5G networks, and measure energy with Android Battery Historian or an external power monitor.
- **Partial offloading.** Split the network: run the early layers on the device and send the smaller intermediate tensor.
- **Security.** Add TLS and token authentication on the edge server, plus a privacy option that never offloads.
- **Robustness.** Treat connection resets as retryable, and use HTTP/2 or QUIC to remove the reconnect penalty after idle.

## References

1. Lecture notes, MCS4302 Mobile Computing, University of Colombo School of Computing: W4 (mobile client-server, REST, latency), W5 (energy, threading), W9 (security), W10 (mobile cloud and edge computing, offloading time and energy models).
2. K. Kumar and Y.-H. Lu, "Cloud Computing for Mobile Users: Can Offloading Computation Save Energy?", *IEEE Computer*, 43(4), 2010.
3. M. Satyanarayanan, P. Bahl, R. Cáceres and N. Davies, "The Case for VM-Based Cloudlets in Mobile Computing", *IEEE Pervasive Computing*, 8(4), 2009.
4. E. Cuervo et al., "MAUI: Making Smartphones Last Longer with Code Offload", *ACM MobiSys*, 2010.
5. A. G. Howard et al., "MobileNets: Efficient Convolutional Neural Networks for Mobile Vision Applications", arXiv:1704.04861, 2017.
6. B. Jacob et al., "Quantization and Training of Neural Networks for Efficient Integer-Arithmetic-Only Inference", *CVPR*, 2018.
7. Google AI Edge, LiteRT (TensorFlow Lite) documentation, https://ai.google.dev/edge/litert
8. Android Developers, "Start the emulator from the command line: network speed and latency" (`-netspeed`, `-netdelay`, `adb emu network`).

## Appendix A: Reproducing the results

```powershell
# backend (edge)
cd backend; python scripts/download_models.py; docker build -t mc-offload-server .
docker run -d --name mc-edge -p 8000:8000 mc-offload-server
# app (release build) + test set
cd mobile_app; flutter build apk --release; adb install -r build/app/outputs/flutter-apk/app-release.apk
python experiments/scripts/build_testset.py
adb push experiments/data/testset /sdcard/Android/data/lk.cmb.mcs4302.offload_classifier/files/
# experiments + analysis
powershell -ExecutionPolicy Bypass -File experiments/scripts/run_experiments.ps1 -TimeoutMinutes 300
python experiments/scripts/analyze.py
```

The raw data (`experiments/results/raw/*.csv`, one row per classification) and all generated tables are in the repository.
