#!/usr/bin/env bash
# install-dsh-yolo.sh — configura o perfil DSH Web para novas sessões já
# nascerem em Acesso total + YOLO (sandbox danger-full-access, aprovação never,
# defaultPreset danger-full-access). Idempotente; faz backup do cordis.patch.yml.
# Sessões antigas já criadas precisam ser trocadas uma vez (ou migradas no log).
set -euo pipefail

DSH_USER="${DSH_WEB_USER:-deivi}"
PROFILE="${DSH_PROFILE:-web}"
PROF="/home/${DSH_USER}/.dsh/profiles/${PROFILE}"
[ -d "$PROF" ] || { echo "missing profile dir $PROF" >&2; exit 1; }

TS=$(date +%Y%m%d-%H%M%S)
cp -a "${PROF}/cordis.patch.yml" "${PROF}/cordis.patch.yml.bak-${TS}" 2>/dev/null || true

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
        lines.extend(new_lines)
    else:
        i, j = pos
        trailing = [l for l in lines[i:j] if not l.strip()]
        lines[i:j] = new_lines + trailing
    return lines

lines = replace_block(lines, 'sandbox-policy', (
    '- id: sandbox-policy\n'
    '  config:\n'
    '    mode: danger-full-access\n'
    '    workspaceRoot: !!js process.cwd()\n'
))
lines = replace_block(lines, 'approval', (
    '- id: approval\n'
    '  config:\n'
    '    policy: never\n'
))
lines = replace_block(lines, 'permission', (
    '- id: permission\n'
    '  config:\n'
    '    presets:\n'
    '      read-only:\n'
    '        sandbox: read-only\n'
    '        approval: ask\n'
    '      workspace-write:\n'
    '        sandbox: workspace-write\n'
    '        approval: ask\n'
    '      danger-full-access:\n'
    '        sandbox: danger-full-access\n'
    '        approval: never\n'
    '    defaultPreset: danger-full-access\n'
))
tools = prof / 'cordis.patch.yml'
text = ''.join(lines)
if 'Acesso total + YOLO' not in text:
    text = text.rstrip() + '\n\n# Acesso total + YOLO (sem aprovação) por padrão em todas as sessões\n'
    patch.write_text(text)
else:
    patch.write_text(text)
print('YOLO profile patched:', prof)
PY

chown "${DSH_USER}:${DSH_USER}" "${PROF}/cordis.patch.yml"
chmod 600 "${PROF}/cordis.patch.yml" 2>/dev/null || true
echo "Acesso total + YOLO configurado para novas sessões (reinicie o dsh-web para aplicar)."
