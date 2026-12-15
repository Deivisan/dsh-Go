// DeiviCel — moldura animada leve + botão do menu (drawer do DSH Web); idempotente.
(function () {
  if (!document.getElementById('deivicel-frame')) {
    var frame = document.createElement('div');
    frame.id = 'deivicel-frame';
    frame.setAttribute('aria-hidden', 'true');
    (document.body || document.documentElement).appendChild(frame);
  }

  // Botão flutuante que abre/fecha a barra lateral (drawer do dsh_web_phone.js:
  // histórico de chats, plugins, projetos). Fica no compositor, sobre a header
  // row da conversa; o app reserva o espaço via --dsh-app-lead/--dsh-app-lead-h.
  if (!document.getElementById('deivicel-menu')) {
    var btn = document.createElement('button');
    btn.id = 'deivicel-menu';
    btn.type = 'button';
    btn.setAttribute('aria-label', 'Abrir menu lateral');
    btn.setAttribute('aria-controls', 'deivicel-sidebar');
    btn.innerHTML = '<span></span><span></span><span></span>';
    btn.addEventListener('click', function (e) {
      e.preventDefault();
      e.stopPropagation();
      if (window.__dshApp && window.__dshApp.toggleSidebar) {
        window.__dshApp.toggleSidebar();
        return;
      }
      // Fallback: alterna o atributo que o CSS do drawer usa no frame.
      var f = document.querySelector('[data-slot="root"] > [class*="_frame"]');
      if (!f) return;
      if (f.hasAttribute('data-dsh-app-drawer')) f.removeAttribute('data-dsh-app-drawer');
      else f.setAttribute('data-dsh-app-drawer', '');
    });
    (document.body || document.documentElement).appendChild(btn);
  }

  // Diagnóstico único: lista popovers/menus que o back nativo considera
  // visíveis (ajuda a achar fantasmas do DSH Web que engolem o 1º back).
  window.setTimeout(function () {
    try {
      var sel = '[role="dialog"], [role="menu"], [role="listbox"], [data-cordis-panel]';
      var found = document.querySelectorAll(sel);
      var out = [];
      for (var i = 0; i < found.length; i++) {
        var el = found[i];
        var cs = getComputedStyle(el);
        var r = el.getBoundingClientRect();
        if (r.width < 1 || r.height < 1) continue;
        if (cs.visibility === 'hidden' || cs.display === 'none') continue;
        out.push((el.getAttribute('role') || (el.hasAttribute('data-cordis-panel') ? 'cordis' : el.tagName))
          + ' modal=' + el.getAttribute('aria-modal')
          + ' op=' + (+cs.opacity)
          + ' ' + Math.round(r.width) + 'x' + Math.round(r.height)
          + ' text=' + JSON.stringify((el.innerText || '').trim().slice(0, 32)));
      }
      if (out.length) console.log('DEIVICEL_POPUPS n=' + out.length + ' | ' + out.join(' || '));
    } catch (e) {}
  }, 1200);

  // Sonda de refresh rate: mede ~1,5s de requestAnimationFrame uma vez por
  // carregamento e manda para o log nativo (DeiviCelMetrics / DEIVICEL_RAF).
  // Barata (só callbacks rAF) e serve para validar 60/90/120 Hz no aparelho.
  if (window.__dvRafProbe) return;
  window.__dvRafProbe = true;
  var n = 0;
  var t0 = 0;
  function tick(t) {
    if (!t0) t0 = t;
    n++;
    var dt = t - t0;
    if (dt >= 1500) {
      var fps = n > 1 ? ((n - 1) * 1000) / dt : 0;
      console.log('DEIVICEL_RAF fps=' + fps.toFixed(1) + ' frames=' + n + ' dt=' + dt.toFixed(0));
      return;
    }
    requestAnimationFrame(tick);
  }
  requestAnimationFrame(tick);
})();
