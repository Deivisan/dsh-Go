#!/usr/bin/env bash
# install-dsh-cua-android.sh — adapta o Cua Driver para o POCO X7 Pro (rodin):
#   - instala o wrapper deivicel-cua-open.sh em ~/.local/bin/cua-driver-mcp-open
#     (root/OpenCode) e cua-driver-mcp-open-deivi (DSH roda como deivi)
#   - libera o binário cua-driver e os diretórios do daemon deivi
#   - adiciona o servidor MCP `cua_driver` no perfil DSH Web via mcp-manager
#     (toolLoading on-demand, comando = wrapper deivi)
#   - grava a nota AGENTS.md do workspace do DS Bot sobre o display virtual
# O ambiente gráfico é Xvfb :97 + openbox + janela scrcpy "Android CUA"
# espelhando o display Android virtual 12 (610x1356, metade de 1220x2712).
# Idempotente; backup em ~/.dsh/backups/cua-android-<TS>/.
set -euo pipefail

DSH_USER="${DSH_WEB_USER:-deivi}"
PROFILE="${DSH_PROFILE:-web}"
HOME_DIR="/home/${DSH_USER}"
DSH_HOME_DIR="${HOME_DIR}/.dsh"
PROF="${DSH_HOME_DIR}/profiles/${PROFILE}"
WORKSPACE="${DSH_HOME_DIR}/bot/workspace"
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${HERE}/deivicel-cua-open.sh"

[ -f "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }
[ -d "$PROF" ] || { echo "missing profile dir $PROF" >&2; exit 1; }

TS=$(date +%Y%m%d-%H%M%S)
BK="${DSH_HOME_DIR}/backups/cua-android-${TS}"
mkdir -p "$BK/bin" "$BK/profiles/${PROFILE}"
cp -a "${HOME_DIR}/.local/bin/cua-driver-mcp-open" "$BK/bin/" 2>/dev/null || true
cp -a "${HOME_DIR}/.local/bin/cua-driver-mcp-open-deivi" "$BK/bin/" 2>/dev/null || true
cp -a "${PROF}/cordis.patch.yml" "$BK/profiles/${PROFILE}/" 2>/dev/null || true
cp -a "${WORKSPACE}/AGENTS.md" "$BK/AGENTS.md" 2>/dev/null || true
chmod -R go-rwx "$BK" 2>/dev/null || true
echo "backup: $BK"

# 1) wrappers (canônico + cópia legível para deivi/DSH)
install -o root -g root -m 755 "$SRC" "${HOME_DIR}/.local/bin/cua-driver-mcp-open"
install -o root -g root -m 755 "$SRC" "${HOME_DIR}/.local/bin/cua-driver-mcp-open-deivi"
echo "wrappers: ~/.local/bin/cua-driver-mcp-open{,-deivi}"

# 2) deivi precisa executar o binário cua-driver e ler o diretório opt
chmod 755 "${HOME_DIR}/.local" "${HOME_DIR}/.local/bin" "${HOME_DIR}/.local/opt" 2>/dev/null || true
chmod -R a+rX "${HOME_DIR}/.local/opt/cua-driver"
install -d -o "$DSH_USER" -g "$DSH_USER" -m 700 \
  "${HOME_DIR}/.cache/tmp/cua-driver-deivi" \
  "${HOME_DIR}/.cache/xdg-deivi" \
  "${HOME_DIR}/.local/share/cua-driver-deivi"
chown -R "${DSH_USER}:${DSH_USER}" \
  "${HOME_DIR}/.cache/tmp/cua-driver-deivi" \
  "${HOME_DIR}/.cache/xdg-deivi" \
  "${HOME_DIR}/.local/share/cua-driver-deivi"
echo "deivi: binário acessível + diretórios do daemon prontos"

# 3) servidor MCP cua_driver no perfil DSH Web (mcp-manager/server)
python3 - "${PROF}/cordis.patch.yml" <<'PY'
import pathlib, sys

patch = pathlib.Path(sys.argv[1])
text = patch.read_text()
if 'mcp-server-cua-driver' in text:
    print('cordis.patch.yml: mcp-server-cua-driver já presente')
    sys.exit(0)

lines = text.splitlines(keepends=True)
item = [
    '    - id: mcp-server-cua-driver\n',
    "      name: '@deepseek-ai/dsh-mcp-manager/server'\n",
    '      config:\n',
    '        serverName: cua_driver\n',
    '        transport: stdio\n',
    '        command: /home/deivi/.local/bin/cua-driver-mcp-open-deivi\n',
    '        startupTimeoutMs: 20000\n',
    '        toolCallTimeoutMs: 120000\n',
    '        toolLoading: on-demand\n',
]

insert_idx = None
for i, line in enumerate(lines):
    if line.strip() == '- insert:':
        insert_idx = i
        break

if insert_idx is not None:
    j = insert_idx + 1
    last = insert_idx + 1
    while j < len(lines) and (lines[j].startswith((' ', '\t')) or not lines[j].strip()):
        if lines[j].strip():
            last = j + 1
        j += 1
    lines[last:last] = item
else:
    if lines and not lines[-1].endswith('\n'):
        lines[-1] += '\n'
    lines.append('\n- insert:\n')
    lines.extend(item)

patch.write_text(''.join(lines))
print('cordis.patch.yml: mcp-server-cua-driver adicionado ao bloco insert')
PY

# 4) nota para o agente do DS Bot no workspace
mkdir -p "$WORKSPACE"
AGENTS_MD="${WORKSPACE}/AGENTS.md"
if ! grep -q 'DEIVICEL-CUA-ANDROID' "$AGENTS_MD" 2>/dev/null; then
  {
    [ -f "$AGENTS_MD" ] && [ -s "$AGENTS_MD" ] && printf '\n'
    cat <<'MD'
<!-- DEIVICEL-CUA-ANDROID -->
## CUA Driver no POCO X7 Pro (rodin) — display virtual Android

- As ferramentas MCP `mcp__cua_driver__*` controlam o **display virtual Android 12**
  através da janela X11 `Android CUA` (scrcpy 610×1356 em Xvfb :97). O display
  físico (id 0) não é exposto e não deve ser tocado.
- Fluxo: `mcp__cua_driver__list_windows` → `mcp__cua_driver__get_window_state`
  na janela `Android CUA` → `mcp__cua_driver__run_steps` com
  `click`/`type_text`/`press_key`/`scroll`. As ferramentas são carregadas sob
  demanda com `mcp__cua_driver__load_tools`.
- Nessa janela scrcpy/SDL, clique e digitação só funcionam com
  `delivery_mode: "foreground"` (o modo `background`/XSendEvent é ignorado pelo SDL).
- A screenshot da janela tem 610×1356 px = metade dos 1220×2712 px do display
  virtual (multiplique por 2 se precisar de coordenadas para
  `adb shell input -d 12 ...`).
- Para acordar o display virtual: `adb shell input -d 12 keyevent KEYCODE_WAKEUP`.
- Use uma sessão nomeada (`session: "..."`) nas chamadas do cua-driver se
  precisar manter o snapshot entre chamadas; prefira `run_steps` com `observe`.
MD
  } >> "$AGENTS_MD"
  echo "AGENTS.md: nota CUA Android gravada em $AGENTS_MD"
else
  echo "AGENTS.md: nota CUA Android já presente"
fi

chown "$DSH_USER:$DSH_USER" "${PROF}/cordis.patch.yml" "$AGENTS_MD"
chmod 600 "${PROF}/cordis.patch.yml" 2>/dev/null || true
chmod 644 "$AGENTS_MD" 2>/dev/null || true

echo "CUA Android instalado."
echo "Reinicie o dsh-web e o daemon CUA (wrapper --ensure) para aplicar."
