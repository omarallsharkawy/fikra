"""Configuration for FIKRAH laptop-hosted local STT server.

Reuses already-downloaded Cohere Transcribe Arabic 2B and Silero VAD v6.2
weights in-place (never copies them) to preserve disk space.
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

DEFAULT_SERVER_DIR = Path(__file__).resolve().parent
DEFAULT_COHERE_ARABIC_2B = Path(
    "/home/omar/.t3/userdata/speech/models/cohere-transcribe-arabic-07-2026-Q8_0.gguf"
)
DEFAULT_SILERO_VAD = Path(
    "/home/omar/.t3/userdata/speech/models/silero-vad-v6.2-F32.gguf"
)
DEFAULT_LIVE_NANO = DEFAULT_SERVER_DIR / "models" / "cohere-transcribe-2.0-nano-Q8_0.gguf"


@dataclass(frozen=True)
class ServerConfig:
    host: str
    port: int
    device: str  # "auto" | "cuda" | "cpu"
    refine_model_path: Path
    live_model_path: Path
    vad_model_path: Path
    tmp_dir: Path
    language: str
    min_cuda_vram_mb_for_2b: int
    min_cuda_vram_mb_for_nano: int
    min_free_disk_mb: int
    max_audio_minutes: int
    chunk_target_sec: float
    chunk_max_sec: float
    chunk_overlap_sec: float
    pause_commit_sec: float
    live_decode_interval_ms: int
    live_min_speech_sec: float
    live_pause_commit_sec: float
    live_soft_max_sec: float
    live_hard_max_sec: float
    auth_token: str = ""
    sample_rate: int = 16000

    @property
    def lan_enabled(self) -> bool:
        return self.host in ("0.0.0.0", "::") or os.environ.get("FIKRAH_STT_LAN", "").strip() == "1"


def load_config() -> ServerConfig:
    return ServerConfig(
        host=os.environ.get("FIKRAH_STT_HOST", "127.0.0.1"),
        port=int(os.environ.get("FIKRAH_STT_PORT", "8765")),
        device=os.environ.get("FIKRAH_STT_DEVICE", "auto").strip().lower(),
        refine_model_path=Path(
            os.environ.get("FIKRAH_STT_REFINE_MODEL", str(DEFAULT_COHERE_ARABIC_2B))
        ),
        live_model_path=Path(
            os.environ.get("FIKRAH_STT_LIVE_MODEL", str(DEFAULT_LIVE_NANO))
        ),
        vad_model_path=Path(
            os.environ.get("FIKRAH_STT_VAD_MODEL", str(DEFAULT_SILERO_VAD))
        ),
        tmp_dir=Path(os.environ.get("FIKRAH_STT_TMP_DIR", str(DEFAULT_SERVER_DIR / "tmp"))),
        language=os.environ.get("FIKRAH_STT_LANGUAGE", "ar").strip().lower(),
        min_cuda_vram_mb_for_2b=int(os.environ.get("FIKRAH_STT_MIN_VRAM_2B_MB", "3200")),
        min_cuda_vram_mb_for_nano=int(os.environ.get("FIKRAH_STT_MIN_VRAM_NANO_MB", "1100")),
        min_free_disk_mb=int(os.environ.get("FIKRAH_STT_MIN_DISK_MB", "500")),
        max_audio_minutes=int(os.environ.get("FIKRAH_STT_MAX_MINUTES", "60")),
        chunk_target_sec=float(os.environ.get("FIKRAH_STT_CHUNK_TARGET_SEC", "16.0")),
        chunk_max_sec=float(os.environ.get("FIKRAH_STT_CHUNK_MAX_SEC", "20.0")),
        chunk_overlap_sec=float(os.environ.get("FIKRAH_STT_CHUNK_OVERLAP_SEC", "1.0")),
        pause_commit_sec=float(os.environ.get("FIKRAH_STT_PAUSE_COMMIT_SEC", "1.0")),
        live_decode_interval_ms=int(os.environ.get("FIKRAH_STT_LIVE_INTERVAL_MS", "220")),
        live_min_speech_sec=float(os.environ.get("FIKRAH_STT_LIVE_MIN_SPEECH_SEC", "0.22")),
        live_pause_commit_sec=float(os.environ.get("FIKRAH_STT_LIVE_PAUSE_COMMIT_SEC", "0.85")),
        live_soft_max_sec=float(os.environ.get("FIKRAH_STT_LIVE_SOFT_MAX_SEC", "12.0")),
        live_hard_max_sec=float(os.environ.get("FIKRAH_STT_LIVE_HARD_MAX_SEC", "18.0")),
        auth_token=os.environ.get("FIKRAH_STT_TOKEN", "").strip(),
    )
