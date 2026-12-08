# On-demand CSS and vanilla JS runtime modules for UI.jl components, media, trees, inspector, page controls, and WebGL2 3D:
# :ui, :media, :tree, :inspector, :page_controls, :mesh3d

export UI_CSS, UI_JS

const CSS_UI = raw"""
.ladder-ui { font-family: var(--ld-sans); }
.ld-ui-col { display: flex; flex-direction: column; align-items: flex-start; gap: 6px; }
.ld-ui-row { display: flex; flex-direction: row; align-items: center; gap: 8px; flex-wrap: wrap; }
.ld-ui-chk { display: inline-flex; align-items: center; gap: 8px; cursor: pointer; font-size: 14px; }
.ld-ui-chk input { accent-color: var(--ld-accent); width: 16px; height: 16px; cursor: pointer; }
.ld-toggle { position: relative; display: inline-flex; align-items: center; width: 40px; height: 22px; border-radius: 99px; background: var(--ld-line); border: 0; padding: 2px; cursor: pointer; transition: background 0.16s; vertical-align: middle; }
.ld-toggle.on { background: var(--ld-accent); }
.ld-toggle::after { content: ""; width: 18px; height: 18px; border-radius: 50%; background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,0.22); transition: transform 0.16s; }
.ld-toggle.on::after { transform: translateX(18px); }
.ld-radio-group { display: inline-flex; gap: 2px; padding: 3px; background: var(--ld-block); border: 1px solid var(--ld-line); border-radius: 8px; }
.ld-radio-opt { font: 13px var(--ld-sans); padding: 4px 12px; border-radius: 6px; border: 0; background: transparent; color: var(--ld-dim); cursor: pointer; }
.ld-radio-opt.on { background: var(--ld-surface); color: var(--ld-ink); font-weight: 600; box-shadow: 0 1px 3px rgba(0,0,0,0.1); }
.ld-slider { display: inline-flex; align-items: center; gap: 10px; min-width: 220px; }
.ld-slider input[type="range"] { flex: 1; accent-color: var(--ld-accent); }
.ld-slider-val { font-family: var(--ld-mono); font-size: 13px; color: var(--ld-dim); min-width: 34px; text-align: right; }
.ld-color { display: inline-flex; align-items: center; gap: 8px; padding: 6px 10px; border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); }
.ld-color input[type="color"] { width: 32px; height: 28px; border: 0; padding: 0; background: none; cursor: pointer; }
.ld-kbd { display: inline-flex; align-items: center; gap: 3px; }
.ld-kbd kbd { font: 12px/1 var(--ld-sans); padding: 4px 6px; border-radius: 5px; border: 1px solid var(--ld-line); background: var(--ld-surface); box-shadow: 0 1px 0 var(--ld-line); color: var(--ld-ink); }
.ld-tooltip { position: relative; display: inline-block; border-bottom: 1px dotted var(--ld-dim); cursor: help; }
.ld-tooltip-pop { display: none; position: absolute; left: calc(100% + 8px); top: 50%; transform: translateY(-50%); background: #222; color: #fff; padding: 5px 9px; border-radius: 6px; font-size: 12px; white-space: nowrap; z-index: 90; pointer-events: none; }
.ld-tooltip:hover .ld-tooltip-pop { display: block; }
.ld-fspath { display: inline-flex; align-items: center; gap: 4px; padding: 1px 7px; border-radius: 5px; background: var(--ld-block); border: 1px solid var(--ld-line); font-family: var(--ld-mono); font-size: 0.88em; color: var(--ld-ink); text-decoration: none; }
"""

const CSS_TREE = raw"""
.ld-tree { border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); padding: 6px 8px; max-width: 380px; }
.ld-tree ul { list-style: none; margin: 0; padding-left: 16px; }
.ld-tree > ul { padding-left: 0; }
.ld-tree-row { display: flex; align-items: center; gap: 5px; padding: 3px 6px; border-radius: 5px; cursor: pointer; font-size: 13px; user-select: none; }
.ld-tree-row:hover { background: var(--ld-hover); }
.ld-tree-row.sel { background: var(--ld-active); font-weight: 500; }
.ld-tree-node.closed > ul { display: none; }
.ld-tree-arr { display: inline-block; width: 12px; text-align: center; font-size: 10px; color: var(--ld-dim); transition: transform 0.12s; }
.ld-tree-node:not(.closed) > .ld-tree-row .ld-tree-arr { transform: rotate(90deg); }
"""

const CSS_INSPECTOR = raw"""
.ld-inspector { border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); padding: 8px 10px; font-family: var(--ld-mono); font-size: 12.5px; }
.ld-insp-row { display: flex; align-items: center; gap: 6px; padding: 2px 4px; border-radius: 4px; }
.ld-insp-k { color: var(--ld-accent); }
.ld-insp-v { color: var(--ld-ink); padding: 1px 4px; border-radius: 4px; }
.ld-insp-v[contenteditable]:focus { background: var(--ld-hover); outline: 1px solid var(--ld-accent); }
.ld-inspector details { padding-left: 14px; }
.ld-inspector summary { cursor: pointer; padding: 2px 0; }
"""

const CSS_MEDIA = raw"""
.ld-media { border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); padding: 8px 10px; display: flex; flex-direction: column; gap: 6px; max-width: 560px; }
.ld-media video, .ld-media audio { width: 100%; border-radius: 6px; }
.ld-media-bar { display: flex; align-items: center; gap: 8px; font-size: 12px; color: var(--ld-dim); }
.ld-rec-dot { width: 10px; height: 10px; border-radius: 50%; background: #d63b2f; display: inline-block; }
.ld-rec-dot.live { animation: ld-pulse 1s infinite; }
@keyframes ld-pulse { 0%,100% { opacity: 1; } 50% { opacity: 0.25; } }
"""

const CSS_MESH3D = raw"""
.ladder-mesh3d { border: 1px solid var(--ld-line); border-radius: 8px; overflow: hidden; background: var(--ld-surface); }
.ladder-mesh3d .ladder-bar { border: 0; border-bottom: 1px solid var(--ld-line); border-radius: 0; }
.ladder-mesh3d canvas { display: block; width: 100%; height: 340px; cursor: grab; touch-action: none; background: linear-gradient(180deg, #edeae2 0%, #dcd7cb 100%); }
.ladder-mesh3d canvas:active { cursor: grabbing; }
.ladder-mesh3d .ld-mesh-foot { display: flex; justify-content: space-between; padding: 5px 10px; font-size: 12px; color: var(--ld-dim); background: var(--ld-block); border-top: 1px solid var(--ld-line); }
"""

# --- JavaScript modules ------------------------------------------------------------------

const JS_UI = raw"""
(() => {
  const L = window.Ladder;
  L.register("ui", el => {
    el.querySelectorAll(".ld-toggle").forEach(btn => {
      btn.addEventListener("click", () => {
        const on = !btn.classList.contains("on");
        btn.classList.toggle("on", on);
        btn.setAttribute("aria-checked", String(on));
      });
    });
    el.querySelectorAll(".ld-radio-group").forEach(grp => {
      const opts = Array.from(grp.querySelectorAll(".ld-radio-opt"));
      opts.forEach(opt => opt.addEventListener("click", () => {
        opts.forEach(o => o.classList.toggle("on", o === opt));
        grp.dispatchEvent(new CustomEvent("ladder-change", { detail: opt.dataset.value || opt.textContent, bubbles: true }));
      }));
    });
    el.querySelectorAll(".ld-slider").forEach(sl => {
      const inp = sl.querySelector('input[type="range"]'), val = sl.querySelector(".ld-slider-val");
      if (!inp) return;
      inp.addEventListener("input", () => {
        if (val) val.textContent = inp.value;
        sl.dispatchEvent(new CustomEvent("ladder-change", { detail: inp.value, bubbles: true }));
      });
    });
    el.querySelectorAll(".ld-color").forEach(cp => {
      const inp = cp.querySelector('input[type="color"]'), hex = cp.querySelector(".ld-color-hex");
      if (inp) inp.addEventListener("input", () => { if (hex) hex.textContent = inp.value; });
    });
  });
})();
"""

const JS_PAGE_CONTROLS = raw"""
(() => {
  const L = window.Ladder;
  const bind = () => {
    document.querySelectorAll("[data-page-bind]").forEach(el => {
      const what = el.dataset.pageBind;
      const apply = v => {
        if (what === "theme") document.body.dataset.theme = String(v || "").toLowerCase();
        else if (what === "font") document.documentElement.style.setProperty("--ld-font", '"' + v + '", serif');
        else if (what === "size") document.documentElement.style.setProperty("--ld-size", Number(v) + "px");
        else if (what === "width") document.documentElement.style.setProperty("--ld-width", Number(v) + "px");
      };
      el.addEventListener("ladder-change", ev => apply(ev.detail));
      el.addEventListener("change", ev => apply(ev.target.value));
      el.addEventListener("input", ev => apply(ev.target.value));
    });
  };
  L.on("ready", bind);
})();
"""

const JS_TREE = raw"""
(() => {
  const L = window.Ladder;
  L.register("tree", el => {
    const rows = () => Array.from(el.querySelectorAll(".ld-tree-row")).filter(r => r.offsetParent !== null);
    el.querySelectorAll(".ld-tree-row").forEach(row => {
      row.addEventListener("click", () => {
        const node = row.parentElement;
        if (node && node.classList.contains("ld-tree-group")) node.classList.toggle("closed");
        el.querySelectorAll(".ld-tree-row.sel").forEach(s => s.classList.remove("sel"));
        row.classList.add("sel");
      });
    });
    el.tabIndex = 0;
    el.addEventListener("keydown", ev => {
      const vis = rows(); if (!vis.length) return;
      const cur = el.querySelector(".ld-tree-row.sel") || vis[0];
      const idx = vis.indexOf(cur);
      if (ev.key === "ArrowDown") { ev.preventDefault(); vis[Math.min(vis.length - 1, idx + 1)].click(); }
      else if (ev.key === "ArrowUp") { ev.preventDefault(); vis[Math.max(0, idx - 1)].click(); }
      else if (ev.key === "ArrowRight") { const n = cur.parentElement; if (n?.classList.contains("closed")) { ev.preventDefault(); n.classList.remove("closed"); } }
      else if (ev.key === "ArrowLeft") { const n = cur.parentElement; if (n?.classList.contains("ld-tree-group") && !n.classList.contains("closed")) { ev.preventDefault(); n.classList.add("closed"); } }
    });
  });
})();
"""

const JS_INSPECTOR = raw"""
(() => {
  const L = window.Ladder;
  L.register("inspector", el => {
    el.querySelectorAll(".ld-insp-v[contenteditable]").forEach(sp => {
      sp.addEventListener("keydown", ev => { if (ev.key === "Enter") { ev.preventDefault(); sp.blur(); } });
    });
  });
})();
"""

const JS_MEDIA = raw"""
(() => {
  const L = window.Ladder;
  const SPEEDS = [1, 1.5, 2, 0.5];
  L.register("media", (el, data) => {
    const m = el.querySelector("audio,video");
    const spdBtn = el.querySelector(".ld-media-speed");
    if (m && spdBtn) {
      let si = 0;
      const setSpd = s => { m.playbackRate = s; spdBtn.textContent = s + "×"; };
      spdBtn.addEventListener("click", () => { si = (si + 1) % SPEEDS.length; setSpd(SPEEDS[si]); });
      el.tabIndex = 0;
      el.addEventListener("keydown", ev => {
        if (ev.key === " ") { ev.preventDefault(); m.paused ? m.play() : m.pause(); }
        else if (ev.key === "ArrowLeft") { ev.preventDefault(); m.currentTime = Math.max(0, m.currentTime - 5); }
        else if (ev.key === "ArrowRight") { ev.preventDefault(); m.currentTime = Math.min(m.duration || 1e9, m.currentTime + 5); }
        else if (ev.key === "<") setSpd(Math.max(0.5, m.playbackRate - 0.25));
        else if (ev.key === ">") setSpd(Math.min(2, m.playbackRate + 0.25));
      });
    }
    const recBtn = el.querySelector(".ld-rec-btn");
    if (recBtn && navigator.mediaDevices) {
      let rec = null, chunks = [];
      const dot = el.querySelector(".ld-rec-dot"), out = el.querySelector(".ld-rec-out");
      recBtn.addEventListener("click", async () => {
        if (!rec) {
          try {
            const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
            chunks = []; rec = new MediaRecorder(stream);
            rec.ondataavailable = ev => { if (ev.data.size) chunks.push(ev.data); };
            rec.onstop = () => {
              const url = URL.createObjectURL(new Blob(chunks, { type: "audio/webm" }));
              if (out) out.innerHTML = '<audio controls src="' + url + '"></audio>';
              stream.getTracks().forEach(t => t.stop());
            };
            rec.start();
            recBtn.textContent = "Stop recording"; if (dot) dot.classList.add("live");
          } catch (e) { L.toast("Microphone unavailable"); }
        } else {
          rec.stop(); rec = null;
          recBtn.textContent = "Record again"; if (dot) dot.classList.remove("live");
        }
      });
    }
  });
})();
"""

const JS_MESH3D = raw"""
(() => {
  const L = window.Ladder;
  const b64f32 = b64 => {
    const bin = atob(b64), len = bin.length, bytes = new Uint8Array(len);
    for (let i = 0; i < len; i++) bytes[i] = bin.charCodeAt(i);
    return new Float32Array(bytes.buffer);
  };
  L.register("mesh3d", (el, data) => {
    if (!data || !data.pos || !data.norm) return;
    const cv = el.querySelector("canvas"); if (!cv) return;
    const gl = cv.getContext("webgl2") || cv.getContext("webgl");
    if (!gl) {
      if (data.fallback) { const img = document.createElement("img"); img.src = data.fallback; img.style.width = "100%"; cv.replaceWith(img); }
      return;
    }
    const pos = b64f32(data.pos), norm = b64f32(data.norm);
    const col = data.col ? b64f32(data.col) : null;
    const count = pos.length / 3;
    const vs = "attribute vec3 aPos; attribute vec3 aNorm; " + (col ? "attribute vec3 aCol;" : "") +
      "uniform mat4 uMVP; uniform mat3 uNMat; varying vec3 vN; varying vec3 vC;" +
      "void main(){ vN = normalize(uNMat * aNorm); vC = " + (col ? "aCol" : "vec3(" + (data.color || [0.76,0.58,0.38]).join(",") + ")") + "; gl_Position = uMVP * vec4(aPos, 1.0); }";
    const fs = "precision mediump float; varying vec3 vN; varying vec3 vC;" +
      "void main(){ vec3 n = normalize(vN); if (!gl_FrontFacing) n = -n;" +
      "float d1 = max(dot(n, normalize(vec3(0.5, 0.8, 0.6))), 0.0);" +
      "float d2 = max(dot(n, normalize(vec3(-0.6, -0.3, 0.4))), 0.0);" +
      "vec3 c = vC * (0.32 + 0.58 * d1 + 0.22 * d2) + vec3(0.06) * pow(d1, 8.0);" +
      "gl_FragColor = vec4(c, 1.0); }";
    const compile = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
    const prog = gl.createProgram();
    gl.attachShader(prog, compile(gl.VERTEX_SHADER, vs));
    gl.attachShader(prog, compile(gl.FRAGMENT_SHADER, fs));
    gl.linkProgram(prog); gl.useProgram(prog);

    const bindBuf = (arr, name, sz) => {
      const loc = gl.getAttribLocation(prog, name); if (loc < 0) return;
      const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, arr, gl.STATIC_DRAW);
      gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, sz, gl.FLOAT, false, 0, 0);
    };
    bindBuf(pos, "aPos", 3); bindBuf(norm, "aNorm", 3); if (col) bindBuf(col, "aCol", 3);
    const uMVP = gl.getUniformLocation(prog, "uMVP"), uNMat = gl.getUniformLocation(prog, "uNMat");

    let yaw = 0.65, pitch = 0.42, dist = 2.6, wire = false, drag = null;
    const mul4 = (a, b) => { const o = new Float32Array(16); for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) o[c*4+r] = a[r]*b[c*4] + a[4+r]*b[c*4+1] + a[8+r]*b[c*4+2] + a[12+r]*b[c*4+3]; return o; };
    const draw = () => {
      const dpr = window.devicePixelRatio || 1;
      const W = Math.max(1, Math.round(cv.clientWidth * dpr)), H = Math.max(1, Math.round(cv.clientHeight * dpr));
      if (cv.width !== W || cv.height !== H) { cv.width = W; cv.height = H; }
      gl.viewport(0, 0, W, H);
      gl.enable(gl.DEPTH_TEST); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      const asp = W / H, f = 1 / Math.tan(Math.PI / 8), near = 0.05, far = 40;
      const proj = new Float32Array([f/asp,0,0,0, 0,f,0,0, 0,0,(far+near)/(near-far),-1, 0,0,(2*far*near)/(near-far),0]);
      const cy = Math.cos(yaw), sy = Math.sin(yaw), cp = Math.cos(pitch), sp = Math.sin(pitch);
      const rot = new Float32Array([cy, sy*sp, sy*cp, 0,  0, cp, -sp, 0,  -sy, cy*sp, cy*cp, 0,  0, 0, -dist, 1]);
      gl.uniformMatrix4fv(uMVP, false, mul4(proj, rot));
      gl.uniformMatrix3fv(uNMat, false, new Float32Array([rot[0],rot[1],rot[2], rot[4],rot[5],rot[6], rot[8],rot[9],rot[10]]));
      gl.drawArrays(wire ? gl.LINES : gl.TRIANGLES, 0, count);
    };
    const wireBtn = el.querySelector(".ld-mesh-wire"), rstBtn = el.querySelector(".ld-mesh-reset");
    if (wireBtn) wireBtn.addEventListener("click", () => { wire = !wire; wireBtn.classList.toggle("on", wire); draw(); });
    if (rstBtn) rstBtn.addEventListener("click", () => { yaw = 0.65; pitch = 0.42; dist = 2.6; draw(); });
    cv.addEventListener("pointerdown", ev => { drag = { x: ev.clientX, y: ev.clientY, yaw, pitch }; cv.setPointerCapture(ev.pointerId); });
    cv.addEventListener("pointermove", ev => { if (!drag) return; yaw = drag.yaw + (ev.clientX - drag.x) * 0.01; pitch = Math.max(-1.5, Math.min(1.5, drag.pitch + (ev.clientY - drag.y) * 0.01)); draw(); });
    cv.addEventListener("pointerup", () => { drag = null; });
    cv.addEventListener("wheel", ev => { ev.preventDefault(); dist = Math.max(0.8, Math.min(10, dist * (ev.deltaY > 0 ? 1.08 : 0.92))); draw(); }, { passive: false });
    cv.addEventListener("dblclick", () => { yaw = 0.65; pitch = 0.42; dist = 2.6; draw(); });
    window.addEventListener("resize", draw);
    draw();
  });
})();
"""

const UI_CSS = Dict{Symbol,String}(
  :ui => CSS_UI,
  :tree => CSS_TREE,
  :inspector => CSS_INSPECTOR,
  :media => CSS_MEDIA,
  :mesh3d => CSS_MESH3D,
)

const UI_JS = Dict{Symbol,String}(
  :ui => JS_UI,
  :page_controls => JS_PAGE_CONTROLS,
  :tree => JS_TREE,
  :inspector => JS_INSPECTOR,
  :media => JS_MEDIA,
  :mesh3d => JS_MESH3D,
)
