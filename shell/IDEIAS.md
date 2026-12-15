# Ideias / Backlog — DeiviCel Shell

Registro de ideias do dono para depois. Nada aqui está implementado nem
priorizado; quando for pegar uma, medir viabilidade/térmica antes e registrar
o resultado no `README.md` ou em `docs/`.

## Pré-visualização e orquestração de displays virtuais no plugin

**Status:** ideia anotada em 2026-12-15 — *não implementar agora*.

**Visão (do dono):** ter no plugin do DSH Web uma pré-visualização ao vivo dos
displays virtuais do próprio celular, permitindo orquestrar **4–5 telas ao
mesmo tempo** no rodin, cada uma com apps/configurações diferentes, enquanto
o aparelho continua sendo usado normalmente na tela principal. Como ter
vários celulares virtuais dentro de um só — vendo e controlando todos pelo
painel.

**O que já existe e serve de base:**

- `VirtualDisplay-MCP` (`~/Projetos/VirtualDisplay-MCP/src/server.py`): cria
  display virtual via `scrcpy --new-display=...`, com
  `--display-ime-policy=local`, abre apps/URLs com `am start --display <id>`,
  tira screenshot só do display virtual e injeta toque/tecla com
  `input -d <id>`. Hoje mantém um display por vez e grava vídeo (`--record`,
  `--max-fps=10`).
- Backend DSH local no chroot com root (KernelSU), DSH Web em
  `127.0.0.1:3080`, e o drawer do DSH Web (histórico/plugins) acessível pelo
  botão ☰ do DeiviCel shell.
- O painel de plugins Cordis do DSH Web já é o lugar natural para a UI.

**Esboço técnico (quando for priorizado):**

- **Host/daemon** (chroot, root): gerenciador de N displays virtuais —
  criar/destruir, ids lógicos e `SurfaceFlinger` **sempre dinâmicos** (nunca
  fixar), foco/IME por display, limites de memória e térmica. API/WebSocket
  só em loopback, atrás da auth do DSH: listar displays (id, resolução, fps,
  app em foco), stream de preview, comandos (`abrir app`, `tap`, `swipe`,
  `text`, `key`, `start`/`stop`).
- **Streaming do preview**: frames JPEG/MJPEG ou WebSocket/WebRTC a partir
  de captura SurfaceFlinger/MediaCodec/scrcpy headless; fps adaptativo
  (1–2 fps parado, 10–30 fps interativo) para não derreter CPU/GPU.
- **UI no plugin do DSH Web**: grade 2×2/5 miniaturas + modo expandido;
  estado por tela (app, título, fps, vivo); clique para focar; toque na
  miniatura vira `input -d` nas coordenadas normalizadas; barra de ações
  (abrir app/URL, fechar, perfil); indicadores de térmica/bateria.
- **Orquestração**: perfis por tela (apps/configs), arrastar/enviar app
  para outra tela, presets ("abrir grupo X"), automação pelo agente.
- **Integração**: opção de o drawer do shell abrir o painel diretamente.

**Riscos e medições obrigatórias antes de sair do papel:**

- **Térmica**: orçamento bruto de 90 °C na tela ligada (skill
  `thermal-budget-rodin`; bms `thermal_zone0` como guarda). 4–5 displays +
  encoders + apps é carga pesada: medir clock/pico térmico antes e abortar
  se passar do teto.
- **Desempenho/Hz**: displays virtuais do scrcpy nascem em 60 Hz (modo único
  no SurfaceFlinger); o rodin é 120 Hz na tela física. Stream não pode
  roubar o foco nem a taxa da tela do dono.
- **Memória**: 10,6 GiB RAM + 12 GiB zram; o estado atual (load ~18, swap
  ~7 GiB) já é apertado — limitar quantidade de displays/apps por memória
  livre e matar só o PGID ofensor (SSH nunca).
- **Limites do Android 17 / MTK**: quantidade máxima de displays virtuais,
  dono do display (`shell`/root), IME local, contexto SELinux (permissivo),
  convivência com o display virtual atual do `VirtualDisplay-MCP`.
- **Segurança**: API de input só em loopback com auth; nunca logar/expor
  token; comandos de input exigem uid shell/root.

**Fases sugeridas (só registro):**

1. MVP: painel com lista de displays + thumbnail 1–2 fps + criar/destruir +
   abrir app/URL.
2. Interativo: preview ~10–30 fps + toque/teclado.
3. Multi-tela 4–5: grade, perfis, envio de apps entre telas, ações do
   agente.
