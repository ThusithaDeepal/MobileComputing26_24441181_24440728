"""Draw the system architecture diagram for the report and slides.

Output: docs/figures/architecture.png and architecture.svg
Run:    python docs/diagrams/architecture.py

Colours match the experiment figures (device blue, edge orange, cloud green).
"""
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.patches import FancyArrowPatch, FancyBboxPatch  # noqa: E402

OUT = Path(__file__).resolve().parents[1] / "figures"

DEVICE, EDGE, CLOUD, AUTO = "#257de0", "#f47230", "#00b894", "#f2a600"
INK, INK2, LINE, PANEL, BOX = "#191919", "#555555", "#9c9c9c", "#f7f7f7", "#ffffff"

plt.rcParams.update({"font.family": "sans-serif",
                     "font.sans-serif": ["Segoe UI", "DejaVu Sans", "Arial"]})


def panel(ax, x, y, w, h, title, sub, color):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0,rounding_size=1.6",
                                facecolor=PANEL, edgecolor=color, linewidth=2))
    ax.add_patch(FancyBboxPatch((x, y + h - 5.2), w, 5.2, boxstyle="round,pad=0,rounding_size=1.6",
                                facecolor=color, edgecolor=color, linewidth=2))
    ax.text(x + 1.5, y + h - 2.1, title, fontsize=11, fontweight="bold", color="white", va="center")
    ax.text(x + 1.5, y + h - 4.2, sub, fontsize=7.5, color="white", va="center")


def box(ax, x, y, w, h, title, body="", edge=LINE, fill=BOX, title_color=INK, title_size=8.5):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0,rounding_size=0.8",
                                facecolor=fill, edgecolor=edge, linewidth=1.1))
    if body:
        ax.text(x + w / 2, y + h - 1.6, title, fontsize=title_size, fontweight="bold",
                color=title_color, ha="center", va="center")
        ax.text(x + w / 2, y + (h - 2.6) / 2, body, fontsize=7.2, color=INK2,
                ha="center", va="center", linespacing=1.35)
    else:
        ax.text(x + w / 2, y + h / 2, title, fontsize=8.5, fontweight="bold", color=title_color,
                ha="center", va="center")


def arrow(ax, p, q, color=INK2, style="-|>", ls="-", lw=1.3, rad=0.0):
    ax.add_patch(FancyArrowPatch(p, q, arrowstyle=style, mutation_scale=11, color=color,
                                 linewidth=lw, linestyle=ls,
                                 connectionstyle=f"arc3,rad={rad}", shrinkA=1, shrinkB=1))


def label(ax, x, y, text, color=INK2, size=7, ha="center", **kw):
    ax.text(x, y, text, fontsize=size, color=color, ha=ha, va="center",
            bbox=dict(boxstyle="round,pad=0.25", facecolor="white", edgecolor="none"), **kw)


def main():
    fig, ax = plt.subplots(figsize=(13, 8.2))
    ax.set_xlim(0, 130)
    ax.set_ylim(0, 82)
    ax.axis("off")

    # ---------------------------------------------------------- mobile device
    panel(ax, 2, 16, 50, 64, "Android device (emulator)",
          "Flutter app · Dart · tflite_flutter · Dio", DEVICE)
    # inner boxes span x 7..47; the engine's calls run down side channels at
    # x = 4.6 (to LocalClassifier) and x = 49.4 (to RemoteClassifier)
    box(ax, 7, 65, 40, 7, "UI",
        "Home (pick / take photo, mode, model) · Benchmark · Settings")
    box(ax, 7, 54, 40, 7.5, "ClassificationEngine",
        "mode = Device | Edge | Cloud | Auto  ·  model = float32 | uint8",
        edge=DEVICE)
    box(ax, 7, 41, 19, 10, "AutoDecider",
        "offload if\nT_up + T_server + RTT\n< T_local  (EWMA)", edge=AUTO)
    box(ax, 28, 41, 19, 10, "NetworkProbe",
        "5 × /ping → median RTT\n64 KB → /bandwidth\n→ Mbps · cached 30 s")
    box(ax, 7, 27, 19, 11, "LocalClassifier",
        "TFLite in a\nbackground Isolate\ndecode → 224² → infer")
    box(ax, 28, 27, 19, 11, "RemoteClassifier",
        "Dio · POST /classify\nopt. 224px JPEG (q85)\nretry + backoff")
    box(ax, 7, 18.5, 40, 6, "BenchmarkRunner",
        "labelled test set × reps · shuffled · one CSV row per run")

    arrow(ax, (27, 65), (27, 61.7))                     # UI -> engine
    arrow(ax, (16.5, 54), (16.5, 51.2), style="<|-|>")  # engine <-> AutoDecider
    arrow(ax, (26, 46), (28, 46), style="<|-", color=LINE)   # probe -> decider
    arrow(ax, (37.5, 41), (37.5, 38.2), color=LINE, ls="--")  # probe uses the shared Dio client
    for xs, ys, end in [((7, 4.6, 4.6), (57.75, 57.75, 32.5), (7, 32.5)),
                        ((47, 49.4, 49.4), (57.75, 57.75, 35), (47, 35))]:
        ax.plot(xs, ys, color=INK2, linewidth=1.3, solid_joinstyle="round")
        arrow(ax, (xs[-1], ys[-1]), end)
    label(ax, 4.6, 46, "on-device", size=6.3, rotation=90)
    label(ax, 49.4, 46, "offload", size=6.3, rotation=90)

    # ---------------------------------------------------------- network
    nx, ny, nw, nh = 57, 34, 17, 26
    ax.add_patch(FancyBboxPatch((nx, ny), nw, nh, boxstyle="round,pad=0,rounding_size=3",
                                facecolor="white", edgecolor=LINE, linewidth=1.2, linestyle="--"))
    ax.text(nx + nw / 2, ny + nh - 3, "Wireless link", fontsize=9.5, fontweight="bold",
            color=INK, ha="center")
    ax.text(nx + nw / 2, ny + nh / 2 - 1.5,
            "Wi-Fi\n4G (LTE)\nHSPA\n3G (UMTS)\nEDGE (2G)\n\nemulator shaping:\nadb emu network\nspeed / delay",
            fontsize=7.3, color=INK2, ha="center", va="center", linespacing=1.4)

    # remote -> link
    arrow(ax, (47, 30), (57, 40), color=INK, lw=1.6, style="<|-|>")
    label(ax, 55, 28.2, "image + probes ↑", size=6.6)

    # ---------------------------------------------------------- servers
    panel(ax, 79, 46, 49, 34, "Edge server (cloudlet)",
          "laptop on the same LAN · HTTP :8000 · ~8 ms RTT", EDGE)
    box(ax, 82, 63, 43, 9, "FastAPI + Uvicorn  (Docker)",
        "POST /classify?model=float|quant   GET /ping\nPOST /bandwidth   GET /health")
    box(ax, 82, 49, 20.5, 11, "LiteRT interpreter",
        "4 threads\ndecode → resize\n→ infer → top-5")
    box(ax, 104.5, 49, 20.5, 11, "Same .tflite files",
        "MobileNet V1 224\nfloat32 16.9 MB\nuint8 4.3 MB")

    panel(ax, 79, 4, 49, 34, "Cloud server",
          "Render free tier · Singapore · HTTPS · ~68 ms RTT", CLOUD)
    box(ax, 82, 21, 43, 9, "FastAPI + Uvicorn  (same Docker image)",
        "identical API · SERVER_ROLE=cloud\ncold start ≈ 27 s after 15 min idle")
    box(ax, 82, 7, 20.5, 11, "LiteRT interpreter",
        "1 thread (shared vCPU)\ndecode → resize\n→ infer → top-5")
    box(ax, 104.5, 7, 20.5, 11, "Same .tflite files",
        "downloaded at\nDocker build time")

    arrow(ax, (74, 52), (79, 60), color=EDGE, lw=1.6, style="<|-|>")
    arrow(ax, (74, 40), (79, 30), color=CLOUD, lw=1.6, style="<|-|>")
    label(ax, 70.5, 64, "JSON ↓ label, top-5,\nserver timings", size=6.6)

    # ---------------------------------------------------------- experiment pipeline
    ax.text(2, 12.6, "Experiment pipeline (laptop)", fontsize=9.5, fontweight="bold", color=INK)
    steps = [("run_experiments.ps1", "adb: shape network,\nlaunch benchmark"),
             ("bench_<network>.csv", "adb pull →\nexperiments/results/raw"),
             ("analyze.py", "pandas + matplotlib\nE1–E5"),
             ("tables · figures", "summary.md")]
    x = 2
    for i, (t, b) in enumerate(steps):
        box(ax, x, 1.5, 17, 9, t, b, title_size=7.8)
        if i < len(steps) - 1:
            arrow(ax, (x + 17, 6), (x + 19, 6))
        x += 19
    arrow(ax, (29.5, 18.5), (29.5, 10.6), color=LINE, ls="--")   # app writes the CSV

    OUT.mkdir(parents=True, exist_ok=True)
    for ext in ("png", "svg"):
        fig.savefig(OUT / f"architecture.{ext}", dpi=200, bbox_inches="tight", facecolor="white")
    print(f"wrote {OUT / 'architecture.png'} and .svg")


if __name__ == "__main__":
    main()
