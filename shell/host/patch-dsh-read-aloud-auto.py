#!/usr/bin/env python3
"""Patch do cliente oficial de leitura em voz alta do DSH
(@deepseek-ai/dsh-client-ui-read-aloud): quando o "Modo conversa por voz"
estiver ativo (localStorage `deivicel.voice.conversation` = 1) e o patch do
voice-input tiver marcado `window.__deivicelAutoReadPending` para a sessão, a
resposta finalizada do Agente é lida automaticamente em voz alta assim que o
botão de leitura monta (uma única vez por resposta).

Uso: patch-dsh-read-aloud-auto.py [client.js path] [--restore]
- idempotente (detecta __deivicelAutoReadPending)
- backup client.js.bak-deivicel
- sem caminho explícito, procura no cache npx (último pacote encontrado)
"""
import pathlib, sys, shutil

REL = 'dsh-client-ui-read-aloud/lib/client.js'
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
backup = p.with_name(p.name + '.bak-deivicel')
if restore:
    if not backup.exists():
        raise SystemExit(f'backup not found: {backup}')
    shutil.copy2(backup, p)
    print('restored:', p, 'from', backup)
    sys.exit(0)
s = p.read_text()
if '__deivicelAutoReadPending' in s:
    print('already patched:', p)
    sys.exit(0)
if not backup.exists():
    shutil.copy2(p, backup)
orig = s
old = r'''function ReadAloudAction({sessionId,messageId,toggle,useReader,useReadAloudStatus,useAccess,t}){const allowed=useAccess(`readAloud/synthesize`);const ready=useReadAloudStatus(status=>status.state===`ready`);const phase=useReader(({reading})=>reading?.sessionId===sessionId&&reading.messageId===messageId?reading.phase:void 0);const onToggle=(0,react.useCallback)(()=>{toggle(messageId)},[toggle,messageId]);if(!allowed||!ready&&phase===void 0)return null;return(0,react_jsx_runtime.jsx)(ReadControl,{phase,idleLabel:t(`read`),busyLabel:t(`stop`),onToggle})}'''
new = r'''function ReadAloudAction({sessionId,messageId,toggle,useReader,useReadAloudStatus,useAccess,t}){const allowed=useAccess(`readAloud/synthesize`);const ready=useReadAloudStatus(status=>status.state===`ready`);const phase=useReader(({reading})=>reading?.sessionId===sessionId&&reading.messageId===messageId?reading.phase:void 0);const onToggle=(0,react.useCallback)(()=>{toggle(messageId)},[toggle,messageId]);(0,react.useEffect)(()=>{if(!allowed||!ready||phase!==void 0)return;let auto=false;try{auto=localStorage.getItem(`deivicel.voice.conversation`)===`1`}catch{}if(!auto)return;const pending=window.__deivicelAutoReadPending;if(!pending||pending.sessionId!==sessionId||Date.now()-pending.at>180000)return;window.__deivicelAutoReadPending=void 0;const timer=setTimeout(()=>{try{toggle(messageId)}catch{}},300);return()=>clearTimeout(timer)},[allowed,ready,phase,sessionId,messageId,toggle]);if(!allowed||!ready&&phase===void 0)return null;return(0,react_jsx_runtime.jsx)(ReadControl,{phase,idleLabel:t(`read`),busyLabel:t(`stop`),onToggle})}'''
n = s.count(old)
if n != 1:
    raise SystemExit(f'ReadAloudAction anchor: expected 1 match, got {n}')
s = s.replace(old, new, 1)
if s == orig:
    raise SystemExit('no changes made')
p.write_text(s)
print('patched:', p, 'bytes', len(s), 'backup', backup)
