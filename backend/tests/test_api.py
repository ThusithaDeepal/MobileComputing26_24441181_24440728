"""Exercise the API with the same models and sample photo as the Flutter app."""
import unittest
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

from app.main import app, service

PHOTO = (Path(__file__).resolve().parents[2] / "mobile_app/assets/samples/sample.jpg").read_bytes()


class BackendTests(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app, raise_server_exceptions=False)
        self.addCleanup(self.client.close)

    def upload(self, data, model=None):
        params = {} if model is None else {"model": model}
        return self.client.post("/classify", params=params, files={"file": ("photo.jpg", data)})

    def test_health_and_network_probes(self):
        health = self.client.get("/health").json()
        self.assertEqual(health["status"], "ok")
        self.assertFalse(health["models"]["float"]["quantised"])
        self.assertTrue(health["models"]["quant"]["quantised"])
        self.assertIn("t", self.client.get("/ping").json())
        result = self.client.post("/bandwidth", content=bytes(65536)).json()
        self.assertEqual(result["bytes_received"], 65536)
        self.assertGreaterEqual(result["server_ms"], 0)

    def test_flutter_response_for_default_and_quantised_models(self):
        for model in (None, "quant"):
            with self.subTest(model=model):
                response = self.upload(PHOTO, model)
                self.assertEqual(response.status_code, 200, response.text)
                result = response.json()
                self.assertEqual(result["model"], model or "float")
                self.assertEqual(result["role"], service.role)
                self.assertEqual(result["bytes_received"], len(PHOTO))
                self.assertEqual(result["class_index"], 653)
                self.assertEqual(result["label"], "military uniform")
                self.assertEqual(len(result["top5"]), 5)
                self.assertEqual(result["top5"][0]["confidence"], result["confidence"])
                for key in ("decode_ms", "preprocess_ms", "inference_ms"):
                    self.assertGreaterEqual(result[key], 0)
                    self.assertLessEqual(result[key], result["server_total_ms"])

    def test_bad_requests(self):
        self.assertEqual(self.upload(b"").status_code, 400)
        self.assertEqual(self.upload(b"invalid jpeg").status_code, 400)
        self.assertEqual(self.upload(PHOTO, "unknown").status_code, 422)
        self.assertEqual(self.client.post("/classify").status_code, 422)

    def test_size_boundary(self):
        with patch("app.service.MAX_UPLOAD_BYTES", len(PHOTO)):
            self.assertEqual(self.upload(PHOTO).status_code, 200)
            self.assertEqual(self.upload(PHOTO + b"x").status_code, 413)

    def test_prediction_error_preserves_original_response(self):
        with patch("app.classifier.Classifier.predict", side_effect=RuntimeError("model failed")):
            response = self.upload(PHOTO)
            self.assertEqual(response.status_code, 400)
            self.assertEqual(response.json()["detail"], "could not classify image: model failed")
