#!/usr/bin/env bash
# install-dsh-amoled.sh — instala o tema AMOLED da DeiviCel para toda a DSH Web:
#   - ui-theme do DSH fixado em `dark` (profile cordis.patch.yml)
#   - tema próprio `my-amoled` ("AMOLED") no DS Bot + prefs.theme = my-amoled
#   - stylesheet global (appearance.css) com os tokens --dsw-* em preto puro
#     (shell/host/deivicel-amoled.css), aplicado a Settings/Plugins/menus/cards
# Idempotente e reversível: backup em ~/.dsh/backups/amoled-<TS>/.
# Roda como root no chroot (o DSH roda como deivi). Reinicie o dsh-web depois.
set -euo pipefail

DSH_USER="${DSH_WEB_USER:-deivi}"
PROFILE="${DSH_PROFILE:-web}"
HOME_DIR="/home/${DSH_USER}"
DSH_HOME_DIR="${HOME_DIR}/.dsh"
PROF="${DSH_HOME_DIR}/profiles/${PROFILE}"
STATE="${DSH_HOME_DIR}/bot/state.json"
HERE="$(cd "$(dirname "$0")" && pwd)"
CSS_FILE="${HERE}/deivicel-amoled.css"

[ -f "$CSS_FILE" ] || { echo "missing $CSS_FILE" >&2; exit 1; }
[ -d "$PROF" ] || { echo "missing profile dir $PROF" >&2; exit 1; }
[ -f "$STATE" ] || { echo "missing DS Bot state $STATE" >&2; exit 1; }

TS=$(date +%Y%m%d-%H%M%S)
BK="${DSH_HOME_DIR}/backups/amoled-${TS}"
mkdir -p "$BK/profiles/${PROFILE}" "$BK/bot"
cp -a "${PROF}/cordis.patch.yml" "$BK/profiles/${PROFILE}/" 2>/dev/null || true
cp -a "$STATE" "$BK/bot/" 2>/dev/null || true
chmod -R go-rwx "$BK" 2>/dev/null || true
echo "backup: $BK"

# 1) ui-theme preference: dark (mantém sempre a paleta escura como base do AMOLED)
python3 - "${PROF}/cordis.patch.yml" <<'PY'
import pathlib, sys

patch = pathlib.Path(sys.argv[1])
lines = patch.read_text().splitlines(keepends=True)
ident = 'ui-theme'

def find_block(lines, ident):
    for i, line in enumerate(lines):
        if line.strip() == f'- id: {ident}':
            j = i + 1
            while j < len(lines) and (lines[j].startswith((' ', '\t')) or not lines[j].strip()):
                j += 1
            return i, j
    return None

block = (
    '- id: ui-theme\n'
    '  config:\n'
    '    preference: dark\n'
)
pos = find_block(lines, ident)
new_lines = block.splitlines(keepends=True)
if pos is None:
    if lines and not lines[-1].endswith('\n'):
        lines[-1] += '\n'
    if lines and lines[-1].strip():
        lines.append('\n')
    lines.extend(new_lines)
else:
    i, j = pos
    trailing = [l for l in lines[i:j] if not l.strip()]
    lines[i:j] = new_lines + trailing
patch.write_text(''.join(lines))
print('cordis.patch.yml: ui-theme preference=dark')
PY

# 2) tema DS Bot + stylesheet global AMOLED
python3 - "$STATE" "$CSS_FILE" <<'PY'
import json, pathlib, sys

state_path = pathlib.Path(sys.argv[1])
css = pathlib.Path(sys.argv[2]).read_text().strip()
data = json.loads(state_path.read_text())
prefs = data.setdefault('prefs', {})

colors = {
    'bg': '#000000',
    'sidebar': '#000000',
    'bubble': '#0e0e0e',
    'card': '#070707',
    'text': '#f2f2f2',
    'user': '#1a1a1a',
    'userText': '#f5f5f5',
    'accent': '#4d6bfe',
}
themes = dict(prefs.get('themes') or {})
themes['my-amoled'] = {
    'label': 'AMOLED',
    'light': dict(colors),
    'dark': dict(colors),
}
prefs['themes'] = themes
prefs['theme'] = 'my-amoled'

appearance = dict(prefs.get('appearance') or {})
appearance['mode'] = 'dark'
appearance['css'] = css
prefs['appearance'] = appearance

tmp = state_path.with_name(state_path.name + '.tmp')
tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')
tmp.replace(state_path)
print('ds-bot state: theme my-amoled + appearance.css AMOLED')
PY

chown "${DSH_USER}:${DSH_USER}" "${PROF}/cordis.patch.yml" "$STATE"
chmod 600 "${PROF}/cordis.patch.yml" "$STATE"

# 3) patch do tema nativo do DSH (cobre toda a dashboard, inclusive Classic Agent mode)
python3 "${HERE}/patch-dsh-amoled.py"

echo "AMOLED instalado."
echo "Reinicie o dsh-web: kill \$(cat ~/.dsh-web/web.pid) 2>/dev/null; shell/host/dsh-web-serve.sh"
