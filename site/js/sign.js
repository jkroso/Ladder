// sign.html: a page that somebody sent from Ladder, and the box to sign it in.
//
// The address ends in #<secret>, which the email gave. The store gives the page
// for that secret, as the HTML that the sender's Ladder wrote, and takes the
// strokes that the signer draws. The page shows in a frame that runs none of
// its code. Ladder put an empty place in it where the box goes
// (#ladder-sign-here), and this script lays the box over that place.
//
// A stroke is a list of [x, y] in a box 420 wide and 130 tall, as Ladder's
// `signature` block writes it, so the signature has the same shape in Ladder.
(() => {
  'use strict';

  const WIDE = 420, TALL = 130;   // the box, in its own measure
  const LINE = 100, EDGE = 24;    // the line to sign on: how far down, and how far its ends are from the sides
  const INK = 2;                  // how thick the ink is
  const STEP = 1;                 // how far the pen moves before a stroke gets a new place
  const CROSS = [[[EDGE, LINE - 16], [EDGE + 9, LINE - 7]], [[EDGE + 9, LINE - 16], [EDGE, LINE - 7]]];

  const $ = id => document.getElementById(id);
  const secret = decodeURIComponent(location.hash.slice(1));
  const api = '/api/store/sign/' + encodeURIComponent(secret);

  let req = null;       // what the store said of the page
  let strokes = [];     // the strokes of the signature
  let pen = null;       // the stroke that the pen draws now, or null
  let marker = null;    // the place in the page that the box goes over, or null
  let busy = false;     // true while the store takes the signature
  let placed;           // call it once the box is in its place
  const ready = new Promise(done => { placed = done; });

  const day = t => new Date(t * 1000).toLocaleDateString(undefined, { day: 'numeric', month: 'long', year: 'numeric' });
  const when = t => new Date(t * 1000).toLocaleString(undefined, { day: 'numeric', month: 'long', year: 'numeric', hour: 'numeric', minute: '2-digit' });

  function say(words, kind) {
    const s = $('say');
    s.textContent = words;
    s.className = 'say' + (kind ? ' ' + kind : '');
    return s;
  }

  // --- the page --------------------------------------------------------------------------

  async function open() {
    if (!secret) return stop('This link is missing its last part. Open the whole link from the email.');
    let res, body;
    try {
      res = await fetch(api, { headers: { Accept: 'application/json' }, cache: 'no-store' });
      body = await res.json();
    } catch (e) {
      return stop("This page couldn't reach ladder.software. Check your connection, then reload the page.");
    }
    if (!res.ok) return stop(body.error || `ladder.software said no (${res.status}).`);
    req = body;
    strokes = req.strokes || [];
    document.title = `Sign ${req.title} — Ladder`;
    $('title').textContent = req.title;
    const frame = $('page');
    frame.addEventListener('load', () => { fit(); settle(); }, { once: true });
    // A link in the page opens in a new tab, not in the frame. On a phone, a wide table scrolls across and long code breaks, so that none of the page is cut off.
    const more = '<base target="_blank"><style>table { display: block; max-width: 100%; overflow-x: auto; } :not(pre) > code { overflow-wrap: anywhere; }</style>';
    frame.srcdoc = /<head[^>]*>/i.test(req.html) ? req.html.replace(/<head([^>]*)>/i, '<head$1>' + more) : more + req.html;
    $('sheet').hidden = false;
    $('signbar').hidden = false;
    words();
  }

  function stop(words) {
    $('title').textContent = "This page can't be signed";
    const l = $('lead');
    l.textContent = words;
    l.classList.add('bad');
  }

  // The frame is as tall as its page, so that the window scrolls it, and the box stays over its place
  function fit() {
    const frame = $('page'), doc = frame.contentDocument;
    if (!doc || !doc.documentElement) return;
    const tall = Math.ceil(doc.documentElement.getBoundingClientRect().height);
    if (tall > 0) frame.style.height = tall + 'px';
    marker = doc.getElementById('ladder-sign-here');
    place();
    placed();
  }

  // Fit again when the page's pictures and fonts come, and when the window changes its width
  function settle() {
    const doc = $('page').contentDocument;
    doc.querySelectorAll('img').forEach(img => img.complete || img.addEventListener('load', fit, { once: true }));
    doc.fonts && doc.fonts.ready.then(fit);
    [250, 1000, 3000].forEach(t => setTimeout(fit, t));
    let w = window.innerWidth;
    window.addEventListener('resize', () => { if (window.innerWidth !== w) { w = window.innerWidth; fit(); } });
  }

  // --- the box -----------------------------------------------------------------------------

  function place() {
    const pad = $('pad'), frame = $('page');
    let w, h;
    if (marker) {
      // The place has a dashed edge for a browser with no script. The box draws its own edge over it.
      marker.style.borderColor = 'transparent';
      const r = marker.getBoundingClientRect();
      w = r.width;
      h = r.height || w * TALL / WIDE;
      pad.classList.remove('below');
      pad.style.left = (frame.offsetLeft + r.left) + 'px';
      pad.style.top = (frame.offsetTop + r.top) + 'px';
    } else {
      // A page with no place for the box has it at its foot
      w = Math.min(WIDE, $('sheet').clientWidth - 40);
      h = w * TALL / WIDE;
      pad.classList.add('below');
    }
    if (!(w > 0)) return;
    pad.style.width = w + 'px';
    pad.style.height = h + 'px';
    const dpr = window.devicePixelRatio || 1;
    pad.width = Math.round(w * dpr);
    pad.height = Math.round(h * dpr);
    draw();
  }

  // A stroke, from the middle of each part to the middle of the next, bent at the place between, as Ladder draws it
  function curve(ctx, points) {
    ctx.beginPath();
    ctx.moveTo(points[0][0], points[0][1]);
    for (let i = 1; i < points.length - 1; i++) {
      const mx = (points[i][0] + points[i + 1][0]) / 2, my = (points[i][1] + points[i + 1][1]) / 2;
      ctx.quadraticCurveTo(points[i][0], points[i][1], mx, my);
    }
    const end = points[points.length - 1];
    ctx.lineTo(end[0], end[1]);
    ctx.stroke();
  }

  function draw() {
    const pad = $('pad'), ctx = pad.getContext('2d');
    if (!pad.width) return;
    const s = pad.width / WIDE;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, pad.width, pad.height);
    ctx.setTransform(s, 0, 0, s, 0, 0);
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    // The box, the line to sign on, and the ✕ at its left end, as paper forms have
    ctx.beginPath();
    ctx.roundRect(0.5, 0.5, WIDE - 1, TALL - 1, 8);
    ctx.fillStyle = '#fdfcf9';
    ctx.fill();
    ctx.lineWidth = 1;
    ctx.strokeStyle = req && req.status === 'waiting' ? '#c9bea4' : '#d8d0bd';
    ctx.stroke();
    ctx.strokeStyle = '#6b6259';
    ctx.beginPath();
    ctx.moveTo(EDGE, LINE);
    ctx.lineTo(WIDE - EDGE, LINE);
    ctx.stroke();
    ctx.lineWidth = 1.5;
    CROSS.forEach(([a, b]) => { ctx.beginPath(); ctx.moveTo(a[0], a[1]); ctx.lineTo(b[0], b[1]); ctx.stroke(); });
    if (!strokes.length && !pen && req && req.status === 'waiting') {
      ctx.fillStyle = '#ada187';
      ctx.font = '13px ui-sans-serif, -apple-system, system-ui, sans-serif';
      ctx.textAlign = 'center';
      ctx.fillText('Sign here', WIDE / 2, LINE - 12);
    }
    ctx.strokeStyle = '#2b2622';
    ctx.lineWidth = INK;
    strokes.forEach(p => curve(ctx, p));
    pen && pen.length && curve(ctx, pen.length === 1 ? [pen[0], pen[0]] : pen);
  }

  // The place in the box that the pointer is at
  function at(e) {
    const r = $('pad').getBoundingClientRect();
    const x = (e.clientX - r.left) / r.width * WIDE, y = (e.clientY - r.top) / r.height * TALL;
    return [Math.round(x * 10) / 10, Math.round(y * 10) / 10];
  }

  const drawable = () => req && req.status === 'waiting' && !busy;

  function down(e) {
    if (!drawable() || e.button !== 0) return;
    e.preventDefault();
    $('pad').setPointerCapture(e.pointerId);
    pen = [at(e)];
    draw();
  }

  function move(e) {
    if (!pen) return;
    const events = e.getCoalescedEvents ? e.getCoalescedEvents() : [e];
    for (const ev of (events.length ? events : [e])) {
      const p = at(ev), q = pen[pen.length - 1];
      Math.hypot(p[0] - q[0], p[1] - q[1]) >= STEP && pen.push(p);
    }
    draw();
  }

  function up() {
    if (!pen) return;
    const p = pen;
    pen = null;
    // A dot alone before the first stroke is a click by mistake, as in Ladder. Later, a dot is the dot of an i.
    if (p.length > 1) strokes.push(p);
    else if (strokes.length) strokes.push([p[0], p[0]]);
    draw();
    words();
  }

  // --- the words and the buttons ----------------------------------------------------------

  function words() {
    const lead = $('lead');
    const sender = req.from || 'the sender';   // the site gives the sender's address, unless their account is gone
    lead.textContent = '';
    if (req.status === 'signed') {
      lead.textContent = `${req.name} signed this page on ${when(req.signed)}.`;
      const s = say(`ladder.software keeps this signed copy, and emailed a link to it to ${req.name} and to ${sender}. The page's fingerprint (SHA-256):`, 'good');
      const hash = document.createElement('span');
      hash.className = 'hash';
      hash.textContent = req.hash;
      s.appendChild(hash);
      $('pad').classList.add('done');
      $('clear').hidden = $('sign').hidden = true;
      return;
    }
    lead.append(`${req.from || 'Somebody'} asks you, ${req.name}, to sign this page. Read it, then sign in the box with your name under it. The link works until ${day(req.expires)}. `);
    const go = document.createElement('a');
    go.href = '#';
    go.textContent = 'Go to the box';
    // Before the page in the frame has come, the box isn't in its place yet
    go.addEventListener('click', e => { e.preventDefault(); ready.then(() => $('pad').scrollIntoView({ behavior: 'smooth', block: 'center' })); });
    lead.append(go);
    if (busy) return;
    $('clear').disabled = !strokes.length;
    $('sign').disabled = !strokes.length;
    say(strokes.length ?
      `When you click Sign, what you drew becomes your signature on this page. ladder.software keeps the signed copy, and emails a link to it to you and to ${sender}.` :
      'Draw your signature in the box, with a finger or the mouse.');
  }

  async function sign() {
    if (busy || !strokes.length || req.status !== 'waiting') return;
    busy = true;
    $('sign').disabled = $('clear').disabled = true;
    say('Signing…');
    let res, body;
    try {
      res = await fetch(api, { method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
                                body: JSON.stringify({ strokes }) });
      body = await res.json();
    } catch (e) {
      busy = false;
      words();
      return say("Your signature didn't reach ladder.software. Check your connection, then click Sign again.", 'bad');
    }
    busy = false;
    if (!res.ok) {
      words();
      return say(body.error || `ladder.software said no (${res.status}).`, 'bad');
    }
    req = body;
    strokes = req.strokes || strokes;
    draw();
    words();
  }

  const pad = $('pad');
  pad.addEventListener('pointerdown', down);
  pad.addEventListener('pointermove', move);
  pad.addEventListener('pointerup', up);
  pad.addEventListener('pointercancel', up);
  $('clear').addEventListener('click', () => { strokes = []; draw(); words(); });
  $('sign').addEventListener('click', sign);
  window.addEventListener('hashchange', () => location.reload());
  open();
})();
