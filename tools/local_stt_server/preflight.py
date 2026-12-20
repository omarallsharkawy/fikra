"""Hardware, model, disk, and VRAM preflight checks (never kills processes)."""

from __future__ import annotations

import shutil
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

from .config import ServerConfig


@dataclass(frozen=True)
class GpuHolder:
    pid: int
    process_name: str
    used_mb: int


@dataclass(frozen=True)
class PreflightReport:
    ffmpeg_ok: bool
    refine_model_ok: bool
    live_model_ok: bool
    vad_model_ok: bool
    free_disk_mb: int
    gpu_name: str | None
    vram_total_mb: int | None
    vram_free_mb: int | None
    gpu_holders: list[GpuHolder] = field(default_factory=list)
    recommended_live_device: str = "cpu"
    recommended_refine_device: str = "cpu"
    warnings: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return (
            self.ffmpeg_ok
            and (self.refine_model_ok or self.live_model_ok)
            and self.free_disk_mb >= 200
        )

    def to_dict(self) -> dict:
        return {
            "ok": self.ok,
            "ffmpeg_ok": self.ffmpeg_ok,
            "refine_model_ok": self.refine_model_ok,
            "live_model_ok": self.live_model_ok,
            "vad_model_ok": self.vad_model_ok,
            "free_disk_mb": self.free_disk_mb,
            "gpu_name": self.gpu_name,
            "vram_total_mb": self.vram_total_mb,
            "vram_free_mb": self.vram_free_mb,
            "gpu_holders": [
                {"pid": h.pid, "process_name": h.process_name, "used_mb": h.used_mb}
                for h in self.gpu_holders
            ],
            "recommended_live_device": self.recommended_live_device,
            "recommended_refine_device": self.recommended_refine_device,
            "warnings": self.warnings,
        }


def _query_gpu() -> tuple[str | None, int | None, int | None, list[GpuHolder]]:
    if shutil.which("nvidia-smi") is None:
        return None, None, None, []
    try:
        out = subprocess.check_output(
            [
                "nvidia-smi",
                "--query-gpu=name,memory.total,memory.free",
                "--format=csv,noheader,nounits",
            ],
            text=True,
            timeout=5,
        ).strip()
        if not out:
            return None, None, None, []
        name, total_s, free_s = [part.strip() for part in out.splitlines()[0].split(",")[:3]]
        holders: list[GpuHolder] = []
        apps_out = subprocess.check_output(
            [
                "nvidia-smi",
                "--query-compute-apps=pid,process_name,used_memory",
                "--format=csv,noheader,nounits",
            ],
            text=True,
            timeout=5,
        ).strip()
        for line in apps_out.splitlines():
            parts = [p.strip() for p in line.split(",")]
            if len(parts) >= 3 and parts[0].isdigit() and parts[2].isdigit():
                exe = parts[1].split()[0] if parts[1].strip() else "unknown"
                holders.append(GpuHolder(int(parts[0]), Path(exe).name, int(parts[2])))
        return name, int(total_s), int(free_s), holders
    except (OSError, ValueError, subprocess.SubprocessError):
        return None, None, None, []


def run_preflight(cfg: ServerConfig) -> PreflightReport:
    cfg.tmp_dir.mkdir(parents=True, exist_ok=True)
    disk = shutil.disk_usage(cfg.tmp_dir)
    free_disk_mb = disk.free // (1024 * 1024)
    ffmpeg_ok = shutil.which("ffmpeg") is not None
    refine_ok = cfg.refine_model_path.is_file()
    live_ok = cfg.live_model_path.is_file()
    vad_ok = cfg.vad_model_path.is_file()
    gpu_name, vram_total, vram_free, holders = _query_gpu()
    warnings: list[str] = []

    if not ffmpeg_ok:
        warnings.append("ffmpeg not found on PATH.")
    if not refine_ok:
        warnings.append(f"Refine model missing: {cfg.refine_model_path}")
    if not live_ok:
        warnings.append(f"Live preview model missing: {cfg.live_model_path}")
    if not vad_ok:
        warnings.append(f"Silero VAD missing: {cfg.vad_model_path}; using RMS energy fallback.")
    if free_disk_mb < cfg.min_free_disk_mb:
        warnings.append(f"Low disk space: {free_disk_mb} MB free (< {cfg.min_free_disk_mb} MB).")

    def pick_device(min_vram_mb: int, label: str) -> str:
        if cfg.device == "cpu":
            return "cpu"
        if vram_free is not None and vram_free >= min_vram_mb:
            return "cuda"
        if cfg.device == "cuda":
            warnings.append(
                f"{label}: requested CUDA but only {vram_free} MiB free (< {min_vram_mb} MiB). "
                "Pause VRAM holders (e.g., llama-server) or set FIKRAH_STT_DEVICE=cpu."
            )
            return "cuda"
        if vram_free is not None:
            top = ", ".join(f"{h.process_name}({h.pid}:{h.used_mb}MiB)" for h in holders[:3])
            warnings.append(
                f"{label}: using CPU ({vram_free} MiB VRAM free < {min_vram_mb} MiB needed). "
                f"GPU holders: {top or 'none'}."
            )
        return "cpu"

    live_dev = pick_device(cfg.min_cuda_vram_mb_for_nano, "live-nano")
    # If both models load on CUDA at once, require room for 2B + headroom.
    refine_needed = cfg.min_cuda_vram_mb_for_2b + (
        cfg.min_cuda_vram_mb_for_nano // 2 if live_dev == "cuda" and live_ok else 0
    )
    refine_dev = pick_device(refine_needed, "refine-cohere-2b")

    return PreflightReport(
        ffmpeg_ok=ffmpeg_ok,
        refine_model_ok=refine_ok,
        live_model_ok=live_ok,
        vad_model_ok=vad_ok,
        free_disk_mb=free_disk_mb,
        gpu_name=gpu_name,
        vram_total_mb=vram_total,
        vram_free_mb=vram_free,
        gpu_holders=holders,
        recommended_live_device=live_dev,
        recommended_refine_device=refine_dev,
        warnings=warnings,
    )
