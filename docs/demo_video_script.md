# Demo video: shot list and narration script

Target length: **about 6 minutes**. Upload to YouTube as **Unlisted**.

**S1** = Student 1 (Flutter app, on-device inference, Auto mode, E2/E4/E5).
**S2** = Student 2 (backend, Docker/cloud, experiment setup, E1/E3).

The silent screen clips are in `docs/demo_clips/`. The slides are the claude.ai deck, and the figures are in `experiments/results/figures/` and `docs/figures/architecture.png`.

## How to assemble (Clipchamp or any editor)

1. Record the narration per shot, either as voice-over or with your webcam in a corner. Each line below is short enough to read in the time shown.
2. Put the slide or figure screenshots and the clips on the timeline in the order below.
3. Each clip has 1–2 s of idle screen at the start and a pause while the result loads. Trim or speed these up (×2) to fit the narration. **Don't speed up the Auto 3G clip's probe wait**: the long probe is part of the point, so cut it instead and say so.
4. When a result card is on screen, zoom to it (Clipchamp: *Crop / Zoom*) so the numbers are readable.
5. Export at 1080p and upload as Unlisted. Paste the link into the report, slides and `project_info.txt`.

> The live numbers in the clips differ from the experiment results, because the emulator was also screen-recording and the Wi-Fi was slower than during the controlled run. Say this once (shot 9) and quote the **experiment** numbers for conclusions.

---

## Shot list

| # | Time | On screen | Who | Narration |
|---|------|-----------|-----|-----------|
| 1 | 0:00–0:20 | Slide 1 (cover) | S1 | "Hi, we are W.T.D Winisinghe and E.R.S Niroshana. Our MCS4302 project is *Adaptive on-device versus edge and cloud offloading for mobile image classification*. We built the system, then measured when each option is actually fastest." |
| 2 | 0:20–0:45 | Slide 2 (problem) | S2 | "A phone can run a neural network itself or send the photo to a server. Offloading saves local compute but pays for the upload and the round trip. Which one wins depends on the network, and the network keeps changing. So a fixed choice is wrong some of the time." |
| 3 | 0:45–1:15 | `docs/figures/architecture.png` | S2 | "This is the architecture. The Flutter app runs MobileNet V1 with TensorFlow Lite on the device. The same FastAPI server, in the same Docker image with the same .tflite files, runs as an edge server on our laptop on the LAN, and as a cloud server on Render. Because the models are identical everywhere, only the location changes. Each server returns the label, the top-5 and its own timings." |
| 4 | 1:15–1:35 | **clip1_servers.mp4** | S1 | "In the app's server settings we set the edge and cloud URLs. *Test* measures the round-trip time and upload speed for each. Here the edge is about 39 ms away and the cloud about 82 ms." |
| 5 | 1:35–1:55 | **clip2_device.mp4** | S1 | "First, on-device with the float32 model. The photo is decoded, resized to 224 by 224, and classified on the phone: *military uniform*, 95%. The card shows the total time and splits it into inference and preprocessing. Nothing was uploaded." |
| 6 | 1:55–2:15 | **clip3_edge.mp4** | S2 | "Now the same photo on the edge server. The server's inference is only about 40 ms, but the card also shows the network time and the 60 KB we uploaded. On a LAN the upload is what we pay for." |
| 7 | 2:15–2:30 | **clip4_cloud.mp4** | S2 | "And the cloud. Inference is fast here too, but the round trip to Render adds much more network time. In our experiments the cloud was never the fastest option." |
| 8 | 2:30–2:45 | **clip5_edge_jpeg.mp4** | S2 | "We can also compress before uploading. With the 224-pixel JPEG option the upload drops from 60 to 17 KB. The extra compression time is shown on the card. That trade-off is experiment E3." |
| 9 | 2:45–3:00 | **clip7_device_uint8.mp4** | S1 | "This is the uint8 quantised model on the device. It's four times smaller and gives the same answer. But on the x86 emulator it's much slower, because the emulator has no fast integer kernels. These live times are also inflated by the screen recording, so for conclusions we use the controlled experiment numbers." |
| 10 | 3:00–3:30 | Slide 7 (Auto mode) | S1 | "Auto mode is the adaptive part. It probes the network with five pings and a 64 KB upload, caches that for 30 seconds, and applies the Lecture 10 time model: offload only if upload time plus server time plus RTT is less than local time. Each location's times are smoothed with an EWMA." |
| 11 | 3:30–3:50 | **clip6_auto_wifi.mp4** (zoom on *Auto decision*) | S1 | "On Wi-Fi, Auto predicts device 265, edge 215, cloud 357 milliseconds, so it sends the photo to the edge." |
| 12 | 3:50–4:15 | **clip8_auto_3g.mp4** (cut the probe wait) | S1 | "Now we switch the emulator to a 3G profile. The probe itself is slow. We cut that part. The prediction changes completely: edge over 4 seconds, cloud 1.6 seconds, device still 265. So Auto keeps the work on the phone." |
| 13 | 4:15–4:35 | Slide 9 (setup) | S2 | "For the evaluation, a benchmark mode runs a fixed set of 100 labelled ImageNet images in every mode, with both models and both upload formats. We ran five emulator network profiles, from Wi-Fi to EDGE. That was 11,760 classifications, all logged to CSV and analysed with pandas." |
| 14 | 4:35–4:55 | Slide 11 (E1 latency) | S2 | "Result one, latency. On Wi-Fi and 4G the edge was fastest, about twice as fast as the device. On 3G and EDGE the device was about 100 times faster than any offloading, because the upload took almost all of the time." |
| 15 | 4:55–5:10 | Slide 13 (E2 models) | S1 | "Result two: uint8 is 3.9 times smaller with the same accuracy, around 82% top-1, but slower on the emulator." |
| 16 | 5:10–5:20 | Slide 14 (E3 network) | S2 | "Result three: JPEG compression cut uploaded bytes by 82% and offload latency on 3G by up to 83%." |
| 17 | 5:20–5:40 | Slide 15 (E4 break-even) | S1 | "Result four: the measured break-even bandwidth for the edge was about 10 to 13 megabits per second. The time model predicted it, but it was consistently optimistic, by 10 to 38%." |
| 18 | 5:40–5:55 | Slide 16 (E5 Auto) | S1 | "Result five: Auto chose the fastest location in 89 to 99% of runs. On slow links, though, re-probing cost more time than the decision saved." |
| 19 | 5:55–6:15 | Slide 18 (conclusions) | S2 | "To conclude: no single location is best. Edge wins on good networks, the device wins on poor ones, and the cloud lost everywhere in our setup. A simple time model with cheap probing chooses well. Thank you." |

## Clip inventory

| File | Shows | Result on screen |
|------|-------|------------------|
| clip1_servers.mp4 | Server settings, *Test* edge and cloud, Save | edge RTT 39 ms, 4.5 Mbps; cloud RTT 82 ms, 4.0 Mbps |
| clip2_device.mp4 | On-device, float32 | 95.3%, total 260 ms (inference 175 ms) |
| clip3_edge.mp4 | Edge, float32, original upload | 89.0%, total 601 ms, server 57 ms, 59.9 KB |
| clip4_cloud.mp4 | Cloud, float32, original upload | 89.0%, total 1428 ms, network 1391 ms |
| clip5_edge_jpeg.mp4 | Edge, float32, 224 px JPEG | 87.4%, 17.3 KB uploaded, compression 168 ms |
| clip6_auto_wifi.mp4 | Auto on Wi-Fi | ran on EDGE; predicted device 265 / edge 215 / cloud 357 ms |
| clip7_device_uint8.mp4 | On-device, uint8 | 86.7%, inference 2.9 s (emulator, while recording) |
| clip8_auto_3g.mp4 | Auto on 3G (Wi-Fi off, `umts` profile) | ran on DEVICE; predicted device 265 / edge 4397 / cloud 1626 ms; probe 9 s |

The device shows 95.3% and the servers 89.0% for the same photo. This is the resize-implementation difference explained in the report (§ E2: Dart `image` package vs Pillow). If anyone asks in the Q&A, that is the answer.
