(function () {
  'use strict';
  document.addEventListener('DOMContentLoaded', function () {
    if (!window.HTMLDialogElement) return;
    var dialog = document.createElement('dialog');
    dialog.className = 'select-dialog';
    dialog.innerHTML = '<header><h2 id="select-menu-title"></h2><button type="button" class="select-close"></button></header><div class="select-options"></div>';
    dialog.setAttribute('aria-labelledby', 'select-menu-title');
    document.body.appendChild(dialog);
    var entries = [], current = null;
    function isEnglish() { return document.documentElement.lang.indexOf('en') === 0; }
    function title(select) {
      var field = select.closest('.field');
      return (field && field.querySelector('label') ? field.querySelector('label').textContent : select.id === 'language-select' ? (isEnglish() ? 'Language' : '語言') : select.getAttribute('aria-label')) || '';
    }
    function refresh() {
      entries.forEach(function (entry) {
        var option = entry.select.selectedOptions[0];
        entry.button.querySelector('span').textContent = option ? option.textContent : '';
        entry.button.setAttribute('aria-label', title(entry.select) + ': ' + (option ? option.textContent : ''));
        entry.button.disabled = entry.select.disabled;
      });
      dialog.querySelector('.select-close').textContent = isEnglish() ? 'Cancel' : '取消';
    }
    function close() { dialog.close(); }
    dialog.querySelector('.select-close').addEventListener('click', close);
    dialog.addEventListener('click', function (event) { if (event.target === dialog) { var r = dialog.getBoundingClientRect();if(event.clientX < r.left || event.clientX > r.right || event.clientY < r.top || event.clientY > r.bottom) close(); } });
    dialog.addEventListener('close', function () { if (current) { current.button.setAttribute('aria-expanded', 'false');current.button.focus({preventScroll:true}); } });
    function open(entry) {
      current = entry;refresh();
      dialog.querySelector('h2').textContent = title(entry.select);
      var list = dialog.querySelector('.select-options');list.replaceChildren();
      Array.from(entry.select.options).forEach(function (option) {
        if (option.hidden) return;
        var button = document.createElement('button');button.type = 'button';button.className = 'select-option';
        button.disabled = option.disabled;
        button.setAttribute('aria-pressed', String(option.selected));
        var text = document.createElement('span');text.textContent = option.textContent;
        var mark = document.createElement('span');mark.className = 'select-mark';mark.textContent = option.selected ? '✓' : '';mark.setAttribute('aria-hidden', 'true');
        button.append(text, mark);
        button.addEventListener('click', function () {
          var changed = entry.select.value !== option.value;
          entry.select.value = option.value;
          if (changed) { entry.select.dispatchEvent(new Event('input', {bubbles:true}));entry.select.dispatchEvent(new Event('change', {bubbles:true})); }
          refresh();close();
        });
        list.appendChild(button);
      });
      entry.button.setAttribute('aria-expanded', 'true');dialog.showModal();
      var selected = list.querySelector('[aria-pressed=true]');if (selected) selected.focus();
    }
    document.querySelectorAll('select.input').forEach(function (select) {
      var button = document.createElement('button');button.type = 'button';button.className = 'input select-trigger';
      button.setAttribute('aria-haspopup', 'dialog');button.setAttribute('aria-expanded', 'false');
      button.innerHTML = '<span></span><span aria-hidden="true" class="select-chevron">⌄</span>';
      var entry = {select:select,button:button};entries.push(entry);
      select.hidden = true;select.after(button);
      button.addEventListener('click', function () { open(entry); });
      select.addEventListener('change', refresh);
    });
    window.refreshSelectMenus = refresh;
    new MutationObserver(refresh).observe(document.documentElement,{attributes:true,attributeFilter:['lang']});
    refresh();
  });
})();
