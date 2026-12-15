#!/usr/bin/env bash
# install-dsh-stt-groq.sh — instala/atualiza o provider Groq Whisper Large V3
# Turbo no perfil DSH Web (idempotente). Roda como root no chroot.
set -euo pipefail

DSH_USER="${DSH_WEB_USER:-deivi}"
PROFILE="${DSH_PROFILE:-web}"
PROF="/home/${DSH_USER}/.dsh/profiles/${PROFILE}"
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${HERE}/deivicel-stt-groq.mjs"

[ -f "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }
[ -d "$PROF" ] || { echo "missing profile dir $PROF" >&2; exit 1; }

mkdir -p "${PROF}/plugins"
install -o "$DSH_USER" -g "$DSH_USER" -m 644 "$SRC" "${PROF}/plugins/deivicel-stt-groq.mjs"

python3 - "$PROF" <<'PY'
import json, pathlib, sys
prof = pathlib.Path(sys.argv[1])
pkg = prof / 'package.json'
data = json.loads(pkg.read_text())
bundles = data.setdefault('dsh', {}).setdefault('profile', {}).setdefault('bundles', [])
voice = '@deepseek-ai/dsh-experimental-voice-input-bundle'
if voice not in bundles:
    bundles.append(voice)
pkg.write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n')

patch = prof / 'cordis.patch.yml'
text = patch.read_text()
if 'speech-to-text-groq' not in text:
    old = '''- id: speech-to-text
  name: "@deepseek-ai/dsh-experimental-speech-to-text"
  config:
    autoOrder:
      - deepseek-asr
      - sensevoice-local
    defaultProvider: sensevoice-local
'''
    new = '''- id: speech-to-text
  name: "@deepseek-ai/dsh-experimental-speech-to-text"
  config:
    autoOrder:
      - groq-whisper
      - deepseek-asr
      - sensevoice-local
    defaultProvider: groq-whisper
    language: pt
- insert:
    - id: speech-to-text-groq
      name: ./plugins/deivicel-stt-groq.mjs
      config:
        providerId: groq-whisper
        model: whisper-large-v3-turbo
'''
    if old in text:
        text = text.replace(old, new)
    else:
        # Perfil sem o bloco antigo: substitui/insere usando marcador no fim.
        text = text.rstrip() + '\n' + '''- insert:
    - id: speech-to-text-groq
      name: ./plugins/deivicel-stt-groq.mjs
      config:
        providerId: groq-whisper
        model: whisper-large-v3-turbo
'''
    patch.write_text(text)
print('profile patched:', prof)
PY

chown "${DSH_USER}:${DSH_USER}" "${PROF}/package.json" "${PROF}/cordis.patch.yml"
chmod 600 "${PROF}/package.json" "${PROF}/cordis.patch.yml" 2>/dev/null || true
echo "STT Groq instalado em ${PROF}. Reinicie o dsh-web para aplicar (dsh-web-serve.sh após kill do pid)."
