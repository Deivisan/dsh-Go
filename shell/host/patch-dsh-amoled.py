#!/usr/bin/env python3
"""Patch do tema oficial do DSH Web (dsh-client-ui-theme/lib/client.js):
injeta o stylesheet AMOLED da DeiviCel (shell/host/deivicel-amoled.css) no
recurso `src/styles/design-platform.css`, que o ui-theme instala globalmente.
Assim a dashboard inteira (Settings, Plugins, Classic Agent mode, menus, cards)
fica preta pura quando o tema escuro do DSH está ativo (body[data-ds-dark-theme]).

Uso: patch-dsh-amoled.py [client.js path] [--restore]
- idempotente (substitui o bloco entre /*DEIVICEL_AMOLED_START*/ e END)
- backup em client.js.bak-deivicel-amoled
- sem caminho explícito, procura no cache npx (último pacote encontrado)
"""
import pathlib, re, shutil, sys

REL = 'dsh-client-ui-theme/lib/client.js'
HERE = pathlib.Path(__file__).resolve().parent
CSS_FILE = HERE / 'deivicel-amoled.css'


def resolve_client():
    candidates = sorted(
        pathlib.Path('/home/deivi/.npm/_npx').glob(f'*/node_modules/@deepseek-ai/{REL}'),
        key=lambda p: p.stat().st_mtime, reverse=True,
    )
    if candidates:
        return candidates[0]
    raise SystemExit(f'client.js not found under ~/.npm/_npx/*/node_modules/@deepseek-ai/{REL}')


args = [a for a in sys.argv[1:] if a != '--restore']
restore = '--restore' in sys.argv
p = pathlib.Path(args[0]) if args else resolve_client()
backup = p.with_name(p.name + '.bak-deivicel-amoled')

if restore:
    if not backup.exists():
        raise SystemExit(f'backup not found: {backup}')
    shutil.copy2(backup, p)
    print('restored:', p, 'from', backup)
    sys.exit(0)

if not CSS_FILE.exists():
    raise SystemExit(f'missing {CSS_FILE}')
css = CSS_FILE.read_text()
css = re.sub(r'/\*.*?\*/', '', css, flags=re.S)
css = re.sub(r'\s+', ' ', css).strip()
if '`' in css or '${' in css:
    raise SystemExit('CSS contains a backtick or ${ sequence; cannot embed in template literal')


def find_chunk(s):
    for q in ('"', "'"):
        marker = f'{q}src/styles/design-platform.css{q}'
        a = s.find(marker)
        if a >= 0:
            tick = s.find('`', a)
            if tick < 0:
                raise SystemExit('design-platform template literal start not found')
            nxt = -1
            for q2 in ('"', "'"):
                n = s.find(f'{q2}src/styles/focus.css{q2}', tick)
                if n >= 0 and (nxt < 0 or n < nxt):
                    nxt = n
            if nxt < 0:
                raise SystemExit('focus.css marker not found after design-platform')
            close = s.rfind('`', tick + 1, nxt)
            if close < 0:
                raise SystemExit('design-platform template literal end not found')
            return tick + 1, close
    raise SystemExit('design-platform resource not found in ui-theme client.js')


s = p.read_text()
start, end = find_chunk(s)
chunk = s[start:end]
chunk = re.sub(r'\n?/\*DEIVICEL_AMOLED_START\*/.*?/\*DEIVICEL_AMOLED_END\*/', '', chunk, flags=re.S)
block = '/*DEIVICEL_AMOLED_START*/' + css + '/*DEIVICEL_AMOLED_END*/'
new_chunk = chunk + block
new_s = s[:start] + new_chunk + s[end:]
if new_s == s:
    print('already patched:', p)
    sys.exit(0)
if not backup.exists():
    shutil.copy2(p, backup)
p.write_text(new_s)
print('patched:', p, 'css_bytes', len(css), 'backup', backup)
