// DeiviCel — camada visual mínima.
// O visual padrão do DSH Web fica intacto (sem molduras, brilhos nem botões
// injetados); a barra lateral usa o opener/drawer oficiais do próprio DSH.
//
// Sonda de refresh rate: mede ~1,5s de requestAnimationFrame uma vez por
// carregamento e manda para o log nativo (DeiviCelMetrics / DEIVICEL_RAF).
// Barata (só callbacks rAF) e serve para validar 60/90/120 Hz no aparelho.
(function () {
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
