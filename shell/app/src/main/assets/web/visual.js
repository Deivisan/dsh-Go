// DeiviCel — moldura animada leve; idempotente a cada injeção.
(function () {
  if (document.getElementById('deivicel-frame')) return;
  var frame = document.createElement('div');
  frame.id = 'deivicel-frame';
  frame.setAttribute('aria-hidden', 'true');
  (document.body || document.documentElement).appendChild(frame);
})();
