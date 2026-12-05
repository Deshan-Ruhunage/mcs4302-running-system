"""Week 10 lab: local vs. offloaded computation.

Endpoints (prefix /w10):
  POST /w10/blur?size=512&passes=5&delay_ms=0&kbps=0   body: raw grayscale bytes (size*size)
  POST /w10/log                                          body: JSON row, appended to w10_results.csv
  GET  /w10/health

delay_ms and kbps simulate a slower network on the server side. This is NOT real
bandwidth throttling: the whole body is received first, then the server waits for
  extra wait = delay_ms + (bytes * 8 / kbps) ms   (kbps = 0 means no extra transfer time)
"""
import asyncio
import csv
import os
import time

import numpy as np
from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import JSONResponse

router = APIRouter(prefix="/w10")
RESULTS_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "w10_results.csv")
FIELDS = ["timestamp", "mode", "profile", "size", "passes", "trial", "warmup",
          "total_ms", "compute_ms", "overhead_ms", "bytes", "checksum_ok"]


def box_blur(img: np.ndarray, passes: int) -> np.ndarray:
    """3x3 box blur, integer arithmetic, border pixels unchanged.
    Same algorithm as boxBlur() in blur.dart, so checksums must match."""
    a = img.astype(np.int32)
    for _ in range(passes):
        b = a.copy()
        s = (a[:-2, :-2] + a[:-2, 1:-1] + a[:-2, 2:] +
             a[1:-1, :-2] + a[1:-1, 1:-1] + a[1:-1, 2:] +
             a[2:, :-2] + a[2:, 1:-1] + a[2:, 2:])
        b[1:-1, 1:-1] = s // 9
        a = b
    return a


@router.get("/health")
def health():
    return {"ok": True}


@router.post("/blur")
async def blur(request: Request, size: int, passes: int, delay_ms: int = 0, kbps: int = 0):
    body = await request.body()
    if len(body) != size * size:
        raise HTTPException(400, f"expected {size * size} bytes, got {len(body)}")

    # Simulated network (fast profile: both 0, so no wait)
    sim_ms = delay_ms + (len(body) * 8 / kbps if kbps > 0 else 0)
    if sim_ms > 0:
        await asyncio.sleep(sim_ms / 1000)

    t0 = time.perf_counter()
    img = np.frombuffer(body, dtype=np.uint8).reshape(size, size)
    out = box_blur(img, passes)
    checksum = int(out.sum())
    server_ms = (time.perf_counter() - t0) * 1000

    return JSONResponse({"checksum": checksum, "server_ms": round(server_ms, 3),
                         "sim_net_ms": round(sim_ms, 1)},
                        headers={"X-Server-Ms": f"{server_ms:.3f}"})


@router.post("/log")
async def log(row: dict):
    new = not os.path.exists(RESULTS_FILE)
    with open(RESULTS_FILE, "a", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS, extrasaction="ignore")
        if new:
            w.writeheader()
        row["timestamp"] = time.strftime("%Y-%m-%d %H:%M:%S")
        w.writerow(row)
    return {"logged": True}
