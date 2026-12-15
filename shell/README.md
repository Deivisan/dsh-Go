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
- **Visual:** splash com logo pulsante, moldura neon animada leve (camada
  `#deivicel-frame` no compositor) e variáveis CSS em `visual.css` — nome, cores,
  ícone e molduras são para editar à vontade.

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
- Página do DSH: `assets/web/visual.css` e `assets/web/visual.js` (injetados a
  cada carregamento; idempotentes). Mantenha animações em `transform`/`opacity`.
- Package/applicationId: `io.github.deivisan.deivicel` em `app/build.gradle.kts`.

## Ideias / backlog

- [`IDEIAS.md`](IDEIAS.md): pré-visualização e orquestração de 4–5 displays
  virtuais no plugin do DSH Web (registrada, não implementada).

## Notas de desempenho

- Sem libs nativas → sem preocupação com página 16 KB; alvo `minSdk 29`,
  `compileSdk 36`, `targetSdk 36` (loopback segue concedido via `INTERNET`).
- WebView do sistema é 160.0.8195.35 (targetSdk 37) no rodin; debugging do
  WebView desligado em release; R8/shrink ligados; cache HTTP default; renderer
  priority `IMPORTANT` com recuperação em `onRenderProcessGone`.
- Medições (startup, PSS, `gfxinfo`, Hz real, bateria) devem ser feitas em
  display virtual, com térmica < 90 °C e sem tocar a tela do dono.
