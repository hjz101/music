#!/usr/bin/env python3
"""Minimal self-hosted LAN Demucs (htdemucs) 4-track stems server for MusicApp.

Quick start:
    pip install fastapi uvicorn python-multipart demucs
    export DEMUCS_API_TOKEN="your-secret-token"   # optional Bearer auth
    python3 docs/stems-server/demucs_server.py

Use a dedicated DEMUCS_WORK_DIR and one Uvicorn worker. Processing and download
leases are local to that event loop. Only UUID-named job directories are pruned.
Limits default to 128 MiB per file, 2 GiB of jobs, one hour retention and a
15 minute worker timeout. Configure them with the DEMUCS_* variables below.
"""

from __future__ import annotations

import asyncio
from collections import Counter
from contextlib import asynccontextmanager, contextmanager, suppress
import hmac
import logging
import os
import re
import shutil
import time
import sys
import tempfile
import uuid
from pathlib import Path
from typing import Optional

from fastapi import Depends, FastAPI, Header, HTTPException, Request
from starlette.datastructures import UploadFile
from starlette.formparsers import MultiPartException, MultiPartParser
from fastapi.responses import FileResponse
import uvicorn

DEMUCS_MODEL = os.environ.get("DEMUCS_MODEL", "htdemucs")
API_TOKEN = os.environ.get("DEMUCS_API_TOKEN", "").strip()
WORK_ROOT = Path(os.environ.get("DEMUCS_WORK_DIR", Path(tempfile.gettempdir()) / "musicapp_demucs"))
MAX_UPLOAD_BYTES = max(1, int(os.getenv("DEMUCS_MAX_UPLOAD_BYTES", 128 * 1024**2)))
MAX_STORAGE_BYTES = max(1, int(os.getenv("DEMUCS_MAX_STORAGE_BYTES", 2 * 1024**3)))
JOB_TTL_SECONDS = max(1, int(os.getenv("DEMUCS_JOB_TTL_SECONDS", 3600)))
JOB_TIMEOUT_SECONDS = max(1, int(os.getenv("DEMUCS_JOB_TIMEOUT_SECONDS", 900)))
_active: Counter[Path] = Counter()
_processing: Optional[Path] = None
logger = logging.getLogger(__name__)

ALLOWED_STEMS = {"vocals", "drums", "bass", "other"}
JOB_ID_RE = re.compile(r"^[0-9a-f]{32}$")

@contextmanager
def hold_job(job: Path):
    _active[job] += 1
    try:
        yield
    finally:
        _active[job] -= 1
        if _active[job] == 0:
            del _active[job]


def job_bytes(job: Path) -> int:
    return sum(p.stat().st_size for p in job.rglob("*") if p.is_file() and not p.is_symlink())


def cleanup_jobs(*, now: Optional[float] = None, reserve: int = 0) -> bool:
    """Remove expired and then oldest completed jobs. Count pinned jobs toward the limit."""
    cutoff = (time.time() if now is None else now) - JOB_TTL_SECONDS
    total = reserve
    candidates = []
    for job in WORK_ROOT.iterdir():
        if not JOB_ID_RE.fullmatch(job.name) or job.is_symlink() or not job.is_dir():
            continue
        try:
            size = job_bytes(job)
            stamp = job.stat().st_mtime
        except FileNotFoundError:
            continue
        total += size
        if job not in _active:
            candidates.append((stamp, job, size))
    for stamp, job, size in sorted(candidates):
        if stamp > cutoff and total <= MAX_STORAGE_BYTES:
            break
        try:
            shutil.rmtree(job)
            total -= size
        except OSError:
            logger.exception("Could not remove expired job %s", job.name)
    return total <= MAX_STORAGE_BYTES


async def prune_periodically():
    while True:
        await asyncio.sleep(min(60, JOB_TTL_SECONDS))
        try:
            cleanup_jobs()
        except OSError:
            logger.exception("Could not inspect the Demucs work directory")


@asynccontextmanager
async def lifespan(_app):
    WORK_ROOT.mkdir(parents=True, exist_ok=True)
    cleanup_jobs()
    janitor = asyncio.create_task(prune_periodically())
    try:
        yield
    finally:
        janitor.cancel()
        with suppress(asyncio.CancelledError):
            await janitor


app = FastAPI(title="MusicApp Self-Hosted Demucs Stems Server", version="1.1.0", lifespan=lifespan)


def verify_bearer(authorization: Optional[str] = Header(default=None)) -> None:
    if not API_TOKEN:
        return
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Missing Bearer token")
    supplied = authorization[len("Bearer "):].strip()
    if not hmac.compare_digest(supplied, API_TOKEN):
        raise HTTPException(status_code=401, detail="Invalid Bearer token")


@app.get("/v1/health")
def health() -> dict:
    return {
        "status": "ok",
        "model": DEMUCS_MODEL,
        "auth_required": bool(API_TOKEN),
    }


async def read_upload(request: Request, job_dir: Path) -> Path:
    # Cap the incoming stream before multipart spooling, including chunked transfers.
    limit = MAX_UPLOAD_BYTES + 64 * 1024
    length = request.headers.get("content-length", "")
    if length.isdecimal() and int(length) > limit:
        raise HTTPException(413, "Upload too large")

    async def limited_stream():
        received = 0
        async for chunk in request.stream():
            received += len(chunk)
            if received > limit:
                raise HTTPException(413, "Upload too large")
            yield chunk

    try:
        form = await MultiPartParser(request.headers, limited_stream(), max_files=1, max_fields=0).parse()
    except MultiPartException as exc:
        raise HTTPException(400, "Invalid multipart upload") from exc
    try:
        file = form.get("file")
        if not isinstance(file, UploadFile) or not file.size:
            raise HTTPException(400, "A nonempty audio file is required")
        if file.size > MAX_UPLOAD_BYTES:
            raise HTTPException(413, "Upload too large")
        if not cleanup_jobs(reserve=file.size):
            raise HTTPException(507, "Insufficient space for upload")
        suffix = Path(file.filename or "track.wav").suffix.lower()
        if suffix not in {".wav", ".mp3", ".flac", ".m4a", ".aac", ".ogg", ".caf", ".opus"}:
            suffix = ".wav"
        source = job_dir / f"input{suffix}"
        with source.open("wb") as dst:
            while chunk := await file.read(1024 * 1024):
                dst.write(chunk)
        return source
    finally:
        await form.close()


async def run_demucs(source: Path, out_dir: Path, request: Request):
    proc = await asyncio.create_subprocess_exec(
        sys.executable, "-m", "demucs", "-n", DEMUCS_MODEL, "-o", str(out_dir), str(source),
        stdout=asyncio.subprocess.DEVNULL, stderr=None,
    )
    try:
        deadline = time.monotonic() + JOB_TIMEOUT_SECONDS
        while proc.returncode is None:
            if await request.is_disconnected():
                raise HTTPException(499, "Client disconnected")
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise HTTPException(504, "Separation timed out")
            try:
                await asyncio.wait_for(proc.wait(), timeout=min(0.5, remaining))
            except asyncio.TimeoutError:
                if job_bytes(source.parent) > MAX_STORAGE_BYTES or not cleanup_jobs():
                    raise HTTPException(507, "Output exceeds storage limit")
        if proc.returncode != 0:
            raise HTTPException(500, "Demucs failed. Check the server log.")
    finally:
        if proc.returncode is None:
            with suppress(ProcessLookupError):
                proc.terminate()
            try:
                await asyncio.wait_for(proc.wait(), timeout=3)
            except asyncio.TimeoutError:
                with suppress(ProcessLookupError):
                    proc.kill()
                await proc.wait()


@app.post("/v1/separate", dependencies=[Depends(verify_bearer)])
async def separate_audio(request: Request) -> dict:
    global _processing
    if _processing is not None:
        raise HTTPException(503, "A separation is running. Retry shortly.", headers={"Retry-After": "5"})
    job_id = uuid.uuid4().hex
    job_dir = WORK_ROOT / job_id
    _processing = job_dir
    completed = False
    try:
        with hold_job(job_dir):
            job_dir.mkdir(parents=True)
            source = await read_upload(request, job_dir)
            out_dir = job_dir / "out"
            await run_demucs(source, out_dir, request)
            source.unlink()
            stems_dir = out_dir / DEMUCS_MODEL / source.stem
            urls = {}
            for stem in sorted(ALLOWED_STEMS):
                path = stems_dir / f"{stem}.wav"
                if not path.is_file() or not path.stat().st_size:
                    raise HTTPException(500, f"Missing generated stem: {stem}.wav")
                urls[stem] = f"/v1/stems/{job_id}/{stem}.wav"
            if job_bytes(job_dir) > MAX_STORAGE_BYTES or not cleanup_jobs():
                raise HTTPException(507, "Insufficient storage for stems")
            os.utime(job_dir)
            completed = True
            return {"job_id": job_id, "model": DEMUCS_MODEL, "stems": urls}
    except OSError as exc:
        logger.exception("Separation failed for %s", job_id)
        raise HTTPException(500, "Separation I/O failure") from exc
    finally:
        _processing = None
        if not completed:
            shutil.rmtree(job_dir, ignore_errors=True)


class StemResponse(FileResponse):
    def __init__(self, job_dir: Path, **kwargs):
        super().__init__(**kwargs)
        self.job_dir = job_dir

    async def __call__(self, scope, receive, send):
        # Cover the whole send, including range requests, exceptions and disconnects.
        with hold_job(self.job_dir):
            await super().__call__(scope, receive, send)


@app.get("/v1/stems/{job_id}/{stem}.wav", dependencies=[Depends(verify_bearer)])
async def download_stem(job_id: str, stem: str) -> FileResponse:
    if not JOB_ID_RE.fullmatch(job_id) or stem not in ALLOWED_STEMS:
        raise HTTPException(400, "Invalid job_id or stem name")
    job = WORK_ROOT / job_id
    path = job / "out" / DEMUCS_MODEL / "input" / f"{stem}.wav"
    if job == _processing or not path.is_file() or job.stat().st_mtime <= time.time() - JOB_TTL_SECONDS:
        raise HTTPException(404, "Stem file not found or expired")
    return StemResponse(job, path=path, media_type="audio/wav", filename=f"{stem}.wav")


if __name__ == "__main__":
    host = os.environ.get("DEMUCS_HOST", "0.0.0.0")
    port = int(os.environ.get("DEMUCS_PORT", "8765"))
    uvicorn.run(app, host=host, port=port)
