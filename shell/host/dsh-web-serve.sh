#!/usr/bin/env bash
# dsh-web-serve.sh — sobe o DSH Web em porta fixa no chroot Arch e entrega o
# token de lançamento ao DeiviCel Shell pelo arquivo privado do app.
# Roda como root (via arch-enter); o node do DSH roda como usuário deivi.
set -euo pipefail
umask 077

PORT="${DSH_WEB_PORT:-3080}"
DSH_USER="${DSH_WEB_USER:-deivi}"
APP_PKG="${DEIVICEL_APP_PKG:-io.github.deivisan.deivicel}"
STATE_DIR="/home/${DSH_USER}/.dsh-web"
LOG="${STATE_DIR}/web.log"
PIDFILE="${STATE_DIR}/web.pid"
APP_DATA="/mnt/data-android/data/${APP_PKG}"
URLFILE="${APP_DATA}/files/dsh-web.url"

mkdir -p "$STATE_DIR"
chown "${DSH_USER}:${DSH_USER}" "$STATE_DIR"
chmod 700 "$STATE_DIR"

running=0
if [ -f "$PIDFILE" ]; then
  old_pid=$(cat "$PIDFILE" 2>/dev/null || true)
  if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
    running=1
  fi
fi

if [ "$running" -eq 0 ]; then
  rm -f "$PIDFILE"
  # Garante o ambiente CUA Driver (Xvfb :97 + janela scrcpy "Android CUA" do
  # display virtual 12 + daemon root) para o DSH/Chief usar as ferramentas MCP.
  if [ -x "/home/${DSH_USER}/.local/bin/cua-driver-mcp-open" ]; then
    "/home/${DSH_USER}/.local/bin/cua-driver-mcp-open" --ensure >/dev/null 2>&1 || true
  fi
  : > "$LOG"
  mkdir -p "/home/${DSH_USER}/.cache/tmp"
  chown "${DSH_USER}:${DSH_USER}" "/home/${DSH_USER}/.cache" "/home/${DSH_USER}/.cache/tmp" 2>/dev/null || true
  chmod 700 "/home/${DSH_USER}/.cache/tmp" 2>/dev/null || true
  chown "${DSH_USER}:${DSH_USER}" "$LOG"
  # Carrega ~/.secrets/env só no processo filho (STT/TTS: GROQ_API_KEY,
  # CARTESIA_API_KEY, ELEVENLABS_API_KEY), sem imprimir valores nem passá-los
  # na linha de comando. DSH_PERMISSION_MODE default = danger-full-access (YOLO).
  setsid nohup runuser -u "$DSH_USER" -- \
    env HOME="/home/${DSH_USER}" \
        DSH_HOME="/home/${DSH_USER}/.dsh" \
        TMPDIR="/home/${DSH_USER}/.cache/tmp" \
        DSH_PERMISSION_MODE="${DSH_PERMISSION_MODE:-danger-full-access}" \
        PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    sh -c "cd /home/${DSH_USER} && { set -a; . '/home/${DSH_USER}/.secrets/env' >/dev/null 2>&1 || true; set +a; }; export PATH='/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'; echo \$\$ > '${PIDFILE}' && exec dsh web --host 127.0.0.1 --port ${PORT} --no-open" \
    >>"$LOG" 2>&1 </dev/null &
  sleep 0.5
  [ -f "$PIDFILE" ] && chown "${DSH_USER}:${DSH_USER}" "$PIDFILE" 2>/dev/null || true
  [ -f "$PIDFILE" ] && chmod 600 "$PIDFILE" 2>/dev/null || true
fi

url=""
for _ in $(seq 1 80); do
  if [ -f "$LOG" ]; then
    url=$(grep -aoE "http://127\.0\.0\.1:${PORT}/\?token=[A-Za-z0-9._~%+=-]+" "$LOG" 2>/dev/null | tail -1 || true)
    [ -n "$url" ] && break
  fi
  sleep 0.5
done

if [ -z "$url" ]; then
  echo "dsh-web: token URL not found in $LOG yet" >&2
  exit 1
fi

if [ -d "$APP_DATA" ]; then
  if mkdir -p "$APP_DATA/files" 2>/dev/null; then
    tmp="${URLFILE}.tmp.$$"
    if printf '%s\n' "$url" > "$tmp" 2>/dev/null; then
      chown --reference="$APP_DATA" "$APP_DATA/files" 2>/dev/null || true
      chown --reference="$APP_DATA" "$tmp" 2>/dev/null || true
      chmod 600 "$tmp" 2>/dev/null || true
      mv -f "$tmp" "$URLFILE"
      chown --reference="$APP_DATA" "$URLFILE" 2>/dev/null || true
    else
      rm -f "$tmp"
    fi
  fi
fi

echo "dsh-web ready on 127.0.0.1:${PORT} (urlfile=$([ -f "$URLFILE" ] && echo ok || echo pending))"
