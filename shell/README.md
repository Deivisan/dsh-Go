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
  `data-sidebar-drawer`). `visual.css`/`visual.js` continuam editáveis (vazios
  por padrão, com exemplos comentados; o JS só mantém a sonda de FPS).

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

## Modo voz (STT): Groq Whisper Large V3 Turbo

O DSH Web usa o bundle experimental `@deepseek-ai/dsh-experimental-voice-input-bundle`
(botão de microfone no compositor) + o provider próprio `groq-whisper`
(`host/deivicel-stt-groq.mjs`, modelo **`whisper-large-v3-turbo`** na Groq,
endpoint `/openai/v1/audio/transcriptions`, idioma padrão `pt`).

- Instalação idempotente no perfil web: `shell/host/install-dsh-stt-groq.sh`
  (copia o plugin para `~/.dsh/profiles/web/plugins/`, adiciona o bundle em
  `dsh.profile.bundles` e insere o provider + `defaultProvider: groq-whisper`
  / `autoOrder: [groq-whisper, deepseek-asr, sensevoice-local]` / `language: pt`
  no `cordis.patch.yml`).
- A chave vem de `GROQ_API_KEY` em `~/.secrets/env`, carregada só no processo
  filho pelo `host/dsh-web-serve.sh` (nunca vai para argv/log).
- Teste direto do provider (voz sintética espeak-ng, 16 kHz mono PCM16):
  transcrição OK em ~0,77 s para 6,17 s de áudio; WAV inválido devolve
  `SpeechTranscriptionError` com `code=invalid-audio`.
- UI verificada no display virtual (build 26a4f1158): Plugins → **Entrada de
  voz** habilitada; em detalhes aparece **“Em uso: Reconhecimento na nuvem da
  Groq Whisper Large V3 Turbo”**, linguagem **português** e status verde
  “O reconhecimento de fala na nuvem está pronto”. Permissão `RECORD_AUDIO`
  concedida (durante o uso).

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
