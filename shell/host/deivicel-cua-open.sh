#!/usr/bin/env bash
# deivicel-cua-open.sh — abre o MCP stdio do Cua Driver já com o ambiente
# gráfico virtual do DeiviCel no rodin:
#   Xvfb :97 (1280x1600) + openbox + janela scrcpy "Android CUA" espelhando o
#   display virtual Android 12 (1220x2712, reduzido 2x para 610x1356 no
#   scrcpy) + daemon cua-driver do uid atual.
#
# O OpenCode (root) e o DSH (deivi) compartilham o mesmo Xvfb/janela, mas cada
# uid tem o seu daemon (o cua-driver rejeita clientes de outro uid).
#
# Uso normal (MCP):  cua-driver-mcp-open [--ensure] [args do `cua-driver mcp`]
#   --ensure  só garante o ambiente e sai (não abre o MCP).
# Somente root inicia Xvfb/openbox/scrcpy; o wrapper deivi espera o display
# já estar no ar (dsh-web-serve.sh chama o wrapper root --ensure antes de subir).
#
# Variáveis opcionais: CUA_DRIVER_OPEN_DISPLAY (:97), DEIVICEL_CUA_ANDROID_DISPLAY (12),
# ANDROID_SERIAL (127.0.0.1:5555), DEIVICEL_CUA_WIN_SIZE (610x1356),
# CUA_DRIVER_OPEN_HOME, CUA_DRIVER_RS_HOME.
set -euo pipefail

export CUA_DRIVER_RS_TELEMETRY_ENABLED=0
export CUA_DRIVER_RS_UPDATE_CHECK=0
BIN="${CUA_DRIVER_BIN:-/home/deivi/.local/opt/cua-driver/cua-driver}"
DISP="${CUA_DRIVER_OPEN_DISPLAY:-:97}"
DISP_NUM="${DISP#:}"
SCREEN="${CUA_DRIVER_SCREEN:-1280x1600x24}"
ANDROID_DISPLAY="${DEIVICEL_CUA_ANDROID_DISPLAY:-12}"
ANDROID_SERIAL="${ANDROID_SERIAL:-127.0.0.1:5555}"
WIN_SIZE="${DEIVICEL_CUA_WIN_SIZE:-610x1356}"
TITLE="Android CUA"

if [ "$(id -u)" = "0" ]; then
  BASE="${CUA_DRIVER_OPEN_HOME:-/home/deivi/.cache/tmp/opencode/cua-driver}"
  RS_HOME="${CUA_DRIVER_RS_HOME:-/home/deivi/.local/share/cua-driver}"
  XDG="${CUA_DRIVER_OPEN_XDG:-/tmp}"
  TMP="${TMPDIR:-/tmp}"
else
  BASE="${CUA_DRIVER_OPEN_HOME:-/home/deivi/.cache/tmp/cua-driver-deivi}"
  RS_HOME="${CUA_DRIVER_RS_HOME:-/home/deivi/.local/share/cua-driver-deivi}"
  XDG="${CUA_DRIVER_OPEN_XDG:-/home/deivi/.cache/xdg-deivi}"
  TMP="${TMPDIR:-/home/deivi/.cache/tmp}"
fi

mkdir -p "$BASE" "$RS_HOME" "$XDG" 2>/dev/null || true
if [ "$(id -u)" = "0" ]; then
  chmod 700 "$BASE" 2>/dev/null || true
else
  chmod 700 "$BASE" "$XDG" 2>/dev/null || true
fi

SOCKET="$BASE/daemon.sock"
PIDFILE="$BASE/daemon.pid"
LOCK="$BASE/lock"
exec 9>"$LOCK"
flock -w 20 9

daemon_alive() {
  [ -S "$SOCKET" ] && [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null
}

display_up() {
  DISPLAY="$DISP" xwininfo -root >/dev/null 2>&1
}

if [ "$(id -u)" = "0" ]; then
  # 1) Xvfb compartilhado no display virtual :97
  if ! display_up; then
    rm -f "/tmp/.X11-unix/X$DISP_NUM" "/tmp/.X${DISP_NUM}-lock" 2>/dev/null || true
    nohup Xvfb "$DISP" -screen 0 "$SCREEN" -nolisten tcp -ac >"$BASE/xvfb.log" 2>&1 9>&- &
    for _ in $(seq 1 100); do display_up && break; sleep 0.1; done
    if ! display_up; then
      echo "deivicel-cua: Xvfb $DISP não subiu" >&2
      tail -20 "$BASE/xvfb.log" >&2 2>/dev/null || true
      exit 1
    fi
  fi

  # 2) openbox (um WM por display; não duplica se já houver)
  if ! DISPLAY="$DISP" xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q 'window id'; then
    DISPLAY="$DISP" nohup openbox >"$BASE/openbox.log" 2>&1 9>&- &
    sleep 0.4
  fi

  # 3) janela scrcpy espelhando o display virtual Android (janela "Android CUA")
  if ! DISPLAY="$DISP" xwininfo -root -tree 2>/dev/null | grep -q "\"$TITLE\""; then
    if adb -s "$ANDROID_SERIAL" shell dumpsys display 2>/dev/null | grep -q "mDisplayId=$ANDROID_DISPLAY\b"; then
      W="${WIN_SIZE%x*}"; H="${WIN_SIZE#*x}"
      DISPLAY="$DISP" XDG_RUNTIME_DIR="$XDG" LIBGL_ALWAYS_SOFTWARE=1 \
        nohup scrcpy -s "$ANDROID_SERIAL" --display-id="$ANDROID_DISPLAY" --no-audio \
          --window-title="$TITLE" --window-width="$W" --window-height="$H" \
          >"$BASE/android-scrcpy.log" 2>&1 9>&- &
      sleep 1
    else
      echo "deivicel-cua: display Android $ANDROID_DISPLAY ausente; inicie o display virtual (VirtualDisplay-MCP vd_start)" >&2
    fi
  fi
else
  # deivi (DSH) não pode criar Xvfb em /tmp (root 700); espera o display do root
  for _ in $(seq 1 30); do display_up && break; sleep 0.1; done
  if ! display_up; then
    echo "deivicel-cua: display $DISP ausente; rode como root: cua-driver-mcp-open --ensure" >&2
    exit 1
  fi
fi

# 4) daemon cua-driver do uid atual (socket próprio)
if ! daemon_alive; then
  if [ -f "$PIDFILE" ]; then kill "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null || true; rm -f "$PIDFILE"; fi
  rm -f "$SOCKET"
  DISPLAY="$DISP" XDG_RUNTIME_DIR="$XDG" TMPDIR="$TMP" CUA_DRIVER_RS_HOME="$RS_HOME" \
    CUA_DRIVER_RS_TELEMETRY_ENABLED=0 CUA_DRIVER_RS_UPDATE_CHECK=0 \
    nohup dbus-run-session -- "$BIN" serve --socket "$SOCKET" --pid-file "$PIDFILE" --no-overlay \
    >"$BASE/daemon.log" 2>&1 9>&- &
  for _ in $(seq 1 150); do [ -S "$SOCKET" ] && daemon_alive && break; sleep 0.1; done
  if ! daemon_alive; then
    echo "cua-driver daemon failed to start" >&2
    tail -20 "$BASE/daemon.log" >&2 2>/dev/null || true
    exit 1
  fi
fi

exec 9>&-

if [ "${1:-}" = "--ensure" ]; then
  echo "cua-driver env ok: display=$DISP base=$BASE socket=$SOCKET"
  exit 0
fi

exec "$BIN" mcp --socket "$SOCKET" "$@"
