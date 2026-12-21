"""Application logic for classifying uploaded images, independent of HTTP."""
import time
from typing import BinaryIO

from .classifier import MODEL_FILES, Classifier, load_labels

MAX_UPLOAD_BYTES = 10 * 1024 * 1024


class ImageTooLarge(ValueError):
    """The image exceeds the configured byte limit."""


class InvalidImage(ValueError):
    """The upload was empty or prediction failed."""


class ClassificationService:
    def __init__(self, role: str, num_threads: int):
        self.role = role
        self.num_threads = num_threads
        self._labels = load_labels()
        self._models = {key: Classifier(key, num_threads) for key in MODEL_FILES}

    def health(self) -> dict:
        return {
            "status": "ok",
            "role": self.role,
            "models": {
                key: {"size_bytes": model.model_size_bytes, "quantised": bool(model.is_quant)}
                for key, model in self._models.items()
            },
            "num_threads": self.num_threads,
        }

    def classify(self, source: BinaryIO, model: str) -> dict:
        # Keep the benchmark boundary: include reading the parsed file, but
        # exclude multipart parsing, network transfer and JSON serialization.
        start = time.perf_counter()
        data = source.read()
        if not data:
            raise InvalidImage("empty file")
        if len(data) > MAX_UPLOAD_BYTES:
            raise ImageTooLarge("image too large")

        # Preserve the error contract used by the original mobile client.
        try:
            pred = self._models[model].predict(data, self._labels)
        except Exception as exc:
            raise InvalidImage(f"could not classify image: {exc}") from exc

        return {
            "role": self.role,
            "model": model,
            "label": pred.label,
            "class_index": pred.class_index,
            "confidence": pred.confidence,
            "top5": pred.top5,
            "bytes_received": len(data),
            "decode_ms": pred.decode_ms,
            "preprocess_ms": pred.preprocess_ms,
            "inference_ms": pred.inference_ms,
            "server_total_ms": (time.perf_counter() - start) * 1000,
        }
