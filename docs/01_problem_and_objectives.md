# 1. Problem, Motivation and Objectives

## 1.1 Problem

Mobile apps increasingly use deep learning, for example to recognise objects in a photo. A phone can run a model in two ways:

1. **On the device.** There is no network dependency and the image never leaves the phone. But the phone's CPU, memory and battery are limited, and a large model can be slow.
2. **Offloaded to a server.** The server can be at the network edge (a nearby cloudlet or LAN server) or in a remote cloud data centre. The server computes faster, but the phone must upload the image first. The total time then depends on uplink bandwidth and round-trip time, which change constantly on mobile networks.

Neither option is always best. On a fast Wi-Fi link close to an edge server, offloading can beat local inference. On a 3G or poor connection, uploading the image can take longer than computing on the phone. The phone usually cannot know which option is faster without measuring.

The project's research question:

> When is it faster to classify an image on the phone, on an edge server or in the cloud, and can a phone choose correctly by measuring the network at run time?

## 1.2 Relevance to mobile computing

- **Resource constraints of mobile devices** (W1): limited CPU, memory and energy motivate offloading.
- **Mobile client-server and REST** (W4): the phone talks to the servers over HTTP. Latency is reported as mean and p95, and requests use timeouts and retry.
- **Mobile cloud and edge computing** (W10): the work applies the offloading time model, the break-even bandwidth, the uplink bottleneck, and the difference between a cloudlet/edge and a remote cloud.
- **On-device AI / TinyML and mobile ML inference**: TFLite MobileNet runs on the phone, comparing a float32 model with a quantised model.
- **Context-aware computing**: Auto mode adapts to the current network condition.

## 1.3 Objectives

1. Build a Flutter app that classifies an image with MobileNet **on-device**, on an **edge** server or on a **cloud** server, and reports label, confidence, total latency, inference time and bytes uploaded.
2. Build one FastAPI inference service in Docker that is deployed both as the edge server (LAN) and as the cloud server.
3. Implement an **Auto mode** that measures RTT and uplink bandwidth and chooses the execution location with the Lecture 10 time model: offload if `T_upload + T_server + RTT < T_local`.
4. Experimentally compare the three locations under different emulated network conditions (Wi-Fi, 4G, 3G, poor), using **latency (mean, p95)** and **bytes transferred**.
5. Compare a **float32** and a **quantised** MobileNet in **accuracy, model size and inference time**, on the device and on the server.
6. Find the **break-even bandwidth** experimentally and compare it with the value predicted by the time model.
7. Measure how often Auto mode chooses the option that was actually fastest.

## 1.4 Evaluation measures and why they matter

| Measure | Why it is relevant |
|---|---|
| End-to-end latency (mean, p95) | It is what the user experiences. p95 shows the tail delay caused by unstable mobile networks. |
| Inference time | It separates compute cost from network cost, and is needed for the time model. |
| Bytes uploaded | Offloading consumes mobile data and radio energy, and the uplink is the usual bottleneck. |
| Classification accuracy (top-1 / top-5) | Quantisation makes the model smaller and faster but may cost accuracy. |
| Model size | It affects app size, memory use and load time on the device. |
| Auto-mode decision accuracy | It shows whether the adaptive strategy works in practice. |

## 1.5 Scope and assumptions

- A pretrained MobileNet V1 (ImageNet, 1001 classes) is used. No model training is done.
- Experiments run on the Android Emulator. Network conditions are set with the emulator's network speed and latency settings. The limitations of emulation, such as host CPU speed and the idealised network shaping, are discussed in the report.
- Energy is estimated with the Lecture 10 energy model rather than measured, because the emulator has no real battery.
