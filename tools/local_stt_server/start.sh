#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
VENV_PY="$SCRIPT_DIR/.venv/bin/python"
LAN_MODE=0
FREE_VRAM=0
for arg in "$@"; do
  case "$arg" in
    --lan) LAN_MODE=1 ;;
    --free-vram) FREE_VRAM=1 ;;
  esac
done

PORT="${FIKRAH_STT_PORT:-8765}"
if [[ "$LAN_MODE" -eq 1 ]]; then
  HOST="${FIKRAH_STT_HOST:-0.0.0.0}"
  export FIKRAH_STT_LAN=1
  TOKEN_FILE="$SCRIPT_DIR/.lan_token"
  if [[ -z "${FIKRAH_STT_TOKEN:-}" ]]; then
    if [[ -s "$TOKEN_FILE" ]]; then
      FIKRAH_STT_TOKEN="$(tr -d '[:space:]' < "$TOKEN_FILE")"
    else
      FIKRAH_STT_TOKEN="$("$VENV_PY" -c 'import secrets; print(secrets.token_hex(6))')"
      umask 077
      printf '%s\n' "$FIKRAH_STT_TOKEN" > "$TOKEN_FILE"
      chmod 600 "$TOKEN_FILE"
    fi
  fi
  export FIKRAH_STT_TOKEN
else
  HOST="${FIKRAH_STT_HOST:-127.0.0.1}"
fi
export FIKRAH_STT_HOST="$HOST"
export FIKRAH_STT_PORT="$PORT"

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

if [[ "$FREE_VRAM" -eq 1 ]]; then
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

echo "USB endpoint: http://127.0.0.1:${PORT}"
if [[ "$LAN_MODE" -eq 1 ]]; then
  LAN_IPS="$(ip -4 -o addr show scope global 2>/dev/null | awk '{split($4,a,"/"); print $2, a[1]}' || true)"
  if [[ -n "$LAN_IPS" ]]; then
    while read -r iface addr; do
      echo "Wi-Fi/LAN endpoint (${iface}): http://${addr}:${PORT}"
    done <<< "$LAN_IPS"
  else
    echo "Wi-Fi LAN endpoint: http://<your-laptop-ip>:${PORT}"
  fi
  echo "Pairing token: ${FIKRAH_STT_TOKEN}"
  if [[ -r /etc/ufw/ufw.conf ]] && grep -q '^ENABLED=yes' /etc/ufw/ufw.conf 2>/dev/null; then
    if [[ -r /etc/ufw/user.rules ]] && ! grep -qE "dport ${PORT}.*192\.168\.0\.0/16|wlp0s20f3.*dport ${PORT}|dport ${PORT}.*wlp0s20f3" /etc/ufw/user.rules 2>/dev/null; then
      echo "ℹ UFW is active — for phone hotspot / other Wi-Fi subnets run once: sudo ufw allow from 192.168.0.0/16 to any port ${PORT} proto tcp"
    fi
  fi
fi
echo "Starting server on http://${HOST}:${PORT} ..."
exec "$VENV_PY" -m uvicorn tools.local_stt_server.server:app --host "$HOST" --port "$PORT"
