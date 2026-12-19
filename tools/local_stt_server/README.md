# FIKRAH Laptop-Hosted Local STT Companion

Runs **modern 2026 Arabic + English code-switching STT** locally on your laptop and streams inline live captions (solid committed text + dimmed tentative tail) directly into the FIKRAH phone app over USB `adb reverse`.

## Models Used (Zero PyTorch / Zero Docker)
- **Live preview (`~27–40 ms` / window on RTX 4060 CUDA):** `cohere-transcribe-2.0-nano-Q8_0.gguf` (`504 MB`, `10.42%` Arabic error in `transcribe.cpp v0.6.0` catalog).
- **Voice Activity Detection (`~55 ms` / 25 s on CPU):** `/home/omar/.t3/userdata/speech/models/silero-vad-v6.2-F32.gguf` (`1.2 MB`, reused **in-place**).
- **Accuracy refine (short & long recordings):** `/home/omar/.t3/userdata/speech/models/cohere-transcribe-arabic-07-2026-Q8_0.gguf` (`2.3 GB`, reused **in-place**; auto-uses CUDA when `>= 3.2 GB` VRAM is free, else falls back cleanly to CPU).

## Quick Start
```bash
chmod +x tools/local_stt_server/start.sh
./tools/local_stt_server/start.sh
# Optional: prompt before pausing llama-server so Cohere 2B uses full RTX 4060 CUDA speed:
./tools/local_stt_server/start.sh --free-vram
```

Then on your phone: **Settings → Local STT (Laptop) → On → Test Connection** (`http://127.0.0.1:8765`).

## Endpoints
- `GET /health` — runtime devices, VRAM free, model readiness, warnings.
- `WS /ws/live` — binary 16 kHz mono PCM16 frames up; JSON `ready`, `delta` (`committed` + `tentative`), `refined`, `chunk_progress`, `final`, `error` down.
- `POST /v1/transcriptions` — multipart audio upload for short/long recordings (supports `Accept: text/event-stream` progress).
- `DELETE /v1/jobs/{job_id}` — cancels an active chunked transcription.

## Tests
```bash
tools/local_stt_server/.venv/bin/python -m pytest tools/local_stt_server/tests/ -v
```
