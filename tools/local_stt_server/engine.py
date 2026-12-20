"""Single-process transcribe.cpp v0.6.0 wrapper with Silero VAD & VRAM guard."""

from __future__ import annotations

import array
import re
import threading
import wave
from pathlib import Path
from typing import Sequence

import transcribe_cpp

from .chunker import SpeechSpan, rms_speech_spans
from .config import ServerConfig
from .preflight import PreflightReport, run_preflight

_MARKER_TOKEN = re.compile(r"@@@\S+")


def clean_transcript(text: str | None) -> str:
    """Strips Cohere special non-speech tokens (e.g. '@@@فراغ') and normalizes whitespace."""
    if not text:
        return ""
    cleaned = _MARKER_TOKEN.sub(" ", text)
    return " ".join(cleaned.split()).strip()


def pcm16_bytes_to_float32(pcm_bytes: bytes) -> array.array:
    """Converts little-endian signed 16-bit PCM bytes into normalized [-1.0, 1.0] float32 array."""
    usable = len(pcm_bytes) - (len(pcm_bytes) % 2)
    samples = array.array("h")
    samples.frombytes(pcm_bytes[:usable])
    inv = 1.0 / 32768.0
    return array.array("f", (s * inv for s in samples))


def read_wav_float32(wav_path: Path) -> tuple[array.array, int]:
    with wave.open(str(wav_path), "rb") as wf:
        sr = wf.getframerate()
        raw = wf.readframes(wf.getnframes())
    return pcm16_bytes_to_float32(raw), sr


class TranscribeEngine:
    """Owns Silero VAD v6.2, Cohere Transcribe 2.0 Nano (live), and Cohere Arabic 2B (refine)."""

    def __init__(self, cfg: ServerConfig) -> None:
        self.cfg = cfg
        self.preflight: PreflightReport = run_preflight(cfg)
        self._lock = threading.Lock()
        self._vad_model: transcribe_cpp.Model | None = None
        self._vad_session: transcribe_cpp.VadSession | None = None
        self._live_model: transcribe_cpp.Model | None = None
        self._live_session: transcribe_cpp.Session | None = None
        self._refine_model: transcribe_cpp.Model | None = None
        self._refine_session: transcribe_cpp.Session | None = None
        self.live_device: str = "cpu"
        self.refine_device: str = "cpu"
        self.active_cancel_event: threading.Event | None = None

    def load(self) -> None:
        """Loads models according to VRAM preflight (never silently OOMs)."""
        with self._lock:
            self.preflight = run_preflight(self.cfg)
            if self.preflight.vad_model_ok and self._vad_model is None:
                self._vad_model = transcribe_cpp.Model(str(self.cfg.vad_model_path), backend="cpu")
                self._vad_session = self._vad_model.vad_session()

            if self.preflight.live_model_ok and self._live_model is None:
                self.live_device = self._load_with_fallback(
                    role="live",
                    model_path=self.cfg.live_model_path,
                    preferred=self.preflight.recommended_live_device,
                )

            if self.preflight.refine_model_ok and self._refine_model is None:
                self.refine_device = self._load_with_fallback(
                    role="refine",
                    model_path=self.cfg.refine_model_path,
                    preferred=self.preflight.recommended_refine_device,
                )

    def _load_with_fallback(self, *, role: str, model_path: Path, preferred: str) -> str:
        candidates: Sequence[str] = ("cuda", "cpu") if preferred == "cuda" else ("cpu",)
        last_err: Exception | None = None
        for backend in candidates:
            try:
                model = transcribe_cpp.Model(str(model_path), backend=backend)
                session = model.session(n_threads=8 if backend == "cpu" else 0)
                if role == "live":
                    self._live_model = model
                    self._live_session = session
                else:
                    self._refine_model = model
                    self._refine_session = session
                return backend
            except Exception as err:
                last_err = err
                if backend == "cuda":
                    self.preflight.warnings.append(
                        f"{role}: CUDA load failed ({err}); falling back to CPU."
                    )
        raise RuntimeError(f"Failed to load {role} model {model_path}: {last_err}")

    def close(self) -> None:
        with self._lock:
            for attr in (
                "_live_session",
                "_live_model",
                "_refine_session",
                "_refine_model",
                "_vad_session",
                "_vad_model",
            ):
                obj = getattr(self, attr)
                if obj is not None:
                    try:
                        obj.close()
                    except Exception:
                        pass
                    setattr(self, attr, None)

    @property
    def live_ready(self) -> bool:
        return self._live_session is not None

    @property
    def refine_ready(self) -> bool:
        return self._refine_session is not None

    @property
    def vad_ready(self) -> bool:
        return self._vad_session is not None

    def health(self) -> dict:
        fresh = run_preflight(self.cfg)
        return {
            "ok": fresh.ffmpeg_ok and (self.live_ready or self.refine_ready),
            "live_device": self.live_device,
            "refine_device": self.refine_device,
            "live_model_ready": self.live_ready,
            "refine_model_ready": self.refine_ready,
            "vad_model_ready": self.vad_ready,
            "vram_free_mb": fresh.vram_free_mb,
            "vram_total_mb": fresh.vram_total_mb,
            "gpu_name": fresh.gpu_name,
            "free_disk_mb": fresh.free_disk_mb,
            "limits": {
                "live": {
                    "max_audio_ms": getattr(getattr(self._live_session, "limits", None), "effective_max_audio_ms", None),
                    "n_ctx": getattr(getattr(self._live_session, "limits", None), "effective_n_ctx", None),
                },
                "refine": {
                    "max_audio_ms": getattr(getattr(self._refine_session, "limits", None), "effective_max_audio_ms", None),
                    "n_ctx": getattr(getattr(self._refine_session, "limits", None), "effective_n_ctx", None),
                },
            },
            "warnings": self.preflight.warnings,
            "gpu_holders": [
                {"pid": h.pid, "process_name": h.process_name, "used_mb": h.used_mb}
                for h in fresh.gpu_holders
            ],
        }

    def detect_speech_spans(self, wav_path: Path) -> list[SpeechSpan]:
        """Detects speech spans using Silero VAD v6.2 (CPU, ~55ms / 25s) or RMS fallback."""
        if self._vad_session is None:
            return rms_speech_spans(wav_path)
        pcm, sr = read_wav_float32(wav_path)
        if not pcm:
            return []
        with self._lock:
            result = self._vad_session.run(
                pcm,
                min_speech_ms=250,
                min_silence_ms=420,
                speech_pad_ms=150,
                max_speech_ms=int(self.cfg.chunk_max_sec * 1000),
            )
        return [
            SpeechSpan(seg.start_sample / float(sr), seg.end_sample / float(sr))
            for seg in result.segments
            if seg.end_sample > seg.start_sample
        ]

    def has_any_speech(self, pcm_f32: array.array, *, min_rms: float = 0.006) -> bool:
        """True only when audio contains both non-trivial energy and real speech (blocks silence hallucinations)."""
        if not pcm_f32 or len(pcm_f32) < int(self.cfg.sample_rate * 0.2):
            return False
        rms = (sum(x * x for x in pcm_f32) / len(pcm_f32)) ** 0.5
        if rms < min_rms:
            return False
        if self._vad_session is not None:
            with self._lock:
                res = self._vad_session.run(pcm_f32, min_speech_ms=160, min_silence_ms=180)
            return len(res.segments) > 0
        return True

    def trailing_silence_sec(self, pcm_f32: array.array) -> float:
        """Returns seconds elapsed since the last detected speech in the trailing 2.5s window."""
        if not pcm_f32:
            return 0.0
        window_n = min(len(pcm_f32), int(self.cfg.sample_rate * 2.5))
        tail = pcm_f32[-window_n:]
        if self._vad_session is not None:
            with self._lock:
                res = self._vad_session.run(tail, min_speech_ms=160, min_silence_ms=180)
            if not res.segments:
                return window_n / float(self.cfg.sample_rate)
            last_end = max(seg.end_sample for seg in res.segments)
            return max(0.0, (window_n - last_end) / float(self.cfg.sample_rate))
        # RMS fallback split into 100ms frames.
        frame = int(self.cfg.sample_rate * 0.1)
        for end in range(window_n, 0, -frame):
            start = max(0, end - frame)
            seg = tail[start:end]
            rms = (sum(x * x for x in seg) / len(seg)) ** 0.5
            if rms >= 0.008:
                return (window_n - end) / float(self.cfg.sample_rate)
        return window_n / float(self.cfg.sample_rate)

    def has_recent_speech(self, pcm_f32: array.array) -> bool:
        """Fast speech check on the trailing live window to avoid decoding pure silence."""
        if not pcm_f32:
            return False
        tail = pcm_f32[-min(len(pcm_f32), 16000) :]
        return self.has_any_speech(tail)

    def transcribe_live_pcm(self, pcm_f32: array.array, *, mode: str = "hybrid") -> str:
        """Ultra-fast live pass on Cohere 2.0 Nano (CUDA ~27-40ms) or 2B when mode='2b'."""
        if mode == "2b":
            session = self._refine_session or self._live_session
            style = "default"
        else:
            session = self._live_session or self._refine_session
            style = "clean" if session is self._live_session else "default"
        if session is None or len(pcm_f32) < 2400:
            return ""
        with self._lock:
            res = session.run(
                pcm_f32,
                language=self.cfg.language,
                transcript_style=style,
                timestamps="none",
            )
        return clean_transcript(res.text)

    def transcribe_refine_pcm_with_status(
        self, pcm_f32: array.array, *, mode: str = "hybrid"
    ) -> tuple[str, str | None]:
        """Runs high-accuracy STT and preserves partial text on truncation/repetition."""
        if mode == "nano":
            session = self._live_session or self._refine_session
            style = "clean" if session is self._live_session else "default"
        else:
            session = self._refine_session or self._live_session
            style = "default"
        if session is None or len(pcm_f32) < 1600:
            return "", None
        try:
            with self._lock:
                res = session.run(
                    pcm_f32,
                    language=self.cfg.language,
                    transcript_style=style,
                    timestamps="none",
                )
            return clean_transcript(res.text), None
        except transcribe_cpp.OutputRepetition as err:
            partial = getattr(err, "partial_result", None)
            text = clean_transcript(getattr(partial, "text", None)) if partial is not None else ""
            return text, "repetition"
        except transcribe_cpp.OutputTruncated as err:
            partial = getattr(err, "partial_result", None)
            text = clean_transcript(getattr(partial, "text", None)) if partial is not None else ""
            return text, "truncated"

    def transcribe_refine_pcm(self, pcm_f32: array.array, *, mode: str = "hybrid") -> str:
        """High-accuracy Arabic + English pass directly from float32 PCM (avoids disk WAV I/O)."""
        text, _status = self.transcribe_refine_pcm_with_status(pcm_f32, mode=mode)
        return text

    def transcribe_refine_wav_with_status(
        self, wav_path: Path, *, mode: str = "hybrid"
    ) -> tuple[str, str | None]:
        """Runs high-accuracy STT on a WAV file and reports truncation/repetition status."""
        pcm, _ = read_wav_float32(wav_path)
        return self.transcribe_refine_pcm_with_status(pcm, mode=mode)

    def transcribe_refine_wav(self, wav_path: Path, *, mode: str = "hybrid") -> str:
        """High-accuracy Arabic + English code-switching pass on Cohere Arabic 2B Q8_0."""
        text, _status = self.transcribe_refine_wav_with_status(wav_path, mode=mode)
        return text

    def cancel_active(self) -> None:
        if self.active_cancel_event is not None:
            self.active_cancel_event.set()
        for s in (self._refine_session, self._live_session):
            if s is not None:
                try:
                    s.cancel()
                except Exception:
                    pass
