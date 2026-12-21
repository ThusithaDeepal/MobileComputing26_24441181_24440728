"""Compose the edge and cloud APIs. Both use the same MobileNet models."""
import os

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .routes import create_router
from .service import ClassificationService

app = FastAPI(title="MobileNet offloading server", version="1.0")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

# Load both interpreters once per worker, before accepting benchmark requests.
service = ClassificationService(
    role=os.getenv("SERVER_ROLE", "edge"),
    num_threads=int(os.getenv("NUM_THREADS", "4")),
)
app.include_router(create_router(service))
