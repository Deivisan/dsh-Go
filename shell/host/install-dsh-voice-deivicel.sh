#!/usr/bin/env bash
# install-dsh-voice-deivicel.sh — instala/atualiza a pilha de voz DeiviCel no
# perfil DSH Web (idempotente):
#   STT Groq Whisper Large V3 Turbo com fallback automático Cartesia/ElevenLabs
#   TTS Cartesia Sonic (pt-BR) + ElevenLabs (provider alternativo)
#   bundle oficial de leitura em voz alta (read-aloud)
#   Modo conversa por voz + fallback "Reenviar áudio" (patch dos clientes oficiais)
#   limites de gravação 300 s / 10 MiB no api-speech-to-text
# Roda como root no chroot (o servidor DSH roda como deivi).
set -euo pipefail

DSH_USER="${DSH_WEB_USER:-deivi}"
PROFILE="${DSH_PROFILE:-web}"
PROF="/home/${DSH_USER}/.dsh/profiles/${PROFILE}"
HERE="$(cd "$(dirname "$0")" && pwd)"

for f in deivicel-stt-groq.mjs deivicel-tts.mjs install-dsh-stt-groq.sh \
         patch-dsh-voice-client.py patch-dsh-read-aloud-auto.py; do
  [ -f "${HERE}/${f}" ] || { echo "missing ${HERE}/${f}" >&2; exit 1; }
done
[ -d "$PROF" ] || { echo "missing profile dir $PROF" >&2; exit 1; }

TS=$(date +%Y%m%d-%H%M%S)
cp -a "${PROF}/package.json" "${PROF}/package.json.bak-${TS}" 2>/dev/null || true
cp -a "${PROF}/cordis.patch.yml" "${PROF}/cordis.patch.yml.bak-${TS}" 2>/dev/null || true

# 1) STT provider + bundle de voz + config speech-to-text no perfil
bash "${HERE}/install-dsh-stt-groq.sh"

# 2) TTS provider
mkdir -p "${PROF}/plugins"
install -o "$DSH_USER" -g "$DSH_USER" -m 644 "${HERE}/deivicel-tts.mjs" "${PROF}/plugins/deivicel-tts.mjs"

# 3) bundles, configs de TTS/limites e entrada do provider TTS
python3 - "$PROF" <<'PY'
import json, pathlib, sys

prof = pathlib.Path(sys.argv[1])

# package.json — read-aloud bundle
pkg = prof / 'package.json'
data = json.loads(pkg.read_text())
bundles = data.setdefault('dsh', {}).setdefault('profile', {}).setdefault('bundles', [])
for bundle in ('@deepseek-ai/dsh-experimental-voice-input-bundle', '@deepseek-ai/dsh-read-aloud-bundle'):
    if bundle not in bundles:
        bundles.append(bundle)
pkg.write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n')

patch = prof / 'cordis.patch.yml'
text = patch.read_text()

def find_block(lines, ident):
    for i, line in enumerate(lines):
        if line.strip() == f'- id: {ident}':
            j = i + 1
            while j < len(lines) and (lines[j].startswith((' ', '\t')) or not lines[j].strip()):
                j += 1
            return i, j
    return None

def replace_block(lines, ident, block):
    pos = find_block(lines, ident)
    new_lines = block.splitlines(keepends=True)
    if pos is None:
        if lines and lines[-1].strip():
            lines.append('\n')
        if lines and lines[-1].strip() != '':
            lines.append('\n')
        lines.extend(new_lines)
    else:
        i, j = pos
        # preserva linhas em branco no fim do bloco antigo
        trailing = [l for l in lines[i:j] if not l.strip()]
        lines[i:j] = new_lines + trailing
    return lines

lines = text.splitlines(keepends=True)

# provider TTS dentro do bloco "- insert:" existente (depois do STT Groq)
if 'text-to-speech-deivicel' not in text:
    anchor = (
        '    - id: speech-to-text-groq\n'
        '      name: ./plugins/deivicel-stt-groq.mjs\n'
        '      config:\n'
        '        providerId: groq-whisper\n'
        '        model: whisper-large-v3-turbo\n'
    )
    addition = (
        '    - id: text-to-speech-deivicel\n'
        '      name: ./plugins/deivicel-tts.mjs\n'
        '      config:\n'
        '        cartesiaModel: sonic-3.5\n'
        '        cartesiaLanguage: pt\n'
        '        elevenModel: eleven_flash_v2_5\n'
    )
    joined = ''.join(lines)
    if anchor in joined:
        joined = joined.replace(anchor, anchor + addition, 1)
    else:
        joined = joined.rstrip() + '\n- insert:\n' + addition
    lines = joined.splitlines(keepends=True)

# text-to-speech: usa Cartesia se ainda estiver no provider DeepSeek padrão
pos = find_block(lines, 'text-to-speech')
existing = ''.join(lines[pos[0]:pos[1]]) if pos else ''
if not ('cartesia-tts' in existing or 'elevenlabs-tts' in existing):
    lines = replace_block(lines, 'text-to-speech', (
        '- id: text-to-speech\n'
        '  name: "@deepseek-ai/dsh-text-to-speech"\n'
        '  config:\n'
        '    defaultProvider: cartesia-tts\n'
        '    voice: larissa\n'
    ))

# api-speech-to-text: limites ampliados (300 s / 10 MiB)
lines = replace_block(lines, 'api-speech-to-text', (
    '- id: api-speech-to-text\n'
    '  name: "@deepseek-ai/dsh-experimental-api-speech-to-text"\n'
    '  config:\n'
    '    maxAudioBytes: 10485760\n'
    '    maxDurationSeconds: 300\n'
))

patch.write_text(''.join(lines))
print('voice profile patched:', prof)
PY

chown "${DSH_USER}:${DSH_USER}" "${PROF}/package.json" "${PROF}/cordis.patch.yml"
chmod 600 "${PROF}/package.json" "${PROF}/cordis.patch.yml" 2>/dev/null || true

# 4) patches dos clientes oficiais (idempotentes; picks o client.js do cache npx)
python3 "${HERE}/patch-dsh-voice-client.py"
python3 "${HERE}/patch-dsh-read-aloud-auto.py"

echo "Voz DeiviCel instalada em ${PROF}."
echo "Reinicie o dsh-web para aplicar: kill \$(cat ~/.dsh-web/web.pid) e rode shell/host/dsh-web-serve.sh."
echo "Chaves esperadas em ~/.secrets/env: GROQ_API_KEY, CARTESIA_API_KEY, ELEVENLABS_API_KEY."
