#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
VENV_PY="$SCRIPT_DIR/.venv/bin/python"
PORT="${FIKRAH_STT_PORT:-8765}"
HOST="${FIKRAH_STT_HOST:-127.0.0.1}"

if [[ ! -x "$VENV_PY" ]]; then
  echo "Missing venv at $VENV_PY" >&2
  exit 1
fi

cd "$REPO_ROOT"
echo "=== FIKRAH Local STT Preflight ==="
"$VENV_PY" - <<'EOF'
import json
from tools.local_stt_server.config import load_config
from tools.local_stt_server.preflight import run_preflight
report = run_preflight(load_config())
print(json.dumps(report.to_dict(), indent=2, ensure_ascii=False))
EOF

if command -v adb >/dev/null 2>&1; then
  if adb devices | awk 'NR>1 && $2=="device"{found=1} END{exit !found}'; then
    adb reverse "tcp:${PORT}" "tcp:${PORT}" && echo "✓ adb reverse tcp:${PORT} -> tcp:${PORT} active"
  else
    echo "ℹ No USB Android device detected yet (run: adb reverse tcp:${PORT} tcp:${PORT} when plugged in)."
  fi
fi

if [[ "${1:-}" == "--free-vram" ]]; then
  if systemctl --user is-active --quiet neural-llama.service 2>/dev/null; then
    echo "Found neural-llama.service holding VRAM."
    read -r -p "Stop neural-llama.service so Cohere Arabic 2B can run on CUDA? [y/N] " ans
    if [[ "$ans" =~ ^[Yy]$ ]]; then
      systemctl --user stop neural-llama.service
      sleep 2
    fi
  else
    LLAMA_PID="$(pgrep -f 'llama-server.*Gemma' || true)"
    if [[ -n "$LLAMA_PID" ]]; then
      echo "Found llama-server holding VRAM (PID: $LLAMA_PID)."
      read -r -p "Stop it so Cohere Arabic 2B can run on CUDA? [y/N] " ans
      if [[ "$ans" =~ ^[Yy]$ ]]; then
        kill "$LLAMA_PID"
        sleep 2
      fi
    fi
  fi
fi

echo "Starting server on http://${HOST}:${PORT} ..."
exec "$VENV_PY" -m uvicorn tools.local_stt_server.server:app --host "$HOST" --port "$PORT"
