/* Lightweight theme controller (auto / light / dark / oled). No timers or canvas. */
(function () {
  'use strict';
  var root = document.documentElement;
  var key = root.dataset.themeKey || 'smbdwebui_theme';
  var modes = ['auto', 'light', 'dark', 'oled'];
  var mode = 'auto';
  try { mode = localStorage.getItem(key) || mode; } catch (_) {}
  if (modes.indexOf(mode) < 0) mode = 'auto';

  function apply() {
    if (mode === 'auto') root.removeAttribute('data-theme');
    else root.setAttribute('data-theme', mode);
  }
  apply();

  document.addEventListener('DOMContentLoaded', function () {
    var group = document.getElementById('theme-picker');
    if (!group) return;
    var buttons = group.querySelectorAll('[data-theme-btn]');

    function renderLabels() {
      var lang = (root.lang || '').toLowerCase();
      var words = lang.indexOf('en') === 0
        ? ['Theme', 'System', 'Light', 'Dark', 'OLED']
        : /^(zh-cn|zh-hans)$/.test(lang)
          ? ['配色主题', '跟随系统', '浅色', '深色', 'OLED 黑']
          : ['配色主題', '跟隨系統', '淺色', '深色', 'OLED 黑'];
      group.setAttribute('aria-label', words[0]);
      var label = group.querySelector('.theme-label');
      if (label) label.textContent = words[0];
      buttons.forEach(function (button) {
        var idx = modes.indexOf(button.dataset.themeBtn);
        if (idx >= 0) button.textContent = words[idx + 1];
        button.setAttribute('aria-pressed', String(button.dataset.themeBtn === mode));
      });
    }

    buttons.forEach(function (button) {
      button.addEventListener('click', function () {
        mode = button.dataset.themeBtn;
        if (modes.indexOf(mode) < 0) mode = 'auto';
        apply();
        try { localStorage.setItem(key, mode); } catch (_) {}
        renderLabels();
      });
    });

    new MutationObserver(renderLabels).observe(root, { attributes: true, attributeFilter: ['lang'] });
    renderLabels();
  });
})();
