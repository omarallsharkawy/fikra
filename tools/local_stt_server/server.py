"""FastAPI + WebSocket companion server for FIKRAH laptop-hosted local STT.

Binds strictly to 127.0.0.1:8765 for USB `adb reverse tcp:8765 tcp:8765`.
"""

from __future__ import annotations

import asyncio
import json
import shutil
import tempfile
import threading
import time
import uuid
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, File, HTTPException, Request, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.responses import JSONResponse, StreamingResponse

from .agreement import LocalAgreementStabilizer
from .chunker import (
    AudioChunk,
    SpeechSpan,
    decode_to_wav_16k_mono,
    pack_speech_chunks,
    read_wav_pcm16_slice,
    stitch_chunks,
    write_pcm16_wav,
)
from .config import load_config
from .engine import TranscribeEngine, pcm16_bytes_to_float32

cfg = load_config()
engine = TranscribeEngine(cfg)
_active_jobs: dict[str, threading.Event] = {}


@asynccontextmanager
async def lifespan(_app: FastAPI):
    cfg.tmp_dir.mkdir(parents=True, exist_ok=True)
    await asyncio.to_thread(engine.load)
    yield
    engine.close()


app = FastAPI(title="FIKRAH Local STT Companion", version="1.0.0", lifespan=lifespan)


def _sse(payload: dict) -> str:
    return f"data: {json.dumps(payload, ensure_ascii=False)}\n\n"


def _run_chunked_transcription(
    wav_path: Path,
    duration_s: float,
    work_dir: Path,
    cancel_event: threading.Event,
    on_progress=None,
) -> tuple[str, int]:
    """Segments a WAV via Silero VAD v6.2, transcribes sequentially, and stitches overlaps."""
    if duration_s > cfg.max_audio_minutes * 60:
        raise ValueError(f"Audio exceeds {cfg.max_audio_minutes} minutes limit.")
    spans = engine.detect_speech_spans(wav_path)
    if not spans:
        spans = [SpeechSpan(0.0, duration_s)]
    chunks = pack_speech_chunks(
        spans,
        target_sec=cfg.chunk_target_sec,
        max_sec=cfg.chunk_max_sec,
        overlap_sec=cfg.chunk_overlap_sec,
    )
    if not chunks:
        return "", 0

    completed: list[tuple[AudioChunk, str]] = []
    engine.active_cancel_event = cancel_event
    try:
        for chunk in chunks:
            if cancel_event.is_set():
                raise asyncio.CancelledError()
            slice_wav = work_dir / f"chunk_{chunk.index}.wav"
            try:
                read_wav_pcm16_slice(wav_path, chunk.start_s, chunk.end_s, slice_wav)
                text = ""
                for attempt in range(2):
                    if cancel_event.is_set():
                        raise asyncio.CancelledError()
                    try:
                        text = engine.transcribe_refine_wav(slice_wav)
                        break
                    except Exception:
                        if attempt == 1:
                            raise
                completed.append((chunk, text))
                merged = stitch_chunks(completed)
                if on_progress is not None:
                    on_progress(chunk.index + 1, len(chunks), merged)
            finally:
                slice_wav.unlink(missing_ok=True)
        return stitch_chunks(completed), len(chunks)
    finally:
        engine.active_cancel_event = None


@app.get("/health")
async def health() -> dict:
    return engine.health()


@app.delete("/v1/jobs/{job_id}")
async def cancel_job(job_id: str) -> dict:
    ev = _active_jobs.get(job_id)
    if ev is None:
        return {"cancelled": False, "job_id": job_id}
    ev.set()
    engine.cancel_active()
    return {"cancelled": True, "job_id": job_id}


@app.post("/v1/transcriptions")
async def transcribe_upload(request: Request, file: UploadFile = File(...)):
    accept = request.headers.get("accept", "")
    stream_sse = "text/event-stream" in accept
    job_id = uuid.uuid4().hex
    work_dir = Path(tempfile.mkdtemp(prefix=f"fikrah_stt_{job_id}_", dir=cfg.tmp_dir))
    input_path = work_dir / (Path(file.filename or "recording.m4a").name)
    wav_path = work_dir / "audio_16k.wav"
    cancel_event = threading.Event()
    _active_jobs[job_id] = cancel_event

    try:
        with input_path.open("wb") as out:
            while chunk := await file.read(1024 * 1024):
                out.write(chunk)
        duration_s = await asyncio.to_thread(decode_to_wav_16k_mono, input_path, wav_path)
    except Exception as err:
        _active_jobs.pop(job_id, None)
        shutil.rmtree(work_dir, ignore_errors=True)
        raise HTTPException(status_code=400, detail=f"Audio decode failed: {err}") from err

    if not stream_sse:
        started = time.perf_counter()
        try:
            text, count = await asyncio.to_thread(
                _run_chunked_transcription, wav_path, duration_s, work_dir, cancel_event
            )
            return JSONResponse(
                {
                    "text": text,
                    "chunks": count,
                    "duration_sec": round(duration_s, 2),
                    "elapsed_ms": int((time.perf_counter() - started) * 1000),
                    "job_id": job_id,
                }
            )
        except asyncio.CancelledError:
            raise HTTPException(status_code=499, detail="Cancelled")
        finally:
            _active_jobs.pop(job_id, None)
            shutil.rmtree(work_dir, ignore_errors=True)

    loop = asyncio.get_running_loop()
    queue: asyncio.Queue[dict | None] = asyncio.Queue()
    started = time.perf_counter()

    def push(evt: dict) -> None:
        loop.call_soon_threadsafe(queue.put_nowait, evt)

    def worker() -> None:
        try:
            push({"type": "ready", "live_device": engine.live_device, "refine_device": engine.refine_device, "job_id": job_id})
            text, count = _run_chunked_transcription(
                wav_path,
                duration_s,
                work_dir,
                cancel_event,
                on_progress=lambda done, total, partial: push(
                    {"type": "chunk_progress", "done": done, "total": total, "text": partial}
                ),
            )
            push(
                {
                    "type": "final",
                    "text": text,
                    "chunks": count,
                    "duration_sec": round(duration_s, 2),
                    "elapsed_ms": int((time.perf_counter() - started) * 1000),
                }
            )
        except asyncio.CancelledError:
            push({"type": "error", "code": "cancelled", "message": "Transcription cancelled."})
        except Exception as err:
            push({"type": "error", "code": "transcribe_failed", "message": str(err)})
        finally:
            _active_jobs.pop(job_id, None)
            shutil.rmtree(work_dir, ignore_errors=True)
            loop.call_soon_threadsafe(queue.put_nowait, None)

    threading.Thread(target=worker, daemon=True).start()

    async def event_gen():
        try:
            while True:
                item = await queue.get()
                if item is None:
                    break
                yield _sse(item)
        finally:
            cancel_event.set()

    return StreamingResponse(event_gen(), media_type="text/event-stream")


@app.websocket("/ws/live")
async def live_stream(ws: WebSocket) -> None:
    await ws.accept()
    work_dir = Path(tempfile.mkdtemp(prefix="fikrah_live_", dir=cfg.tmp_dir))
    full_pcm = bytearray()
    seg_pcm = bytearray()
    stabilizer = LocalAgreementStabilizer()
    seg_id = 0
    last_decode = 0.0
    cancel_event = threading.Event()
    started = time.perf_counter()

    try:
        await ws.send_json(
            {
                "type": "ready",
                "live_device": engine.live_device,
                "refine_device": engine.refine_device,
            }
        )
        while True:
            msg = await ws.receive()
            if msg["type"] == "websocket.disconnect":
                break
            if "bytes" in msg and msg["bytes"]:
                data = msg["bytes"]
                full_pcm.extend(data)
                seg_pcm.extend(data)
                # Cap rolling live window at 22s; longer utterances roll into next segment.
                min_bytes = int(cfg.live_min_speech_sec * cfg.sample_rate * 2)
                max_seg_bytes = int(22.0 * cfg.sample_rate * 2)
                now = time.monotonic()
                if len(seg_pcm) >= min_bytes and (now - last_decode) * 1000 >= cfg.live_decode_interval_ms:
                    last_decode = now
                    pcm_f32 = pcm16_bytes_to_float32(bytes(seg_pcm))
                    if await asyncio.to_thread(engine.has_recent_speech, pcm_f32):
                        hyp = await asyncio.to_thread(engine.transcribe_live_pcm, pcm_f32)
                        committed, tentative = stabilizer.update(hyp)
                        await ws.send_json(
                            {
                                "type": "delta",
                                "seg_id": seg_id,
                                "committed": committed,
                                "tentative": tentative,
                            }
                        )
                if len(seg_pcm) >= max_seg_bytes:
                    seg_wav = work_dir / f"seg_{seg_id}.wav"
                    await asyncio.to_thread(write_pcm16_wav, bytes(seg_pcm), seg_wav)
                    seg_text = await asyncio.to_thread(engine.transcribe_refine_wav, seg_wav)
                    seg_wav.unlink(missing_ok=True)
                    await ws.send_json({"type": "refined", "seg_id": seg_id, "text": seg_text})
                    seg_id += 1
                    seg_pcm.clear()
                    stabilizer.reset()
            elif "text" in msg and msg["text"]:
                try:
                    cmd = json.loads(msg["text"]).get("cmd")
                except json.JSONDecodeError:
                    continue
                if cmd == "cancel":
                    cancel_event.set()
                    engine.cancel_active()
                    break
                if cmd == "stop":
                    if not full_pcm:
                        await ws.send_json({"type": "final", "text": "", "duration_sec": 0.0, "elapsed_ms": 0})
                        break
                    full_wav = work_dir / "session_full.wav"
                    duration_s = await asyncio.to_thread(write_pcm16_wav, bytes(full_pcm), full_wav)
                    loop = asyncio.get_running_loop()

                    def emit_progress(done: int, total: int, partial: str) -> None:
                        asyncio.run_coroutine_threadsafe(
                            ws.send_json({"type": "chunk_progress", "done": done, "total": total, "text": partial}),
                            loop,
                        )

                    text, _ = await asyncio.to_thread(
                        _run_chunked_transcription,
                        full_wav,
                        duration_s,
                        work_dir,
                        cancel_event,
                        on_progress=emit_progress,
                    )
                    await ws.send_json(
                        {
                            "type": "final",
                            "text": text,
                            "duration_sec": round(duration_s, 2),
                            "elapsed_ms": int((time.perf_counter() - started) * 1000),
                        }
                    )
                    break
    except WebSocketDisconnect:
        cancel_event.set()
    except Exception as err:
        try:
            await ws.send_json({"type": "error", "code": "live_error", "message": str(err)})
        except Exception:
            pass
    finally:
        shutil.rmtree(work_dir, ignore_errors=True)
