"""HTTP endpoints shared by the Flutter app and the benchmark runner."""
import time

from fastapi import APIRouter, File, HTTPException, Query, Request, UploadFile

from .service import ClassificationService, ImageTooLarge, InvalidImage


def create_router(service: ClassificationService) -> APIRouter:
    router = APIRouter()

    @router.get("/health")
    def health():
        return service.health()

    @router.get("/ping")
    def ping():
        return {"t": time.time()}

    @router.post("/bandwidth")
    async def bandwidth(request: Request):
        # Keep the original probe timing boundary for the recorded benchmarks.
        start = time.perf_counter()
        body = await request.body()
        return {"bytes_received": len(body), "server_ms": (time.perf_counter() - start) * 1000}

    @router.post("/classify")
    def classify(file: UploadFile = File(...), model: str = Query("float", pattern="^(float|quant)$")):
        # A synchronous handler keeps blocking inference off the async event loop.
        try:
            return service.classify(file.file, model)
        except ImageTooLarge as exc:
            raise HTTPException(413, str(exc)) from exc
        except InvalidImage as exc:
            raise HTTPException(400, str(exc)) from exc

    return router
