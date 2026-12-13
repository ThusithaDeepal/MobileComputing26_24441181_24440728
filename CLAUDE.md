# Project context for Claude (MCS4302 Mobile Computing Project)

This file carries over the planning done in a claude.ai chat so Claude Code in VS Code
knows the project. Keep it in the root of the repository.

## Assignment (MCS4302 group project, 2 students, 25 marks)
- Design, implement and EXPERIMENTALLY EVALUATE a mobile computing solution.
  A nice-looking app alone gets low marks. Emphasis: Design -> Implement -> Measure -> Compare -> Analyse -> Conclude.
- Evaluate at least two technical measures and justify them (latency, CPU, memory, bytes, accuracy, etc.).
- Emulators/simulators allowed; limitations of simulation must be discussed in the report.
- Private GitHub repo: MobileComputing26_StudentID1_StudentID2, commit throughout, final tag v1.0-final.
- Deliverables: report, repo, unlisted YouTube demo video, slides, project_info.txt.
- Marks: problem 3, concepts/architecture 4, implementation 5, experiment design 4,
  results/analysis 4, presentation/demo 3, individual Q&A 2.

## Chosen project
Title: Adaptive On-Device vs Edge/Cloud Offloading for Mobile Image Classification

Scope areas covered: On-device AI/TinyML, mobile ML inference, mobile edge computing,
mobile cloud computing, mobile client-server, (optional) context-aware via network-aware Auto mode.

### Stack
- Mobile: Flutter / Dart, TFLite (tflite_flutter), Dio for HTTP
- Backend: Python FastAPI, same MobileNet model (TensorFlow / LiteRT), Docker
- Edge = FastAPI in Docker on the laptop/LAN; Cloud = same FastAPI on a cloud host (Render/Railway/VM)
- Analysis: Python (pandas, matplotlib), results saved as CSV
- Runs on Android emulator; network conditions set with emulator network speed/latency settings

### Features
1. Pick/take a photo -> classify with one of: On-device, Edge, Cloud, Auto
2. Show label, confidence, total time, inference time, bytes uploaded
3. Model choice: MobileNet float32 vs int8 quantised (pretrained, NO training)
4. Auto mode: measure RTT/bandwidth (ping + small upload), then choose location using the
   Lecture 10 time model: offload if  T_upload + T_server + RTT < T_local
5. Benchmark mode: run a fixed labelled test set (~100 images) N times and log results to CSV

### Experiments
- E1 Latency (mean, p95): device vs edge vs cloud under Wi-Fi / 4G / 3G / poor network
- E2 Accuracy & size: float32 vs int8, on device and on server
- E3 Network cost: bytes uploaded, raw vs compressed (JPEG quality / resize)
- E4 Break-even bandwidth: measured vs predicted by the Lecture 10 time model
- E5 Auto mode: % of correct decisions vs the best measured option
- Optional: CPU/memory via Android Profiler

### Relevant lecture concepts to cite
W4 client-server, REST, async, retry/backoff, p95 latency; W5 tail-energy model, main thread/isolates;
W9 HTTPS/secure API basics; W10 offloading, time & energy models, break-even, uplink bottleneck,
cloudlet/edge vs cloud.

### Repository structure (as in the official brief, section 7)
mobile_app/  backend/  experiments/{scripts,data,results}/  docs/  README.md

### Brief requirements easy to miss
- Submit the GitHub repo link ONCE at the start of the project, not at the end.
- Git history is used to judge each member's contribution: both commit regularly.
- Report sections: problem & motivation, objectives, concepts, architecture, tech stack + justification,
  implementation, experimental setup, evaluation measures, results, comparison & analysis,
  limitations, conclusions, future improvements.
- Evaluation is in the final two weeks of the module; both students present and must explain everything.

### Models
- MobileNet V1 1.0 224 from TensorFlow hosted models: float32 and uint8 post-training quantised
  (1001 classes, index 0 = background). Same .tflite files on device and server, for a fair comparison.
- Download with backend/scripts/download_models.py.

### Timeline (~3 weeks)
- Week 1: repo, FastAPI + model, Flutter app with on-device + server modes
- Week 2: Docker edge + cloud deploy, Auto mode, benchmark/CSV logging
- Week 3: run experiments, charts, report, slides, demo video, tag v1.0-final

### Work split
- Student 1: Flutter app, TFLite on-device inference, Auto mode
- Student 2: FastAPI backend, Docker/cloud deploy, experiment scripts and analysis

## Next steps
1. Problem statement and objectives (docs/)
2. Architecture diagram
3. Backend skeleton, then Flutter skeleton
4. Experiment scripts, results, analysis
