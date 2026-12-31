/* ladder.software: the store's pages. They talk to the store's server at /api/store
   (see the LadderStore repository's README). Each part runs only on a page that has its element. */
(function () {
  'use strict';

  const API = '/api/store';
  const q = (s, el) => (el || document).querySelector(s);
  const qa = (s, el) => Array.from((el || document).querySelectorAll(s));

  /* ---------- Talking to the server ---------- */

  // Words for a status that came back without its own words
  function words(status) {
    if (status === 0) return "The store didn't answer. Check your connection, then try again.";
    if (status === 401) return 'Sign in first.';
    if (status === 403) return "Your account can't do that.";
    if (status === 404) return "The store doesn't have that.";
    if (status === 429) return 'You tried too many times. Wait an hour, then try again.';
    if (status === 503) return 'This part of the store is off for now. Try again later.';
    return 'Something went wrong (error ' + status + '). Try again.';
  }

  // One request. It gives { ok, status, data, error } and never throws.
  async function api(path, opts) {
    opts = opts || {};
    const init = { method: opts.method || (opts.body !== undefined ? 'POST' : 'GET'), credentials: 'same-origin', headers: { Accept: 'application/json' } };
    if (opts.body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(opts.body); }
    let res;
    try { res = await fetch(API + path, init); }
    catch (e) { return { ok: false, status: 0, data: {}, error: words(0) }; }
    let data = {};
    try { data = await res.json(); } catch (e) { data = {}; }
    if (!data || typeof data !== 'object') data = {};
    const error = res.ok ? '' : (typeof data.error === 'string' && data.error) || words(res.status);
    return { ok: res.ok, status: res.status, data, error };
  }

  // Which parts of the store have their settings. Asked once for each page.
  let statusAsked = null;
  const storeStatus = () => statusAsked || (statusAsked = api('/status'));

  // Go to an address that the server gave: Stripe's or GitHub's page, or one of ours
  function go(url) {
    if (typeof url === 'string' && (/^https:\/\//.test(url) || /^\/(?!\/)/.test(url))) { location.assign(url); return true; }
    return false;
  }

  /* ---------- Money: US cents ---------- */
  function usd(cents, always2) {
    const c = Math.round(Number(cents) || 0);
    const d = c / 100;
    const two = always2 || c % 100 !== 0;
    return 'US$' + d.toLocaleString('en-AU', { minimumFractionDigits: two ? 2 : 0, maximumFractionDigits: 2 });
  }
  const price = (cents) => (Math.round(Number(cents) || 0) === 0 ? 'Free' : usd(cents));

  // "1", "1.5", "$1.50" → 150 cents, or NaN
  function cents(text) {
    const s = String(text).trim().replace(/^US\$|^\$/i, '').replace(/,/g, '');
    if (!/^\d+(\.\d{0,2})?$|^\.\d{1,2}$/.test(s)) return NaN;
    return Math.round(parseFloat(s) * 100);
  }

  // Ladder's share, and the seller's, of a price
  function split(priceCents, percent) {
    const fee = Math.round(priceCents * percent / 100);
    return { fee, seller: priceCents - fee };
  }

  /* ---------- Building parts of a page. Text from the server always goes in as text. ---------- */
  function h(tag, attrs) {
    const el = document.createElement(tag);
    if (attrs) for (const k of Object.keys(attrs)) {
      const v = attrs[k];
      if (v == null || v === false) continue;
      if (k === 'class') el.className = v;
      else if (k === 'text') el.textContent = v;
      else if (k.slice(0, 2) === 'on') el.addEventListener(k.slice(2), v);
      else el.setAttribute(k, v === true ? '' : v);
    }
    for (let i = 2; i < arguments.length; i++) add(el, arguments[i]);
    return el;
  }
  function add(el, kid) {
    if (kid == null || kid === false) return;
    if (Array.isArray(kid)) kid.forEach((k) => add(el, k));
    else el.append(kid.nodeType ? kid : String(kid));
  }
  const say = (el, text, kind) => { if (!el) return; el.textContent = text || ''; el.className = 'say' + (kind ? ' ' + kind : ''); };

  // What a listing's status means, in words
  const STATUS = { pending: 'Waiting for approval', live: 'On sale', rejected: 'Not approved', removed: 'Removed' };

  // The name of an extension from its id: "jkroso/FEA.lad" → "FEA.lad"
  const nameOf = (id) => String(id).split('/').pop();
  // "owner/repo", or a package's id, which has no slash
  const validId = (id) => /^[A-Za-z0-9_.-]+(\/[A-Za-z0-9_.-]+)?$/.test(String(id || ''));

  /* ---------- Signing in, by a code that the store emails ----------
     account(el, { onChange(me), lead }) draws the sign-in form, or who is signed in.
     `me` is the answer of GET /me, or null when nobody is signed in. */
  function account(el, opts) {
    opts = opts || {};
    const st = { me: null, stage: 'email', email: '', off: false, down: false };

    async function load() {
      const [r, s] = await Promise.all([api('/me'), storeStatus()]);
      st.me = r.ok ? r.data : null;
      st.down = !r.ok && r.status !== 401;
      st.off = s.ok && s.data.signin === false;
      draw();
      if (opts.onChange) opts.onChange(st.me, r);
    }

    function draw() {
      el.replaceChildren();
      el.classList.add('acct');
      if (st.me) {
        el.append(h('p', { class: 'who' }, 'Signed in as ', h('b', { text: st.me.email }), h('span', { class: 'sep', 'aria-hidden': 'true' }, ' · '),
          h('button', { type: 'button', class: 'linkish', onclick: signout }, 'Sign out')));
        return;
      }
      if (st.down) { el.append(h('p', { class: 'say' }, "Sign-in isn't working right now.")); return; }
      if (st.off) { el.append(h('p', { class: 'say' }, 'Sign-in is off for now.')); return; }
      if (opts.lead) el.append(h('p', { class: 'acct-lead' }, opts.lead));
      const msg = h('p', { class: 'say', 'aria-live': 'polite' });
      if (st.stage === 'email') {
        const input = h('input', { class: 'input', id: el.id + '-email', type: 'email', name: 'email', autocomplete: 'email', required: true, placeholder: 'you@example.com', value: st.email });
        const btn = h('button', { class: 'btn go', type: 'submit' }, 'Email me a code');
        const form = h('form', { class: 'acct-form', novalidate: true },
          h('label', { class: 'lbl', for: input.id }, 'Your email address'),
          h('div', { class: 'inline' }, input, btn), msg);
        form.addEventListener('submit', async (e) => {
          e.preventDefault();
          const email = input.value.trim();
          if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) { say(msg, 'Type your whole email address, like you@example.com.', 'bad'); input.focus(); return; }
          btn.disabled = true; say(msg, 'Sending…');
          const r = await api('/signin', { body: { email } });
          btn.disabled = false;
          if (!r.ok) { say(msg, r.error, 'bad'); return; }
          st.email = email; st.stage = 'code'; draw();
          const c = q('input', el); if (c) c.focus();
        });
        el.append(form);
      } else {
        const input = h('input', { class: 'input code', id: el.id + '-code', type: 'text', name: 'code', inputmode: 'numeric', autocomplete: 'one-time-code', maxlength: '6', required: true, placeholder: '123456' });
        const btn = h('button', { class: 'btn go', type: 'submit' }, 'Sign in');
        const form = h('form', { class: 'acct-form', novalidate: true },
          h('p', { class: 'acct-lead' }, 'The store emailed a code to ', h('b', { text: st.email }), '. The code works for 15 minutes.'),
          h('label', { class: 'lbl', for: input.id }, 'The 6-digit code'),
          h('div', { class: 'inline' }, input, btn), msg,
          h('p', { class: 'say' }, h('button', { type: 'button', class: 'linkish', onclick: () => { st.stage = 'email'; draw(); } }, 'Use another email address')));
        form.addEventListener('submit', async (e) => {
          e.preventDefault();
          const code = input.value.replace(/\s/g, '');
          if (!/^\d{6}$/.test(code)) { say(msg, 'The code has 6 digits.', 'bad'); input.focus(); return; }
          btn.disabled = true; say(msg, 'Checking…');
          const r = await api('/verify', { body: { email: st.email, code, client: 'web' } });
          btn.disabled = false;
          if (!r.ok) { say(msg, r.error, 'bad'); input.select(); return; }
          st.stage = 'email';
          load();
        });
        el.append(form);
      }
    }

    async function signout() {
      await api('/signout', { body: {} });
      st.me = null; st.stage = 'email';
      draw();
      if (opts.onChange) opts.onChange(null, { ok: false, status: 401 });
    }

    load();
    return {
      reload: load,
      get me() { return st.me; },
      focus() { el.scrollIntoView({ behavior: 'smooth', block: 'center' }); const i = q('input', el); if (i) setTimeout(() => i.focus(), 300); },
    };
  }

  // A flash at the top of a page, from the address that Stripe or GitHub sent the browser back to
  function flash(el, kind, title, body) {
    if (!el) return;
    el.replaceChildren(h('div', { class: 'notice' + (kind ? ' ' + kind : ''), role: 'status' }, h('p', { class: 'nt' }, title), body || null));
    el.hidden = false;
  }

  /* ======================= The store: store.html ======================= */
  const shelf = q('#shelf');
  if (shelf) {
    const params = new URLSearchParams(location.search);
    const bought = params.get('bought');
    const fromApp = params.get('from') === 'app';
    const list = q('#listings');
    const packList = q('#package-list');
    const top = q('#store-say');
    let catalogue = [];
    let status = {};

    const acct = account(q('#account'), { onChange: () => loadCatalogue() });

    function showBought() {
      if (!bought && fromApp) { flash(q('#bought'), '', "Stripe didn't take a payment.", h('p', null, 'You can close this page and go back to Ladder.')); return; }
      if (!validId(bought)) return;
      const found = catalogue.find((l) => l.id === bought);
      const name = found ? found.name : nameOf(bought);
      const signin = 'If Ladder asks you to sign in, use the email address that you signed in with here.';
      const body = found && found.package
        ? h('div', null,
            h('p', null, 'It gives you ', titles(found.includes).join(', '), '. To install one of them:'),
            h('ol', { class: 'howto' },
              h('li', null, 'Open Ladder.'),
              h('li', null, 'Press ⌘⇧P, then run Install Extension.'),
              h('li', null, 'Choose the extension.'),
              h('li', null, signin)))
        : fromApp
        ? h('p', null, 'Go back to Ladder. It installs ', h('b', { text: name }), ' by itself.')
        : h('div', null,
            h('p', null, 'To install it:'),
            h('ol', { class: 'howto' },
              h('li', null, 'Open Ladder.'),
              h('li', null, 'Press ⌘⇧P, then run Install Extension.'),
              h('li', null, 'Choose ', h('b', { text: name }), '.'),
              h('li', null, signin)));
      flash(q('#bought'), 'ok', 'Stripe took your payment for ' + (found && found.package ? 'the ' + name + ' package' : name) + '.', body);
    }

    async function loadCatalogue() {
      const [cat, s] = await Promise.all([api('/catalogue'), storeStatus()]);
      status = s.ok ? s.data : {};
      if (!cat.ok || !Array.isArray(cat.data.listings)) {
        shelf.classList.add('closed');
        q('#account').hidden = true;
        flash(top, '', 'The store is closed for now.', h('p', null, 'Please come back later. Ladder itself is free, and you can still ', h('a', { class: 'plain', href: 'https://github.com/jkroso/Ladder/releases/latest' }, 'download it'), '.'));
        list.replaceChildren();
        return;
      }
      shelf.classList.remove('closed');
      q('#account').hidden = false;
      top.hidden = true;
      if (status.payments === false) flash(top, '', 'Payments are off for now.', h('p', null, "You can't buy an extension today. Please come back later. Free extensions still work."));
      catalogue = cat.data.listings;
      const packages = catalogue.filter((l) => l.package);
      const singles = catalogue.filter((l) => !l.package);
      q('#count').textContent = singles.length === 1 ? '1 extension' : singles.length + ' extensions';
      list.replaceChildren(...singles.map(card));
      q('#packages').hidden = packages.length === 0;
      packList.replaceChildren(...packages.map(packageCard));
      showBought();
    }

    // The titles of extensions, by their ids, in the catalogue's words
    function titles(ids) {
      return (ids || []).map((id) => {
        const x = catalogue.find((c) => c.id === id);
        return x ? x.title || x.name : nameOf(id);
      });
    }
    const titleOf = (id) => titles([id])[0];
    const costs = (id) => { const x = catalogue.find((c) => c.id === id); return x ? Math.round(Number(x.price) || 0) : 0; };

    // "A", "A and B", "A, B and C"
    function andList(words) {
      return words.length < 2 ? words.join('') : words.slice(0, -1).join(', ') + ' and ' + words[words.length - 1];
    }

    // Ask the store for Stripe's page, or for a listing that costs nothing now. `again` draws the card afresh.
    function buyButton(l, label, msg, again) {
      const btn = h('button', { class: 'btn go', type: 'button', disabled: status.payments === false && label !== 'Get' }, label);
      btn.addEventListener('click', async () => {
        if (!acct.me) { say(msg, 'Sign in first. The store then knows what you have, so you never pay twice.', 'bad'); acct.focus(); return; }
        btn.disabled = true; btn.textContent = label === 'Get' ? 'Adding it…' : 'Opening Stripe…'; say(msg, '');
        const r = await api('/checkout', { body: { listing: l.id, from: 'web' } });
        if (r.ok && r.data.owned) { loadCatalogue(); return; }
        if (r.ok && go(r.data.url)) return;
        btn.disabled = false; btn.textContent = label;
        if (r.status === 409) { loadCatalogue(); return; }
        say(msg, r.ok ? "Stripe didn't open. Try again." : r.error, 'bad');
      });
      return btn;
    }

    // A package: the extensions in it, its price, and the price for whoever is signed in
    function packageCard(l) {
      const msg = h('p', { class: 'say', 'aria-live': 'polite' });
      const full = Math.round(Number(l.price) || 0);
      const value = Math.round(Number(l.value) || 0);
      const signedIn = Array.isArray(l.have);
      const have = new Set(l.have || []);
      const mine = signedIn ? Math.round(Number(l.your_price) || 0) : full;
      const ids = l.includes || [];

      const items = h('ul', { class: 'includes' }, ids.map((id) =>
        h('li', { class: have.has(id) ? 'have' : '' }, titleOf(id), have.has(id) ? h('span', { class: 'vh' }, ' (you have it)') : null)));

      const priceEl = h('span', { class: 'price' });
      if (signedIn && !l.owned && mine < full) priceEl.append(h('s', { class: 'was' }, usd(full)), ' ', usd(mine));
      else priceEl.append(usd(full));
      const buy = h('div', { class: 'buy' }, priceEl);
      if (l.owned) {
        buy.append(h('span', { class: 'owned' }, h('span', { class: 'tag owned' }, 'Owned'), h('a', { class: 'plain', href: '#install' }, 'How to install')));
      } else if (signedIn && mine === 0) {
        buy.append(buyButton(l, 'Get', msg));
      } else {
        buy.append(buyButton(l, 'Buy for ' + usd(mine), msg));
      }

      // Why the price is what it is
      const paidHave = ids.filter((id) => have.has(id) && costs(id) > 0).map(titleOf);
      const why = l.owned ? null
        : signedIn && mine === 0 ? h('p', { class: 'why' }, 'You have each paid extension in it. The rest are free.')
        : signedIn && paidHave.length ? h('p', { class: 'why' }, 'You have ', andList(paidHave), ', so the price leaves out ', paidHave.length === 1 ? 'its' : 'their', ' share.')
        : value > full ? h('p', { class: 'why' }, usd(value) + ' if you buy them one by one.')
        : null;

      return h('article', { class: 'card listing package' + (l.owned ? ' is-owned' : '') },
        h('h3', { class: 'ttl', text: l.title }),
        h('span', { class: 'path' }, ids.length + ' extensions' + (l.maker ? ' · ' + l.maker : '')),
        h('p', { class: 'about', text: l.about || '' }),
        items, why, buy, msg);
    }

    function card(l) {
      const msg = h('p', { class: 'say', 'aria-live': 'polite' });
      const free = Math.round(Number(l.price) || 0) === 0;
      const buy = h('div', { class: 'buy' }, h('span', { class: 'price' }, price(l.price)));
      if (l.owned) {
        buy.append(h('span', { class: 'owned' }, h('span', { class: 'tag owned' }, 'Owned'), h('a', { class: 'plain', href: '#install' }, 'How to install')));
      } else if (free && l.public) {
        buy.append(h('button', { class: 'btn', type: 'button', onclick: () => say(msg, "It's free, and its code is on GitHub. In Ladder, press ⌘⇧P, then run Install Extension.") }, 'Get'));
      } else if (free) {
        const btn = h('button', { class: 'btn', type: 'button' }, 'Get');
        btn.addEventListener('click', async () => {
          if (!acct.me) { say(msg, 'Sign in first. The store gives the extension to your email address.', 'bad'); acct.focus(); return; }
          btn.disabled = true; say(msg, 'Adding it to your account…');
          const r = await api('/checkout', { body: { listing: l.id, from: 'web' } });
          btn.disabled = false;
          if (r.ok && r.data.owned) { l.owned = true; buy.parentNode.replaceWith(card(l)); return; }
          if (r.status === 409) { l.owned = true; buy.parentNode.replaceWith(card(l)); return; }
          say(msg, r.error || "The store didn't add it. Try again.", 'bad');
        });
        buy.append(btn);
      } else {
        buy.append(buyButton(l, 'Buy for ' + usd(l.price), msg));
      }
      return h('article', { class: 'card listing' + (l.owned ? ' is-owned' : '') },
        h('h3', { class: 'ttl', text: l.title || l.name }),
        h('span', { class: 'path' }, l.name + (l.maker ? ' · ' + l.maker : '')),
        h('p', { class: 'about', text: l.about || '' }),
        buy, msg);
    }
  }

  /* ======================= Selling: sell.html ======================= */
  const sell = q('#sell');
  if (sell) {
    const params = new URLSearchParams(location.search);
    const board = q('#board');
    const top = q('#sell-say');
    let seller = null;
    let repos = [];

    if (params.get('stripe') === 'done') flash(top, 'ok', 'Stripe sent you back.', h('p', null, 'Step 1 below shows whether Stripe can take payments for you yet.'));
    if (params.get('stripe') === 'again') flash(top, '', "Stripe's page ran out of time.", h('p', null, 'Press the Stripe button in step 1 again.'));
    if (params.get('github') === 'linked') flash(top, 'ok', 'GitHub is linked.', h('p', null, 'The repositories that the Ladder Store app can read are in step 3.'));
    if (params.get('github') === 'saved') flash(top, 'ok', 'GitHub saved your change.', h('p', null, "Step 3 lists the repositories that the Ladder Store app can read. If one is missing, press the button in step 2."));
    if (params.get('github') === 'failed') flash(top, 'bad', "GitHub didn't link.", h('p', null, 'Try step 2 again. If it fails again, write to ', h('a', { class: 'plain', href: 'mailto:hello@ladder.software' }, 'hello@ladder.software'), '.'));

    account(q('#account'), {
      lead: 'Sign in to list an extension, or to see how yours are selling.',
      onChange: (me) => (me ? loadSeller() : board.replaceChildren()),
    });

    async function loadSeller() {
      board.replaceChildren(h('p', { class: 'say' }, 'Getting your listings…'));
      const r = await api('/seller');
      if (!r.ok) { board.replaceChildren(h('div', { class: 'notice bad' }, h('p', { class: 'nt' }, "The store couldn't show your listings."), h('p', null, r.error))); return; }
      seller = r.data;
      repos = [];
      if (seller.github && seller.github.linked) {
        const rr = await api('/seller/repos');
        if (rr.ok && Array.isArray(rr.data.repos)) repos = rr.data.repos;
      }
      drawBoard();
    }

    // A drop-down of the countries where Stripe can make an account, named in the reader's language
    function countryPicker(codes) {
      let names;
      try { names = new Intl.DisplayNames([navigator.language || 'en'], { type: 'region' }); } catch (e) { names = null; }
      const name = (c) => (names && names.of(c)) || c;
      const mine = (String(navigator.language || '').split('-')[1] || '').toUpperCase();
      const select = h('select', { class: 'input', id: 'f-country', name: 'country', required: true },
        h('option', { value: '' }, 'Choose…'),
        ...codes.slice().sort((a, b) => name(a).localeCompare(name(b))).map((c) => h('option', { value: c, selected: c === mine }, name(c))));
      const field = h('div', { class: 'field' },
        h('label', { class: 'lbl', for: select.id }, 'Where your business is'),
        select,
        h('p', { class: 'note' }, "Stripe can't change it later. If your country isn't here, Stripe can't pay you there yet."));
      return { select, field };
    }

    function drawBoard() {
      const stripe = seller.stripe || {};
      const gh = seller.github || {};
      const listings = Array.isArray(seller.listings) ? seller.listings : [];

      // Step 1: Stripe
      const s1 = h('p', { class: 'say', 'aria-live': 'polite' });
      const sBtn = stripe.charges_enabled
        ? h('a', { class: 'btn', href: 'https://dashboard.stripe.com', target: '_blank', rel: 'noopener' }, 'Open your Stripe dashboard')
        : h('button', { class: 'btn go', type: 'button' }, stripe.connected ? 'Finish with Stripe' : 'Connect Stripe');
      // Stripe makes a seller's account in one country, so a new seller says which first
      const country = stripe.connected ? null : countryPicker(seller.countries || []);
      if (!stripe.charges_enabled) sBtn.addEventListener('click', async () => {
        if (country && !country.select.value) { say(s1, 'Choose the country where your business is.', 'bad'); country.select.focus(); return; }
        sBtn.disabled = true; say(s1, 'Opening Stripe…');
        const r = await api('/seller/stripe', { body: country ? { country: country.select.value } : {} });
        if (r.ok && go(r.data.url)) return;
        sBtn.disabled = false; say(s1, r.ok ? "Stripe didn't open. Try again." : r.error, 'bad');
      });
      const step1 = h('li', { class: stripe.charges_enabled ? 'done' : '' },
        h('h3', null, 'Connect Stripe'),
        h('p', null, !stripe.connected ? 'Buyers pay you through your own Stripe account. You need one for a paid extension.'
          : stripe.charges_enabled ? '✓ Stripe can take payments for you.'
          : 'Stripe needs more details from you before it can take payments.'),
        country ? country.field : null, sBtn, s1);

      // Step 2: GitHub
      const s2 = h('p', { class: 'say', 'aria-live': 'polite' });
      const gBtn = h('button', { class: 'btn' + (gh.linked ? '' : ' go'), type: 'button' }, gh.linked ? 'Add repositories' : 'Install on GitHub');
      gBtn.addEventListener('click', async () => {
        gBtn.disabled = true; say(s2, 'Opening GitHub…');
        const r = await api('/seller/github');
        if (r.ok && go(r.data.url)) return;
        gBtn.disabled = false; say(s2, r.ok ? "GitHub didn't open. Try again." : r.error, 'bad');
      });
      const accounts = Array.isArray(gh.accounts) ? gh.accounts : [];
      const step2 = h('li', { class: gh.linked ? 'done' : '' },
        h('h3', null, 'Link GitHub'),
        h('p', null, gh.linked ? ['✓ Linked to ', h('b', { text: accounts.join(', ') || 'your account' }), '.']
          : 'Install the Ladder Store app on the repositories that you sell. It can only read them.'),
        gBtn, s2);

      // Step 3: list an extension
      const step3 = h('li', { class: listings.length ? 'done' : '' },
        h('h3', null, 'List an extension'),
        h('p', null, 'Pick a repository, set its price, and send it to Jake. He approves it before it goes on sale.'),
        h('a', { class: 'btn', href: '#list' }, 'Fill in the form'));

      const form = listForm(stripe);
      const mine = h('ul', { class: 'mine' }, listings.length ? listings.map(row) : h('li', { class: 'empty' }, "You haven't listed an extension yet."));

      board.replaceChildren(
        h('ol', { class: 'steps sellsteps' }, step1, step2, step3),
        h('div', { class: 'sub', id: 'list' }, h('h3', null, 'List an extension'), form),
        h('div', { class: 'sub', id: 'yours' }, h('h3', null, 'Your extensions'), mine));
    }

    function shareLine(out, priceCents, pct) {
      if (!(priceCents >= 0) || !(pct >= 0 && pct <= 100)) { out.textContent = ''; return; }
      if (priceCents === 0) { out.textContent = 'Buyers pay nothing, and Ladder takes nothing.'; return; }
      const s = split(priceCents, pct);
      out.textContent = 'Buyers pay ' + usd(priceCents, true) + '. You get about ' + usd(s.seller, true) + " before Stripe's fee. Ladder gets " + usd(s.fee, true) + '.';
    }

    function checkPrice(c) {
      if (Number.isNaN(c)) return 'Type the price in dollars, like 5 or 4.50.';
      if (c !== 0 && (c < 50 || c > 99999)) return 'Set a price of 0 (free), or from US$0.50 to US$999.99.';
      return '';
    }
    function checkPct(text) {
      const p = Number(text);
      if (String(text).trim() === '' || !Number.isInteger(p) || p < 0 || p > 100) return 'Type a whole number from 0 to 100.';
      return '';
    }

    function listForm(stripe) {
      const open = repos.filter((r) => !r.listed);
      const msg = h('p', { class: 'say', 'aria-live': 'polite' });
      const repo = h('select', { class: 'input', id: 'f-repo', name: 'repo', disabled: !open.length },
        open.length ? [h('option', { value: '' }, 'Choose a repository'), open.map((r) => h('option', { value: r.id }, r.id + (r.private ? ' (private)' : ' (public)')))]
          : h('option', { value: '' }, repos.length ? 'You listed all of them' : 'Link GitHub first (step 2)'));
      const title = h('input', { class: 'input', id: 'f-title', name: 'title', type: 'text', maxlength: '60', placeholder: 'Wave', required: true });
      const about = h('textarea', { class: 'input', id: 'f-about', name: 'about', rows: '3', maxlength: '400', placeholder: 'What it does, in one or two sentences.', required: true });
      const priceIn = h('input', { class: 'input money', id: 'f-price', name: 'price', type: 'text', inputmode: 'decimal', value: '5', required: true });
      const pct = h('input', { class: 'input pct', id: 'f-pct', name: 'commission', type: 'number', min: '0', max: '100', step: '1', value: '20', required: true });
      const out = h('p', { class: 'share', 'aria-live': 'polite' });
      const hint = h('p', { class: 'say' });
      const update = () => {
        const c = cents(priceIn.value);
        shareLine(out, c, Number(pct.value));
        hint.textContent = c > 0 && !stripe.charges_enabled ? 'A paid extension goes on sale only after Stripe can take payments for you (step 1).' : '';
      };
      let autoTitle = true;
      repo.addEventListener('change', () => { if (autoTitle && repo.value) title.value = nameOf(repo.value).replace(/\.lad$/i, ''); });
      title.addEventListener('input', () => { autoTitle = title.value === ''; });
      priceIn.addEventListener('input', update);
      pct.addEventListener('input', update);
      update();

      const btn = h('button', { class: 'btn go', type: 'submit' }, 'Send for approval');
      const form = h('form', { class: 'list-form', novalidate: true },
        h('div', { class: 'field wide' }, h('label', { class: 'lbl', for: repo.id }, 'Repository'), repo),
        h('div', { class: 'field' }, h('label', { class: 'lbl', for: title.id }, 'Name in the store'), title),
        h('div', { class: 'field wide' }, h('label', { class: 'lbl', for: about.id }, 'What it does'), about),
        h('div', { class: 'field' }, h('label', { class: 'lbl', for: priceIn.id }, 'Price in US dollars'), h('div', { class: 'affix' }, h('span', { 'aria-hidden': 'true' }, 'US$'), priceIn)),
        h('div', { class: 'field' }, h('label', { class: 'lbl', for: pct.id }, "Ladder's share"), h('div', { class: 'affix after' }, pct, h('span', { 'aria-hidden': 'true' }, '%'))),
        h('div', { class: 'field wide' }, out, hint),
        h('div', { class: 'field wide' }, h('div', { class: 'inline' }, btn), msg));
      form.addEventListener('submit', async (e) => {
        e.preventDefault();
        const c = cents(priceIn.value);
        const bad = !repo.value ? 'Choose a repository.' : !title.value.trim() ? 'Give it a name.' : !about.value.trim() ? 'Say what it does.' : checkPrice(c) || checkPct(pct.value);
        if (bad) { say(msg, bad, 'bad'); return; }
        btn.disabled = true; say(msg, 'Sending…');
        const r = await api('/seller/listings', { body: { repo: repo.value, title: title.value.trim(), about: about.value.trim(), price: Math.round(c), commission: Math.round(Number(pct.value)) } });
        btn.disabled = false;
        if (!r.ok) { say(msg, r.error, 'bad'); return; }
        const sent = nameOf(repo.value);
        await loadSeller();
        const yours = q('#yours');
        if (!yours) return;
        const note = h('div', { class: 'notice ok sent', role: 'status' }, h('p', { class: 'nt' }, 'Sent. Jake checks ' + sent + ' before it goes on sale.'), h('p', null, 'Its status is in the list below.'));
        yours.insertBefore(note, yours.children[1] || null);
        note.scrollIntoView({ behavior: 'smooth', block: 'center' });
      });
      return form;
    }

    function row(l) {
      const msg = h('p', { class: 'say', 'aria-live': 'polite' });
      const acts = h('div', { class: 'acts' });
      const li = h('li', null,
        h('div', { class: 'nm' }, h('b', { text: l.title || l.name }), h('small', { text: l.id }), h('span', { class: 'tag st-' + l.status }, STATUS[l.status] || l.status)),
        h('dl', { class: 'nums' },
          h('div', null, h('dt', null, 'Price'), h('dd', null, price(l.price))),
          h('div', null, h('dt', null, "Ladder's share"), h('dd', null, (l.commission ?? 20) + '%')),
          h('div', null, h('dt', null, 'Sales'), h('dd', null, String(l.sales || 0))),
          h('div', null, h('dt', null, 'Buyers paid'), h('dd', null, usd(l.revenue || 0, true)))),
        acts,
        l.status === 'rejected' && l.note ? h('p', { class: 'jnote' }, h('b', null, "Jake's note: "), h('span', { text: l.note })) : null,
        msg);
      if (l.status !== 'removed') {
        add(acts, [
          l.status === 'rejected' ? null : h('button', { class: 'btn', type: 'button', onclick: () => edit(li, l) }, 'Change price'),
          h('button', { class: 'btn quiet', type: 'button', onclick: async (e) => {
            if (!confirm('Remove ' + l.name + ' from the store?\n\nPeople who bought it keep it, with its updates.')) return;
            e.target.disabled = true;
            const r = await api('/seller/listings/' + l.id, { body: { action: 'remove' } });
            if (!r.ok) { e.target.disabled = false; say(msg, r.error, 'bad'); return; }
            loadSeller();
          } }, 'Remove')]);
      }
      return li;
    }

    function edit(li, l) {
      if (q('.edit', li)) return;
      const msg = h('p', { class: 'say', 'aria-live': 'polite' });
      const p = h('input', { class: 'input money', type: 'text', inputmode: 'decimal', value: (Math.round(l.price || 0) / 100).toFixed(2), 'aria-label': 'Price in US dollars' });
      const c = h('input', { class: 'input pct', type: 'number', min: '0', max: '100', step: '1', value: String(l.commission ?? 20), 'aria-label': "Ladder's share in percent" });
      const out = h('p', { class: 'share' });
      const update = () => shareLine(out, cents(p.value), Number(c.value));
      p.addEventListener('input', update); c.addEventListener('input', update); update();
      const save = h('button', { class: 'btn go', type: 'submit' }, 'Save');
      const form = h('form', { class: 'edit', novalidate: true },
        h('div', { class: 'affix' }, h('span', { 'aria-hidden': 'true' }, 'US$'), p),
        h('div', { class: 'affix after' }, c, h('span', { 'aria-hidden': 'true' }, '%')),
        save, h('button', { class: 'btn quiet', type: 'button', onclick: () => form.remove() }, 'Cancel'),
        out, msg);
      form.addEventListener('submit', async (e) => {
        e.preventDefault();
        const pc = cents(p.value);
        const bad = checkPrice(pc) || checkPct(c.value);
        if (bad) { say(msg, bad, 'bad'); return; }
        save.disabled = true; say(msg, 'Saving…');
        const r = await api('/seller/listings/' + l.id, { body: { price: Math.round(pc), commission: Math.round(Number(c.value)) } });
        save.disabled = false;
        if (!r.ok) { say(msg, r.error, 'bad'); return; }
        loadSeller();
      });
      li.append(form);
      p.focus();
    }
  }

  /* ======================= Approving listings: store-admin.html ======================= */
  const admin = q('#admin');
  if (admin) {
    const board = q('#admin-board');
    const pick = q('#admin-status');
    let current = 'pending';
    const btns = qa('button', pick);
    const choose = (b) => {
      btns.forEach((x) => { x.setAttribute('aria-checked', String(x === b)); x.tabIndex = x === b ? 0 : -1; });
      current = b.dataset.status;
      load();
    };
    btns.forEach((b, i) => {
      b.addEventListener('click', () => choose(b));
      b.addEventListener('keydown', (e) => {
        const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
        if (!d) return;
        e.preventDefault();
        const n = btns[(i + d + btns.length) % btns.length];
        n.focus(); choose(n);
      });
    });

    let me = null;
    account(q('#account'), { onChange: (m) => { me = m; pick.hidden = !(me && me.admin); load(); } });

    async function load() {
      if (!me) { board.replaceChildren(); return; }
      if (!me.admin) { board.replaceChildren(h('div', { class: 'notice bad' }, h('p', { class: 'nt' }, "This page is for the store's admins."), h('p', null, 'Your email address is not on the list of admins.'))); return; }
      board.replaceChildren(h('p', { class: 'say' }, 'Getting the listings…'));
      const r = await api('/admin/listings?status=' + encodeURIComponent(current));
      if (!r.ok) { board.replaceChildren(h('div', { class: 'notice bad' }, h('p', { class: 'nt' }, "The store couldn't show the listings."), h('p', null, r.error))); return; }
      const ls = Array.isArray(r.data.listings) ? r.data.listings : [];
      board.replaceChildren(ls.length ? h('ul', { class: 'mine review' }, ls.map(item)) : h('p', { class: 'say' }, 'No listings have this status.'));
    }

    async function act(l, action, note, msg) {
      say(msg, 'Saving…');
      const r = await api('/admin/listings/' + l.id, { body: note ? { action, note } : { action } });
      if (!r.ok) { say(msg, r.error, 'bad'); return; }
      load();
    }

    function item(l) {
      const msg = h('p', { class: 'say', 'aria-live': 'polite' });
      const acts = h('div', { class: 'acts' });
      const li = h('li', null,
        h('div', { class: 'nm' }, h('b', { text: l.title || l.name }), h('small', { text: l.id }), h('span', { class: 'tag st-' + l.status, text: STATUS[l.status] || l.status })),
        h('dl', { class: 'nums' },
          h('div', null, h('dt', null, 'Seller'), h('dd', { text: (l.seller || '—') + ' · GitHub: ' + (l.github || 'not linked') })),
          h('div', null, h('dt', null, 'Price'), h('dd', null, price(l.price))),
          h('div', null, h('dt', null, "Ladder's share"), h('dd', null, (l.commission ?? 20) + '%')),
          h('div', null, h('dt', null, 'Sales'), h('dd', null, String(l.sales || 0) + ' · ' + usd(l.revenue || 0, true)))),
        h('p', { class: 'about', text: l.about || '' }),
        h('p', { class: 'links' }, h('a', { class: 'linkish', href: '/api/store/admin/listings/' + l.id + '/code', download: '' }, 'Download its code'), ' (a .tar.gz file of its main branch)'),
        l.note ? h('p', { class: 'jnote' }, h('b', null, 'Note: '), h('span', { text: l.note })) : null,
        acts, msg);
      if (l.status !== 'live') acts.append(h('button', { class: 'btn go', type: 'button', onclick: () => act(l, 'approve', '', msg) }, 'Approve'));
      if (l.status === 'pending') acts.append(h('button', { class: 'btn', type: 'button', onclick: () => reject(li, l, msg) }, 'Reject…'));
      if (l.status !== 'removed') acts.append(h('button', { class: 'btn quiet', type: 'button', onclick: () => { if (confirm('Remove ' + l.name + ' from the store? Buyers keep it.')) act(l, 'remove', '', msg); } }, 'Remove'));
      return li;
    }

    function reject(li, l, msg) {
      if (q('.edit', li)) return;
      const note = h('input', { class: 'input', type: 'text', placeholder: 'Why, for the seller', 'aria-label': 'Note for the seller' });
      const form = h('form', { class: 'edit' }, note, h('button', { class: 'btn go', type: 'submit' }, 'Reject'), h('button', { class: 'btn quiet', type: 'button', onclick: () => form.remove() }, 'Cancel'));
      form.addEventListener('submit', (e) => { e.preventDefault(); act(l, 'reject', note.value.trim(), msg); });
      li.insertBefore(form, msg);
      note.focus();
    }
  }
})();
