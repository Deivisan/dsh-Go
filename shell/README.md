# DeiviCel Shell

APK nativo mínimo (Activity Java + WebView do sistema) para ser o cliente único
do backend DSH local no POCO X7 Pro (`rodin`). Sem Flutter, sem Kotlin, sem
bibliotecas AndroidX: só framework Android, um WebView e a camada visual
editável em `assets/web/visual.css` + `visual.js`.

## O que já vem pronto

- **120 Hz:** pede `preferredRefreshRate` = maior taxa suportada do display
  (120 Hz no rodin) e, em Android 15+ (API 35), `WebView.setRequestedFrameRate`.
  Splash e transições nativas usam camada de hardware durante a animação.
- **Edge-to-edge** com insets (status bar, cutout, navegação e teclado) passados
  ao DSH Web via CSS vars do layout mobile (`dsh_web_phone.css/js` do fork).
- **Backend direto por loopback:** `http://127.0.0.1:3080` (porta fixa).
  Bootstrap de auth lê `dsh-web.url` de `getFilesDir()` (escrito pelo serviço do
  host); depois mantém o cookie `dsh-auth-*` (~30 dias) e só reautentica em 401.
- **Câmera/microfone** para voz e anexos do DSH Web (permissão sob demanda) e
  seletor de arquivos + downloads.
- **Visual:** splash com logo pulsante; a página do DSH Web aparece no visual
  padrão dele, **sem molduras, brilhos ou botões injetados**. A barra lateral
  usa o opener e o drawer oficiais do DSH Web (`[data-sidebar-opener]` /
  `data-sidebar-drawer`) com alvo de toque de 44 px; com o DS Bot ativo, a rail
  e o botão recolher/abrir dele também têm 44 px, ficam abaixo da barra de
  status e o header do bot (pílula Chief) vira uma linha em fluxo, então o
  botão nunca cobre mensagens. `visual.css`/`visual.js` continuam editáveis
  (vazios por padrão, com exemplos comentados; o JS só mantém a sonda de FPS).

## Backend (host)

`host/dsh-web-serve.sh` roda no chroot Arch como root, sobe `dsh web` como
`deivi` em `127.0.0.1:3080`, espera a linha com token no log (não imprime o
token) e grava `dsh-web.url` no diretório privado do app.
`host/99-dsh-web.sh` é o hook de boot opcional em `/data/adb/service.d/`.

Instalação no aparelho:

```sh
cp shell/host/99-dsh-web.sh /mnt/data-android/adb/service.d/99-dsh-web.sh
chmod 755 /mnt/data-android/adb/service.d/99-dsh-web.sh
chmod 755 shell/host/dsh-web-serve.sh
shell/host/dsh-web-serve.sh
```

## Build

CI: workflow **Build DeiviCel Shell APK** (`.github/workflows/build-shell.yml`),
artifact `shell-apk-<versão>` com APK release + debug e `SHA256SUMS`.
Localmente (requer JDK 17, Android SDK 36 e Gradle 9.3.1):

```sh
cd shell
gradle :app:assembleRelease -PappVersionName=0.1.0 -PappVersionCode=1
```

APK fica em `app/build/outputs/apk/release/app-release.apk` (assinado com a
debug key, como o APK Flutter do fork).

## Identidade / customização

- Nome exibido: `app/src/main/res/values/strings.xml` (`app_name`).
- Cores nativas: `res/values/colors.xml`; splash em `res/layout/activity_main.xml`.
- Ícone: `res/drawable/ic_launcher_foreground.xml` + `res/values/colors.xml`.
- Página do DSH: `assets/web/visual.css` (vazio por padrão, só exemplos
  comentados) e `assets/web/visual.js` (sonda rAF) são injetados a cada
  carregamento; idempotentes. Para customizar, edite o CSS mantendo animações
  em `transform`/`opacity`. O layout mobile (`dsh_web_phone.css/js`) alinha o
  breakpoint do drawer com o DSH (768px) e não esconde o opener oficial.
- Package/applicationId: `io.github.deivisan.deivicel` em `app/build.gradle.kts`.

## Voz (STT + TTS + Modo conversa)

### STT — Groq Whisper com fallback automático

O DSH Web usa o bundle experimental `@deepseek-ai/dsh-experimental-voice-input-bundle`
(botão de microfone no compositor) + o provider próprio `groq-whisper`
(`host/deivicel-stt-groq.mjs`).

- **Principal:** Groq Whisper Large V3 Turbo (`/openai/v1/audio/transcriptions`,
  `GROQ_API_KEY`, idioma padrão `pt`).
- **Fallback automático** quando a Groq falha (ex.: limite diário de 100
  requisições → HTTP 429, timeout, 5xx) ou devolve loop degenerado:
  1. **Cartesia STT batch** `ink-whisper` (`POST /stt`, PCM s16le 16 kHz,
     `CARTESIA_API_KEY`, `Cartesia-Version: 2026-08-14`);
  2. **ElevenLabs Scribe** `scribe_v2` (`POST /v1/speech-to-text`,
     `ELEVENLABS_API_KEY`).
- **Loop do Whisper** (ex.: “e aí e aí e aí”): `looksDegenerate()` detecta
  frase curta repetida; tenta fallback e, se ambos falharem, reenvia à Groq
  com `temperature=0.3`. O texto final recebe `trim()`.
- **Limites de gravação:** `api-speech-to-text` configurado em **300 s /
  10 MiB** (antes 120 s / 4 MiB). O WAV canônico de 300 s tem ~9,6 MB. O
  provider valida `maxDurationSeconds=300` e `maxRequestBytes=24 MiB`.
- **Por que um áudio longo falhou:** o cliente antigo auto-parava em 120 s e
  descartava o áudio em erro/limite; além disso o Whisper pode entrar em loop
  em trechos longos/silenciosos. O áudio antigo perdido não é recuperável;
  agora os limites foram ampliados, o último WAV é preservado e há fallback.
- **Testes medidos (frases sintéticas espeak-ng, WAV 16 kHz mono PCM16):**
  - 135 s (4.320.078 bytes, acima dos dois limites antigos): Groq OK em
    **1,33 s**, 1.867 chars;
  - com a cota diária da Groq esgotada (HTTP 429): fallback Cartesia OK em
    **3,25 s** (4,17 s total), 1.874 chars;
  - WAV inválido → `SpeechTranscriptionError code=invalid-audio`.
- **Chaves:** `~/.secrets/env` (`GROQ_API_KEY`, `CARTESIA_API_KEY`,
  `ELEVENLABS_API_KEY`), carregadas só no processo filho pelo
  `host/dsh-web-serve.sh` (nunca vão para argv/log).
- **UI:** Plugins → Entrada de voz habilitada, “Em uso: Reconhecimento na
  nuvem da Groq Whisper Large V3 Turbo”, português, status verde; `RECORD_AUDIO`
  concedida.

### Fallback de reenvio do último áudio (patch do cliente de voz)

`host/patch-dsh-voice-client.py` (idempotente, backup `client.js.bak-deivicel`)
patcheia `@deepseek-ai/dsh-experimental-client-ui-voice-input/lib/client.js`:

- guarda o último WAV gravado (`lastTake`) **antes** de checar tamanho/chamar
  a transcrição, junto com provider, idioma, seleção do rascunho e texto;
- em erro/vazio/resultado ruim, a linha de feedback mostra **“Reenviar áudio
  (2)”**; no compositor ocioso fica um botão compacto de ícone de refresh com
  tooltip “Reenviar o último áudio gravado (2 restantes)”;
- máximo de **2 reenvios** por gravação (contador zera em nova gravação; o
  último áudio é descartado ao trocar de sessão ou recarregar a página);
- se o rascunho ainda está igual ao que foi inserido, a nova transcrição
  substitui o texto no lugar; se o usuário editou/enviou, ela fica pendente
  para inserir com um toque, sem duplicar;
- verificado no display virtual: gravou, transcreveu, mostrou botão, 1º clique
  → “Reenviar áudio (1)” (texto único, sem duplicar), 2º clique → botão some.

### TTS — voz de volta do Agente

Bundle oficial `@deepseek-ai/dsh-read-aloud-bundle` habilitado no perfil +
provider próprio `host/deivicel-tts.mjs`:

- **`cartesia-tts`** (padrão, `defaultProvider: cartesia-tts`, voz
  **`larissa`**): Cartesia Sonic `sonic-3.5`, `POST /tts/bytes`, streaming
  PCM s16le mono 24 kHz, `language: pt`; vozes cadastradas: Larissa, Beatriz,
  Isabella, Rafael, Tiago, Heitor. `CARTESIA_API_KEY`, `Cartesia-Version:
  2026-08-14`.
- **`elevenlabs-tts`** (provider alternativo): ElevenLabs Flash v2.5
  (`eleven_flash_v2_5`), `POST /v1/text-to-speech/{voice}/stream?output_format=pcm_24000`,
  vozes Sarah, Roger, Laura, George, Alice, Liam; `ELEVENLABS_API_KEY`.
- O botão de alto-falante aparece sob respostas finalizadas; o cliente usa
  `AudioContext` PCM 16-bit (24 kHz). Respostas em streaming só são lidas
  quando finalizam.
- Teste direto: Cartesia primeiro chunk ~1,78 s / total 2,45 s (176.640 bytes,
  `sonic-3.5`); ElevenLabs ~0,49 s / total 0,60 s.
- Teste ponta a ponta no display virtual: toque no alto-falante sob resposta →
  ícone vira barras animadas e o logcat mostra `AudioTrack.createTrack_l` no
  processo do WebView; áudio toca (setor de mídia).

### Modo conversa por voz

`host/patch-dsh-read-aloud-auto.py` + o patch do cliente de voz:

- botão de alto-falante compacto no compositor (ao lado do microfone) liga/
  desliga o modo; estado em `localStorage` `deivicel.voice.conversation` (`1`/`0`),
  desligado por padrão;
- **ligado:** ao terminar a transcrição, o texto é inserido e **enviado
  automaticamente** (`inputActions.submit()`), e quando a resposta finalizada
  do Agente monta, o read-aloud recebe `window.__deivicelAutoReadPending` e
  **começa a ler sozinho** (flag em memória, não repete ao recarregar);
- verificado no display virtual: gravação → transcrição “E aí Não, não é tudo?”
  enviada sozinha → resposta do Agente finalizada → ícone de leitura animado
  automaticamente (Cartesia TTS); modo desligado depois do teste.
- **Limite conhecido:** ainda é turno a turno (um toque para iniciar/parar a
  gravação). DSH só oferece STT one-shot (sem transcrição parcial em tempo
  real) e read-aloud só de mensagens finalizadas; escuta contínua hands-free
  com VAD/streaming exigiria provider STT streaming (ex.: Cartesia WS `ink-2`
  ou ElevenLabs Scribe realtime) + plugin cliente novo.

### Sem DeepSeek original (perspectiva DeiviCel)

`shell/host/install-dsh-deepseek-free.sh` (idempotente, backup em
`~/.dsh/backups/deepseek-free-<TS>/`) desliga no perfil `web` tudo que falava
com a API/conta original da DeepSeek e liga a busca própria:

- **DSH Web:** `disabled: true` em `deepseek-account`, `deepseek-auth`,
  `llm-deepseek`, `llm-deepseek-account`, `web-search-deepseek`,
  `web-deepseek-api`, `speech-to-text-deepseek`, `text-to-speech-deepseek`,
  `deepseek-chat-import`, `ui-settings-account`, `ui-account-notifications`,
  `ui-brand-official`, `deepseek-llm-api-extensions`, `session-log-deepseek`,
  `plugin-package-inventory-deepseek`. `speech-to-text.autoOrder` fica só
  `[groq-whisper]` e `text-to-speech` só `cartesia-tts`.
- **Busca do DSH (`ctx.web`):** `web.searchProvider: deivicel` +
  `plugins/deivicel-websearch.mjs` (`shell/host/deivicel-websearch.mjs`) —
  cascata **Exa → Tavily → Firecrawl** com `EXA_API_KEY`, `TAVILY_API_KEY`,
  `FIRECRAWL_API_KEY` de `~/.secrets/env` (Firecrawl em `/v2/search`); sem
  DeepSeek. `fetchProvider` segue `auto` (ds-bot/web-fetch).
- **DS Bot (patch no pacote npm `ds-bot` 0.4.13):** módulo
  `deepseekServices` removido de `MODULES` (`index.js`, some a página
  "DeepSeek services", OCR/ASR/TTS DeepSeek e o erro de provider duplicado
  `deepseek-asr`); `client.js` perde o action `deepseekServices` e as entradas
  do índice de busca; `provider-presets.js` oculta `deepseek`,
  `deepseek-official` e `deepseek-account` do "Add a provider" e da grade
  Popular. **Reaplicar após upgrade do DS Bot.**
- Continua usando o modelo `opencode-go/deepseek-v4.1-flash` (servido pelo
  OpenCode Go, sem chave/conta DeepSeek) e o DS Bot cloud OAuth (Google/GitHub/
  Zhihu, opcional) — não é a API original.

### Tema AMOLED (dashboard inteira)

`shell/host/install-dsh-amoled.sh` (idempotente, backup em
`~/.dsh/backups/amoled-<TS>/`) instala o tema **AMOLED** (preto puro):

- **DSH Web (`ui-theme`):** fixa `preference: dark` no `cordis.patch.yml` do
  perfil e o `patch-dsh-amoled.py` injeta `shell/host/deivicel-amoled.css`
  dentro do recurso `design-platform.css` do
  `@deepseek-ai/dsh-client-ui-theme/lib/client.js` (backup
  `.bak-deivicel-amoled`). Os tokens `--dsw-*` da paleta escura viram
  preto/cinza neutro (#000 base, camadas #050505/#0b0b0b/#121212, cards
  #090909, bordas brancas translúcidas) — vale para Settings, Plugins, menus,
  cards, code blocks, composer e **Classic Agent mode** (mesmo sem o DS Bot).
  Reaplicar após atualizar o núcleo DSH.
- **DS Bot:** tema próprio `my-amoled` ("AMOLED", id `my-amoled`) em
  `prefs.themes`, selecionado em `prefs.theme` (`bg`/`sidebar` #000000,
  `bubble` #0e0e0e, `card` #070707, `user` #1a1a1a, `text` #f2f2f2, acento
  #4d6bfe) e o mesmo CSS em `prefs.appearance.css` (Settings → Appearance →
  Custom stylesheet) como reforço. Aparece na grade de temas do DS Bot;
  "Restore default appearance" do DS Bot não quebra o shell (o patch do
  `ui-theme` continua).
- `html body[data-ds-dark-theme]` garante que o override só age no modo escuro;
  em Appearance → Light o DSH volta à paleta clara padrão.

### CUA Driver no Android (display virtual + cliques)

`shell/host/install-dsh-cua-android.sh` adapta o Cua Driver instalado
(`~/.local/opt/cua-driver`, v0.69.1) para o rodin usando o display virtual
Android 12 como monitor virtual:

- `shell/host/deivicel-cua-open.sh` (instalado em
  `~/.local/bin/cua-driver-mcp-open` e `...-deivi`) garante:
  - `Xvfb :97` 1280×1600 + `openbox` (root);
  - janela scrcpy `Android CUA` espelhando o display virtual 12 em 610×1356
    (metade de 1220×2712) com `LIBGL_ALWAYS_SOFTWARE=1`;
  - um daemon `cua-driver serve` por uid (root para o OpenCode; deivi para o
    DSH — o cua-driver rejeita conexões de outro uid). Os dois compartilham o
    Xvfb e a janela `Android CUA`.
- **OpenCode:** o MCP `cua_driver` (`cua-driver-mcp-open`) enxerga a janela
  `Android CUA` em `list_windows`; `get_window_state` captura o screenshot
  (610×1356) e `run_steps`/`click`/`type_text` com
  `delivery_mode:"foreground"` controlam o display 12 via XTest + scrcpy (o
  SDL do scrcpy ignora o modo `background`/XSendEvent).
- **DSH/Chief:** linha `mcp-server-cua-driver` no bloco `insert` do
  `cordis.patch.yml` (`@deepseek-ai/dsh-mcp-manager/server`, serverName
  `cua_driver`, `toolLoading: on-demand`, comando
  `cua-driver-mcp-open-deivi`) expõe as ferramentas como
  `mcp__cua_driver__*` (carregar com `mcp__cua_driver__load_tools`).
  `dsh-web-serve.sh` chama o wrapper root `--ensure` antes de subir o DSH.
  Nota de uso gravada em `~/.dsh/bot/workspace/AGENTS.md`
  (`<!-- DEIVICEL-CUA-ANDROID -->`).
- O display físico (id 0) nunca é exposto nem tocado. Pré-requisito: display
  virtual 12 ativo (VirtualDisplay-MCP `vd_start`). Validado no rodin: clique
  no toggle da sidebar em `(31,79)` da janela colapsou/expandiu o DS Bot no
  display 12 pelos daemons root e deivi; `type_text` abriu o IME e escreveu
  no composer.
- `cua-driver-mcp-open [--ensure]`: `--ensure` só sobe/verifica Xvfb, openbox,
  janela scrcpy e o daemon do uid atual.

### Instalação / operação

- **Pilha de voz completa (idempotente):**
  `shell/host/install-dsh-voice-deivicel.sh` — instala STT/TTS, bundles
  voice-input + read-aloud, limites 300 s/10 MiB, configs e patches dos
  clientes. (O antigo `install-dsh-stt-groq.sh` continua para STT-only.)
- **Acesso total + YOLO por padrão:** `shell/host/install-dsh-yolo.sh` —
  `sandbox-policy.mode: danger-full-access`, `approval.policy: never`,
  `permission.defaultPreset: danger-full-access` (presets read-only/
  workspace-write/danger-full-access mantidos). `dsh-web-serve.sh` também
  define `DSH_PERMISSION_MODE=danger-full-access` por padrão. Todas as 7
  sessões históricas existentes foram migradas para `danger-full-access`/`never`
  (eventos anexados aos logs com backup em `~/.dsh/backups/`).
- **Sem DeepSeek original (idempotente):** `shell/host/install-dsh-deepseek-free.sh`
  — rodar depois dos instaladores de voz (ver seção acima) para manter o
  perfil sem conta/API/voz/busca originais e com a busca DeiviCel.
- **Tema AMOLED (idempotente):** `shell/host/install-dsh-amoled.sh` — fixa
  `ui-theme` em dark, instala o tema `my-amoled` no DS Bot e patcheia o
  `ui-theme` do núcleo (`patch-dsh-amoled.py`). Rodar também após update do
  núcleo DSH.
- **CUA Driver Android (idempotente):** `shell/host/install-dsh-cua-android.sh`
  — instala os wrappers `cua-driver-mcp-open{,-deivi}`, libera o binário
  `cua-driver` para o deivi, adiciona o servidor MCP `cua_driver` ao perfil e
  grava a nota CUA no `AGENTS.md` do workspace. `dsh-web-serve.sh` garante o
  ambiente `--ensure` do root ao subir o DSH.
- Reiniciar após instalar: matar `$(cat ~/.dsh-web/web.pid)` e rodar
  `shell/host/dsh-web-serve.sh` (regrava `dsh-web.url`; o APK relê no próximo
  start/reload).
- Se o cache npx do DSH atualizar e sobrescrever `client.js`, rode os patches
  novamente (`patch-dsh-voice-client.py`, `patch-dsh-read-aloud-auto.py`,
  `patch-dsh-amoled.py`) ou os instaladores completos.

## Ideias / backlog

- [`IDEIAS.md`](IDEIAS.md): pré-visualização e orquestração de 4–5 displays
  virtuais no plugin do DSH Web (registrada, não implementada).

## Notas de desempenho

- Sem libs nativas → sem preocupação com página 16 KB; alvo `minSdk 29`,
  `compileSdk 36`, `targetSdk 36` (loopback segue concedido via `INTERNET`).
- WebView do sistema é 160.0.8195.35 (targetSdk 37) no rodin; debugging do
  WebView desligado em release; R8/shrink ligados; cache HTTP default; renderer
  priority `IMPORTANT` com recuperação em `onRenderProcessGone`.
- Medições funcionais/layout/back são feitas no display virtual (sem tocar a
  tela do dono). O display virtual do scrcpy nasce em **60 Hz fixos**; validar
  Hz reais exige o app em foreground na tela física.

## Medições no rodin (2026-12-15)

- APK release debug-signed: ~62 KB; instalação `pm install` ok; cold start
  `am start -W`: 257–369 ms; 729 ms sob load ~18 (display virtual).
- Auth: host grava `dsh-web.url` em `getFilesDir()`; app autentica via token
  (303 → cookie `dsh-auth-*`) e carrega `http://127.0.0.1:3080` (widthDp=680,
  layout drawer do DSH Web).
- Sidebar/drawer (build 26a4f1158, display virtual widthDp=680): opener oficial
  do DSH Web no canto superior esquerdo (ícone de painel, sem botão neon);
  drawer oficial abre com Plug-ins, Tarefas de automação, Espaços de trabalho e
  histórico de chats, sem sobreposição no logo; fecha tocando no scrim ou com
  back (`step=layer`; depois fecha o app com `step=none`).
- Sidebar do DS Bot (build 3a085f5f5+CSS, display virtual widthDp=680, inset
  topo 56,9 px): toggle `.bt-title-toggle` em `(12,63)` 44×44 com ícone 22 px
  (antes ficava em `top:8px`, atrás da barra de status, com 36 px); rail recolhe
  em botão 44×44 em `(22,69)`/`(22,121)` conforme o botão de update; header do
  bot em fluxo `(0,57,680,51)` com pílula Chief 44 px alinhada ao toggle; lista
  de mensagens começa em y=107 sem sobreposição. Toques reais no display
  virtual: abrir (61,152) → rail 88 px, centro desloca para x=88; recolher
  (79,163) → toggle e scroll em x=0 de volta, sem overlap (0 px).
- **120 Hz reais (tela física, app em foreground):**
  `dumpsys SurfaceFlinger` → display integrado `activeMode id=1`,
  `vsyncRate=120.00 Hz`; `dumpsys display` → `modeId 5`,
  `renderFrameRate 120.00001`, `mActiveModeId=5`,
  `frameRateOverride {uid=10436 frameRateHz=120.00001}`; janela com
  `preferredRefreshRate=120.00001`; log `refresh request display=0
  maxRate=120.00001 preferred=120.00001`.
- `dumpsys gfxinfo` (sessão na tela física): 4492 frames, janky 20 (0,45%),
  p50 6 ms, p90 10 ms, p95 13 ms, p99 20 ms (≈107 fps médios).
- Memória: PSS 227 MB no início (display virtual); 336 MB com 2 instâncias
  simultâneas (RSS 501 MB, Graphics 236 MB). Processo único, sem crash.
- Térmica: bms 44,8–46,5 °C; zonas de CPU (`soc_max`/`cpu-big`) oscilaram
  entre ~72 e ~96 °C por carga de fundo alheia (load ~17–20, OpenCode-Rodin +
  apps do dono). Builds sempre no CI; nada pesado local; teto bruto 90 °C
  respeitado como guarda (bms < 55 °C).
- No display virtual (60 Hz, load alto), a sonda `DEIVICEL_RAF` mediu 29–47 fps;
  é ambiente disputado/scrcpy gravando, não representa a tela física.
