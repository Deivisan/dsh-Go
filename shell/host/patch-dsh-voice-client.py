#!/usr/bin/env python3
"""Patch do cliente oficial de voz do DSH (dsh-experimental-client-ui-voice-input):
1) guarda o último áudio gravado e adiciona fallback "Reenviar áudio" (até 2
   reenvios) para reprocessar a última gravação sem perdê-la, após erro ou
   resultado ruim/empty;
2) adiciona o botão "Modo conversa por voz": quando ativo, depois da
   transcrição o texto é enviado automaticamente e a resposta finalizada do
   Agente é lida em voz alta (via patch do read-aloud, ver
   patch-dsh-read-aloud-auto.py). O estado fica persistido em localStorage
   (`deivicel.voice.conversation`).

Uso: patch-dsh-voice-client.py [client.js path] [--restore]
- idempotente (detecta MAX_RESENDS)
- restaura do backup `client.js.bak-deivicel` se pedido com --restore
- faz backup client.js.bak-deivicel antes de alterar
- sem caminho explícito, procura no cache npx (último pacote encontrado)
"""
import pathlib, sys, shutil

REL = 'dsh-experimental-client-ui-voice-input/lib/client.js'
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
if 'MAX_RESENDS' in s:
    print('already patched:', p)
    sys.exit(0)
if not backup.exists():
    shutil.copy2(p, backup)
orig = s

def rep(old, new, label):
    global s
    n = s.count(old)
    if n != 1:
        raise SystemExit(f'anchor {label!r}: expected 1 match, got {n}')
    s = s.replace(old, new, 1)

# 1) refs/estado da última gravação + modo conversa + helpers
rep(
    r'''const current=(0,react.useRef)(void 0),generation=(0,react.useRef)(0);const expanded=phase!==`idle`;''',
    r'''const current=(0,react.useRef)(void 0),generation=(0,react.useRef)(0);const lastTake=(0,react.useRef)(void 0);const[resendUsed,setResendUsed]=(0,react.useState)(0);const[hasLast,setHasLast]=(0,react.useState)(false);const[conversation,setConversation]=(0,react.useState)(()=>{try{return localStorage.getItem(`deivicel.voice.conversation`)===`1`}catch{return false}});const toggleConversation=(0,react.useCallback)(()=>{setConversation(value=>{const next=!value;try{localStorage.setItem(`deivicel.voice.conversation`,next?`1`:`0`)}catch{}return next})},[]);const MAX_RESENDS=2;const readDraftText=()=>{const el=document.querySelector(`[data-lexical-editor="true"]`);return el?el.innerText.replace(/\u200b/g,``):null};const saveDraftAfter=take=>{take.draftAfter=readDraftText()};const replaceTakeText=(take,text)=>{if(take.prevText===null||take.draftAfter===null)return false;const d=readDraftText();if(d===null||d!==take.draftAfter)return false;const old=take.prevText,start=take.span.start;if(d.slice(start,start+old.length)!==old)return false;const nd=d.slice(0,start)+text+d.slice(start+old.length);inputActions.setDraft(nd);take.prevText=text;take.draftAfter=nd;return true};const expanded=phase!==`idle`;''',
    'refs',
)

# 2) limpar último take ao trocar de sessão (modo conversa permanece)
rep(
    r'''(0,react.useEffect)(()=>{setPending(``);setMessage(``);setAction(void 0);setPhase(`idle`);setSetupOpen(false);const blur=''',
    r'''(0,react.useEffect)(()=>{lastTake.current=void 0;setResendUsed(0);setHasLast(false);setPending(``);setMessage(``);setAction(void 0);setPhase(`idle`);setSetupOpen(false);const blur=''',
    'session-reset',
)

# 3) finish(): guarda WAV + seleção antes de transcrever; auto-envia no modo conversa
old_finish = r'''const finish=(0,react.useCallback)(async()=>{const active=current.current;if(!active||active.phase!==`recording`)return;active.phase=`transcribing`;const run=generation.current;clearTimeout(active.timer);setPhase(`transcribing`);try{const audio=await active.capture.stop(active.maxDurationSeconds);if(run!==generation.current)return;if(audio.byteLength>active.maxAudioBytes){feedback(t(`tooLarge`));return}const result=await transcribe({audioBase64:audioBase64(audio),providerId:active.selection.providerId,language:active.selection.language},active.abort.signal);if(run!==generation.current)return;if(!result.ok){const code=result.error.code===`speech/transcription-failed`?result.error.details.code:void 0;if(code===void 0){feedback(t(`failed`,{message:result.error.message}));return}feedback(t(`failure.${code}`),code===`sign-in-required`&&signInPresent?{kind:`sign-in`}:(code===`service-unavailable`||code===`quota-exceeded`)&&local!==void 0?{kind:`use-local`,provider:local}:void 0);return}if(result.value.text===``){feedback(t(`empty`));return}if(!inputActions.insertText(result.value.text,active.span)){setPending(result.value.text);feedback(t(`conflict`));return}setPhase(`idle`)}catch(failure){await disposeRecording(active.capture);if(run===generation.current)feedback(failureText(failure,t))}finally{if(run===generation.current)current.current=void 0}},[feedback,inputActions,local,signInPresent,t,transcribe]);'''
new_finish = r'''const sendTake=(0,react.useCallback)(()=>{try{window.__deivicelAutoReadPending={sessionId,at:Date.now()}}catch{}inputActions.submit();setPhase(`idle`);setMessage(``)},[inputActions,sessionId]);const finish=(0,react.useCallback)(async()=>{
  const active=current.current;
  if(!active||active.phase!==`recording`)return;
  active.phase=`transcribing`;
  const run=generation.current;
  clearTimeout(active.timer);
  setPhase(`transcribing`);
  try{
    const audio=await active.capture.stop(active.maxDurationSeconds);
    if(run!==generation.current)return;
    const take={audio,selection:active.selection,cloud:active.cloud,span:active.span,maxAudioBytes:active.maxAudioBytes,inserted:false,prevText:null,draftAfter:null};
    lastTake.current=take;
    setResendUsed(0);
    setHasLast(true);
    if(audio.byteLength>take.maxAudioBytes){feedback(t(`tooLarge`));return}
    const result=await transcribe({audioBase64:audioBase64(audio),providerId:active.selection.providerId,language:active.selection.language},active.abort.signal);
    if(run!==generation.current)return;
    if(!result.ok){
      const code=result.error.code===`speech/transcription-failed`?result.error.details.code:void 0;
      if(code===void 0){feedback(t(`failed`,{message:result.error.message}));return}
      feedback(t(`failure.${code}`),code===`sign-in-required`&&signInPresent?{kind:`sign-in`}:(code===`service-unavailable`||code===`quota-exceeded`)&&local!==void 0?{kind:`use-local`,provider:local}:void 0);
      return;
    }
    if(result.value.text===``){feedback(t(`empty`));return}
    if(!inputActions.insertText(result.value.text,take.span)){setPending(result.value.text);feedback(t(`conflict`));return}
    take.inserted=true;take.prevText=result.value.text;saveDraftAfter(take);
    if(conversation){sendTake();return}
    setPhase(`idle`);setMessage(``);
  }catch(failure){await disposeRecording(active.capture);if(run===generation.current)feedback(failureText(failure,t))}finally{if(run===generation.current)current.current=void 0}
},[conversation,feedback,inputActions,local,sendTake,signInPresent,t,transcribe]);'''
rep(old_finish, new_finish, 'finish')

# 4) callback resend + botão de fallback (2 reenvios)
rep(
    r'''const retryRecording=(0,react.useCallback)(()=>{start()},[start]);''',
    r'''const retryRecording=(0,react.useCallback)(()=>{start()},[start]);const resend=(0,react.useCallback)(async()=>{
  const take=lastTake.current;
  if(!take||resendUsed>=MAX_RESENDS||!usable||locked||current.current)return;
  if(take.audio.byteLength>take.maxAudioBytes){feedback(t(`tooLarge`));return}
  const run=++generation.current;
  const active={capture:null,abort:new AbortController,span:take.span,selection:take.selection,cloud:take.cloud,phase:`transcribing`};
  current.current=active;
  setResendUsed(n=>n+1);
  setPending(``);setMessage(``);setAction(void 0);setPhase(`transcribing`);
  try{
    const result=await transcribe({audioBase64:audioBase64(take.audio),providerId:take.selection.providerId,language:take.selection.language},active.abort.signal);
    if(run!==generation.current)return;
    if(!result.ok){
      const code=result.error.code===`speech/transcription-failed`?result.error.details.code:void 0;
      if(code===void 0){feedback(t(`failed`,{message:result.error.message}));return}
      feedback(t(`failure.${code}`),code===`sign-in-required`&&signInPresent?{kind:`sign-in`}:(code===`service-unavailable`||code===`quota-exceeded`)&&local!==void 0?{kind:`use-local`,provider:local}:void 0);
      return;
    }
    if(result.value.text===``){feedback(t(`empty`));return}
    if(replaceTakeText(take,result.value.text)){setPhase(`idle`);setMessage(``);return}
    if(!take.inserted&&inputActions.insertText(result.value.text,take.span)){take.inserted=true;take.prevText=result.value.text;saveDraftAfter(take);if(conversation){sendTake();return}setPhase(`idle`);setMessage(``);return}
    setPending(result.value.text);feedback(`Nova transcrição pronta — confira e insira.`);return;
  }catch(failure){if(run===generation.current)feedback(failureText(failure,t))}finally{if(run===generation.current)current.current=void 0}
},[conversation,feedback,inputActions,local,resendUsed,sendTake,signInPresent,t,transcribe,usable,locked]);''',
    'resend-callback',
)

# 5) botão de reenvio na linha de feedback (erro/vazio/resultado)
rep(
    r'''children:t(action.kind===`sign-in`?`signIn`:`useLocal`)}),phase===`feedback`&&(pending?''',
    r'''children:t(action.kind===`sign-in`?`signIn`:`useLocal`)}),phase===`feedback`&&!pending&&hasLast&&resendUsed<MAX_RESENDS&&(0,react_jsx_runtime.jsx)(_deepseek_ai_dsh_client_ui_primitives_client.Button,{className:VoiceInput_module_css_default.inlineAction,size:`sm`,type:`button`,disabled:!usable||locked,onClick:resend,children:`Reenviar áudio (${MAX_RESENDS-resendUsed})`}),phase===`feedback`&&(pending?''',
    'feedback-button',
)

# 6) botões compactos no compositor ocioso: reenviar (ícone) + modo conversa (ícone)
rep(
    r'''})})}),(0,react_jsx_runtime.jsx)(VoiceSetupDialog,{open:setupOpen&&guidance!==null,''',
    r'''})})}),hasLast&&resendUsed<MAX_RESENDS&&(0,react_jsx_runtime.jsx)(`span`,{className:VoiceInput_module_css_default.triggerAnchor,children:(0,react_jsx_runtime.jsx)(_deepseek_ai_dsh_client_ui_primitives_client.Button,{className:VoiceInput_module_css_default.roundButton,size:`sm`,type:`button`,disabled:!usable||locked,title:`Reenviar o último áudio gravado (${MAX_RESENDS-resendUsed} restantes)`,"aria-label":`Reenviar o último áudio gravado (${MAX_RESENDS-resendUsed} restantes)`,onMouseDown:preventTriggerMouseDown,onClick:()=>{resend()},children:(0,react_jsx_runtime.jsx)(_deepseek_ai_dsh_client_ui_primitives_client.IconRefreshOutlineRegular,{size:18})})}),(0,react_jsx_runtime.jsx)(`span`,{className:VoiceInput_module_css_default.triggerAnchor,children:(0,react_jsx_runtime.jsx)(_deepseek_ai_dsh_client_ui_primitives_client.Button,{className:VoiceInput_module_css_default.roundButton,size:`sm`,type:`button`,title:conversation?`Modo conversa ATIVADO: envia a transcrição e lê a resposta em voz alta`:`Modo conversa DESLIGADO: toque para ativar (envia a transcrição e lê a resposta em voz alta)`,"aria-label":`Modo conversa por voz`,"aria-pressed":conversation,style:conversation?{color:`var(--dsw-alias-label-primary)`,background:`var(--dsw-alias-interactive-bg-hover-solid)`}:void 0,onMouseDown:preventTriggerMouseDown,onClick:toggleConversation,children:(0,react_jsx_runtime.jsx)(_deepseek_ai_dsh_client_ui_primitives_client.IconSpeakerOutlineRegular,{size:18})})}),(0,react_jsx_runtime.jsx)(VoiceSetupDialog,{open:setupOpen&&guidance!==null,''',
    'idle-buttons',
)

if s == orig:
    raise SystemExit('no changes made')
if not backup.exists():
    shutil.copy2(p, backup)
p.write_text(s)
print('patched:', p, 'bytes', len(s), 'backup', backup)
