"""FastAPI inference server. The SAME image runs as the edge server (Docker on the laptop/LAN)
and as the cloud server (Render/Railway/VM); the SERVER_ROLE env var only labels responses.

Endpoints
  GET  /health            server status, loaded models, role
  GET  /ping              tiny response, used by the app to measure RTT
  POST /bandwidth         accepts a blob, returns its size; app times it to estimate uplink bandwidth
  POST /classify?model=   multipart image -> label, confidence, server-side timings
"""
import os
import time

from fastapi import FastAPI, File, HTTPException, Query, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware

from .classifier import MODEL_FILES, Classifier, load_labels

SERVER_ROLE = os.getenv("SERVER_ROLE", "edge")  # "edge" or "cloud"
NUM_THREADS = int(os.getenv("NUM_THREADS", "4"))
MAX_UPLOAD_BYTES = 10 * 1024 * 1024

app = FastAPI(title="MobileNet offloading server", version="1.0")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

labels = load_labels()
classifiers = {key: Classifier(key, NUM_THREADS) for key in MODEL_FILES}


@app.get("/health")
def health():
    return {
        "status": "ok",
        "role": SERVER_ROLE,
        "models": {k: {"size_bytes": c.model_size_bytes, "quantised": bool(c.is_quant)}
                   for k, c in classifiers.items()},
        "num_threads": NUM_THREADS,
    }


@app.get("/ping")
def ping():
    return {"t": time.time()}


@app.post("/bandwidth")
async def bandwidth(request: Request):
    t0 = time.perf_counter()
    body = await request.body()
    return {"bytes_received": len(body), "server_ms": (time.perf_counter() - t0) * 1000}


@app.post("/classify")
def classify(file: UploadFile = File(...), model: str = Query("float", pattern="^(float|quant)$")):
    t0 = time.perf_counter()
    data = file.file.read()
    if not data:
        raise HTTPException(400, "empty file")
    if len(data) > MAX_UPLOAD_BYTES:
        raise HTTPException(413, "image too large")
    try:
        pred = classifiers[model].predict(data, labels)
    except Exception as e:  # bad image etc.
        raise HTTPException(400, f"could not classify image: {e}") from e
    return {
        "role": SERVER_ROLE,
        "model": model,
        "label": pred.label,
        "class_index": pred.class_index,
        "confidence": pred.confidence,
        "top5": pred.top5,
        "bytes_received": len(data),
        "decode_ms": pred.decode_ms,
        "preprocess_ms": pred.preprocess_ms,
        "inference_ms": pred.inference_ms,
        "server_total_ms": (time.perf_counter() - t0) * 1000,
    }
