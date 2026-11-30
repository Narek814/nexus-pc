// Progressive enhancement only: the site works without this file.
(function () {
  'use strict';

  // Copy SHA-256.
  var btn = document.getElementById('copy-sha');
  var code = document.getElementById('sha-value');
  var status = document.getElementById('copy-status');
  if (btn && code) {
    btn.hidden = false;
    var timer;
    var selectHash = function () {
      var r = document.createRange();
      r.selectNodeContents(code);
      var s = window.getSelection();
      s.removeAllRanges();
      s.addRange(r);
    };
    var show = function (text) {
      btn.textContent = text;
      if (status) status.textContent = text;
      clearTimeout(timer);
      timer = setTimeout(function () {
        btn.textContent = btn.dataset.copy;
        if (status) status.textContent = '';
      }, 2000);
    };
    btn.addEventListener('click', function () {
      var value = code.textContent.trim();
      if (navigator.clipboard && window.isSecureContext) {
        navigator.clipboard.writeText(value).then(function () {
          show(btn.dataset.copied);
        }, function () {
          show(btn.dataset.failed);
          selectHash();
        });
      } else {
        show(btn.dataset.failed);
        selectHash();
      }
    });
  }

  // Open the FAQ item targeted by the URL hash.
  var openFromHash = function () {
    var id = decodeURIComponent(location.hash.slice(1));
    if (id.indexOf('faq-') !== 0) return;
    var el = document.getElementById(id);
    if (el && el.tagName === 'DETAILS') {
      el.open = true;
      el.scrollIntoView();
    }
  };
  window.addEventListener('hashchange', openFromHash);
  openFromHash();

  // Keep the anchor when switching language.
  var langLinks = document.querySelectorAll('a[data-keep-hash]');
  Array.prototype.forEach.call(langLinks, function (a) {
    a.addEventListener('click', function () {
      if (location.hash) a.href = a.href.split('#')[0] + location.hash;
    });
  });

  // Mobile menu: close after choosing an item, and on Escape.
  var menu = document.querySelector('.nav-mobile');
  if (menu) {
    menu.addEventListener('click', function (e) {
      if (e.target.closest('a')) menu.open = false;
    });
    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' && menu.open) {
        menu.open = false;
        menu.querySelector('summary').focus();
      }
    });
  }
})();
