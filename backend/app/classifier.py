"""TFLite MobileNet classifier used by the edge and cloud servers.

Preprocessing must match the Flutter app exactly (resize to 224x224, RGB):
  float32 model: pixel -> (pixel - 127.5) / 127.5   (range [-1, 1])
  uint8 model:   raw pixel values 0..255
"""
import io
import threading
import time
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps

from ai_edge_litert.interpreter import Interpreter  # LiteRT = new name of the TFLite runtime

MODELS_DIR = Path(__file__).resolve().parents[1] / "models"
MODEL_FILES = {"float": "mobilenet_float.tflite", "quant": "mobilenet_quant.tflite"}


@dataclass
class Prediction:
    label: str
    confidence: float
    class_index: int
    top5: list
    decode_ms: float
    preprocess_ms: float
    inference_ms: float


class Classifier:
    def __init__(self, model_key: str, num_threads: int = 4):
        path = MODELS_DIR / MODEL_FILES[model_key]
        self.model_key = model_key
        self.model_size_bytes = path.stat().st_size
        self.interpreter = Interpreter(model_path=str(path), num_threads=num_threads)
        self.interpreter.allocate_tensors()
        self.inp = self.interpreter.get_input_details()[0]
        self.out = self.interpreter.get_output_details()[0]
        _, self.height, self.width, _ = self.inp["shape"]
        self.is_quant = self.inp["dtype"] == np.uint8
        self.lock = threading.Lock()  # a TFLite interpreter is not thread-safe

    def predict(self, image_bytes: bytes, labels: list) -> Prediction:
        t0 = time.perf_counter()
        img = ImageOps.exif_transpose(Image.open(io.BytesIO(image_bytes))).convert("RGB")
        t1 = time.perf_counter()

        img = img.resize((self.width, self.height), Image.BILINEAR)
        x = np.asarray(img)
        if self.is_quant:
            x = x.astype(np.uint8)
        else:
            x = (x.astype(np.float32) - 127.5) / 127.5
        x = np.expand_dims(x, 0)
        t2 = time.perf_counter()

        with self.lock:
            self.interpreter.set_tensor(self.inp["index"], x)
            self.interpreter.invoke()
            scores = self.interpreter.get_tensor(self.out["index"])[0]
        t3 = time.perf_counter()

        if self.out["dtype"] == np.uint8:  # dequantise
            scale, zero = self.out["quantization"]
            scores = (scores.astype(np.float32) - zero) * scale

        top = np.argsort(scores)[::-1][:5]
        top5 = [{"label": labels[i], "index": int(i), "confidence": float(scores[i])} for i in top]
        return Prediction(
            label=top5[0]["label"],
            confidence=top5[0]["confidence"],
            class_index=top5[0]["index"],
            top5=top5,
            decode_ms=(t1 - t0) * 1000,
            preprocess_ms=(t2 - t1) * 1000,
            inference_ms=(t3 - t2) * 1000,
        )


def load_labels() -> list:
    """labels.txt lines look like '653:military uniform'; keep only the name (index = line number)."""
    lines = (MODELS_DIR / "labels.txt").read_text(encoding="utf-8").splitlines()
    return [line.split(":", 1)[1] if ":" in line else line for line in lines]
