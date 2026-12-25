#!/usr/bin/env python3
"""Minimal self-hosted LAN Demucs (htdemucs) 4-track stems server for MusicApp.

Quick start:
    pip install fastapi uvicorn python-multipart demucs
    export DEMUCS_API_TOKEN="your-secret-token"   # optional Bearer auth
    python3 docs/stems-server/demucs_server.py
"""

from __future__ import annotations

import hmac
import os
import re
import shutil
import subprocess
import sys
import tempfile
import uuid
from pathlib import Path
from typing import Optional

from fastapi import Depends, FastAPI, File, Header, HTTPException, UploadFile
from fastapi.responses import FileResponse
import uvicorn

DEMUCS_MODEL = os.environ.get("DEMUCS_MODEL", "htdemucs")
API_TOKEN = os.environ.get("DEMUCS_API_TOKEN", "").strip()
WORK_ROOT = Path(os.environ.get("DEMUCS_WORK_DIR", Path(tempfile.gettempdir()) / "musicapp_demucs"))
WORK_ROOT.mkdir(parents=True, exist_ok=True)

ALLOWED_STEMS = {"vocals", "drums", "bass", "other"}
JOB_ID_RE = re.compile(r"^[0-9a-f]{32}$")

app = FastAPI(title="MusicApp Self-Hosted Demucs Stems Server", version="1.0.0")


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


@app.post("/v1/separate", dependencies=[Depends(verify_bearer)])
async def separate_audio(file: UploadFile = File(...)) -> dict:
    job_id = uuid.uuid4().hex
    job_dir = WORK_ROOT / job_id
    out_dir = job_dir / "out"
    job_dir.mkdir(parents=True, exist_ok=True)

    suffix = Path(file.filename or "track.wav").suffix.lower()
    if suffix not in {".wav", ".mp3", ".flac", ".m4a", ".aac", ".ogg", ".caf"}:
        suffix = ".wav"
    input_path = job_dir / f"input{suffix}"

    with input_path.open("wb") as dst:
        shutil.copyfileobj(file.file, dst)

    cmd = [sys.executable, "-m", "demucs", "-n", DEMUCS_MODEL, "-o", str(out_dir), str(input_path)]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        shutil.rmtree(job_dir, ignore_errors=True)
        detail = (proc.stderr or proc.stdout or "demucs execution failed").strip()[-400:]
        raise HTTPException(status_code=500, detail=detail)

    stems_dir = out_dir / DEMUCS_MODEL / input_path.stem
    stem_urls: dict[str, str] = {}
    for stem in sorted(ALLOWED_STEMS):
        stem_path = stems_dir / f"{stem}.wav"
        if not stem_path.is_file():
            shutil.rmtree(job_dir, ignore_errors=True)
            raise HTTPException(status_code=500, detail=f"Missing generated stem: {stem}.wav")
        stem_urls[stem] = f"/v1/stems/{job_id}/{stem}.wav"

    return {
        "job_id": job_id,
        "model": DEMUCS_MODEL,
        "stems": stem_urls,
    }


@app.get("/v1/stems/{job_id}/{stem}.wav", dependencies=[Depends(verify_bearer)])
def download_stem(job_id: str, stem: str) -> FileResponse:
    if not JOB_ID_RE.match(job_id) or stem not in ALLOWED_STEMS:
        raise HTTPException(status_code=400, detail="Invalid job_id or stem name")
    stem_path = WORK_ROOT / job_id / "out" / DEMUCS_MODEL / "input" / f"{stem}.wav"
    if not stem_path.is_file():
        raise HTTPException(status_code=404, detail="Stem file not found")
    return FileResponse(path=stem_path, media_type="audio/wav", filename=f"{stem}.wav")


if __name__ == "__main__":
    host = os.environ.get("DEMUCS_HOST", "0.0.0.0")
    port = int(os.environ.get("DEMUCS_PORT", "8765"))
    uvicorn.run(app, host=host, port=port)
