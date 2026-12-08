# On-demand CSS and vanilla JS runtime modules for visual, spatial, review, and embedded views:
# :panzoom, :gallery, :signature, :map, :takeoff, :ask, :changes, :check, :find, :contact, :flame, :logs, :json

export VISUAL_CSS, VISUAL_JS

const CSS_PANZOOM = raw"""
.ladder-panzoom { border: 1px solid var(--ld-line); border-radius: 8px; overflow: hidden; background: var(--ld-surface); }
.ladder-panzoom .ladder-bar { border: 0; border-bottom: 1px solid var(--ld-line); border-radius: 0; }
.ladder-panzoom .ld-pz-view { position: relative; overflow: hidden; cursor: grab; min-height: 120px; padding: 12px; display: flex; align-items: center; justify-content: center; }
.ladder-panzoom .ld-pz-view:active { cursor: grabbing; }
.ladder-panzoom .ld-pz-inner { transform-origin: center center; transition: transform 0.05s linear; width: 100%; }
.ladder-panzoom .ld-pz-inner svg { display: block; max-width: 100%; height: auto; margin: 0 auto; }
.ladder-panzoom.fullscreen { position: fixed; inset: 16px; z-index: 9995; margin: 0; display: flex; flex-direction: column; box-shadow: 0 20px 60px rgba(0,0,0,0.35); }
.ladder-panzoom.fullscreen .ld-pz-view { flex: 1; }
"""

const CSS_GALLERY = raw"""
.ladder-gallery img { cursor: zoom-in; transition: transform 0.14s; }
.ladder-gallery img:hover { transform: scale(1.02); }
.ladder-modal { position: fixed; inset: 0; z-index: 9996; background: rgba(15, 14, 13, 0.9); display: flex; flex-direction: column; align-items: center; justify-content: center; padding: 24px; }
.ladder-modal img { max-width: 92vw; max-height: 80vh; border-radius: 8px; box-shadow: 0 12px 40px rgba(0,0,0,0.45); object-fit: contain; }
.ladder-modal .ld-lb-bar { position: fixed; top: 16px; right: 20px; display: flex; gap: 8px; align-items: center; color: #fff; font: 13px var(--ld-sans); }
.ladder-modal .ld-lb-nav { position: fixed; top: 50%; transform: translateY(-50%); background: rgba(255,255,255,0.16); color: #fff; border: 0; width: 42px; height: 42px; border-radius: 50%; font-size: 22px; cursor: pointer; }
.ladder-modal .ld-lb-nav:hover { background: rgba(255,255,255,0.28); }
.ladder-modal .ld-lb-prev { left: 16px; }
.ladder-modal .ld-lb-next { right: 16px; }
.ladder-modal .ld-lb-cap { color: #e8e3da; font: 14px var(--ld-sans); margin-top: 12px; }
"""

const CSS_SIGNATURE = raw"""
.ladder-signature .ld-sig-box { max-width: 440px; border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); overflow: hidden; }
.ladder-signature canvas { display: block; width: 100%; height: 130px; touch-action: none; cursor: crosshair; }
.ladder-signature .ld-sig-bar { display: flex; gap: 6px; padding: 6px 10px; background: var(--ld-block); border-top: 1px solid var(--ld-line); align-items: center; font-size: 12px; color: var(--ld-dim); }
"""

const CSS_MAP = raw"""
.ladder-map .ld-map-stage { position: relative; overflow: hidden; border: 1px solid var(--ld-line); border-radius: 0 0 8px 8px; background: var(--ld-block); cursor: grab; }
.ladder-map .ld-map-stage:active { cursor: grabbing; }
.ladder-map .ld-map-inner { position: relative; transform-origin: center center; display: inline-block; width: 100%; }
.ladder-map .ld-map-inner img { display: block; width: 100%; height: auto; user-select: none; pointer-events: none; }
.ladder-map .ld-pin { position: absolute; width: 16px; height: 16px; margin: -8px 0 0 -8px; border-radius: 50%; border: 2px solid #fff; box-shadow: 0 2px 6px rgba(0,0,0,0.35); cursor: pointer; transition: transform 0.12s; }
.ladder-map .ld-pin:hover, .ladder-map .ld-pin.ladder-marked { transform: scale(1.35); z-index: 5; }
.ladder-map .ld-pin.main { background: #d63b2f; }
.ladder-map .ld-pin.other { background: #2a78d6; }
"""

const CSS_TAKEOFF = raw"""
.ladder-takeoff .ld-to-plan { border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); padding: 8px; margin-bottom: 10px; overflow: hidden; }
.ladder-takeoff .ld-to-plan svg { display: block; width: 100%; height: auto; }
.ladder-takeoff tr[data-mark-key] { cursor: pointer; }
.ladder-takeoff tr[data-mark-key]:hover { background: var(--ld-hover); }
"""

const CSS_ASK = raw"""
.ladder-ask .ld-ask-card { border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); padding: 14px 16px; }
.ladder-ask .ld-ask-q { font-weight: 600; font-size: 15px; margin: 0 0 10px; color: var(--ld-ink); }
.ladder-ask .ld-ask-opt { display: flex; align-items: center; gap: 8px; padding: 5px 8px; border-radius: 6px; cursor: pointer; }
.ladder-ask .ld-ask-opt:hover { background: var(--ld-hover); }
.ladder-ask .ld-ask-field { display: flex; align-items: center; gap: 10px; margin: 6px 0; }
.ladder-ask .ld-ask-note { width: 100%; box-sizing: border-box; margin-top: 8px; min-height: 54px; resize: vertical; }
"""

const CSS_CHANGES = raw"""
.ladder-changes .ld-hunk { border: 1px solid var(--ld-line); border-radius: 8px; margin-bottom: 10px; overflow: hidden; background: var(--ld-surface); }
.ladder-changes .ld-hunk.accepted { border-left: 4px solid var(--ld-ok); }
.ladder-changes .ld-hunk.rejected { border-left: 4px solid var(--ld-bad); opacity: 0.65; }
.ladder-changes .ld-hunk-head { display: flex; align-items: center; gap: 8px; padding: 6px 10px; background: var(--ld-block); border-bottom: 1px solid var(--ld-line); cursor: pointer; font-size: 12.5px; }
.ladder-changes .ld-hunk-head strong { color: var(--ld-ink); }
.ladder-changes .ld-hunk pre { margin: 0; border-radius: 0; background: transparent; }
.ladder-changes .ld-hunk.collapsed .ld-hunk-body { display: none; }
"""

const CSS_CHECK = raw"""
.ladder-check ul { list-style: none; padding: 8px 12px; margin: 0; border: 1px solid var(--ld-line); border-top: 0; border-radius: 0 0 8px 8px; background: var(--ld-surface); }
.ladder-check li { padding: 4px 0; border-bottom: 1px solid color-mix(in srgb, var(--ld-line) 50%, transparent); }
.ladder-check li:last-child { border-bottom: 0; }
.ladder-check li.pass { color: var(--ld-ok); }
.ladder-check li.fail { color: var(--ld-bad); }
.ladder-check li.hidden { display: none; }
"""

const CSS_FIND = raw"""
.ladder-find .ld-find-body { border: 1px solid var(--ld-line); border-top: 0; border-radius: 0 0 8px 8px; background: var(--ld-surface); padding: 10px 14px; }
.ladder-find .ld-find-item { display: flex; align-items: center; gap: 6px; padding: 3px 0; }
.ladder-find .ld-find-item.hidden, .ladder-find .ld-find-group.hidden { display: none; }
"""

const CSS_CONTACT = raw"""
.ladder-contact .ld-contact-actions { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 8px; }
"""

const CSS_FLAME = raw"""
.ladder-flame .ld-flame-stage { border: 1px solid var(--ld-line); border-top: 0; border-radius: 0 0 8px 8px; background: var(--ld-surface); padding: 8px; overflow-x: auto; }
.ladder-flame rect.ld-frame { cursor: pointer; transition: opacity 0.1s; }
.ladder-flame rect.ld-frame:hover { opacity: 0.85; stroke: #222; stroke-width: 1; }
"""

const CSS_LOGS = raw"""
.ladder-logs .ld-logs-wrap { max-height: 400px; overflow: auto; border: 1px solid var(--ld-line); border-top: 0; border-radius: 0 0 8px 8px; background: var(--ld-surface); font-family: var(--ld-mono); font-size: 12px; }
.ladder-logs .ld-log-row { display: grid; grid-template-columns: 74px 58px 1fr; gap: 8px; padding: 4px 10px; border-bottom: 1px solid color-mix(in srgb, var(--ld-line) 45%, transparent); cursor: pointer; }
.ladder-logs .ld-log-row:hover { background: var(--ld-hover); }
.ladder-logs .ld-lvl { font-weight: 600; text-transform: uppercase; font-size: 10.5px; }
.ladder-logs .ld-lvl.error, .ladder-logs .ld-lvl.fatal { color: var(--ld-bad); }
.ladder-logs .ld-lvl.warn { color: #b57224; }
.ladder-logs .ld-lvl.info { color: #2563eb; }
.ladder-logs .ld-lvl.debug, .ladder-logs .ld-lvl.trace { color: var(--ld-dim); }
.ladder-logs .ld-log-detail { grid-column: 1 / -1; background: var(--ld-block); padding: 6px 8px; border-radius: 6px; white-space: pre-wrap; margin-top: 4px; display: none; }
.ladder-logs .ld-log-row.open .ld-log-detail { display: block; }
"""

const CSS_JSON = raw"""
.ladder-json .ld-json-body { border: 1px solid var(--ld-line); border-top: 0; border-radius: 0 0 8px 8px; background: var(--ld-surface); padding: 10px 12px; font-family: var(--ld-mono); font-size: 12.5px; overflow: auto; max-height: 420px; }
.ladder-json details { padding-left: 14px; }
.ladder-json summary { cursor: pointer; list-style-position: outside; }
.ladder-json .jk { color: var(--ld-accent); }
.ladder-json .js { color: #3f7a38; }
.ladder-json .jn { color: #2563eb; }
.ladder-json .jb { color: #963a6c; }
"""

# --- JavaScript modules ------------------------------------------------------------------

const JS_PANZOOM = raw"""
(() => {
  const L = window.Ladder;
  L.register("panzoom", el => {
    const view = el.querySelector(".ld-pz-view"), inner = el.querySelector(".ld-pz-inner");
    if (!view || !inner) return;
    let scale = 1, tx = 0, ty = 0, drag = null;
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const mk = (t, fn) => { const b = document.createElement("button"); b.className = "ladder-btn"; b.type = "button"; b.textContent = t; b.addEventListener("click", fn); return b; };
    const pct = document.createElement("span"); pct.textContent = "100%";
    const apply = () => { inner.style.transform = "translate(" + tx + "px," + ty + "px) scale(" + scale + ")"; pct.textContent = Math.round(scale * 100) + "%"; };
    const zoom = f => { scale = Math.min(5, Math.max(0.25, scale * f)); apply(); };
    const reset = () => { scale = 1; tx = 0; ty = 0; apply(); };
    const fsBtn = mk("⤢", () => { el.classList.toggle("fullscreen"); fsBtn.classList.toggle("on", el.classList.contains("fullscreen")); });
    bar.append(mk("−", () => zoom(0.8)), pct, mk("+", () => zoom(1.25)), mk("Reset", reset));
    fsBtn.style.marginLeft = "auto"; bar.appendChild(fsBtn);
    el.insertBefore(bar, view);
    view.addEventListener("pointerdown", ev => {
      if (ev.target.closest("a,button,input")) return;
      drag = { x: ev.clientX - tx, y: ev.clientY - ty };
      view.setPointerCapture(ev.pointerId);
    });
    view.addEventListener("pointermove", ev => { if (!drag) return; tx = ev.clientX - drag.x; ty = ev.clientY - drag.y; apply(); });
    view.addEventListener("pointerup", () => { drag = null; });
    view.addEventListener("wheel", ev => { if (!ev.ctrlKey && !ev.metaKey) return; ev.preventDefault(); zoom(ev.deltaY < 0 ? 1.12 : 0.89); }, { passive: false });
    view.addEventListener("dblclick", reset);
    document.addEventListener("keydown", ev => { if (ev.key === "Escape" && el.classList.contains("fullscreen")) { el.classList.remove("fullscreen"); fsBtn.classList.remove("on"); } });
  });
})();
"""

const JS_GALLERY = raw"""
(() => {
  const L = window.Ladder;
  L.register("gallery", (el, data) => {
    const imgs = Array.from(el.querySelectorAll("img"));
    if (!imgs.length) return;
    let modal = null, idx = 0;
    const close = () => { if (modal) { modal.remove(); modal = null; } };
    const show = i => {
      idx = (i + imgs.length) % imgs.length;
      if (!modal) {
        modal = document.createElement("div"); modal.className = "ladder-modal";
        const bar = document.createElement("div"); bar.className = "ld-lb-bar";
        bar.innerHTML = '<span class="ld-lb-cnt"></span><button class="ladder-btn ld-lb-x" type="button">✕ Close</button>';
        const prev = document.createElement("button"); prev.className = "ld-lb-nav ld-lb-prev"; prev.type = "button"; prev.textContent = "‹";
        const next = document.createElement("button"); next.className = "ld-lb-nav ld-lb-next"; next.type = "button"; next.textContent = "›";
        const pic = document.createElement("img"); pic.alt = "";
        const cap = document.createElement("div"); cap.className = "ld-lb-cap";
        modal.append(bar, prev, pic, cap, next);
        bar.querySelector(".ld-lb-x").addEventListener("click", close);
        prev.addEventListener("click", ev => { ev.stopPropagation(); show(idx - 1); });
        next.addEventListener("click", ev => { ev.stopPropagation(); show(idx + 1); });
        modal.addEventListener("click", ev => { if (ev.target === modal) close(); });
        document.body.appendChild(modal);
      }
      const im = imgs[idx];
      modal.querySelector("img").src = im.src;
      modal.querySelector(".ld-lb-cap").textContent = im.alt || "";
      modal.querySelector(".ld-lb-cnt").textContent = (idx + 1) + " / " + imgs.length;
    };
    imgs.forEach((im, i) => im.addEventListener("click", () => show(i)));
    document.addEventListener("keydown", ev => {
      if (!modal) return;
      if (ev.key === "Escape") close();
      else if (ev.key === "ArrowLeft") show(idx - 1);
      else if (ev.key === "ArrowRight") show(idx + 1);
    });
  });
})();
"""

const JS_SIGNATURE = raw"""
(() => {
  const L = window.Ladder;
  L.register("signature", (el, data) => {
    const d = data || { signed: false, name: "" };
    let strokes = [];
    const renderSigned = svgStr => {
      el.innerHTML = '<div class="ld-sig-box"><div style="padding:4px">' + svgStr + '</div><div class="ld-sig-bar"><span>' + L.esc(d.caption || d.name || "Signed") +
        '</span><button class="ladder-btn ld-sig-dl" type="button" style="margin-left:auto">Download SVG</button><button class="ladder-btn ld-sig-re" type="button">Re-sign</button></div></div>';
      el.querySelector(".ld-sig-dl").addEventListener("click", () => L.download("signature.svg", svgStr, "image/svg+xml"));
      el.querySelector(".ld-sig-re").addEventListener("click", () => { strokes = []; renderPad(); });
    };
    const toSvg = () => {
      const paths = strokes.filter(s => s.length > 1).map(s =>
        '<path fill="none" stroke="#2b2622" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" d="M' +
        s.map(p => p[0].toFixed(1) + "," + p[1].toFixed(1)).join(" L") + '"/>'
      ).join("");
      return "<" + 'svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 420 130"><line x1="24" y1="100" x2="396" y2="100" stroke="#d8d0bd" stroke-width="1"/>' + paths + "</" + "svg>";
    };
    const renderPad = () => {
      el.innerHTML = '<div class="ld-sig-box"><canvas width="420" height="130"></canvas><div class="ld-sig-bar"><span>' + L.esc(d.name || "Draw signature above") +
        '</span><button class="ladder-btn ld-sig-clr" type="button" style="margin-left:auto">Clear</button><button class="ladder-btn primary ld-sig-ok" type="button">Done</button></div></div>';
      const cv = el.querySelector("canvas"), ctx = cv.getContext("2d");
      const draw = () => {
        ctx.clearRect(0, 0, 420, 130);
        ctx.strokeStyle = "#d8d0bd"; ctx.lineWidth = 1; ctx.beginPath(); ctx.moveTo(24, 100); ctx.lineTo(396, 100); ctx.stroke();
        ctx.strokeStyle = "#2b2622"; ctx.lineWidth = 2; ctx.lineCap = "round"; ctx.lineJoin = "round";
        strokes.forEach(s => {
          if (s.length < 2) return;
          ctx.beginPath(); ctx.moveTo(s[0][0], s[0][1]);
          for (let i = 1; i < s.length; i++) ctx.lineTo(s[i][0], s[i][1]);
          ctx.stroke();
        });
      };
      draw();
      let cur = null;
      const pt = ev => { const r = cv.getBoundingClientRect(); return [(ev.clientX - r.left) / r.width * 420, (ev.clientY - r.top) / r.height * 130]; };
      cv.addEventListener("pointerdown", ev => { cur = [pt(ev)]; strokes.push(cur); cv.setPointerCapture(ev.pointerId); draw(); });
      cv.addEventListener("pointermove", ev => { if (!cur) return; cur.push(pt(ev)); draw(); });
      cv.addEventListener("pointerup", () => { cur = null; });
      el.querySelector(".ld-sig-clr").addEventListener("click", () => { strokes = []; draw(); });
      el.querySelector(".ld-sig-ok").addEventListener("click", () => {
        if (!strokes.length) { L.toast("Draw a signature first"); return; }
        d.caption = (d.name ? d.name + " · " : "") + "Signed " + new Date().toLocaleDateString();
        renderSigned(toSvg());
      });
    };
    const existingSvg = el.querySelector("svg");
    if (d.signed && existingSvg) renderSigned(existingSvg.outerHTML);
    else renderPad();
  });
})();
"""

const JS_MAP = raw"""
(() => {
  const L = window.Ladder;
  L.register("map", (el, data) => {
    if (!data) return;
    const stage = el.querySelector(".ld-map-stage"), inner = el.querySelector(".ld-map-inner");
    if (!stage || !inner) return;
    let scale = 1, tx = 0, ty = 0, drag = null;
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const lbl = document.createElement("span"); lbl.textContent = data.address || "Map";
    const apply = () => { inner.style.transform = "translate(" + tx + "px," + ty + "px) scale(" + scale + ")"; };
    const mk = (t, fn) => { const b = document.createElement("button"); b.className = "ladder-btn"; b.type = "button"; b.textContent = t; b.addEventListener("click", fn); return b; };
    const controls = document.createElement("span"); controls.style.marginLeft = "auto"; controls.style.display = "inline-flex"; controls.style.gap = "4px";
    controls.append(mk("−", () => { scale = Math.max(1, scale * 0.8); apply(); }), mk("+", () => { scale = Math.min(4, scale * 1.25); apply(); }), mk("Reset", () => { scale = 1; tx = 0; ty = 0; apply(); }));
    if (data.link) { const a = document.createElement("a"); a.className = "ladder-btn"; a.href = data.link; a.target = "_blank"; a.textContent = "Open Maps"; controls.appendChild(a); }
    bar.append(lbl, controls);
    el.insertBefore(bar, stage);
    (data.pins || []).forEach(p => {
      const pin = document.createElement("div");
      pin.className = "ld-pin " + (p.main ? "main" : "other");
      pin.style.left = (p.x * 100) + "%"; pin.style.top = (p.y * 100) + "%";
      if (p.name) pin.dataset.markKey = p.name;
      pin.addEventListener("mouseenter", ev => { L.tip("<strong>" + L.esc(p.name || data.address) + "</strong>" + (p.place ? "<br>" + L.esc(p.place) : ""), ev.clientX, ev.clientY); if (p.name) L.setHover(p.name, el); });
      pin.addEventListener("mouseleave", () => { L.hideTip(); L.setHover(null, el); });
      pin.addEventListener("click", ev => { ev.stopPropagation(); L.toast(p.name || p.place || data.address); });
      inner.appendChild(pin);
    });
    stage.addEventListener("pointerdown", ev => { if (ev.target.closest(".ld-pin")) return; drag = { x: ev.clientX - tx, y: ev.clientY - ty }; stage.setPointerCapture(ev.pointerId); });
    stage.addEventListener("pointermove", ev => { if (!drag) return; tx = ev.clientX - drag.x; ty = ev.clientY - drag.y; apply(); });
    stage.addEventListener("pointerup", () => { drag = null; });
  });
})();
"""

const JS_TAKEOFF = raw"""
(() => {
  const L = window.Ladder;
  L.register("takeoff", (el, data) => {
    if (!data || !Array.isArray(data.measures)) return;
    el.querySelectorAll("[data-mark-key]").forEach(n => {
      n.addEventListener("mouseenter", ev => {
        L.setHover(n.dataset.markKey, el);
        if (n.dataset.tip) L.tip(n.dataset.tip, ev.clientX, ev.clientY);
      });
      n.addEventListener("mouseleave", () => { L.setHover(null, el); L.hideTip(); });
    });
  });
})();
"""

const JS_ASK = raw"""
(() => {
  const L = window.Ladder;
  L.register("ask", el => {
    el.querySelectorAll('input[type="range"]').forEach(r => {
      const out = r.parentElement.querySelector("strong");
      const unit = r.dataset.unit || "";
      r.addEventListener("input", () => { if (out) out.textContent = r.value + unit; });
    });
    el.querySelectorAll('input[type="color"]').forEach(c => {
      const out = c.parentElement.querySelector("strong");
      c.addEventListener("input", () => { if (out) out.textContent = c.value; });
    });
  });
})();
"""

const JS_CHANGES = raw"""
(() => {
  const L = window.Ladder;
  L.register("changes", el => {
    el.querySelectorAll(".ld-hunk").forEach(hunk => {
      const head = hunk.querySelector(".ld-hunk-head");
      const acc = hunk.querySelector(".ld-ch-acc"), rej = hunk.querySelector(".ld-ch-rej");
      if (head) head.addEventListener("click", ev => { if (ev.target.closest("button")) return; hunk.classList.toggle("collapsed"); });
      if (acc) acc.addEventListener("click", () => {
        const on = !hunk.classList.contains("accepted");
        hunk.classList.toggle("accepted", on); hunk.classList.remove("rejected");
        acc.classList.toggle("on", on); if (rej) rej.classList.remove("on");
      });
      if (rej) rej.addEventListener("click", () => {
        const on = !hunk.classList.contains("rejected");
        hunk.classList.toggle("rejected", on); hunk.classList.remove("accepted");
        rej.classList.toggle("on", on); if (acc) acc.classList.remove("on");
      });
    });
  });
})();
"""

const JS_CHECK = raw"""
(() => {
  const L = window.Ladder;
  L.register("check", el => {
    const items = Array.from(el.querySelectorAll("li"));
    items.forEach(li => li.classList.add(li.textContent.trim().startsWith("✓") ? "pass" : "fail"));
    const btns = Array.from(el.querySelectorAll(".ld-chk-f"));
    btns.forEach(b => b.addEventListener("click", () => {
      const mode = b.dataset.filter;
      btns.forEach(x => x.classList.toggle("on", x === b));
      items.forEach(li => li.classList.toggle("hidden", mode !== "all" && !li.classList.contains(mode)));
    }));
  });
})();
"""

const JS_FIND = raw"""
(() => {
  const L = window.Ladder;
  L.register("find", el => {
    const inp = el.querySelector(".ld-find-q");
    const groups = Array.from(el.querySelectorAll(".ld-find-group"));
    const items = Array.from(el.querySelectorAll("li"));
    items.forEach(li => {
      li.classList.add("ld-find-item");
      const raw = li.textContent || "";
      if (raw.startsWith("☐ ") || raw.startsWith("☑ ")) {
        const done = raw.startsWith("☑ ");
        const key = raw.slice(2);
        li.innerHTML = "";
        const cb = document.createElement("input"); cb.type = "checkbox"; cb.checked = done; cb.dataset.todoKey = key;
        const sp = document.createElement("span"); sp.textContent = key;
        li.append(cb, sp);
        cb.addEventListener("change", () => L.setTodo(key, { done: cb.checked }, el));
        L.on("todo", ev => { if (ev.source !== el && ev.key === L.norm(key) && typeof ev.state.done === "boolean") cb.checked = ev.state.done; });
      }
    });
    const filter = () => {
      const q = (inp ? inp.value : "").trim().toLowerCase();
      items.forEach(it => it.classList.toggle("hidden", !!q && !it.textContent.toLowerCase().includes(q)));
      groups.forEach(g => g.classList.toggle("hidden", !g.querySelector("li:not(.hidden)")));
    };
    if (inp) inp.addEventListener("input", filter);
  });
})();
"""

const JS_CONTACT = raw"""
(() => {
  const L = window.Ladder;
  L.register("contact", (el, data) => {
    el.querySelectorAll("[data-mark-key]").forEach(card => {
      card.addEventListener("mouseenter", () => L.setHover(card.dataset.markKey, el));
      card.addEventListener("mouseleave", () => L.setHover(null, el));
    });
    el.querySelectorAll(".ld-copy-btn").forEach(b => {
      b.addEventListener("click", () => {
        const txt = b.dataset.copy || "";
        if (navigator.clipboard) navigator.clipboard.writeText(txt).then(() => L.toast("Copied " + txt)).catch(() => L.toast(txt));
        else L.toast(txt);
      });
    });
    el.querySelectorAll(".ld-vcf-btn").forEach(b => {
      const idx = parseInt(b.dataset.idx, 10) || 0;
      b.addEventListener("click", () => {
        const vcf = data && data.vcards && data.vcards[idx];
        const name = (data && data.names && data.names[idx]) || "contact";
        if (vcf) L.download(name.replace(/[^a-zA-Z0-9._-]+/g, "-") + ".vcf", vcf, "text/vcard;charset=utf-8");
      });
    });
  });
})();
"""

const JS_FLAME = raw"""
(() => {
  const L = window.Ladder;
  L.register("flame", (el, data) => {
    if (!data || !Array.isArray(data.nodes) || !data.nodes.length) return;
    const nodes = data.nodes, total = data.total || 1, unit = data.unit || "";
    const stage = el.querySelector(".ld-flame-stage"); if (!stage) return;
    let focus = { x0: 0, x1: 1 }, query = "";
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const inp = document.createElement("input"); inp.className = "ladder-input"; inp.type = "search"; inp.placeholder = "Search frames…";
    const reset = document.createElement("button"); reset.className = "ladder-btn"; reset.type = "button"; reset.textContent = "Reset zoom";
    const info = document.createElement("span"); info.style.marginLeft = "auto";
    bar.append(inp, reset, info);
    el.insertBefore(bar, stage);

    const render = () => {
      const maxD = Math.max(...nodes.map(n => n.d)) + 1;
      const W = 720, rowH = 22, H = maxD * rowH + 6;
      const span = Math.max(1e-9, focus.x1 - focus.x0);
      const q = query.trim().toLowerCase();
      let matched = 0;
      const rects = [];
      nodes.forEach(n => {
        if (n.x1 <= focus.x0 || n.x0 >= focus.x1) return;
        const x = Math.max(0, (n.x0 - focus.x0) / span) * W;
        const x2 = Math.min(1, (n.x1 - focus.x0) / span) * W;
        const w = x2 - x; if (w < 0.8) return;
        const y = (maxD - 1 - n.d) * rowH + 2;
        const hit = q && n.name.toLowerCase().includes(q);
        if (hit) matched += n.self || 0;
        const fill = hit ? "#c040c0" : (n.color || "#e07b53");
        const op = q && !hit ? 0.35 : 1;
        const pct = (n.total / total * 100).toFixed(1) + "%";
        const tip = "<strong>" + L.esc(n.name) + "</strong><br>Total: " + L.esc(n.totalText || n.total) + " (" + pct + ")" + (n.selfText ? " · Self: " + L.esc(n.selfText) : "");
        rects.push('<rect class="ld-frame" x="' + x.toFixed(1) + '" y="' + y + '" width="' + Math.max(1, w - 0.5).toFixed(1) + '" height="' + (rowH - 2) + '" rx="2" fill="' + fill + '" fill-opacity="' + op + '" data-x0="' + n.x0 + '" data-x1="' + n.x1 + '" data-tip="' + L.esc(tip) + '"/>');
        if (w > 34) {
          const chars = Math.floor((w - 6) / 6.5);
          const lbl = n.name.length > chars ? n.name.slice(0, Math.max(1, chars - 1)) + "…" : n.name;
          rects.push('<text x="' + (x + 4).toFixed(1) + '" y="' + (y + 14) + '" font-size="11" fill="#fff" style="pointer-events:none">' + L.esc(lbl) + "</text>");
        }
      });
      stage.innerHTML = '<svg viewBox="0 0 ' + W + " " + H + '" style="width:100%;height:auto">' + rects.join("") + "</svg>";
      info.textContent = q ? ("Matched " + (matched / total * 100).toFixed(1) + "%") : (data.summary || "");
      stage.querySelectorAll(".ld-frame").forEach(r => {
        r.addEventListener("mousemove", ev => L.tip(r.dataset.tip, ev.clientX, ev.clientY));
        r.addEventListener("mouseleave", L.hideTip);
        r.addEventListener("click", () => { focus = { x0: parseFloat(r.dataset.x0), x1: parseFloat(r.dataset.x1) }; render(); });
      });
    };
    inp.addEventListener("input", () => { query = inp.value; render(); });
    reset.addEventListener("click", () => { focus = { x0: 0, x1: 1 }; render(); });
    render();
  });
})();
"""

const JS_LOGS = raw"""
(() => {
  const L = window.Ladder;
  L.register("logs", (el, data) => {
    if (!data || !Array.isArray(data.entries)) return;
    const entries = data.entries;
    const levels = new Set(["fatal", "error", "warn", "info", "debug", "trace", "raw"]);
    let query = "";
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const inp = document.createElement("input"); inp.className = "ladder-input"; inp.type = "search"; inp.placeholder = "Search logs…";
    bar.appendChild(inp);
    ["error", "warn", "info", "debug"].forEach(lv => {
      const b = document.createElement("button"); b.className = "ladder-btn on"; b.type = "button"; b.textContent = lv.toUpperCase();
      b.addEventListener("click", () => { if (levels.has(lv)) levels.delete(lv); else levels.add(lv); b.classList.toggle("on", levels.has(lv)); render(); });
      bar.appendChild(b);
    });
    const cnt = document.createElement("span"); cnt.style.marginLeft = "auto"; bar.appendChild(cnt);
    const wrap = document.createElement("div"); wrap.className = "ld-logs-wrap";
    el.innerHTML = ""; el.append(bar, wrap);
    const render = () => {
      const q = query.trim().toLowerCase();
      const shown = entries.filter(e => levels.has(e.level) && (!q || e.msg.toLowerCase().includes(q) || (e.raw && e.raw.toLowerCase().includes(q))));
      cnt.textContent = shown.length + " / " + entries.length;
      wrap.innerHTML = shown.map(e =>
        '<div class="ld-log-row"><span>' + L.esc(e.time || "") + '</span><span class="ld-lvl ' + L.esc(e.level) + '">' + L.esc(e.level) +
        '</span><span>' + L.esc(e.msg) + '</span>' + (e.raw ? '<div class="ld-log-detail">' + L.esc(e.raw) + "</div>" : "") + "</div>"
      ).join("");
      wrap.querySelectorAll(".ld-log-row").forEach(r => r.addEventListener("click", () => r.classList.toggle("open")));
    };
    inp.addEventListener("input", () => { query = inp.value; render(); });
    render();
  });
})();
"""

const JS_JSON = raw"""
(() => {
  const L = window.Ladder;
  const renderVal = (v, depth) => {
    if (v === null) return '<span class="jb">null</span>';
    if (typeof v === "boolean") return '<span class="jb">' + v + "</span>";
    if (typeof v === "number") return '<span class="jn">' + v + "</span>";
    if (typeof v === "string") return '<span class="js">"' + L.esc(v) + '"</span>';
    if (Array.isArray(v)) {
      if (!v.length) return "[]";
      const open = depth < 2 ? " open" : "";
      return "<details" + open + "><summary>Array(" + v.length + ")</summary>" +
        v.map((x, i) => '<div><span class="jk">' + i + "</span>: " + renderVal(x, depth + 1) + "</div>").join("") + "</details>";
    }
    const keys = Object.keys(v);
    if (!keys.length) return "{}";
    const open = depth < 2 ? " open" : "";
    return "<details" + open + "><summary>Object{" + keys.length + "}</summary>" +
      keys.map(k => '<div><span class="jk">' + L.esc(k) + "</span>: " + renderVal(v[k], depth + 1) + "</div>").join("") + "</details>";
  };
  L.register("json", (el, data) => {
    if (!data) return;
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const lbl = document.createElement("strong"); lbl.textContent = data.name || "JSON"; lbl.style.color = "var(--ld-ink)";
    const exp = document.createElement("button"); exp.className = "ladder-btn"; exp.type = "button"; exp.textContent = "Expand all"; exp.style.marginLeft = "auto";
    const col = document.createElement("button"); col.className = "ladder-btn"; col.type = "button"; col.textContent = "Collapse";
    bar.append(lbl, exp, col);
    const body = document.createElement("div"); body.className = "ld-json-body";
    body.innerHTML = renderVal(data.value, 0);
    el.innerHTML = ""; el.append(bar, body);
    exp.addEventListener("click", () => body.querySelectorAll("details").forEach(d => d.open = true));
    col.addEventListener("click", () => body.querySelectorAll("details").forEach((d, i) => d.open = i === 0));
  });
})();
"""

const VISUAL_CSS = Dict{Symbol,String}(
  :panzoom => CSS_PANZOOM,
  :gallery => CSS_GALLERY,
  :signature => CSS_SIGNATURE,
  :map => CSS_MAP,
  :takeoff => CSS_TAKEOFF,
  :ask => CSS_ASK,
  :changes => CSS_CHANGES,
  :check => CSS_CHECK,
  :find => CSS_FIND,
  :contact => CSS_CONTACT,
  :flame => CSS_FLAME,
  :logs => CSS_LOGS,
  :json => CSS_JSON,
)

const VISUAL_JS = Dict{Symbol,String}(
  :panzoom => JS_PANZOOM,
  :gallery => JS_GALLERY,
  :signature => JS_SIGNATURE,
  :map => JS_MAP,
  :takeoff => JS_TAKEOFF,
  :ask => JS_ASK,
  :changes => JS_CHANGES,
  :check => JS_CHECK,
  :find => JS_FIND,
  :contact => JS_CONTACT,
  :flame => JS_FLAME,
  :logs => JS_LOGS,
  :json => JS_JSON,
)
