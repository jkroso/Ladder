/* ladder.software: what the pages do. Each part runs only on a page that has its element. */
(function () {
  'use strict';

  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const q = (s, el) => (el || document).querySelector(s);
  const qa = (s, el) => Array.from((el || document).querySelectorAll(s));
  const seen = (el, fn, threshold) => new IntersectionObserver((es) => es.forEach((en) => fn(en.isIntersecting)), { threshold: threshold || 0.4 }).observe(el);

  /* ---------- The newest release, for the download links ---------- */
  const RELEASE_API = 'https://api.github.com/repos/jkroso/Ladder/releases/latest';
  const CACHE_KEY = 'ladder_latest_release_v2';
  // Each system's file in a release, and what the download button says to a visitor who has that system
  const FILES = {
    mac: { file: /^Ladder-[\d.]+\.zip$/, yours: 'Mac' },
    windows: { file: /^Ladder-Windows-[\d.]+\.zip$/, label: 'Download for Windows', needs: 'Windows 10 and 11', yours: 'PC' },
    linux: { file: /^Ladder-Linux-[\d.]+\.tar\.gz$/, label: 'Download for Linux', needs: 'Intel or AMD', yours: 'Linux computer' },
    arm: { file: /^Ladder-Linux-ARM-[\d.]+\.tar\.gz$/, label: 'Download for Linux', needs: 'ARM', yours: 'Linux computer' },
  };
  // A phone can't run Ladder, so it's offered the Mac's file, as a Mac is
  const agent = navigator.userAgent;
  const phone = /Android|iPhone|iPad|CrOS/.test(agent);
  let system = phone ? 'mac' : /Windows/.test(agent) ? 'windows' : !/Linux/.test(agent) ? 'mac' : /aarch64|armv/i.test(agent) ? 'arm' : 'linux';
  // "on your computer" names the visitor's own. Google and link previews read the page as it is, with "computer".
  if (!phone) {
    document.title = document.title.replace('your computer', 'your ' + FILES[system].yours);
    qa('.js-yours').forEach((el) => { el.textContent = FILES[system].yours; });
    if (system !== 'mac') qa('.js-mac-only').forEach((el) => el.remove());
  }
  let release = null;
  function showRelease() {
    const { label, needs } = FILES[system];
    if (label) {
      qa('.js-label').forEach((el) => { el.textContent = label; });
      qa('.js-needs').forEach((el) => { el.textContent = needs; });
      qa('.js-others').forEach((el) => { el.textContent = 'How to install it, and the files for other systems'; });
    }
    if (!release) return;
    qa('.js-version').forEach((el) => { el.textContent = 'v' + String(release.version).replace(/^v/, ''); });
    qa('.js-download').forEach((el) => el.setAttribute('href', (release.files[system] || release).url));
    qa('[data-file]').forEach((el) => {
      const file = release.files[el.dataset.file];
      if (!file) return;
      el.setAttribute('href', file.url);
      q('.js-size', el.parentElement).textContent = ' ' + Math.round(file.size / 1e6) + ' MB';
    });
  }
  showRelease();
  // Chrome on Linux says Intel for every processor, until it's asked
  if (system === 'linux' && navigator.userAgentData) navigator.userAgentData.getHighEntropyValues(['architecture'])
    .then((d) => { if (d.architecture === 'arm') { system = 'arm'; showRelease(); } }).catch(() => {});
  try {
    const cached = sessionStorage.getItem(CACHE_KEY);
    if (cached) { release = JSON.parse(cached); showRelease(); }
    else fetch(RELEASE_API, { headers: { Accept: 'application/vnd.github+json' } })
      .then((r) => (r.ok ? r.json() : null))
      .then((d) => {
        if (!d || !d.tag_name) return;
        release = { version: d.tag_name, url: d.html_url, files: {} };
        Object.entries(FILES).forEach(([name, { file }]) => {
          const found = (d.assets || []).find((a) => file.test(a.name));
          if (found) release.files[name] = { url: found.browser_download_url, size: found.size };
        });
        sessionStorage.setItem(CACHE_KEY, JSON.stringify(release));
        showRelease();
      })
      .catch(() => {});
  } catch (e) { /* storage or the network is off: the links keep their own address */ }

  /* ---------- Numbers ---------- */
  function fmt(v, how) {
    const [kind, unit] = (how || 'n0').split('|');
    let s;
    if (kind === 'money') s = '$' + Math.round(v).toLocaleString('en-AU');
    else if (kind === 'cents') s = Math.round(v * 100) + 'c';
    else if (kind === 'n1') s = v.toLocaleString('en-AU', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
    else s = Math.round(v).toLocaleString('en-AU');
    return s + (unit ? ' ' + unit : '');
  }

  /* ---------- Numbers you drag ----------
     <div data-sheet>
       <span class="sum" data-name="width" data-value="120" data-step="5" data-min="60" data-max="200" data-fmt="n0|mm">
       <span class="out" data-expr="width * 2" data-fmt="n0|mm">                                                        */
  function initSheet(sheet) {
    const vals = {};
    const sums = qa('.sum[data-name]', sheet);
    const outs = qa('.out[data-expr]', sheet);
    sums.forEach((s) => { vals[s.dataset.name] = parseFloat(s.dataset.value); });
    const names = Object.keys(vals);
    const fns = outs.map((o) => new Function(...names, 'return (' + o.dataset.expr + ');'));
    function render(changed) {
      sums.forEach((s) => { s.textContent = fmt(vals[s.dataset.name], s.dataset.fmt); s.setAttribute('aria-valuenow', vals[s.dataset.name]); });
      outs.forEach((o, i) => {
        const text = fmt(fns[i](...names.map((n) => vals[n])), o.dataset.fmt);
        if (o.textContent !== text) {
          o.textContent = text;
          if (changed) { o.classList.remove('tick'); void o.offsetWidth; o.classList.add('tick'); }
        }
      });
      sheet.dispatchEvent(new CustomEvent('sums', { detail: vals }));
    }
    sums.forEach((s) => {
      const step = parseFloat(s.dataset.step || '1');
      const min = parseFloat(s.dataset.min ?? '-Infinity');
      const max = parseFloat(s.dataset.max ?? 'Infinity');
      const set = (v) => { vals[s.dataset.name] = parseFloat(Math.min(max, Math.max(min, Math.round(v / step) * step)).toFixed(6)); render(true); };
      s.tabIndex = 0;
      s.setAttribute('role', 'slider');
      s.setAttribute('aria-label', s.dataset.label || s.dataset.name);
      s.setAttribute('aria-valuemin', min);
      s.setAttribute('aria-valuemax', max);
      s.title = 'Drag left or right';
      let x0 = 0, v0 = 0;
      s.addEventListener('pointerdown', (e) => { e.preventDefault(); s.setPointerCapture(e.pointerId); x0 = e.clientX; v0 = vals[s.dataset.name]; s.classList.add('drag'); sheet.dispatchEvent(new CustomEvent('touched')); });
      s.addEventListener('pointermove', (e) => {
        if (!s.classList.contains('drag')) return;
        const dx = e.clientX - x0;
        // The further the mouse goes, the faster the number changes. ⇧ makes each step ten times as big.
        set(v0 + Math.sign(dx) * Math.floor(Math.pow(Math.abs(dx) / 4, 1.18)) * step * (e.shiftKey ? 10 : 1));
      });
      const end = () => s.classList.remove('drag');
      s.addEventListener('pointerup', end);
      s.addEventListener('pointercancel', end);
      s.addEventListener('keydown', (e) => {
        const k = { ArrowRight: 1, ArrowUp: 1, ArrowLeft: -1, ArrowDown: -1 }[e.key];
        if (!k) return;
        e.preventDefault();
        set(vals[s.dataset.name] + k * step * (e.shiftKey ? 10 : 1));
      });
    });
    sheet._vals = vals;
    render(false);
  }
  qa('[data-sheet]').forEach(initSheet);

  /* ---------- A SolidCraft bracket, drawn in isometric from its numbers ---------- */
  function drawBracket(svg, p) {
    const W = p.width, H = p.height, T = p.thick, D = 70, n = Math.max(1, Math.round(p.holes));
    const r = Math.max(2, Math.min(5.5, (D - T) / 6, W / (n * 3.2)));
    const c = 0.866;
    const P = (x, y, z) => [(x - y) * c, (x + y) * 0.5 - z];
    const pt = (a) => P(...a).map((v) => v.toFixed(1)).join(' ');
    const face = (pts, fill) => `<path d="M${pts.map(pt).join('L')}Z" fill="${fill}"/>`;
    const ring = (cx, cy, cz, u, v, fill) => {
      let d = '';
      for (let i = 0; i <= 28; i++) {
        const a = (i / 28) * Math.PI * 2, ca = Math.cos(a) * r, sa = Math.sin(a) * r;
        d += (i ? 'L' : 'M') + pt([cx + ca * u[0] + sa * v[0], cy + ca * u[1] + sa * v[1], cz + ca * u[2] + sa * v[2]]);
      }
      return `<path d="${d}Z" fill="${fill}"/>`;
    };
    const top = '#E6DCC8', front = '#C9BBA2', side = '#A99A80', hole = '#4E4437';
    let s = '<g stroke="#3A3229" stroke-width=".7" stroke-linejoin="round">';
    s += face([[W, 0, 0], [W, T, 0], [W, T, H], [W, 0, H]], side);
    s += face([[0, 0, H], [W, 0, H], [W, T, H], [0, T, H]], top);
    s += face([[0, T, T], [W, T, T], [W, T, H], [0, T, H]], front);
    s += face([[W, 0, 0], [W, D, 0], [W, D, T], [W, 0, T]], side);
    s += face([[0, T, T], [W, T, T], [W, D, T], [0, D, T]], top);
    s += face([[0, D, 0], [W, D, 0], [W, D, T], [0, D, T]], front);
    for (let i = 0; i < n; i++) {
      const x = (W * (i + 0.5)) / n;
      s += ring(x, T + (D - T) / 2, T, [1, 0, 0], [0, 1, 0], hole);
      if (H - T > 5 * r) s += ring(x, T, T + (H - T) * 0.62, [1, 0, 0], [0, 0, 1], hole);
    }
    s += '</g>';
    const a = P(0, D + 16, 0), b = P(W, D + 16, 0), m = P(W / 2, D + 16, 0);
    const t1 = P(0, D + 10, 0), t2 = P(0, D + 22, 0), t3 = P(W, D + 10, 0), t4 = P(W, D + 22, 0);
    s += `<g stroke="#9C5626" stroke-width=".8" fill="none"><path d="M${a.join(' ')}L${b.join(' ')}M${t1.join(' ')}L${t2.join(' ')}M${t3.join(' ')}L${t4.join(' ')}"/></g>`;
    const my = (m[1] + 12).toFixed(1), mx = m[0].toFixed(1);
    s += `<text x="${mx}" y="${my}" transform="rotate(30 ${mx} ${my})" font-family="Geist Mono, monospace" font-size="8.5" fill="#9C5626" text-anchor="middle">${Math.round(W)} mm</text>`;
    const h1 = P(W + 14, 0, 0), h2 = P(W + 14, 0, H), hm = P(W + 14, 0, H / 2);
    s += `<g stroke="#9C5626" stroke-width=".8" fill="none"><path d="M${h1.join(' ')}L${h2.join(' ')}M${(h1[0] - 5).toFixed(1)} ${h1[1].toFixed(1)}h10M${(h2[0] - 5).toFixed(1)} ${h2[1].toFixed(1)}h10"/></g>`;
    s += `<text x="${(hm[0] + 6).toFixed(1)}" y="${hm[1].toFixed(1)}" font-family="Geist Mono, monospace" font-size="8.5" fill="#9C5626">${Math.round(H)} mm</text>`;
    svg.innerHTML = s;
  }
  // A bracket takes the numbers of the sheet it's in. A number the sheet lacks keeps the design's own value.
  qa('svg[data-bracket]').forEach((svg) => {
    const sheet = svg.closest('[data-sheet]');
    const own = { width: 120, height: 80, thick: 6, holes: 3 };
    const draw = () => drawBracket(svg, Object.assign({}, own, sheet ? sheet._vals : {}, svg._set || {}));
    svg._draw = draw;
    if (sheet) sheet.addEventListener('sums', draw);
    draw();
  });

  /* ---------- A window of Ladder that opens one file at a time ---------- */
  const win = q('#win');
  if (win) {
    const tabs = qa('.switch [data-wv]');
    const views = qa('.wv', win);
    const path = q('#win-path'), kind = q('#win-kind'), cap = q('#win-cap');
    let at = 0, timer = null, stopped = false;
    const open = (i) => {
      at = i;
      const t = tabs[i];
      tabs.forEach((b) => b.setAttribute('aria-selected', String(b === t)));
      views.forEach((v) => {
        const on = v.id === t.dataset.wv;
        v.classList.toggle('on', on);
        const vid = q('video', v);
        if (vid) {
          if (on && !reduce) { vid.currentTime = 0; vid.play().catch(() => {}); }
          else vid.pause();
        }
      });
      if (path) {
        const parts = t.dataset.path.split('/');
        path.innerHTML = parts.map((p, k) => (k === parts.length - 1 ? `<b>${p}</b>` : `<span>${p}</span>`)).join('<span class="sep">/</span>');
      }
      if (kind) kind.textContent = t.dataset.kind;
      if (cap) cap.textContent = t.dataset.cap;
    };
    const stop = () => { stopped = true; clearTimeout(timer); timer = null; };
    const schedule = () => {
      if (reduce || stopped) return;
      clearTimeout(timer);
      const vid = q('.wv.on video', win);
      const dur = parseInt(tabs[at].dataset.dur || '', 10) || (vid ? 14200 : 5200);
      timer = setTimeout(() => { open((at + 1) % tabs.length); schedule(); }, dur);
    };
    const go = () => { if (!reduce && !stopped && !timer) schedule(); };
    qa('.wv video', win).forEach((vid) => {
      vid.addEventListener('click', () => { stop(); vid.paused ? vid.play() : vid.pause(); });
    });
    tabs.forEach((b, i) => {
      b.addEventListener('click', () => { stop(); open(i); });
      b.addEventListener('keydown', (e) => {
        const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
        if (!d) return;
        e.preventDefault(); stop();
        const n = (i + d + tabs.length) % tabs.length;
        tabs[n].focus(); open(n);
      });
    });
    win.addEventListener('pointerdown', stop);
    win.addEventListener('focusin', stop);
    seen(win, (on) => (on ? go() : stop()), 0.5);
  }

  /* ---------- A CSV file as a table: change a number, and the costs follow ---------- */
  const csv = q('#wv-csv');
  if (csv && q('#csv-total', csv)) {
    const money = (v) => '$' + v.toLocaleString('en-AU', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    const num = (s) => parseFloat(String(s).replace(/[^0-9.\-]/g, '')) || 0;
    const add = () => {
      let total = 0;
      qa('tbody tr', csv).forEach((tr) => {
        const [, qty, each, cost] = tr.children;
        const v = num(qty.textContent) * num(each.textContent);
        cost.textContent = money(v);
        total += v;
      });
      q('#csv-total').textContent = money(total);
    };
    qa('td[contenteditable]', csv).forEach((td) => {
      td.addEventListener('input', add);
      td.addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); td.blur(); } });
      td.addEventListener('blur', () => { if (td.cellIndex === 2) td.textContent = money(num(td.textContent)); });
    });
    add();
  }

  /* ---------- A terminal that types when it comes into view ---------- */
  qa('.term[data-play]').forEach((t) => seen(t, (on) => on && t.classList.add('shown'), 0.5));

  /* ---------- The agent cuts the long pauses out of an interview ---------- */
  const cutBox = q('#agent-cut');
  if (cutBox) {
    const speech = [9, 12, 6, 10, 8, 7, 11];
    const pauses = [3, 0.8, 4.5, 2.5, 0.6, 3.5];
    const lane = q('#lane');
    const total = speech.reduce((a, b) => a + b, 0) + pauses.reduce((a, b) => a + b, 0);
    const shorter = total - pauses.filter((p) => p > 1).reduce((a, b) => a + b, 0);
    let seed = 7;
    const rnd = () => ((seed = (seed * 9301 + 49297) % 233280) / 233280);
    const wave = (len) => {
      const bars = Math.round(len * 3.2);
      let d = '';
      for (let i = 0; i < bars; i++) { const h = 6 + rnd() * 34; d += `<rect x="${(i / bars * 100).toFixed(2)}%" y="${(27 - h / 2).toFixed(1)}" width="1.6" height="${h.toFixed(1)}" rx=".8"/>`; }
      return `<svg aria-hidden="true"><g fill="#9DBBE6">${d}</g></svg>`;
    };
    const els = [];
    speech.forEach((len, i) => {
      const s = document.createElement('div');
      s.className = 'seg'; s.innerHTML = wave(len); s.dataset.len = len;
      lane.append(s); els.push(s);
      if (i < pauses.length) {
        const g = document.createElement('div'), p = pauses[i];
        g.className = 'gap ' + (p > 1 ? 'cut' : 'keep');
        g.dataset.len = p;
        if (p > 1) g.innerHTML = `<span>${p.toFixed(1)} s</span>`;
        lane.append(g); els.push(g);
      }
    });
    const clock = (s) => Math.floor(s / 60) + ':' + String(Math.round(s % 60)).padStart(2, '0');
    const layout = () => {
      const done = cutBox.classList.contains('cut-done');
      const span = done ? shorter : total;
      let x = 0;
      els.forEach((el) => {
        const len = +el.dataset.len, gone = done && el.classList.contains('cut');
        el.style.left = (x / span * 100) + '%';
        el.style.width = gone ? '0%' : (len / span * 100) + '%';
        if (!gone) x += len;
      });
      q('#cut-len').textContent = done ? `${clock(total)} → ${clock(shorter)}` : clock(total);
    };
    layout();
    const undo = q('#undo');
    let played = false;
    seen(cutBox, (on) => {
      if (!on || played) return;
      played = true;
      const msgs = qa('.msg', cutBox);
      msgs.forEach((m, i) => setTimeout(() => m.classList.add('on'), reduce ? 0 : 300 + i * 850));
      setTimeout(() => { cutBox.classList.add('cut-done'); layout(); undo.hidden = false; }, reduce ? 0 : 300 + msgs.length * 850);
    }, 0.45);
    undo.addEventListener('click', () => {
      const done = cutBox.classList.toggle('cut-done');
      layout();
      undo.innerHTML = done ? '<kbd>⌘Z</kbd><span>Take it back</span>' : '<kbd>⇧⌘Z</kbd><span>Do it again</span>';
    });
  }

  /* ---------- Folders that work like apps ---------- */
  qa('[data-tree]').forEach((tree) => {
    const view = document.getElementById(tree.dataset.tree);
    const btns = qa('button[data-fv]', tree);
    const pick = (b) => {
      btns.forEach((x) => x.setAttribute('aria-selected', String(x === b)));
      qa('.fv', view).forEach((v) => v.classList.toggle('on', v.id === b.dataset.fv));
    };
    btns.forEach((b, i) => {
      b.addEventListener('click', () => pick(b));
      b.addEventListener('keydown', (e) => {
        const d = { ArrowDown: 1, ArrowUp: -1 }[e.key];
        if (!d) return;
        e.preventDefault();
        const n = btns[(i + d + btns.length) % btns.length];
        n.focus(); pick(n);
      });
    });
  });

  /* ---------- Geo survey edited across all three levels of abstraction ---------- */
  qa('[data-geo-video]').forEach((demo) => {
    const shot = q('.geo-shot', demo);
    const vid = shot && q('video', shot);
    if (!vid) return;
    let inView = false;
    let userPaused = false;
    const sync = () => {
      if (!reduce && inView && !userPaused) {
        const p = vid.play();
        if (p && typeof p.catch === 'function') p.catch(() => {});
        shot.classList.remove('paused');
      } else {
        vid.pause();
        shot.classList.toggle('paused', userPaused);
      }
    };
    vid.addEventListener('click', () => {
      if (vid.paused) {
        userPaused = false;
        const p = vid.play();
        if (p && typeof p.catch === 'function') p.catch(() => {});
        shot.classList.remove('paused');
      } else {
        userPaused = true;
        vid.pause();
        shot.classList.add('paused');
      }
    });
    seen(demo, (on) => {
      inView = on;
      sync();
    }, 0.15);
  });

  /* ---------- Two levels of one file, with a line you drag ---------- */
  qa('.compare').forEach((cmp) => {
    const legend = document.querySelector(`[data-legend-for="${cmp.id}"]`);
    const handle = q('.handle', cmp);
    let cut = parseFloat(cmp.dataset.cut || '50');
    const set = (p) => {
      cut = Math.max(0, Math.min(100, p));
      cmp.style.setProperty('--cut', cut + '%');
      if (legend) legend.style.setProperty('--cut', cut + '%');
      handle.setAttribute('aria-valuenow', Math.round(cut));
    };
    const at = (e) => { const r = cmp.getBoundingClientRect(); set(((e.clientX - r.left) / r.width) * 100); };
    let drag = false;
    cmp.addEventListener('pointerdown', (e) => { drag = true; cmp.setPointerCapture(e.pointerId); at(e); });
    cmp.addEventListener('pointermove', (e) => { if (drag) at(e); });
    cmp.addEventListener('pointerup', () => { drag = false; });
    handle.addEventListener('keydown', (e) => { const d = { ArrowRight: 4, ArrowLeft: -4 }[e.key]; if (d) { e.preventDefault(); set(cut + d); } });
    set(cut);
  });

  /* ---------- The walkthrough, and its chapters ---------- */
  qa('[data-film]').forEach((wrap) => {
    const v = q('video', wrap);
    const start = q('.film-play', wrap);
    const chapters = qa(`[data-chapters="${wrap.id}"] [data-t]`);
    const playAt = (t) => { v.currentTime = t; v.play(); wrap.classList.add('playing'); };
    if (start) start.addEventListener('click', () => playAt(v.currentTime || 0));
    chapters.forEach((c) => c.addEventListener('click', () => playAt(parseFloat(c.dataset.t))));
    v.addEventListener('click', () => (v.paused ? v.play() : v.pause()));
    v.addEventListener('timeupdate', () => {
      let on = null;
      chapters.forEach((c) => { if (v.currentTime >= parseFloat(c.dataset.t) - 0.05) on = c; });
      chapters.forEach((c) => c.setAttribute('aria-pressed', String(c === on)));
    });
  });

  /* ---------- One CSV file at four levels: a table, its text, its bytes and its bits ---------- */
  const levels = q('#levels-demo');
  if (levels) {
    const text = levels.dataset.csv.replace(/\\n/g, '\n');
    const bytes = Array.from(new TextEncoder().encode(text));
    const hex = bytes.map((b) => b.toString(16).padStart(2, '0'));
    const rowsOf = (arr, per, fn) => { const out = []; for (let i = 0; i < arr.length; i += per) out.push(fn(arr.slice(i, i + per), i)); return out.join('\n'); };
    q('#lv-text').textContent = text;
    q('#lv-hex').innerHTML = rowsOf(hex, 12, (r, i) => `<span class="a">${i.toString(16).padStart(4, '0')}</span>  ${r.join(' ')}`);
    q('#lv-bits').innerHTML = rowsOf(bytes.slice(0, 48), 6, (r, i) => `<span class="a">${String(i).padStart(3, ' ')}</span>  ${r.map((b) => b.toString(2).padStart(8, '0')).join(' ')}`) + '\n<span class="a">…</span>';
    const steps = qa('.lv-steps button', levels);
    const show = (name) => {
      steps.forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.lv === name)));
      qa('.lv', levels).forEach((l) => l.classList.toggle('on', l.dataset.lv === name));
      q('#lv-note').textContent = levels.querySelector(`.lv-steps [data-lv="${name}"]`).dataset.note;
    };
    steps.forEach((b) => b.addEventListener('click', () => show(b.dataset.lv)));
    show('table');
  }

  /* ---------- How much an agent asks before it acts ---------- */
  const modes = q('#modes');
  if (modes) {
    const btns = qa('button', modes);
    const say = q('#mode-say');
    const pick = (b) => { btns.forEach((x) => { x.setAttribute('aria-checked', String(x === b)); x.tabIndex = x === b ? 0 : -1; }); say.textContent = b.dataset.say; };
    btns.forEach((b, i) => {
      b.addEventListener('click', () => pick(b));
      b.addEventListener('keydown', (e) => {
        const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
        if (!d) return;
        e.preventDefault();
        const n = btns[(i + d + btns.length) % btns.length];
        n.focus(); pick(n);
      });
    });
    pick(btns[0]);
  }

  /* ---------- An agent's question on the page, and the lines it writes ---------- */
  const ask = q('#ask');
  if (ask) {
    const src = q('#ask-src');
    const opts = qa('.opt', ask);
    const size = q('#ask-size'), sizeOut = q('#ask-size-out');
    const mk = (s) => `<span class="mk">${s}</span>`;
    const render = () => {
      const lines = [mk('```ask'), 'How should the first screen look?'];
      opts.forEach((o) => lines.push(`${o.getAttribute('aria-checked') === 'true' ? mk('(') + '<span class="c">x</span>' + mk(')') : mk('( )')} ${o.dataset.line}`));
      lines.push(`Name size: <span class="c">${size.value}px</span> ${mk('(80px to 160px)')}`);
      lines.push('Accent: <span class="c">#9c5626</span>');
      lines.push(mk('```'));
      src.innerHTML = lines.join('\n');
      sizeOut.textContent = size.value + 'px';
    };
    opts.forEach((o) => o.addEventListener('click', () => { opts.forEach((x) => x.setAttribute('aria-checked', String(x === o))); render(); }));
    size.addEventListener('input', render);
    render();
  }

  /* ---------- A diff to take or leave ---------- */
  qa('.diff').forEach((d) => {
    const state = q('.diff-state', d);
    qa('[data-act]', d).forEach((b) => b.addEventListener('click', () => {
      const act = b.dataset.act;
      d.classList.toggle('took', act === 'take');
      d.classList.toggle('left', act === 'leave');
      state.textContent = act === 'take' ? 'Taken. Ladder wrote the change into greet.jl.' : act === 'leave' ? 'Left. greet.jl stays as it was.' : '';
    }));
  });

  /* ---------- An agent resizes a part when you ask it to ---------- */
  const resize = q('#ask-resize');
  if (resize) {
    const svg = q('svg[data-bracket]', resize.closest('.linked') || document);
    resize.addEventListener('click', () => {
      const tall = !svg._set;
      svg._set = tall ? { height: 25 } : null;
      svg._draw();
      resize.querySelector('span').textContent = tall ? '⌘Z Take it back' : 'Send';
      q('#resize-say').textContent = tall ? 'The agent set height = 25mm. Nothing is saved until you press ⌘S.' : '';
    });
  }

  /* ---------- The "ie" in "lad[ie]s" slides out width-wise ---------- */
  const tagIe = q('.tagline-ie');
  if (tagIe && !reduce) {
    const glyph = q('span', tagIe);
    let on = false;
    setInterval(() => {
      on = !on;
      const w = glyph ? glyph.getBoundingClientRect().width : 0;
      tagIe.style.width = on ? w.toFixed(2) + 'px' : '0px';
      tagIe.classList.toggle('on', on);
    }, 3000);
  }

  /* ---------- The path at the top and the outline follow your reading ---------- */
  const bar = q('#bar');
  const outline = q('.outline');
  const links = outline ? qa('li a', outline) : [];
  const secs = links.map((a) => q(a.getAttribute('href')));
  const dot = outline && q('.dot', outline);
  const left = outline && q('.left', outline);
  const now = q('#crumb-now');
  const home = now ? now.textContent : '';
  const words = secs.map((s) => s.innerText.split(/\s+/).length);
  let shown = home;
  function update() {
    if (bar) bar.classList.toggle('scrolled', scrollY > 8);
    if (!outline) return;
    const mid = innerHeight * 0.4;
    let i = -1;
    secs.forEach((s, k) => { if (s.getBoundingClientRect().top < mid) i = k; });
    const base = now && now.dataset.base;
    const name = i < 0 ? home : (base ? base + ' / ' : '') + links[i].textContent.toLowerCase();
    if (now && name !== shown) {
      shown = name;
      now.classList.add('swap');
      setTimeout(() => { now.textContent = name; now.classList.remove('swap'); }, 160);
    }
    const k = Math.max(0, i);
    const r = secs[k].getBoundingClientRect();
    const f = i < 0 ? 0 : Math.max(0, Math.min(1, (mid - r.top) / r.height));
    const a = links[k];
    dot.style.setProperty('--y', (a.offsetTop + 8 + f * Math.max(0, a.offsetHeight - 14)) + 'px');
    links.forEach((l, j) => l.setAttribute('aria-current', String(j === i)));
    const rest = words.slice(k + 1).reduce((x, y) => x + y, 0) + Math.round(words[k] * (1 - f));
    left.textContent = Math.max(1, Math.round(rest / 230)) + ' min left';
  }
  addEventListener('scroll', update, { passive: true });
  addEventListener('resize', update);
  update();
})();
