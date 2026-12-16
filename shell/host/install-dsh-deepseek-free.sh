#!/usr/bin/env bash
# install-dsh-deepseek-free.sh — tira o DSH Web / DS Bot do perfil web das
# rotas próprias da DeepSeek original (conta, API key, voz ASR/TTS, busca/fetch
# API, import de chat, branding oficial, serviços DeepSeek do DS Bot) e liga a
# busca DeiviCel (Exa → Tavily → Firecrawl) como provedor padrão do `ctx.web`.
#
# Idempotente e reversível: faz backup em ~/.dsh/backups/deepseek-free-<TS>/
# e em *.bak-deivicel-deepseek-free. Roda como root no chroot; o DSH roda como
# deivi. Reinicie o dsh-web depois (kill $(cat ~/.dsh-web/web.pid) +
# shell/host/dsh-web-serve.sh).
set -euo pipefail

DSH_USER="${DSH_WEB_USER:-deivi}"
PROFILE="${DSH_PROFILE:-web}"
HOME_DIR="/home/${DSH_USER}"
DSH_HOME_DIR="${HOME_DIR}/.dsh"
PROF="${DSH_HOME_DIR}/profiles/${PROFILE}"
DSBOT="${PROF}/node_modules/ds-bot"
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${HERE}/deivicel-websearch.mjs"

[ -f "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }
[ -d "$PROF" ] || { echo "missing profile dir $PROF" >&2; exit 1; }

TS=$(date +%Y%m%d-%H%M%S)
BK="${DSH_HOME_DIR}/backups/deepseek-free-${TS}"
mkdir -p "$BK"
for f in "${PROF}/cordis.patch.yml" "${PROF}/package.json" "${DSH_HOME_DIR}/bot/state.json" \
         "${DSBOT}/index.js" "${DSBOT}/client.js" "${DSBOT}/src/host/provider-presets.js"; do
  [ -f "$f" ] || continue
  rel="${f#${HOME_DIR}/}"
  mkdir -p "${BK}/$(dirname "$rel")"
  cp -a "$f" "${BK}/${rel}"
done
chmod -R go-rwx "$BK" 2>/dev/null || true
echo "backup: $BK"

# 1) plugin de busca DeiviCel no perfil
mkdir -p "${PROF}/plugins"
install -o "$DSH_USER" -g "$DSH_USER" -m 644 "$SRC" "${PROF}/plugins/deivicel-websearch.mjs"

# 2) cordis.patch.yml — sem plugins DeepSeek originais; busca DeiviCel; voz só DeiviCel
python3 - "$PROF" <<'PY'
import pathlib, sys

prof = pathlib.Path(sys.argv[1])
patch = prof / 'cordis.patch.yml'
lines = patch.read_text().splitlines(keepends=True)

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
        trailing = [l for l in lines[i:j] if not l.strip()]
        lines[i:j] = new_lines + trailing
    return lines

# Blocos que só existem para falar com a API/conta original da DeepSeek.
DISABLED = [
    'deepseek-llm-api-extensions',
    'session-log-deepseek',
    'plugin-package-inventory-deepseek',
    'deepseek-account',
    'deepseek-auth',
    'llm-deepseek',
    'llm-deepseek-account',
    'web-search-deepseek',
    'web-deepseek-api',
    'speech-to-text-deepseek',
    'text-to-speech-deepseek',
    'deepseek-chat-import',
    'ui-settings-account',
    'ui-account-notifications',
    'ui-brand-official',
]
for ident in DISABLED:
    lines = replace_block(lines, ident, f'- id: {ident}\n  disabled: true\n')

# Voz: só os provedores DeiviCel (Groq com fallback Cartesia/ElevenLabs; TTS Cartesia).
lines = replace_block(lines, 'speech-to-text', (
    '- id: speech-to-text\n'
    '  name: "@deepseek-ai/dsh-experimental-speech-to-text"\n'
    '  config:\n'
    '    autoOrder:\n'
    '      - groq-whisper\n'
    '    defaultProvider: groq-whisper\n'
    '    language: pt\n'
))
lines = replace_block(lines, 'text-to-speech', (
    '- id: text-to-speech\n'
    '  name: "@deepseek-ai/dsh-text-to-speech"\n'
    '  config:\n'
    '    defaultProvider: cartesia-tts\n'
    '    voice: larissa\n'
))

# Busca web do DSH: provedor DeiviCel (Exa/Tavily/Firecrawl), fetch segue o DS Bot.
lines = replace_block(lines, 'web', (
    '- id: web\n'
    '  name: "@deepseek-ai/dsh-web"\n'
    '  config:\n'
    '    searchProvider: deivicel\n'
    '    fetchProvider: auto\n'
))

# Provider próprio na lista de insert (junto dos providers de voz DeiviCel).
text = ''.join(lines)
if 'web-search-deivicel' not in text:
    anchor = (
        '    - id: text-to-speech-deivicel\n'
        '      name: ./plugins/deivicel-tts.mjs\n'
        '      config:\n'
        '        cartesiaModel: sonic-3.5\n'
        '        cartesiaLanguage: pt\n'
        '        elevenModel: eleven_flash_v2_5\n'
    )
    addition = (
        '    - id: web-search-deivicel\n'
        '      name: ./plugins/deivicel-websearch.mjs\n'
        '      config:\n'
        '        providerId: deivicel\n'
    )
    if anchor in text:
        text = text.replace(anchor, anchor + addition, 1)
    else:
        text = text.rstrip() + '\n- insert:\n' + addition
    lines = text.splitlines(keepends=True)

text = ''.join(lines)
if 'DeiviCel: sem API/conta/voz/busca originais da DeepSeek' not in text:
    text = text.rstrip() + '\n\n# DeiviCel: sem API/conta/voz/busca originais da DeepSeek (ver install-dsh-deepseek-free.sh)\n'
patch.write_text(text)
print('cordis.patch.yml atualizado')
PY

# 3) DS Bot: desliga o módulo deepseekServices (API key/OCR/ASR/TTS DeepSeek) e
#    esconde a página "DeepSeek services" do cliente; oculta presets DeepSeek do
#    catálogo "Add a provider". Arquivos do pacote npm: reaplicar após upgrade.
python3 - "$DSBOT" <<'PY'
import pathlib, re, sys

bot = pathlib.Path(sys.argv[1])
changed = []

# 3a) host: remove o módulo deepseekServices da lista MODULES
idx = bot / 'index.js'
if idx.exists():
    s = idx.read_text()
    old = 'issueReport, deepseekServices, sideApp'
    if old in s:
        s = s.replace(old, 'issueReport, sideApp', 1)
        idx.write_text(s)
        changed.append('index.js')
    elif 'issueReport, sideApp' in s:
        pass
    else:
        print('aviso: âncora MODULES não encontrada em index.js', file=sys.stderr)

# 3b) cliente: actions.deepseekServices some -> hasServices=false esconde página/seção;
#     remove entradas do índice de busca de configurações e o subpage do grupo Models.
cli = bot / 'client.js'
if cli.exists():
    s = cli.read_text()
    before = s
    old_action = 'deepseekServices: () => call2("deepseek-services"),'
    if old_action in s:
        s = s.replace(old_action, 'deepseekServicesDisabled: () => call2("deepseek-services"),', 1)
    # entradas do índice de busca (deepseek-services + svc-ocr/tts/voice/asr/web-search)
    s2, n = re.subn(r'\{ id: "deepseek-services", label: "DeepSeek services".*?(?=\s*// Team)', '', s, count=1, flags=re.S)
    if n == 1:
        s = s2
    s2, n2 = re.subn(r', \["deepseek-services", "DeepSeek services"\]', '', s, count=1)
    if n2 == 1:
        s = s2
    if s != before:
        cli.write_text(s)
        changed.append('client.js')

# 3c) presets: DeepSeek some do "Add a provider" / grade Popular
pp = bot / 'src/host/provider-presets.js'
if pp.exists():
    s = pp.read_text()
    before = s
    s = s.replace(
        "export const HIDDEN_ADDABLE_PROVIDERS = new Set(['openai-codex'])",
        "export const HIDDEN_ADDABLE_PROVIDERS = new Set(['openai-codex', 'deepseek', 'deepseek-official', 'deepseek-account'])",
        1,
    )
    s = s.replace(
        "export const POPULAR_PROVIDER_IDS = Object.freeze([\n  'openai',\n  'openrouter',\n  'deepseek',\n  'google',\n",
        "export const POPULAR_PROVIDER_IDS = Object.freeze([\n  'openai',\n  'openrouter',\n  'google',\n",
        1,
    )
    if s != before:
        pp.write_text(s)
        changed.append('provider-presets.js')

print('ds-bot patch:', ', '.join(changed) if changed else 'já aplicado')
PY

chown -R "${DSH_USER}:${DSH_USER}" "${PROF}/cordis.patch.yml" "${PROF}/plugins" 2>/dev/null || true
chmod 600 "${PROF}/cordis.patch.yml" 2>/dev/null || true

echo "DSH Web sem DeepSeek original: ok."
echo "Busca: deivicel (Exa→Tavily→Firecrawl, chaves em ~/.secrets/env)."
echo "Reinicie: kill \$(cat ~/.dsh-web/web.pid) 2>/dev/null; shell/host/dsh-web-serve.sh"
