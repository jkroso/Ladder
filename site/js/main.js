/* ==========================================================================
   ladder.software — Shared Interactive Behaviours
   1. Working ⌘E / Ladder-Snake source toggle on every page
   2. Live GitHub latest release lookup for macOS Download buttons
   3. Hero walkthrough video player + synced chapter jumps
   4. Studio Workbench 5-tab showcase with keyboard navigation
   5. Mobile navigation drawer
   ========================================================================== */

(function () {
  'use strict';

  const FALLBACK_VERSION = '0.6.0';
  const FALLBACK_URL = 'https://github.com/jkroso/Ladder/releases/latest';
  const RELEASE_API = 'https://api.github.com/repos/jkroso/Ladder/releases/latest';
  const CACHE_KEY = 'ladder_latest_release_v1';

  /* ------------------------------------------------------------------------
     1. Minimal, clean Markdown syntax highlighter for ⌘E Source Mode
     ------------------------------------------------------------------------ */
  function escapeHtml(str) {
    return str
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;');
  }

  function highlightInline(line) {
    let s = escapeHtml(line);
    // Inline code
    s = s.replace(/`([^`]+)`/g, '<span class="tok-mark">`</span><span class="tok-code">$1</span><span class="tok-mark">`</span>');
    // Links [text](url)
    s = s.replace(
      /\[([^\]]+)\]\(([^)]+)\)/g,
      '<span class="tok-mark">[</span><span class="tok-link-text">$1</span><span class="tok-mark">](</span><span class="tok-url">$2</span><span class="tok-mark">)</span>'
    );
    // Bold **text**
    s = s.replace(
      /\*\*([^*]+)\*\*/g,
      '<span class="tok-mark">**</span><span class="tok-bold">$1</span><span class="tok-mark">**</span>'
    );
    // Italic *text*
    s = s.replace(
      /(^|[^*])\*([^*]+)\*(?!\*)/g,
      '$1<span class="tok-mark">*</span><span class="tok-em">$2</span><span class="tok-mark">*</span>'
    );
    return s;
  }

  function highlightMarkdown(raw) {
    const lines = raw.replace(/^\n+|\n+$/g, '').split('\n');
    let inFence = false;
    let inFrontmatter = false;
    const out = [];

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];

      if (i === 0 && line.trim() === '---') {
        inFrontmatter = true;
        out.push('<span class="tok-mark">---</span>');
        continue;
      }
      if (inFrontmatter) {
        if (line.trim() === '---') {
          inFrontmatter = false;
          out.push('<span class="tok-mark">---</span>');
        } else {
          const idx = line.indexOf(':');
          if (idx > 0) {
            out.push(
              '<span class="tok-key">' + escapeHtml(line.slice(0, idx)) + '</span>' +
              '<span class="tok-mark">:</span>' +
              '<span class="tok-str">' + escapeHtml(line.slice(idx + 1)) + '</span>'
            );
          } else {
            out.push(escapeHtml(line));
          }
        }
        continue;
      }

      if (/^```/.test(line.trim())) {
        inFence = !inFence;
        out.push('<span class="tok-fence">' + escapeHtml(line) + '</span>');
        continue;
      }

      if (inFence) {
        if (/^\s*#/.test(line)) {
          out.push('<span class="tok-comment">' + escapeHtml(line) + '</span>');
        } else if (/^\s*[a-zA-Z0-9_-]+\s*:/.test(line)) {
          const idx = line.indexOf(':');
          out.push(
            '<span class="tok-key">' + escapeHtml(line.slice(0, idx)) + '</span>' +
            '<span class="tok-mark">:</span>' +
            '<span class="tok-str">' + escapeHtml(line.slice(idx + 1)) + '</span>'
          );
        } else {
          out.push(escapeHtml(line));
        }
        continue;
      }

      const heading = line.match(/^(#{1,6})(\s+)(.*)$/);
      if (heading) {
        out.push(
          '<span class="tok-mark">' + heading[1] + '</span>' +
          heading[2] +
          '<span class="tok-h">' + highlightInline(heading[3]) + '</span>'
        );
        continue;
      }

      const task = line.match(/^(\s*-\s+)(\[[ x]\])(\s+)(.*)$/);
      if (task) {
        out.push(
          '<span class="tok-mark">' + task[1] + '</span>' +
          '<span class="tok-check">' + task[2] + '</span>' +
          task[3] +
          highlightInline(task[4])
        );
        continue;
      }

      const bullet = line.match(/^(\s*[-*]\s+)(.*)$/);
      if (bullet) {
        out.push('<span class="tok-mark">' + bullet[1] + '</span>' + highlightInline(bullet[2]));
        continue;
      }

      const quote = line.match(/^(\s*>\s?)(.*)$/);
      if (quote) {
        out.push('<span class="tok-mark">' + escapeHtml(quote[1]) + '</span><span class="tok-comment">' + highlightInline(quote[2]) + '</span>');
        continue;
      }

      if (/^\|.*\|$/.test(line.trim())) {
        out.push(escapeHtml(line).replace(/\|/g, '<span class="tok-mark">|</span>'));
        continue;
      }

      out.push(highlightInline(line));
    }

    return out.join('\n');
  }

  function initSourceMode() {
    const sections = document.querySelectorAll('[data-md-section]');
    sections.forEach(function (sec) {
      const tpl = sec.querySelector('template.md-source');
      if (!tpl) return;
      const filename = sec.getAttribute('data-md-file') || 'page.md';
      const box = document.createElement('div');
      box.className = 'md-view';
      box.setAttribute('aria-label', 'Markdown source for ' + filename);

      const badge = document.createElement('div');
      badge.className = 'md-file-label';
      badge.textContent = filename;

      const pre = document.createElement('div');
      pre.innerHTML = highlightMarkdown(tpl.content.textContent || tpl.innerHTML);

      box.appendChild(badge);
      box.appendChild(pre);
      sec.appendChild(box);
    });

    const toggleBtns = document.querySelectorAll('.js-level-toggle');

    function setSourceMode(enabled) {
      if (enabled) {
        document.body.setAttribute('data-mode', 'source');
      } else {
        document.body.removeAttribute('data-mode');
      }
      toggleBtns.forEach(function (btn) {
        btn.setAttribute('aria-pressed', enabled ? 'true' : 'false');
        const label = btn.querySelector('.level-label');
        if (label) {
          label.textContent = enabled ? 'Climb up' : 'Source';
        }
        btn.title = enabled
          ? 'Climb back up to the rendered page (⌘E)'
          : 'Drop down a level to view Markdown source (⌘E)';
      });
    }

    function toggleMode() {
      const isSource = document.body.getAttribute('data-mode') === 'source';
      setSourceMode(!isSource);
    }

    toggleBtns.forEach(function (btn) {
      btn.addEventListener('click', toggleMode);
    });

    document.addEventListener('keydown', function (e) {
      if ((e.metaKey || e.ctrlKey) && !e.shiftKey && !e.altKey && e.key.toLowerCase() === 'e') {
        const tag = (document.activeElement && document.activeElement.tagName) || '';
        if (tag === 'INPUT' || tag === 'TEXTAREA') return;
        e.preventDefault();
        toggleMode();
      }
    });

    if (new URLSearchParams(window.location.search).has('source')) {
      setSourceMode(true);
    }
  }

  /* ------------------------------------------------------------------------
     2. Live GitHub Release Loader
     ------------------------------------------------------------------------ */
  function applyRelease(info) {
    const version = (info && info.version) || FALLBACK_VERSION;
    const url = (info && info.url) || FALLBACK_URL;

    document.querySelectorAll('.js-version').forEach(function (el) {
      el.textContent = 'v' + version.replace(/^v/, '');
    });

    document.querySelectorAll('.js-download-btn').forEach(function (el) {
      el.setAttribute('href', url);
    });
  }

  function initLatestRelease() {
    applyRelease({ version: FALLBACK_VERSION, url: FALLBACK_URL });

    try {
      const cached = sessionStorage.getItem(CACHE_KEY);
      if (cached) {
        const parsed = JSON.parse(cached);
        if (parsed && parsed.ts && Date.now() - parsed.ts < 15 * 60 * 1000) {
          applyRelease(parsed);
          return;
        }
      }
    } catch (_) {}

    if (typeof fetch !== 'function') return;

    fetch(RELEASE_API, { headers: { Accept: 'application/vnd.github+json' } })
      .then(function (res) {
        if (!res.ok) throw new Error('Release fetch failed');
        return res.json();
      })
      .then(function (data) {
        const tag = (data.tag_name || FALLBACK_VERSION).replace(/^v/, '');
        let zipUrl = data.html_url || FALLBACK_URL;
        if (Array.isArray(data.assets)) {
          const zip = data.assets.find(function (a) {
            return a && typeof a.name === 'string' && /\.zip$/i.test(a.name);
          });
          if (zip && zip.browser_download_url) {
            zipUrl = zip.browser_download_url;
          }
        }
        const info = { version: tag, url: zipUrl, ts: Date.now() };
        try {
          sessionStorage.setItem(CACHE_KEY, JSON.stringify(info));
        } catch (_) {}
        applyRelease(info);
      })
      .catch(function () {
        // Silent graceful fallback to v0.6.0 & releases/latest
      });
  }

  /* ------------------------------------------------------------------------
     3. Hero Video Player + Synced Chapter Jumps
     ------------------------------------------------------------------------ */
  function initHeroVideo() {
    const video = document.getElementById('hero-video');
    const overlay = document.getElementById('video-overlay');
    const chapterBtns = Array.from(document.querySelectorAll('.chapter-btn'));
    if (!video) return;

    function playVideo() {
      video.controls = true;
      const p = video.play();
      if (p && typeof p.catch === 'function') p.catch(function () {});
    }

    if (overlay) {
      overlay.addEventListener('click', function () {
        playVideo();
      });
    }

    video.addEventListener('play', function () {
      video.controls = true;
      if (overlay) overlay.classList.add('hidden');
    });

    video.addEventListener('ended', function () {
      if (overlay) overlay.classList.remove('hidden');
    });

    chapterBtns.forEach(function (btn) {
      btn.addEventListener('click', function () {
        const t = parseFloat(btn.getAttribute('data-time') || '0');
        video.currentTime = t;
        playVideo();
        updateActiveChapter(t);
      });
    });

    function updateActiveChapter(time) {
      let activeIndex = 0;
      for (let i = 0; i < chapterBtns.length; i++) {
        const start = parseFloat(chapterBtns[i].getAttribute('data-time') || '0');
        if (time + 0.15 >= start) activeIndex = i;
      }
      chapterBtns.forEach(function (btn, idx) {
        btn.classList.toggle('active', idx === activeIndex);
      });
    }

    video.addEventListener('timeupdate', function () {
      updateActiveChapter(video.currentTime);
    });
  }

  /* ------------------------------------------------------------------------
     4. Studio Workbench 5-Tab Showcase
     ------------------------------------------------------------------------ */
  function initTabs() {
    const tablist = document.querySelector('.workbench-tabs');
    if (!tablist) return;
    const tabs = Array.from(tablist.querySelectorAll('[role="tab"]'));
    const panels = Array.from(document.querySelectorAll('[role="tabpanel"]'));

    function activate(tab, shouldFocus) {
      const targetId = tab.getAttribute('aria-controls');
      tabs.forEach(function (t) {
        const on = t === tab;
        t.setAttribute('aria-selected', on ? 'true' : 'false');
        t.setAttribute('tabindex', on ? '0' : '-1');
      });
      panels.forEach(function (p) {
        p.classList.toggle('active', p.id === targetId);
      });
      if (shouldFocus) tab.focus();
    }

    tabs.forEach(function (tab, idx) {
      tab.addEventListener('click', function () {
        activate(tab, false);
      });
      tab.addEventListener('keydown', function (e) {
        if (e.key === 'ArrowRight') {
          e.preventDefault();
          activate(tabs[(idx + 1) % tabs.length], true);
        } else if (e.key === 'ArrowLeft') {
          e.preventDefault();
          activate(tabs[(idx - 1 + tabs.length) % tabs.length], true);
        } else if (e.key === 'Home') {
          e.preventDefault();
          activate(tabs[0], true);
        } else if (e.key === 'End') {
          e.preventDefault();
          activate(tabs[tabs.length - 1], true);
        }
      });
    });
  }

  /* ------------------------------------------------------------------------
     5. Mobile Navigation Drawer
     ------------------------------------------------------------------------ */
  function initMobileMenu() {
    const btn = document.getElementById('menu-btn');
    const drawer = document.getElementById('mobile-drawer');
    if (!btn || !drawer) return;

    btn.addEventListener('click', function () {
      const open = drawer.classList.toggle('open');
      btn.setAttribute('aria-expanded', open ? 'true' : 'false');
    });
  }

  /* ------------------------------------------------------------------------
     6. Floating Rounded Topbar on Scroll
     ------------------------------------------------------------------------ */
  function initScrolledTopbar() {
    const topbar = document.querySelector('.topbar');
    if (!topbar) return;

    function sync() {
      const y = window.scrollY || window.pageYOffset || document.documentElement.scrollTop || 0;
      topbar.classList.toggle('is-scrolled', y > 12);
    }

    sync();
    window.addEventListener('scroll', sync, { passive: true });
  }

  document.addEventListener('DOMContentLoaded', function () {
    initSourceMode();
    initLatestRelease();
    initHeroVideo();
    initTabs();
    initMobileMenu();
    initScrolledTopbar();
  });
})();
