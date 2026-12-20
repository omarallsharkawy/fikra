"""FastAPI + WebSocket companion server for FIKRAH laptop-hosted local STT.

Binds strictly to 127.0.0.1:8765 for USB `adb reverse tcp:8765 tcp:8765`.
"""

from __future__ import annotations

import asyncio
import hmac
import json
import logging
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
    ensure_full_audio_coverage,
    pack_speech_chunks,
    read_wav_pcm16_slice,
    stitch_chunks,
    write_pcm16_wav,
)
from .config import load_config
from .engine import TranscribeEngine, pcm16_bytes_to_float32

logger = logging.getLogger("uvicorn.error")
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


def _normalize_mode(raw: str | None) -> str:
    value = (raw or "hybrid").strip().lower()
    return value if value in ("hybrid", "nano", "2b") else "hybrid"


def _safe_log(msg: str, *args) -> None:
    try:
        logger.info(msg, *args)
    except OSError:
        pass


def _transcribe_slice_resilient(
    wav_path: Path,
    work_dir: Path,
    start_s: float,
    end_s: float,
    cancel_event: threading.Event,
    *,
    mode: str,
    tag: str,
    depth: int = 0,
) -> tuple[str, str]:
    """Transcribes [start_s, end_s], auto-splitting in half if the model repeats/truncates."""
    if cancel_event.is_set():
        raise asyncio.CancelledError()
    slice_wav = work_dir / f"chunk_{tag}_d{depth}.wav"
    status = "ok"
    text = ""
    try:
        read_wav_pcm16_slice(wav_path, start_s, end_s, slice_wav)
        for attempt in range(2):
            if cancel_event.is_set():
                raise asyncio.CancelledError()
            try:
                if hasattr(engine, "transcribe_refine_wav_with_status"):
                    text, trunc = engine.transcribe_refine_wav_with_status(slice_wav, mode=mode)
                else:
                    text, trunc = engine.transcribe_refine_wav(slice_wav, mode=mode), None
                status = trunc or "ok"
                break
            except Exception as err:
                status = f"err:{type(err).__name__}"
                if attempt == 1:
                    _safe_log("[transcribe] slice %s [%.1f-%.1fs] error: %s", tag, start_s, end_s, err)
                    return "", status
    finally:
        slice_wav.unlink(missing_ok=True)

    # Auto-split looping/truncated chunks (e.g. songs, choruses, fast Arabic) down to ~5s halves.
    span_s = end_s - start_s
    if status in ("repetition", "truncated") and span_s > 6.0 and depth < 2:
        mid = (start_s + end_s) / 2.0
        half_overlap = 0.5
        _safe_log(
            "[transcribe] slice %s [%.1f-%.1fs] hit %s -> splitting into 2 halves",
            tag,
            start_s,
            end_s,
            status,
        )
        left_text, left_status = _transcribe_slice_resilient(
            wav_path, work_dir, start_s, min(end_s, mid + half_overlap), cancel_event,
            mode=mode, tag=f"{tag}a", depth=depth + 1,
        )
        right_text, right_status = _transcribe_slice_resilient(
            wav_path, work_dir, max(start_s, mid - half_overlap), end_s, cancel_event,
            mode=mode, tag=f"{tag}b", depth=depth + 1,
        )
        merged = stitch_chunks([
            (AudioChunk(0, start_s, mid + half_overlap, overlaps_prev=False), left_text),
            (AudioChunk(1, mid - half_overlap, end_s, overlaps_prev=True), right_text),
        ])
        if merged.strip():
            return merged, f"split({left_status}+{right_status})"
    return text, status


def _run_chunked_transcription(
    wav_path: Path,
    duration_s: float,
    work_dir: Path,
    cancel_event: threading.Event,
    on_progress=None,
    mode: str = "hybrid",
    vad_mode: str = "auto",
    job_id: str = "",
) -> tuple[str, int]:
    """Segments a WAV via Silero VAD v6.2 + full-coverage fallback, then stitches overlaps."""
    if duration_s > cfg.max_audio_minutes * 60:
        raise ValueError(f"Audio exceeds {cfg.max_audio_minutes} minutes limit.")
    use_vad = (vad_mode or "auto").strip().lower() != "off"
    if use_vad:
        raw_spans = engine.detect_speech_spans(wav_path)
        spans = ensure_full_audio_coverage(raw_spans, wav_path, duration_s)
        if not spans:
            spans = [SpeechSpan(0.0, duration_s)]
    else:
        raw_spans = []
        spans = [SpeechSpan(0.0, duration_s)]
    chunks = pack_speech_chunks(
        spans,
        target_sec=cfg.chunk_target_sec,
        max_sec=cfg.chunk_max_sec,
        overlap_sec=cfg.chunk_overlap_sec,
    )
    job_tag = job_id[:8] if job_id else "job"
    _safe_log(
        "[transcribe] %s duration=%.1fs vad_mode=%s vad_spans=%d covered_spans=%d chunks=%d max_sec=%.1f overlap=%.1f mode=%s",
        job_tag,
        duration_s,
        vad_mode,
        len(raw_spans),
        len(spans),
        len(chunks),
        cfg.chunk_max_sec,
        cfg.chunk_overlap_sec,
        mode,
    )
    if not chunks:
        return "", 0

    started = time.perf_counter()
    completed: list[tuple[AudioChunk, str]] = []
    engine.active_cancel_event = cancel_event
    try:
        for chunk in chunks:
            if cancel_event.is_set():
                _safe_log("[transcribe] %s CANCELLED before chunk %d/%d", job_tag, chunk.index + 1, len(chunks))
                raise asyncio.CancelledError()
            t0 = time.perf_counter()
            text, status = _transcribe_slice_resilient(
                wav_path,
                work_dir,
                chunk.start_s,
                chunk.end_s,
                cancel_event,
                mode=mode,
                tag=f"{job_tag}_{chunk.index}",
            )
            elapsed_ms = int((time.perf_counter() - t0) * 1000)
            _safe_log(
                "[transcribe] %s chunk %d/%d [%.1f-%.1fs] status=%s chars=%d elapsed=%dms",
                job_tag,
                chunk.index + 1,
                len(chunks),
                chunk.start_s,
                chunk.end_s,
                status,
                len(text),
                elapsed_ms,
            )
            completed.append((chunk, text))
            merged = stitch_chunks(completed)
            if on_progress is not None:
                on_progress(chunk.index + 1, len(chunks), merged)
        final_text = stitch_chunks(completed)
        _safe_log(
            "[transcribe] %s DONE chunks=%d total_chars=%d elapsed=%dms",
            job_tag,
            len(chunks),
            len(final_text),
            int((time.perf_counter() - started) * 1000),
        )
        return final_text, len(chunks)
    finally:
        engine.active_cancel_event = None


def _is_loopback_host(host: str | None) -> bool:
    return host in ("127.0.0.1", "::1", "localhost")


def _token_ok(supplied: str | None, *, client_host: str | None = None) -> bool:
    if client_host is not None and _is_loopback_host(client_host):
        return True
    expected = cfg.auth_token
    if not expected:
        return True
    if not supplied:
        return False
    return hmac.compare_digest(supplied.strip(), expected)


@app.get("/health")
async def health(request: Request, token: str = "") -> dict:
    report = engine.health()
    report["lan_enabled"] = cfg.lan_enabled
    report["auth_required"] = bool(cfg.auth_token)
    supplied = request.headers.get("x-fikrah-token") or token or request.query_params.get("token")
    host = request.client.host if request.client else None
    report["token_valid"] = _token_ok(supplied, client_host=host)
    return report


@app.delete("/v1/jobs/{job_id}")
async def cancel_job(request: Request, job_id: str) -> dict:
    host = request.client.host if request.client else None
    if not _token_ok(request.headers.get("x-fikrah-token") or request.query_params.get("token"), client_host=host):
        raise HTTPException(status_code=401, detail="Invalid or missing pairing token.")
    ev = _active_jobs.get(job_id)
    if ev is None:
        return {"cancelled": False, "job_id": job_id}
    ev.set()
    engine.cancel_active()
    return {"cancelled": True, "job_id": job_id}


@app.post("/v1/transcriptions")
async def transcribe_upload(
    request: Request,
    file: UploadFile = File(...),
    mode: str = "hybrid",
    vad_mode: str = "auto",
):
    host = request.client.host if request.client else None
    if not _token_ok(request.headers.get("x-fikrah-token") or request.query_params.get("token"), client_host=host):
        raise HTTPException(status_code=401, detail="Invalid or missing pairing token.")
    selected_mode = _normalize_mode(mode)
    selected_vad = "off" if (vad_mode or "auto").strip().lower() == "off" else "auto"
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
                _run_chunked_transcription, wav_path, duration_s, work_dir, cancel_event, None, selected_mode, selected_vad, job_id
            )
            return JSONResponse(
                {
                    "text": text,
                    "chunks": count,
                    "mode": selected_mode,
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
                mode=selected_mode,
                vad_mode=selected_vad,
                job_id=job_id,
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
    host = ws.client.host if ws.client else None
    supplied = ws.query_params.get("token") or ws.headers.get("x-fikrah-token")
    if not _token_ok(supplied, client_host=host):
        await ws.close(code=4401, reason="Invalid or missing pairing token")
        return
    await ws.accept()
    mode = _normalize_mode(ws.query_params.get("mode"))
    work_dir = Path(tempfile.mkdtemp(prefix="fikrah_live_", dir=cfg.tmp_dir))
    full_pcm = bytearray()
    seg_pcm = bytearray()
    stabilizer = LocalAgreementStabilizer()
    seg_id = 0
    bytes_per_sec = cfg.sample_rate * 2
    min_bytes = int(cfg.live_min_speech_sec * bytes_per_sec)
    soft_max_bytes = int(cfg.live_soft_max_sec * bytes_per_sec)
    hard_max_bytes = int(cfg.live_hard_max_sec * bytes_per_sec)
    min_commit_bytes = int(1.2 * bytes_per_sec)
    cancel_event = threading.Event()
    stop_event = asyncio.Event()
    dirty_event = asyncio.Event()
    send_lock = asyncio.Lock()
    refine_queue: asyncio.Queue[tuple[int, bytes, str] | None] = asyncio.Queue()
    refined_segments: dict[int, str] = {}
    last_hyp = ""
    started = time.perf_counter()

    async def send_json(payload: dict) -> None:
        async with send_lock:
            if not cancel_event.is_set():
                await ws.send_json(payload)

    def _join_refined() -> str:
        return " ".join(refined_segments[k].strip() for k in sorted(refined_segments) if refined_segments[k].strip())

    async def commit_and_queue_segment(raw_bytes: bytes, fallback_text: str) -> None:
        nonlocal seg_id, last_hyp
        cur_id = seg_id
        locked = stabilizer.force_commit_all(fallback_text)
        await send_json({"type": "delta", "seg_id": cur_id, "committed": locked, "tentative": ""})
        if mode == "nano":
            if locked:
                refined_segments[cur_id] = locked
                await send_json({"type": "refined", "seg_id": cur_id, "text": locked})
        else:
            await refine_queue.put((cur_id, raw_bytes, locked))
        seg_id += 1
        seg_pcm.clear()
        stabilizer.reset()
        last_hyp = ""

    async def refine_worker() -> None:
        while True:
            item = await refine_queue.get()
            if item is None:
                refine_queue.task_done()
                break
            sid, raw_bytes, fallback_text = item
            try:
                if cancel_event.is_set():
                    continue
                pcm_f32 = pcm16_bytes_to_float32(raw_bytes)
                text = await asyncio.to_thread(engine.transcribe_refine_pcm, pcm_f32, mode=mode)
                final_seg = text.strip() or fallback_text.strip()
                if final_seg:
                    refined_segments[sid] = final_seg
                    await send_json({"type": "refined", "seg_id": sid, "text": final_seg})
            except Exception:
                if fallback_text.strip():
                    refined_segments[sid] = fallback_text.strip()
                    await send_json({"type": "refined", "seg_id": sid, "text": fallback_text.strip()})
            finally:
                refine_queue.task_done()

    async def decode_worker() -> None:
        nonlocal last_hyp
        interval_s = max(0.15, cfg.live_decode_interval_ms / 1000.0)
        pre_speech_cap_bytes = int(0.6 * bytes_per_sec)
        while not stop_event.is_set() and not cancel_event.is_set():
            try:
                await asyncio.wait_for(dirty_event.wait(), timeout=interval_s)
            except asyncio.TimeoutError:
                pass
            dirty_event.clear()
            if stop_event.is_set() or cancel_event.is_set():
                break
            if len(seg_pcm) < min_bytes:
                continue
            snapshot = bytes(seg_pcm)
            pcm_f32 = pcm16_bytes_to_float32(snapshot)
            has_speech = await asyncio.to_thread(engine.has_any_speech, pcm_f32)
            # Never decode or commit pure silence (prevents hallucinated words like "صح" at start).
            if not has_speech and not last_hyp:
                if len(seg_pcm) > pre_speech_cap_bytes:
                    del seg_pcm[:-pre_speech_cap_bytes]
                continue
            silence_s = await asyncio.to_thread(engine.trailing_silence_sec, pcm_f32)
            natural_pause = last_hyp and len(snapshot) >= min_commit_bytes and silence_s >= cfg.live_pause_commit_sec
            soft_break = has_speech and len(snapshot) >= soft_max_bytes and silence_s >= 0.25
            hard_break = has_speech and len(snapshot) >= hard_max_bytes
            if natural_pause or soft_break or hard_break:
                await commit_and_queue_segment(snapshot, last_hyp)
                continue
            if has_speech and silence_s < 0.9:
                hyp = await asyncio.to_thread(engine.transcribe_live_pcm, pcm_f32, mode=mode)
                if hyp:
                    last_hyp = hyp
                    committed, tentative = stabilizer.update(hyp)
                    await send_json(
                        {
                            "type": "delta",
                            "seg_id": seg_id,
                            "committed": committed,
                            "tentative": tentative,
                        }
                    )
            await asyncio.sleep(interval_s)

    refiner_task = asyncio.create_task(refine_worker())
    decoder_task = asyncio.create_task(decode_worker())
    try:
        await send_json(
            {
                "type": "ready",
                "live_device": engine.live_device,
                "refine_device": engine.refine_device,
                "mode": mode,
            }
        )
        while True:
            msg = await ws.receive()
            if msg["type"] == "websocket.disconnect":
                cancel_event.set()
                break
            if "bytes" in msg and msg["bytes"]:
                data = msg["bytes"]
                full_pcm.extend(data)
                seg_pcm.extend(data)
                dirty_event.set()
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
                    stop_event.set()
                    dirty_event.set()
                    await decoder_task
                    if not full_pcm:
                        await send_json({"type": "final", "text": "", "duration_sec": 0.0, "elapsed_ms": 0})
                        break
                    if len(seg_pcm) >= int(0.25 * bytes_per_sec):
                        tail_f32 = pcm16_bytes_to_float32(bytes(seg_pcm))
                        if last_hyp or await asyncio.to_thread(engine.has_any_speech, tail_f32):
                            await commit_and_queue_segment(bytes(seg_pcm), last_hyp)
                    await refine_queue.put(None)
                    await refine_queue.join()
                    await refiner_task
                    final_text = _join_refined()
                    duration_s = len(full_pcm) / float(bytes_per_sec)
                    await send_json(
                        {
                            "type": "final",
                            "text": final_text,
                            "duration_sec": round(duration_s, 2),
                            "elapsed_ms": int((time.perf_counter() - started) * 1000),
                        }
                    )
                    break
    except WebSocketDisconnect:
        cancel_event.set()
    except Exception as err:
        try:
            await send_json({"type": "error", "code": "live_error", "message": str(err)})
        except Exception:
            pass
    finally:
        stop_event.set()
        dirty_event.set()
        if not decoder_task.done():
            decoder_task.cancel()
        if not refiner_task.done():
            try:
                refine_queue.put_nowait(None)
            except asyncio.QueueFull:
                pass
            refiner_task.cancel()
        await asyncio.gather(decoder_task, refiner_task, return_exceptions=True)
        shutil.rmtree(work_dir, ignore_errors=True)
