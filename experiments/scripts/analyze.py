"""Analyse benchmark CSVs from the app and produce tables + figures for E1-E5.

Input : experiments/results/raw/*.csv   (one file per benchmark run, pulled with adb)
Output: experiments/results/tables/*.csv   (every figure has a table twin)
        experiments/results/figures/*.png
        experiments/results/summary.md

Usage:  python experiments/scripts/analyze.py [--raw DIR]

Experiments
  E1 latency (mean, p95) of device / edge / cloud / auto per network condition,
     plus where the time goes (client prep, network, server decode, inference)
  E2 float32 vs uint8 quantised: model size, top-1/top-5 accuracy, inference time
  E3 network cost: bytes uploaded and latency, original vs 224px JPEG
  E4 break-even bandwidth: Lecture 10 time model vs measurement
  E5 Auto mode: how often it picks the location that was actually fastest
"""
from __future__ import annotations

import argparse
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402
import pandas as pd  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
RESULTS = ROOT / "experiments" / "results"
FIG = RESULTS / "figures"
TAB = RESULTS / "tables"
MODELS_DIR = ROOT / "backend" / "models"

# ---------------------------------------------------------------- style ----
# One colour per entity, the same in every figure (validated for colour-blind
# separation with the dataviz palette validator).
LOC_COLORS = {"device": "#257de0", "edge": "#f47230", "cloud": "#00b894", "auto": "#f2a600"}
MODEL_COLORS = {"float": "#6a4ce2", "quant": "#008a17"}
STAGE_COLORS = ["#84b9f3", "#338ced", "#1b64be", "#0e3d7e"]  # ordinal: pipeline order
NEUTRAL = "#9c9c9c"       # original (uncompressed) upload
NEUTRAL_DARK = "#4f4f4f"  # compressed upload, where no location colour applies
INK, INK2, GRID, AXIS = "#191919", "#666666", "#e7e7e7", "#c2c2c2"

LOC_ORDER = ["device", "edge", "cloud", "auto"]
MODEL_LABEL = {"float": "float32", "quant": "uint8 quant"}
FORMAT_LABEL = {"original": "Original", "compressed": "224px JPEG"}
NET_ORDER = ["wifi", "lte", "4g", "hspa", "3g", "umts", "edge", "2g", "gprs", "poor"]

plt.rcParams.update({
    "font.family": "sans-serif",
    "font.sans-serif": ["Segoe UI", "DejaVu Sans", "Arial"],
    "font.size": 9,
    "text.color": INK, "axes.labelcolor": INK2, "xtick.color": INK2, "ytick.color": INK2,
    "axes.edgecolor": AXIS, "axes.linewidth": 0.8,
    "axes.spines.top": False, "axes.spines.right": False,
    "axes.grid": True, "axes.grid.axis": "y", "grid.color": GRID, "grid.linewidth": 0.6,
    "axes.axisbelow": True, "legend.frameon": False, "figure.dpi": 100, "savefig.dpi": 200,
    "axes.titlesize": 10, "axes.titleweight": "bold", "axes.titlelocation": "left",
})


def save(fig, name: str) -> None:
    fig.tight_layout()
    fig.savefig(FIG / name, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print(f"  figure  {name}")


def write_table(df: pd.DataFrame, name: str) -> None:
    df.to_csv(TAB / name, index=False, float_format="%.2f")
    print(f"  table   {name}")


def md_table(df: pd.DataFrame, floatfmt: str = "{:.1f}") -> str:
    def cell(v):
        if isinstance(v, float):
            return "" if np.isnan(v) else floatfmt.format(v)
        return str(v)
    head = "| " + " | ".join(df.columns) + " |"
    sep = "|" + "|".join("---" for _ in df.columns) + "|"
    rows = ["| " + " | ".join(cell(v) for v in r) + " |" for r in df.itertuples(index=False)]
    return "\n".join([head, sep, *rows])


def p95(x: pd.Series) -> float:
    return float(np.percentile(x, 95)) if len(x) else np.nan


def stats(df: pd.DataFrame, keys: list[str], col: str = "total_ms") -> pd.DataFrame:
    g = df.groupby(keys, observed=True)[col]
    out = g.agg(n="count", mean="mean", median="median", std="std", p95=p95).reset_index()
    return out


def net_sort_key(n: str) -> tuple:
    n = str(n).lower()
    return (NET_ORDER.index(n), n) if n in NET_ORDER else (len(NET_ORDER), n)


def networks(df: pd.DataFrame) -> list[str]:
    return sorted(df["network"].unique(), key=net_sort_key)


def bar_group(ax, x_labels, series: dict[str, list[float]], colors: dict[str, str],
              labels: dict[str, str] | None = None, p95s: dict[str, list[float]] | None = None,
              value_fmt: str | None = None):
    """Grouped bars with a 2px surface gap; optional p95 tick and value label above each bar."""
    names = list(series)
    n = len(names)
    width = 0.8 / max(n, 1)
    x = np.arange(len(x_labels))
    for i, name in enumerate(names):
        xs = x - 0.4 + width * (i + 0.5)
        vals = np.array(series[name], dtype=float)
        ax.bar(xs, vals, width=width, color=colors[name], edgecolor="white", linewidth=1.5,
               label=(labels or {}).get(name, name), zorder=2)
        if p95s and name in p95s:
            ax.scatter(xs, p95s[name], marker="_", s=120, color=INK, linewidths=1.2, zorder=3)
        if value_fmt:
            for xi, v in zip(xs, vals):
                if not np.isnan(v):
                    ax.text(xi, v, value_fmt.format(v), ha="center", va="bottom", fontsize=7,
                            color=INK2)
    ax.set_xticks(x, x_labels)
    ax.tick_params(axis="x", length=0)


# ---------------------------------------------------------------- load -----
def load(raw: Path) -> pd.DataFrame:
    files = sorted(raw.glob("*.csv"))
    if not files:
        raise SystemExit(f"No CSV files in {raw}. Pull them from the phone first (see README).")
    frames = []
    for f in files:
        d = pd.read_csv(f)
        d["file"] = f.name
        frames.append(d)
    df = pd.concat(frames, ignore_index=True)
    df["network"] = df["network"].astype(str).str.strip().str.lower()
    df["error"] = df["error"].astype("string").fillna("").astype(str)
    errors = df[df["error"] != ""]
    if len(errors):
        print(f"  {len(errors)} failed runs excluded ({len(errors) / len(df):.1%}); see tables/errors.csv")
        write_table(errors[["file", "network", "mode", "model", "upload_format", "error"]], "errors.csv")
    df = df[df["error"] == ""].copy()
    for c in ["correct_top1", "correct_top5"]:
        df[c] = pd.to_numeric(df[c], errors="coerce")
    print(f"  {len(df)} runs from {len(files)} file(s); networks: {', '.join(networks(df))}")
    return df


# ------------------------------------------------------------------ E1 -----
def e1(df: pd.DataFrame, md: list[str]) -> None:
    print("E1 latency")
    d = df[df["upload_format"].eq("original") | df["mode"].eq("device")]
    t = stats(d, ["network", "mode", "model"])
    t = t.sort_values(["network", "model", "mode"], key=lambda s: s.map(
        lambda v: net_sort_key(v) if s.name == "network" else
        (LOC_ORDER.index(v) if v in LOC_ORDER else v)))
    write_table(t, "e1_latency.csv")

    nets = networks(d)
    models = [m for m in ["float", "quant"] if m in d["model"].unique()]
    fig, axes = plt.subplots(1, len(models), figsize=(4.2 * len(models), 3.4), sharey=True,
                             squeeze=False)
    for ax, m in zip(axes[0], models):
        series, tips = {}, {}
        for loc in LOC_ORDER:
            sub = t[(t["mode"] == loc) & (t["model"] == m)].set_index("network")
            if sub.empty:
                continue
            series[loc] = [sub["mean"].get(n, np.nan) for n in nets]
            tips[loc] = [sub["p95"].get(n, np.nan) for n in nets]
        bar_group(ax, nets, series, LOC_COLORS, p95s=tips)
        ax.set_title(f"{MODEL_LABEL[m]} model")
        ax.set_xlabel("Network condition")
    axes[0][0].set_ylabel("End-to-end latency (ms)")
    if any(t["p95"].max() / max(t["mean"].min(), 1e-9) > 20 for _ in [0]):
        for ax in axes[0]:
            ax.set_yscale("log")
    h, lab = axes[0][0].get_legend_handles_labels()
    h.append(plt.Line2D([], [], marker="_", color=INK, linestyle="None", markersize=10))
    lab.append("p95")
    fig.legend(h, lab, loc="upper center", ncol=len(lab), bbox_to_anchor=(0.5, 1.06))
    save(fig, "e1_latency.png")

    # Where the time goes (float model, original upload), mean per stage
    rows = []
    for (net, loc), g in d[d["model"] == "float"].groupby(["network", "mode"]):
        if loc == "auto":
            continue
        remote = loc != "device"
        rows.append({
            "network": net, "location": loc,
            "client_prep_ms": g["client_prep_ms"].mean(),
            "network_ms": g["network_ms"].mean() if remote else 0.0,
            "decode_preprocess_ms": (g["decode_ms"] + g["preprocess_ms"]).mean(),
            "inference_ms": g["inference_ms"].mean(),
            "total_ms": g["total_ms"].mean(),
        })
    if not rows:
        return
    b = pd.DataFrame(rows)
    b = b.sort_values(["network", "location"], key=lambda s: s.map(
        lambda v: net_sort_key(v) if s.name == "network" else LOC_ORDER.index(v)))
    write_table(b, "e1_breakdown.csv")

    stages = [("client_prep_ms", "Client prep"), ("network_ms", "Network (upload + RTT)"),
              ("decode_preprocess_ms", "Decode + preprocess"), ("inference_ms", "Inference")]
    # one panel per network, each with its own time scale (Wi-Fi totals are ~100x
    # smaller than 3G and would vanish on a shared axis)
    bnets = sorted(b["network"].unique(), key=net_sort_key)
    fig, axes = plt.subplots(len(bnets), 1, figsize=(7.5, 1.0 * len(bnets) + 0.9),
                             squeeze=False)
    for ax, net in zip(axes[:, 0], bnets):
        bb = b[b["network"] == net]
        left = np.zeros(len(bb))
        y = np.arange(len(bb))[::-1]
        for (col, name), color in zip(stages, STAGE_COLORS):
            vals = bb[col].fillna(0).to_numpy()
            ax.barh(y, vals, left=left, color=color, edgecolor="white", linewidth=1.0,
                    label=name, height=0.7, zorder=2)
            left += vals
        for yi, total in zip(y, left):
            ax.text(total, yi, f"  {total:.0f} ms", va="center", fontsize=8, color=INK2)
        ax.set_yticks(y, list(bb["location"]))
        ax.grid(axis="y", visible=False)
        ax.grid(axis="x", visible=True)
        ax.set_xlim(0, left.max() * 1.18)
        ax.set_title(net, fontsize=9)
    axes[-1, 0].set_xlabel("Mean time (ms), float32 model, original image (scale differs per panel)")
    h, lab = axes[0, 0].get_legend_handles_labels()
    fig.suptitle("Where the time goes", x=0.01, ha="left", fontsize=10, fontweight="bold")
    fig.legend(h, lab, loc="lower center", ncol=4, bbox_to_anchor=(0.5, -0.06))
    save(fig, "e1_breakdown.png")

    md.append("## E1 Latency\n")
    show = t[["network", "mode", "model", "n", "mean", "p95"]].rename(
        columns={"mode": "location", "mean": "mean ms", "p95": "p95 ms"})
    md.append(md_table(show) + "\n\n![E1](figures/e1_latency.png)\n\n![E1 breakdown](figures/e1_breakdown.png)\n")


# ------------------------------------------------------------------ E2 -----
def e2(df: pd.DataFrame, md: list[str]) -> None:
    print("E2 model comparison")
    d = df[df["mode"] != "auto"].copy()
    d["location"] = d["mode"]
    lab = d.dropna(subset=["correct_top1"])
    acc = lab.groupby(["model", "location", "upload_format"]).agg(
        n=("correct_top1", "count"), top1=("correct_top1", "mean"), top5=("correct_top5", "mean"),
        images=("image", "nunique")).reset_index()
    inf = d.groupby(["model", "location"]).agg(inference_mean_ms=("inference_ms", "mean"),
                                               inference_p95_ms=("inference_ms", p95)).reset_index()
    # on-device runs ignore upload_format, so keep one row per (model, location, format) seen
    acc = acc[(acc["location"] != "device") | (acc["upload_format"] == "original")]
    sizes = {m: (MODELS_DIR / f"mobilenet_{m}.tflite").stat().st_size / 1e6
             for m in ["float", "quant"] if (MODELS_DIR / f"mobilenet_{m}.tflite").exists()}
    t = acc.merge(inf, on=["model", "location"], how="outer")
    t["model_size_mb"] = t["model"].map(sizes)
    t["top1"] *= 100
    t["top5"] *= 100
    write_table(t, "e2_models.csv")

    models = [m for m in ["float", "quant"] if m in d["model"].unique()]
    locs = [l for l in ["device", "edge", "cloud"] if l in d["location"].unique()]
    fig, axes = plt.subplots(1, 3, figsize=(10.5, 3.2),
                             gridspec_kw={"width_ratios": [0.6, 1, 1]})
    ax = axes[0]
    xs = np.arange(len(models))
    ax.bar(xs, [sizes.get(m, np.nan) for m in models], color=[MODEL_COLORS[m] for m in models],
           width=0.6, edgecolor="white", linewidth=1.5, zorder=2)
    for x, m in zip(xs, models):
        ax.text(x, sizes.get(m, 0), f"{sizes.get(m, 0):.1f} MB", ha="center", va="bottom",
                fontsize=8, color=INK2)
    ax.set_xticks(xs, [MODEL_LABEL[m] for m in models])
    ax.tick_params(axis="x", length=0)
    ax.set_ylabel("Model file size (MB)")
    ax.set_title("Size")

    # accuracy: same image prepared the same way on every side -> use compressed for servers
    # if available (identical 224px input), else original
    a = acc.copy()
    pref = a[(a["location"] == "device") | (a["upload_format"] == "original")]
    series = {m: [pref[(pref["model"] == m) & (pref["location"] == l)]["top1"].mean() * 100
                  for l in locs] for m in models}
    bar_group(axes[1], locs, series, MODEL_COLORS, labels=MODEL_LABEL)
    axes[1].set_ylabel("Top-1 accuracy (%)")
    axes[1].set_ylim(0, 100)
    axes[1].set_title("Accuracy")
    n_img = lab["image"].nunique()
    axes[1].text(0.0, -0.22, f"{n_img} labelled images", transform=axes[1].transAxes,
                 fontsize=8, color=INK2)

    series = {m: [inf[(inf["model"] == m) & (inf["location"] == l)]["inference_mean_ms"].mean()
                  for l in locs] for m in models}
    bar_group(axes[2], locs, series, MODEL_COLORS, labels=MODEL_LABEL, value_fmt="{:.0f}")
    axes[2].set_ylabel("Mean inference time (ms)")
    axes[2].set_title("Inference speed")
    h, l = axes[1].get_legend_handles_labels()
    fig.legend(h, l, loc="upper center", ncol=2, bbox_to_anchor=(0.5, 1.07))
    save(fig, "e2_models.png")

    md.append("## E2 Model: float32 vs uint8 quantised\n")
    show = t[["model", "location", "upload_format", "images", "top1", "top5",
              "inference_mean_ms", "model_size_mb"]].rename(
        columns={"top1": "top-1 %", "top5": "top-5 %", "inference_mean_ms": "inference ms",
                 "model_size_mb": "size MB", "upload_format": "format"})
    md.append(md_table(show) + "\n\n![E2](figures/e2_models.png)\n")


# ------------------------------------------------------------------ E3 -----
def e3(df: pd.DataFrame, md: list[str]) -> None:
    print("E3 network cost")
    d = df[df["mode"].isin(["edge", "cloud"])]
    if d["upload_format"].nunique() < 2:
        print("  skipped: needs runs with both upload formats (Original and 224px JPEG)")
        return
    t = d.groupby(["network", "mode", "upload_format"]).agg(
        n=("total_ms", "count"), upload_kb=("upload_bytes", lambda s: s.mean() / 1024),
        compression_ms=("client_prep_ms", "mean"), network_ms=("network_ms", "mean"),
        total_mean_ms=("total_ms", "mean"), total_p95_ms=("total_ms", p95)).reset_index()
    t = t.sort_values(["network", "mode", "upload_format"], key=lambda s: s.map(
        lambda v: net_sort_key(v) if s.name == "network" else v))
    write_table(t, "e3_network_cost.csv")

    nets = networks(d)
    locs = [l for l in ["edge", "cloud"] if l in d["mode"].unique()]
    fig, axes = plt.subplots(1, 1 + len(locs), figsize=(3.2 + 4 * len(locs), 3.3),
                             gridspec_kw={"width_ratios": [0.7] + [1] * len(locs)})
    kb = d.groupby("upload_format")["upload_bytes"].mean() / 1024
    fmts = [f for f in ["original", "compressed"] if f in kb.index]
    ax = axes[0]
    ax.bar(range(len(fmts)), [kb[f] for f in fmts], color=[NEUTRAL, NEUTRAL_DARK][:len(fmts)],
           width=0.6, edgecolor="white", linewidth=1.5, zorder=2)
    for i, f in enumerate(fmts):
        ax.text(i, kb[f], f"{kb[f]:.0f} KB", ha="center", va="bottom", fontsize=8, color=INK2)
    ax.set_xticks(range(len(fmts)), [FORMAT_LABEL[f] for f in fmts])
    ax.tick_params(axis="x", length=0)
    ax.set_ylabel("Mean upload per image (KB)")
    ax.set_title("Bytes uploaded")

    for ax, loc in zip(axes[1:], locs):
        sub = t[t["mode"] == loc]
        series = {f: [sub[(sub["network"] == n) & (sub["upload_format"] == f)]["total_mean_ms"].mean()
                      for n in nets] for f in fmts}
        tips = {f: [sub[(sub["network"] == n) & (sub["upload_format"] == f)]["total_p95_ms"].mean()
                    for n in nets] for f in fmts}
        bar_group(ax, nets, series, {"original": NEUTRAL, "compressed": LOC_COLORS[loc]},
                  labels=FORMAT_LABEL, p95s=tips)
        if sub["total_p95_ms"].max() / max(sub["total_mean_ms"].min(), 1e-9) > 20:
            ax.set_yscale("log")  # fast networks would vanish next to 3G/EDGE on a linear axis
        ax.set_title(f"{loc.capitalize()} latency")
        ax.set_xlabel("Network condition")
        ax.set_ylabel("End-to-end latency (ms)")
        ax.legend(loc="upper left", fontsize=8)
    save(fig, "e3_network_cost.png")

    md.append("## E3 Network cost\n")
    md.append(md_table(t.rename(columns={"mode": "location", "upload_format": "format"}))
              + "\n\n![E3](figures/e3_network_cost.png)\n")


# ------------------------------------------------------------------ E4 -----
def e4(df: pd.DataFrame, md: list[str]) -> None:
    """Break-even uplink bandwidth B* from the Lecture 10 time model:
         offload iff  bits/B + T_server + RTT < T_local
         =>  B* = bits / (T_local - T_server - RTT)
    Bandwidth and RTT per network come from the app's probe (Auto-mode rows)."""
    print("E4 break-even bandwidth")
    rows = []
    for (net, model), g in df.groupby(["network", "model"]):
        dev = g[g["mode"] == "device"]["total_ms"]
        if dev.empty:
            continue
        t_local = dev.mean()
        for loc in ["edge", "cloud"]:
            off = g[(g["mode"] == loc) & (g["upload_format"] == "original")]
            probe_rtt = df[(df["network"] == net)][f"{loc}_rtt_ms"].dropna()
            probe_bw = df[(df["network"] == net)][f"{loc}_mbps"].dropna()
            if off.empty or probe_rtt.empty or probe_bw.empty:
                continue
            bits = off["upload_bytes"].mean() * 8
            rtt, bw = probe_rtt.median(), probe_bw.median()
            t_srv = off["server_total_ms"].mean()
            predicted = bits / (bw * 1e6) * 1000 + t_srv + rtt
            margin = t_local - t_srv - rtt
            b_star = bits / (margin / 1000) / 1e6 if margin > 0 else np.inf
            measured = off["total_ms"].mean()
            rows.append({
                "network": net, "model": model, "location": loc, "image_kb": bits / 8 / 1024,
                "rtt_ms": rtt, "uplink_mbps": bw, "t_server_ms": t_srv, "t_local_ms": t_local,
                "t_offload_predicted_ms": predicted, "t_offload_measured_ms": measured,
                "prediction_error_pct": (predicted - measured) / measured * 100,
                "breakeven_mbps_predicted": b_star,
                "offload_wins_predicted": predicted < t_local,
                "offload_wins_measured": measured < t_local,
            })
    if not rows:
        print("  skipped: needs device + edge/cloud runs and Auto-mode probe data in the same network")
        return
    t = pd.DataFrame(rows).sort_values(["model", "location", "network"], key=lambda s: s.map(
        lambda v: net_sort_key(v) if s.name == "network" else v))
    write_table(t, "e4_breakeven.csv")

    locs = [l for l in ["edge", "cloud"] if l in t["location"].unique()]
    fig, axes = plt.subplots(1, len(locs), figsize=(4.6 * len(locs), 3.6), squeeze=False)
    bw_axis = np.logspace(-2, 3, 200)  # 0.01 .. 1000 Mbps
    for ax, loc in zip(axes[0], locs):
        s = t[(t["location"] == loc) & (t["model"] == "float")]
        if s.empty:
            s = t[t["location"] == loc]
        bits = s["image_kb"].mean() * 1024 * 8
        rtt, t_srv, t_local = s["rtt_ms"].median(), s["t_server_ms"].median(), s["t_local_ms"].mean()
        curve = bits / (bw_axis * 1e6) * 1000 + t_srv + rtt
        ax.plot(bw_axis, curve, color=LOC_COLORS[loc], linewidth=2, zorder=3,
                label=f"Predicted {loc} (RTT {rtt:.0f} ms)")
        ax.axhline(t_local, color=LOC_COLORS["device"], linewidth=2, zorder=2,
                   label=f"On-device ({t_local:.0f} ms)")
        margin = t_local - t_srv - rtt
        if margin > 0:
            b_star = bits / (margin / 1000) / 1e6
            ax.axvline(b_star, color=INK2, linewidth=0.8, zorder=1)
            ax.text(b_star, ax.get_ylim()[1] if False else t_local * 3, f" B* ≈ {b_star:.2f} Mbps",
                    fontsize=8, color=INK2, va="bottom")
        ax.scatter(s["uplink_mbps"], s["t_offload_measured_ms"], s=40, color=LOC_COLORS[loc],
                   edgecolor="white", linewidth=2, zorder=4, label="Measured")
        # points with similar bandwidth sit close together: alternate labels above/below
        prev_x, below = None, False
        for r in s.sort_values("uplink_mbps").itertuples():
            close = prev_x is not None and abs(np.log10(r.uplink_mbps / prev_x)) < 0.5
            below = (not below) if close else False
            ax.annotate(r.network, (r.uplink_mbps, r.t_offload_measured_ms),
                        xytext=(6, -11 if below else 4), textcoords="offset points",
                        fontsize=8, color=INK2)
            prev_x = r.uplink_mbps
        ax.set_xscale("log")
        ax.set_yscale("log")
        ax.grid(axis="x", visible=True)
        ax.set_xlabel("Uplink bandwidth (Mbps, probe)")
        ax.set_ylabel("Latency (ms)")
        ax.set_title(f"Break-even: device vs {loc}")
        ax.legend(fontsize=7.5, loc="upper right")
    save(fig, "e4_breakeven.png")

    md.append("## E4 Break-even bandwidth (Lecture 10 time model)\n")
    show = t[["network", "model", "location", "uplink_mbps", "rtt_ms", "t_local_ms",
              "t_offload_predicted_ms", "t_offload_measured_ms", "prediction_error_pct",
              "breakeven_mbps_predicted"]]
    md.append(md_table(show) + "\n\n![E4](figures/e4_breakeven.png)\n")


# ------------------------------------------------------------------ E5 -----
def e5(df: pd.DataFrame, md: list[str]) -> None:
    """Was Auto's choice the fastest option for the same image, repetition and settings?"""
    print("E5 Auto mode")
    auto = df[df["mode"] == "auto"].copy()
    if auto.empty:
        print("  skipped: no Auto-mode runs")
        return
    key = ["file", "rep", "image", "model"]
    dev = df[df["mode"] == "device"].groupby(key)["total_ms"].mean().rename("device")
    rem = df[df["mode"].isin(["edge", "cloud"])].pivot_table(
        index=key + ["upload_format"], columns="mode", values="total_ms", aggfunc="mean")
    a = auto.merge(dev.reset_index(), on=key, how="left")
    a = a.merge(rem.reset_index(), on=key + ["upload_format"], how="left")
    cands = [c for c in ["device", "edge", "cloud"] if c in a.columns]
    a = a.dropna(subset=cands, how="all")
    if a.empty:
        print("  skipped: Auto runs have no matching device/edge/cloud runs to compare with")
        return
    a["best"] = a[cands].idxmin(axis=1)
    a["best_ms"] = a[cands].min(axis=1)
    a["correct"] = a["auto_choice"] == a["best"]
    chosen_ms = a.apply(lambda r: r.get(r["auto_choice"], np.nan), axis=1)
    # "near-correct": the chosen location was within 10% of the fastest one
    a["near_correct"] = chosen_ms <= a["best_ms"] * 1.10
    a["regret_ms"] = a["total_ms"] - a["best_ms"]  # includes Auto's probing overhead
    pred = a.apply(lambda r: r.get(f"pred_{r['auto_choice']}_ms", np.nan), axis=1)
    actual = np.where(a["location"] == "device", a["total_ms"] - a["client_prep_ms"], a["request_ms"])
    a["pred_error_pct"] = (pred - actual) / actual * 100

    t = a.groupby(["network", "model", "upload_format"]).agg(
        n=("correct", "count"), correct_pct=("correct", "mean"),
        within10_pct=("near_correct", "mean"), mean_regret_ms=("regret_ms", "mean"),
        mean_probe_ms=("probe_ms", "mean"), pred_error_pct=("pred_error_pct", "mean"),
        chose_device=("auto_choice", lambda s: (s == "device").mean()),
        chose_edge=("auto_choice", lambda s: (s == "edge").mean()),
        chose_cloud=("auto_choice", lambda s: (s == "cloud").mean()),
        best_device=("best", lambda s: (s == "device").mean()),
        best_edge=("best", lambda s: (s == "edge").mean()),
        best_cloud=("best", lambda s: (s == "cloud").mean()),
    ).reset_index()
    pct_cols = [c for c in t.columns if c.endswith("_pct") and c != "pred_error_pct"] + \
               [c for c in t.columns if c.startswith(("chose_", "best_"))]
    t[pct_cols] *= 100
    t = t.sort_values(["model", "upload_format", "network"], key=lambda s: s.map(
        lambda v: net_sort_key(v) if s.name == "network" else v))
    write_table(t, "e5_auto.csv")
    write_table(a[["file", "network", "rep", "image", "model", "upload_format", "auto_choice", "best",
                   "correct", "near_correct", "total_ms", "best_ms", "regret_ms", "pred_error_pct"]
                  + cands], "e5_auto_decisions.csv")

    nets = networks(a)
    agg = a.groupby("network").agg(correct=("correct", "mean"), near=("near_correct", "mean"),
                                   n=("correct", "count"))
    fig, axes = plt.subplots(1, 2, figsize=(9.5, 3.3))
    ax = axes[0]
    x = np.arange(len(nets))
    vals = [agg.loc[n, "correct"] * 100 for n in nets]
    ax.bar(x, vals, color=LOC_COLORS["auto"], width=0.6, edgecolor="white", linewidth=1.5, zorder=2)
    for xi, n, v in zip(x, nets, vals):
        ax.text(xi, v, f"{v:.0f}%\n(n={agg.loc[n, 'n']})", ha="center", va="bottom", fontsize=8,
                color=INK2)
    ax.set_xticks(x, nets)
    ax.tick_params(axis="x", length=0)
    ax.set_ylim(0, 115)
    ax.set_ylabel("Decisions matching fastest option (%)")
    ax.set_xlabel("Network condition")
    ax.set_title("Auto decision accuracy")

    ax = axes[1]
    width = 0.38
    for j, (col, title) in enumerate([("auto_choice", "Auto chose"), ("best", "Fastest")]):
        bottom = np.zeros(len(nets))
        for loc in ["device", "edge", "cloud"]:
            share = np.array([(a[a["network"] == n][col] == loc).mean() * 100 for n in nets])
            ax.bar(x + (j - 0.5) * (width + 0.04), share, width=width, bottom=bottom,
                   color=LOC_COLORS[loc], edgecolor="white", linewidth=1.5, zorder=2,
                   label=loc if j == 0 else None)
            bottom += share
        for xi in x:
            ax.text(xi + (j - 0.5) * (width + 0.04), 101, title.split()[0], ha="center",
                    va="bottom", fontsize=7, color=INK2)
    ax.set_xticks(x, nets)
    ax.tick_params(axis="x", length=0)
    ax.set_ylim(0, 112)
    ax.set_ylabel("Share of decisions (%)")
    ax.set_xlabel("Network condition  (left bar: Auto's choice, right bar: actual fastest)")
    ax.set_title("What Auto chose vs what was fastest")
    ax.legend(loc="upper center", ncol=3, bbox_to_anchor=(0.5, 1.2), fontsize=8)
    save(fig, "e5_auto.png")

    md.append("## E5 Auto mode decisions\n")
    show = t[["network", "model", "upload_format", "n", "correct_pct", "within10_pct",
              "mean_regret_ms", "pred_error_pct", "chose_device", "chose_edge", "chose_cloud"]]
    md.append(md_table(show) + "\n\n![E5](figures/e5_auto.png)\n")


# ---------------------------------------------------------------- main -----
def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--raw", type=Path, default=RESULTS / "raw")
    args = ap.parse_args()
    FIG.mkdir(parents=True, exist_ok=True)
    TAB.mkdir(parents=True, exist_ok=True)

    print(f"Loading {args.raw}")
    df = load(args.raw)
    md = ["# Experiment results\n",
          f"Generated by `experiments/scripts/analyze.py` from {df['file'].nunique()} benchmark "
          f"file(s), {len(df)} successful runs. Network conditions: {', '.join(networks(df))}.\n"]
    for step in (e1, e2, e3, e4, e5):
        try:
            step(df, md)
        except Exception as e:  # keep going: one experiment's missing data must not stop the rest
            print(f"  {step.__name__} failed: {e!r}")
            md.append(f"## {step.__name__.upper()} failed\n\n`{e!r}`\n")
    (RESULTS / "summary.md").write_text("\n".join(md), encoding="utf-8")
    print("  summary.md written")


if __name__ == "__main__":
    main()
