# JavaScript Runtime Performance — Analysis & Optimization Plan

> The web engine moved from `web/` in Ladder to `Interface/Web/` in UI.jl on 2026-12-27. A path here like `web/style.jl` is now `Interface/Web/style.jl` there. `web/agent.jl`, `web/browser_menu.jl` and `web/hiddenpage.jl` are still in Ladder.

This document analyzes the performance of Ladder's JavaScript stack (`web/jsc.jl`, `web/script.jl`, `web/window.jl`, `web/context.jl`, `web/gl.jl`, `web/module.jl`, `web/live.jl`), compares it to Chrome/Safari, and outlines a prioritized optimization roadmap we can iterate on together.

---

## 1. Baseline: How Ladder Compares to Chrome

### Pure JavaScript compute: already at browser parity

Ladder does not run a custom Julia JS interpreter. `web/jsc.jl` embeds macOS's system **JavaScriptCore** (Safari's engine) with its full tiered JIT (LLInt → Baseline → DFG → FTL/B3), enabled via `com.apple.security.cs.allow-jit` in `app/entitlements.plist`.

Measured on this Mac comparing Ladder's `web/jsc.jl` (default `limit=10`, `JSC_usePollingTraps=1`) against Node v26.13.1 (V8, Chrome's JS engine):

| Benchmark | Ladder (JSC) | Chrome's V8 (Node) | Notes |
|---|---:|---:|---|
| `sumLoop` (100M iters) | **41 ms** | 46 ms | Tight integer loop |
| `fib(36)` | **59 ms** | 91 ms | Recursive call overhead |
| `objAlloc` (2M objects) | **2 ms** | 2 ms | Escape analysis / scalar replacement |
| `arrayMath` (40M `Float64` ops) | **32 ms** | 31 ms | Typed array numerical loop |
| `jsonRoundtrip` (50 × 2k objects) | **19 ms** | 23 ms | `JSON.stringify` + `JSON.parse` |

The only pure-JS tax Ladder pays relative to Safari is `JSC_usePollingTraps=1` (`web/jsc.jl:420-424`), which adds ~15–20% overhead on tight loops so execution-time limits (`JSContextGroupSetExecutionTimeLimit`) work safely without Mach-thread-suspension / signal-handler deadlocks against Julia's runtime.

### Why keep JSC (rather than writing a JS or Wasm interpreter in Julia)

- **Custom JS interpreter in Julia:** Would drop pure JS speed by **30×–150×** (losing JSC's 4-tier JIT: LLInt → Baseline → DFG → FTL/B3, inline caches, regex JIT, and concurrent GC) and take years of ES2024+ spec maintenance.
- **Custom Wasm interpreter in Julia:** JSC already ships Apple's full native-speed WebAssembly JIT (LLInt → BBQ → OMG → ARM64) sharing the same `ArrayBuffer` heap with JS and WebGL, and Wasm on the web still reaches the DOM/Canvas/WebGL through JS glue imports anyway.
- **How to eliminate the FFI/DOM tax without leaving JSC:** Invert where hot state lives—keep hot DOM state and Canvas 2D draw commands inside JS (running at full JSC FTL JIT speed, ~2–20 ns, zero FFI) and batch-flush to Julia only at synchronization points (layout, CSS selector matching, HTML parsing, frame paint).

### Where Chrome beats Ladder (10×–1000×): crossing out of JS

In Chrome, V8 talks to Blink in C++ via fast-call bindings (~5–15 ns), an indexed C++ DOM with incremental style/layout invalidation, GPU-resident Canvas/WebGL compositing, and native ES modules.

In Ladder, every interaction with the DOM, Canvas 2D, WebGL, timers, or layout crosses the JS → Julia FFI boundary:

| Crossing (100,000 calls, measured on this Mac) | Total | Per call |
|---|---:|---:|
| Pure JS 3-number function | 1 ms | **~10 ns** |
| `JS.Raw` 3-number JS → Julia call | 19 ms | **~190 ns** |
| Normal (non-`Raw`) 3-number JS → Julia call | 62 ms | **~620 ns** |
| Normal 1-string JS → Julia call | 35 ms | **~350 ns** |

Because most DOM and Canvas 2D APIs use normal (non-`Raw`) Julia closures on top of unindexed DOM operations and full-page relayouts, real web apps bottleneck almost entirely on the **bridge, DOM, graphics, and layout layers** rather than JS execution itself.

---

## 2. Bottlenecks & Optimization Opportunities

### Area A: JS ↔ Julia FFI Bridge (`web/jsc.jl`)

| # | Bottleneck | Location | Root Cause | Proposed Fix | Expected Impact |
|---|---|---|---|---|---|
| A1 | Slow generic callback trampoline | `web/jsc.jl:312-325` | Every JS → Julia call calls `JSContextGetGlobalContext`, looks up `CONTEXTS[ctx]` and `c.natives[fn]`. Non-`Raw` functions allocate a generator `(julia(c, unsafe_load(argv, i)) for i in 1:argc)...` and dynamically splat into `f(...)`. Even `Raw` stores abstract `f::Function` (`web/jsc.jl:290-292`) and allocates a Julia `Array` wrapper via `unsafe_wrap(Array, argv, Int(argc))` on every call. | Use `JSClassCreate` + `JSObjectMake` with `callAsFunction` and `JSObjectGetPrivate` (or dedicated `@cfunction` trampolines for hot signatures). Make `Raw{F}` parametric or dispatch directly on `(c::Context, argv::Ptr{Handle}, argc::Int)` without `unsafe_wrap`. | **3–10× faster FFI** (620 ns → <60–100 ns per call; zero heap allocations on hot paths) |
| A2 | UTF-16 transcoding on every string crossing | `web/jsc.jl:196-221` | `jsstring(s)` always allocates `transcode(UInt16, String(s))`; `text(s)` always calls `unsafe_wrap` + `transcode(String, ...)`. Most strings crossing the bridge are short ASCII identifiers (tags, attrs, CSS props, colors). | Fast-path ASCII with `JSStringCreateWithUTF8CString` / `JSStringGetUTF8CString` into a reusable scratch buffer. Cache `JSStringRef`s for recurring property names (`"length"`, `"line"`, `"stack"`, `"sourceURL"`). | **2–4× faster string crossings**, less GC pressure |
| A3 | Element-by-element JS array construction | `web/jsc.jl:270-281` | `value(c, xs::AbstractVector)` allocates an empty JS array and calls `JSObjectSetPropertyAtIndex` in a loop. | Populate a stack/scratch `Vector{Handle}` and pass it in one call to `JSObjectMakeArray(c.ref, n, buf, exception)`. | Faster `childNodes`, `querySelectorAll`, `getAttributeNames`, `rects` |
| A4 | Repeated `pthread` stack checks in `guard()` | `web/jsc.jl:180-191` | Every `evaluate`, `call`, `getindex`, and `setindex!` calls `pthread_self`, `pthread_get_stackaddr_np`, and `pthread_get_stacksize_np`. | Cache the main thread's `(stack_low, stack_high)` once in `__init__()` (or per-thread) so `athome()` is two integer comparisons. | Removes 3 C calls per Julia → JS entry |

---

### Area B: DOM Bridge & Algorithms (`web/window.jl`, `web/script.jl`, `web/dom.jl`)

| # | Bottleneck | Location | Root Cause | Proposed Fix | Expected Impact |
|---|---|---|---|---|---|
| B1 | **O(N²) sibling traversal** | `web/script.jl:212`, `web/script.jl:372-377`, `web/dom.jl:25-35` | `nextSibling` / `previousSibling` call `index(n) = findfirst(c -> c === n, n.parent.children)`. Walking `N` siblings scans `N(N+1)/2` nodes. `detach!` and `insert` also do linear `findfirst`. | Add sibling pointers (`prev`/`next`) or a maintained child index on `Node` in `web/dom.jl`. | **O(N²) → O(N)** for sibling loops (e.g., virtual DOM diffing, TreeWalker) |
| B2 | **O(N) `document.getElementById`** | `web/script.jl:447` | `byId` performs a full-tree DFS on every call. | Maintain a lazy or incrementally updated `Dict{String,Vector{Element}}` (or single-element fast path) on `Scripts`, updated on `setAttr`/`removeAttr`/`insert`/`remove`/`setHTML`. | **O(N) → O(1)** for `getElementById` |
| B3 | Wasteful element-child & `body`/`head` getters | `web/window.jl:384-387`, `web/window.jl:1063-1064` | `firstElementChild`, `lastElementChild`, `childElementCount`, `document.body`, and `document.head` fetch **all** `childNodes` across FFI, wrap every child in JS, filter to elements, and throw the array away. | Add dedicated fast natives (`elementChild`, `childElementCount`) or cache `body`/`head` (invalidated on root child mutation). | **10–100× faster** on parents with many children |
| B4 | Uncached immutable `localName`/`tagName` | `web/window.jl:255`, `web/window.jl:599-600` | Every read of `el.localName` or `el.tagName` crosses FFI (`native.tag`) and transcodes a string, even though a tag is immutable after creation. | Store `w[TAG] = tag` once inside `wrap()` (which already calls `native.tag(id)`). | Eliminates FFI completely for tag checks |
| B5 | Re-parsing `element.style` on every property read/write | `web/window.jl:521-563` | Every `el.style.left = ...` runs a `Proxy` trap, regex-dashes the property, crosses FFI to read the full `style` attribute string, parses all declarations into a `new Map()`, edits one key, serializes the whole string, and crosses FFI again. | Cache the parsed `Map` on the `style` object (invalidated only when `setAttribute('style', ...)` / `removeAttribute('style')` is called directly), and memoize `dashed(name)`. Optionally batch/defer string serialization until layout or `getAttribute('style')`. | **5–20× faster** inline style updates (animations, React/framework updates) |
| B6 | Re-splitting `classList` on every call | `web/window.jl:458-489` | Every `.contains`/`.add`/`.remove`/`.toggle` calls `getAttribute('class')` (FFI) + regex `.split(/\s+/)` (twice on `.toggle`). | Cache the parsed token list/set on `DOMTokenList`, invalidated when `setAttribute('class', ...)` is called directly. | **5–10× faster** class manipulations |
| B7 | `performance.now()` FFI on every timestamp & `new Event()` | `web/window.jl:65`, `web/window.jl:1807` | Every `performance.now()` and every `new Event(...)` crosses into Julia via a normal (non-`Raw`) closure. | Bind a minimal `Raw` C callback calling `clock_gettime_nsec_np(CLOCK_UPTIME_RAW)` directly (or compute from a JS baseline if ms resolution is sufficient). | Removes ~600 ns from every event creation & frame timer |
| B8 | Detached DOM mutations dirty layout | `web/script.jl:382-421` | `setAttr`, `setText`, `setData`, `insert`, `remove`, `setHTML` unconditionally call `touched()` (`s.changed = true`), even when building detached subtrees or `DocumentFragment`s. | Only set `s.changed = true` when the mutated node is connected (or track a `connected::Bool` flag on `Node` maintained on `insert`/`remove`). | Prevents spurious full-page relayouts during off-DOM construction |
| B9 | `place()` (`appendChild`/`insertBefore`) does multiple FFI walks | `web/window.jl:277-296` | Calls `child.contains(parent)` (walks `parentNode` via FFI to root) + `child.parentNode` (FFI) + `native.insert` (FFI) + `native.connected` (FFI). | Move the hierarchy/cycle check and detachment into `native.insert` in Julia (one FFI call instead of 4+N). | **3–5× faster** DOM tree building |

#### Alternative / deeper option for Area B: JS-owned DOM + batched mutation flush

Instead of patching individual DOM natives one by one (B1–B9), we can eliminate per-operation DOM FFI altogether by mirroring/owning the live DOM tree in `window.jl` and syncing to Julia in batches:

- **Initial load:** Either serialize the parsed `dom.jl` tree once at `Scripts(doc)` startup (flat node table: ids, tags, parents, attrs, text) or lazily hydrate subtrees on first access.
- **Reads (0 FFI):** `parentNode`, `firstChild`, `lastChild`, `nextSibling`, `previousSibling`, `childNodes`, `children`, `firstElementChild`, `tagName`/`localName`, `getAttribute`, `hasAttribute`, `id`, `className`, `classList`, `style`, `textContent`, `isConnected`, and `document.getElementById` (via a JS `Map`) all run in pure JIT'd JS (~2–10 ns, inlineable by JSC's FTL tier—often faster than C++ DOM bindings).
- **Writes (0 FFI):** `createElement`, `createTextNode`, `appendChild`, `insertBefore`, `removeChild`, `setAttribute`, `removeAttribute`, `style.*`, `classList.*`, `textContent = ...` mutate the JS tree immediately and append compact mutation records (`CREATE`, `INSERT`, `REMOVE`, `SET_ATTR`, `REMOVE_ATTR`, `SET_DATA`) to a JS op buffer (typed array + string table).
- **Flush points (1 batched `Raw` FFI call):** Flush queued mutations into Julia's `dom.jl` tree only when Julia actually needs the up-to-date DOM:
  1. Before `page!(l)` lays out and paints a frame (and only if connected nodes changed).
  2. Before geometry/style queries (`getBoundingClientRect`, `getClientRects`, `offsetWidth`, `getComputedStyle`, `elementFromPoint`).
  3. Before Julia-side CSS selector queries (`querySelector`, `querySelectorAll`, `matches`, `closest`)—unless simple selectors (`#id`, `.class`, `tag`) are also handled directly in JS.
  4. Before/after `innerHTML` / `outerHTML` / `insertAdjacentHTML` parsing in Julia (returning newly parsed nodes back into the JS mirror).
- **Julia → JS mutations:** Almost all DOM mutations already originate in JS; the only Julia-side mutations to keep in sync are `<select>` menu picks (`web/browser.jl:1120-1121`) and form field typing (`web/window.jl:2010`, which already goes through `hooks["input"]`), so routing `<select>` updates through a JS hook keeps the JS tree strictly authoritative.
- **Tradeoff:** More upfront work than incremental fixes B1–B9, and requires keeping the JS mirror in lockstep with `innerHTML` parsing and `sweep!`, but it permanently removes the DOM boundary tax and solves B1–B9 in one architectural move.

---

### Area C: Canvas 2D & WebGL (`web/context.jl`, `web/gl.jl`)

| # | Bottleneck | Location | Root Cause | Proposed Fix | Expected Impact |
|---|---|---|---|---|---|
| C1 | **Byte-by-byte UTF-16 string encoding for `getImageData` / `putImageData`** | `web/context.jl:178-187`, `web/context.jl:672-673` | Pixel buffers are converted into JS strings one character per byte (`String.fromCharCode` + Julia `transcode` + comprehension). | Use `JS.bytes` (`web/jsc.jl:344-358`) for direct zero-copy `Ptr{UInt8}` access to `Uint8ClampedArray` (same mechanism `web/gl.jl` already uses). | **50–100× faster** pixel transfers |
| C2 | **Per-call FFI for Canvas 2D drawing** | `web/context.jl:228-287`, `web/context.jl:639-685` | Every `moveTo`, `lineTo`, `fillRect`, `save`, `translate`, `stroke` makes a separate non-`Raw` JS → Julia FFI call (10,000 shapes = 10,000+ FFI transitions). | **Phase 1:** Switch hot `context.jl` natives to `Raw`. **Phase 2:** Record numeric draw commands into a JS `Float64Array`/`Int32Array` command buffer and flush in **one** `Raw` call per frame (or on readback/`isPointInPath`/buffer full). | **~3×** from `Raw`, **20–100×** from command-buffer batching |
| C3 | **Synchronous `glReadPixels` CPU readback every WebGL frame** | `web/gl.jl:223-280` | `present!()` stalls the GPU pipeline with `glReadPixels`, copies the entire framebuffer into CPU RAM, flips every row in Julia, and premultiplies alpha on the CPU so Skia can upload it back to the GPU. | Back the WebGL drawing buffer with a shared GPU texture / `IOSurface` (imported into Skia via backend texture / `SkImage::MakeFromTexture`), avoiding CPU readback entirely. | Major FPS & latency jump on WebGL / Three.js pages (especially high-DPI) |
| C4 | Per-call WebGL JS/Julia glue overhead | `web/gl.jl:78-84`, `web/gl.jl:104`, `web/gl.jl:572`, `web/gl.jl:644`, `web/gl.jl:731-764`, `web/gl.jl:1453-1456` | (1) JS hot wrappers use `function (...a) { return native[m](this[S], ...a) }`, allocating a rest array per call. (2) Several Julia helpers call `Libc.Libdl.dlsym(Libc.Libdl.dlopen(GL), ...)` at runtime instead of caching pointers. (3) `use(s)` calls `CGLGetCurrentContext()` on every GL call. | Generate fixed-arity JS wrappers (no `...a`), cache `dlsym` pointers at module init (or use static `ccall`), and track the active CGL context in a Julia `Ref` (reset in `giveback!`). | Noticeable reduction in CPU overhead for draw-call-heavy WebGL scenes |

---

### Area D: Layout Thrashing, ES Modules & Cold Boot (`web/live.jl`, `web/module.jl`, `web/script.jl`)

| # | Bottleneck | Location | Root Cause | Proposed Fix | Expected Impact |
|---|---|---|---|---|---|
| D1 | Full-page relayout on any change | `web/live.jl:105-131` | A single `s.changed::Bool` triggers full CSS selector re-matching and full-page layout on the next geometry read (`getBoundingClientRect`, `offsetWidth`, `getComputedStyle`) or frame. | Separate paint-only dirtiness (canvas/video redraws) from style/layout dirtiness; ignore non-layout attributes (e.g., `data-*` when unused in CSS selectors); eventually add dirty-subtree restyle/relayout. | Eliminates layout-thrashing stalls on interactive pages |
| D2 | Per-token allocations in ES module lexer | `web/module.jl:155`, `web/module.jl:201-206` | `script_of` calls `word(l, t) in BEFORE_PATTERN`, allocating a new Julia `String` for **every identifier token** in the file, and `peek(l)` copies `l.templates` on every peek. | Compare byte slices against `BEFORE_PATTERN` without allocating; avoid copying `l.templates` in `peek` (save/restore length or only copy on mutation); cache `Converted` results by source hash across page loads. | **5–15× faster** loading of large ES module bundles (e.g., Three.js) |
| D3 | Eager bootstrap of ~4,000 lines of JS per page | `web/script.jl:139-155`, `web/context.jl:686-687` | Every `Scripts(doc)` parses and evaluates `window.js`, `modules.js`, `canvas.js`, and `webgl.js` and registers ~200+ native callbacks up front, even on pages that never use `<canvas>`, WebGL, or ES modules. | Lazily evaluate `LOADER` on first `<script type="module">`/`importmap`, `CONTEXT` on first `getContext('2d')`/`Path2D`/`ImageData`, and `WEBGL` on first `getContext('webgl'|'webgl2')`. | Faster cold page startup and lower per-page memory |
| D4 | Triple frame throttling | `web/live.jl:129`, `web/view.jl:69`, `web/browser.jl:99-100,434` | `Live` caps animated CSS relayouts at 30 fps (`1/30`) and backs off `3×` layout duration; `View` clamps to `1/30` or `1/60`; `Browser` sleeps `3×` frame duration whenever a frame exceeds 30 ms (`QUICK = 0.03`). | Once layout/canvas costs drop, revisit `QUICK`/`SHARE` and separate `requestAnimationFrame` canvas-only frames from CSS relayout throttling so Canvas/WebGL animations hit steady 60 fps. | Smoother animations & interactive frame pacing |

---

## 3. Proposed Phased Roadmap

### Phase 1 — Quick, high-leverage wins (low risk)
- [x] **C1**: Zero-copy `getImageData` / `putImageData` using `JS.bytes` (`web/context.jl`, `web/canvas.jl`)
- [x] **A4**: Cache main-thread stack bounds in `web/jsc.jl` `athome()`
- [x] **A2**: ASCII fast path for `jsstring` / `text` + cached hot `JSStringRef`s (`web/jsc.jl`)
- [x] **A3**: Bulk `JSObjectMakeArray` for numeric vectors (`web/jsc.jl`)
- [x] **B4 + B7**: Cache `localName`/`tagName` on JS wrappers; make `performance.now()` a `Raw` native (`web/window.jl`, `web/script.jl`)
- [x] **B1 + B2 + B3**: O(1) intrusive doubly-linked DOM tree, O(1) `idMap`, O(1) `firstElementChild`/`body`/`head` in JS (`web/window.jl`)
- [x] **D2**: Zero-allocation byte-level keyword lexer + bounded content-hash cache (`web/module.jl`)

### Phase 2 — FFI & DOM/Canvas architecture wins
- [x] **A1 (partial)**: Cached last `Context` `WeakRef`, zero-allocation `RawArgs`, parametric `Raw{F}`, unrolled 0–4 arg normal dispatch, `Native` direct `@cfunction` support (`web/jsc.jl`)
- [x] **Area B — JS-owned DOM + batched mutation flush**: Full intrusive doubly-linked JS DOM mirror in `web/window.jl` with cached `element.style` (lazy serialization) and `classList`, `Int32Array` op buffer replayed via `Raw` `flush` in `web/script.jl`, connected-only `s.changed` tracking, and `<select>` sync in `web/browser.jl`
- [x] **C2**: Typed-array (`Float64Array`) command-buffer batching for Canvas 2D with paint reuse in `web/canvas.jl` + `web/context.jl`
- [x] **C4**: Fixed-arity WebGL JS wrappers (no `...a`), cached `dlsym` handles (`glsym`), and cached active CGL context `Ref` (`web/gl.jl`)
- [ ] **D3**: Lazy-load `modules.js`, `canvas.js`, and `webgl.js` shims

### Phase 3 — GPU & layout parity
- [ ] **C3**: GPU-resident WebGL presentation (shared texture / `IOSurface` → Skia, removing `glReadPixels`)
- [ ] **D1 + D4**: Paint-only vs layout invalidation, dirty-subtree restyle/relayout, and unified 60 fps frame pacing

---

## 4. Measured Results (Before vs After Phases 1–2)

Measured on this Mac with `julia --project=.`:

| Benchmark | Before | After | Speedup |
|---|---:|---:|---:|
| `JS.Context()` bare | 0.46 ms | **0.31 ms** | 1.5× |
| `Script.Scripts(doc)` boot | 9.98 ms | **6.67 ms** | 1.5× |
| `Live.live(minimal html)` boot | 10.38 ms | **6.91 ms** | 1.5× |
| FFI `normal 3-num fn` (100k calls) | 71.75 ms | **19.87 ms** | **3.6×** |
| FFI `Raw 3-num fn` (100k calls) | 29.55 ms | **19.10 ms** | 1.5× |
| FFI `normal 1-str arg` (100k calls) | 60.27 ms | **20.91 ms** | **2.9×** |
| FFI `normal str return` (100k calls) | 41.33 ms | **18.37 ms** | **2.2×** |
| DOM `createElement` + `appendChild` (1,000) | 36.44 ms | **4.28 ms** | **8.5×** |
| DOM `nextSibling` walk (1,000 siblings) | 24.54 ms | **0.22 ms** | **112×** |
| DOM `getElementById('item-999')` (500×) | 22.51 ms | **0.10 ms** | **225×** |
| DOM `firstElementChild` on 1k-child div (200×) | 26.23 ms | **0.07 ms** | **375×** |
| DOM `el.style.left/top/opacity` (1,000 × 3) | 20.24 ms | **1.27 ms** | **16×** |
| DOM `el.classList.toggle` (2,000×) | 6.80 ms | **1.60 ms** | **4.3×** |
| DOM `el.tagName` read (10,000×) | 5.64 ms | **0.23 ms** | **25×** |
| `performance.now()` (50,000×) | 13.20 ms | **7.32 ms** | **1.8×** |
| Canvas 2D `fillRect` (10,000×, warmed) | 494 ms | **2.63 ms** | **188×** |
| Canvas 2D `moveTo`+`lineTo`+`stroke` (5,000) | 754 ms | **10.08 ms** | **75×** |
| Canvas 2D `putImageData` (512×512, 5×) | 147 ms | **0.77 ms** | **191×** |
| Canvas 2D `getImageData` (512×512, 5×) | 415 ms | **1.14 ms** | **364×** |
| `Mod.script_of` (471 KB, cold cache) | 14.46 ms | **5.15 ms** | **2.8×** |
| `Mod.script_of` (471 KB, warm cache) | 14.46 ms | **0.02–0.28 ms** | **50–700×** |

---

## 5. Benchmark Suite (To Track Progress)

We should keep a repeatable benchmark script (e.g., under `test/` or `bench/`) covering:
1. **Pure JS compute** (`sumLoop`, `fib`, `objAlloc`, `arrayMath`, `jsonRoundtrip`) vs Node/V8
2. **Cold page boot** (`JS.Context()`, `Scripts(doc)`, `Live.live(html)`)
3. **FFI microbenchmarks** (numeric, string, array, typed array — normal vs `Raw`)
4. **DOM workloads** (1,000× `createElement`+`appendChild`, 1,000-sibling walk, `getElementById`, `firstElementChild`, `el.style` mutations, `classList.toggle`, mutate+`getBoundingClientRect` layout thrash)
5. **Canvas 2D** (10k `fillRect`, 5k `moveTo`/`lineTo`+`stroke`, 512×512 `putImageData`/`getImageData`)
6. **WebGL** (frame time + draw-call throughput on a Three.js / instanced scene)
7. **ES Module transpilation** (`script_of` on a ~500 KB–1 MB module bundle)

---

## 6. Target Milestone: Running `https://uiarc.dev/` Fluently (60 FPS)

We downloaded `https://uiarc.dev/` (297 KB HTML, ~765 DOM elements, 51 inline SVGs, 15 Tailwind CSS sheets totaling ~420 KB, and 29 Next.js / React / Motion / Clerk JS chunks totaling ~1.6 MB) and profiled it directly inside Ladder's `Live` engine.

### What the live profile revealed

| Stage on `https://uiarc.dev/` | Measured Time | Notes |
|---|---:|---|
| `Dom.document(html)` | **3.1 ms** | Fast |
| `Live.live` (all 29 JS chunks) | **658.5 ms** | Aborted hydration early on `ReferenceError: ReadableStream` |
| `Live.step!` (per tick) | **0.1–0.8 ms** | JS execution is already well within 16.6 ms |
| **First `Live.page!`** | **13,259 ms** | Cold CSS/font/SVG work + double pass (`contained=true`) |
| **Subsequent full `Live.page!`** | **918.7 ms** | **~1 FPS** — 55× over a 16.6 ms (60 fps) frame budget |

Breakdown of a single warmed-up `page()` pass on `uiarc.dev`:

| Pipeline Step | Time (1 pass) | Share | Root Cause |
|---|---:|---:|---|
| `Style.styles` (CSS parse + match + cascade) | **708.6 ms** | **83%** | Re-parses 420 KB of Tailwind CSS and matches thousands of rules against 765 elements without selector indexing; runs **twice** when `look.contained == true` (`@container` queries in Tailwind v4) |
| `BoxMod.boxes` (box tree + 51 inline SVGs) | **126.5 ms** | **15%** | Re-parses and re-rasterizes all 51 inline `<svg>` elements on every relayout |
| `Layout.layout!` | **10.8 ms** | **1.3%** | Already close to 60 fps |
| `Paint.list` | **8.3 ms** | **1.0%** | Already close to 60 fps |

**Key takeaway:** JavaScript execution is no longer the bottleneck for `uiarc.dev`. Getting Arc UI components fluent at 60 fps requires two focused tracks:

### Track 1 — Cut frame time from ~919 ms → <16 ms (60 FPS) — ✅ Completed
1. **Cache parsed stylesheets & index CSS rules (`web/css.jl`, `web/style.jl`, `web/main.jl`):**
   - [x] Skip redundant second `@container` layout pass in `web/main.jl` when zero elements have `container-type != :none`.
   - [x] Cache parsed `Stylesheet` + media-filtered `Index` by `(base, extra, wide, high, dark, sheets)` with pointer-identity/hash import validation (`cached_sheet` in `web/style.jl`), and memoize `@media` evaluation per unique query string.
   - [x] Expand `Index` with `attrs`, `roots`, and `universal` buckets, dropping unsupported pseudo-elements (`:other`, `:placeholder`, etc.) and `:never` rules at index time.
   - [x] Add 64-bit ancestor Bloom filter (`anc_mask`), immediate-parent Bloom filter (`parent_mask`), and interactive pseudo-class state bitmask (`state_mask`) on `Selector` + zero-allocation `has_token`/`each_token` class matching.
   - [x] Separate `Rule.prop_decls` and `Rule.var_decls`, add pointer-identity `rule_vars_noop` caching for Tailwind v4's universal `* { --tw-*: initial }` rules, skip `::before`/`::after` `apply_style!` unless `has_content`, and eliminate `Core.Box` closure captures via `StyleEnv`.
   - [x] Generated binary-search `get_side`/`set_side!`, zero-alloc `lower_strip`, `EXPAND_CACHE`, `PROP_VALUE_CACHES`, `hints!`, `has_anim` guard, and generated `styles_equal` fast path in `change!` (`Clock` transitions).
2. **Cache composite gradient tiles (`web/paint.jl`):**
   - [x] Cache large radial/conic gradients and composite consecutive stacked `Backing` gradient layers sharing the same box into a single bounded `GRADIENT_CACHE` `SkImage` blitted with `LINEAR_NO_MIP` (dropping `Web.draw(0..800)` from **36.37 ms → 2.41 ms** and eliminating the >1,200 ms first-draw stall).
3. **Compositor-only fast path for `transform` & `opacity` (`web/script.jl`, `web/live.jl`, `web/paint.jl`, `web/window.jl`):**
   - [x] Track compositor-only inline `style` mutations (`transform`/`opacity`) in `Scripts.composited` and skip bumping observer `domVersion` on quiet `opacity`/`transform` style writes.
   - [x] Mutate `Move.m` and `Layer.opacity` directly in-place on `Paint.List.composited` (**0.31 ms/frame**, with on-demand `places_stale` flush before `getBoundingClientRect` / hit-testing).
4. **Lift 30 fps throttling to 60 fps (`web/live.jl`, `web/view.jl`):**
   - [x] Update `FRAME = 1 / 60` in `web/view.jl` and throttle only slow frames (`>25 ms`) in `web/live.jl`.

### Track 2 — Web APIs needed for `uiarc.dev` (Next.js + React + Motion) — ✅ Completed
1. [x] **Streams & messaging (`web/window.jl`):** `ReadableStream`, `WritableStream`, `TransformStream`, `Response.prototype.body`/`arrayBuffer()`, `MessageEvent`, `MessagePort`, `MessageChannel`, `BroadcastChannel`. React 19 now hydrates **715/770 elements** (including all 11 interactive buttons) cleanly.
2. [x] **Pointer & hover events + CSS pseudo-states (`web/window.jl`, `web/script.jl`, `web/live.jl`, `web/css.jl`):** Full `PointerEvent` + pointer capture, spec-ordered `crossing()` (`pointerout`/`mouseout`/`pointerleave`/`mouseleave`/`pointerover`/`mouseover`/`pointerenter`/`mouseenter`), and live `:hover`, `:active`, `:focus`, `:focus-visible`, `:focus-within` matching.
3. [x] **Web Animations API (`web/window.jl`):** `Animation`, `Element.prototype.animate(keyframes, options)`, `Element.prototype.getAnimations({subtree})`, `Document.prototype.getAnimations()`, `cubic-bezier(...)`, `steps(...)`, and Framer Motion's `linear(...)` piecewise-linear easing.
4. [x] **Expanded `getComputedStyle` & `CSS.supports` (`web/live.jl`, `web/window.jl`):** Computed `transform` (`matrix(...)`), `transform-origin`, `box-sizing`, `overflow*`, `z-index`, `font-*`, `line-height`, `text-align`, `direction`, `white-space`, `flex-*`, `justify-content`, `align-items`, `top`/`right`/`bottom`/`left`, `border-*-radius`, initial-value fallbacks, and 1-arg / 2-arg `CSS.supports`.
5. [x] **Live `ResizeObserver` & viewport-aware `IntersectionObserver` (`web/window.jl`):** Live re-delivery on layout/scroll/resize changes with `unobserve`/`disconnect`, gated on `domVersion`/scroll/window so idle and compositor-only frames incur zero layout reads.
6. [x] **Additional Web APIs & bug fixes (`web/window.jl`, `web/script.jl`):** `ShadowRoot`, `DOMRect`/`DOMRectReadOnly`, `Element.prototype.checkVisibility`, `navigator.clipboard`, live `window.visualViewport`, and RAWTEXT `innerHTML` parsing for `<script>`/`<style>` (fixing React `dangerouslySetInnerHTML` inline script corruption).

### Measured Results on `https://uiarc.dev/` (Before vs. After Tracks 1 & 2)

| Benchmark (`https://uiarc.dev/`, 1280×800, 765 elements, 420 KB Tailwind CSS) | Before | After | Speedup |
|---|---:|---:|---:|
| React 19 Hydration | Failed (`ReadableStream`) | **715/770 elements, 11/11 buttons interactive, 0 JS errors on click/hover** | — |
| `StyleMod.styles` (steady-state) | 708.6 ms | **10.28 ms** | **68.9×** |
| Full `Web.page()` (restyle + boxes + layout + paint list) | 918.7 ms | **15.81 ms** | **58.1×** |
| Full `Live.page!` (with `Clock` transitions active) | 918.7 ms | **16.95 ms** (min **15.16 ms**) | **54.2×** |
| Compositor-only `Live.page!` (`transform` + `opacity`) | 918.7 ms | **0.31 ms** | **2,960×** |
| `Web.draw(y=0..800)` (static hero viewport) | 36.37 ms | **2.41 ms** | **15.1×** |
| `Web.draw(y=800..1600)` | 32.74 ms | **1.82 ms** | **18.0×** |
| Live hydrated 30-frame WAAPI animation (`step!` + `page!` + Skia `draw`) | ~1 FPS | **8.34 ms avg / 6.01 ms median (120 FPS avg, 166 FPS median)** | **~120×** |

---

## 7. Open Questions / Notes for Discussion

- **Primary target workloads:** Which real pages/apps matter most right now—heavy DOM/SPA sites (React, interactive docs), Canvas 2D visualizations, or 3D WebGL / Three.js scenes? That determines whether we prioritize **Phase 1+B** (DOM), **C2** (Canvas 2D batching), or **C3** (WebGL GPU presentation) first.
- **Polling traps (`JSC_usePollingTraps=1`):** Worth keeping on by default for safety: yes
- **DOM ownership boundary (incremental caching vs JS-owned DOM + batched flush):** Should we do the incremental fixes (B1–B9) first, or jump straight to a JS-owned DOM mirror in `window.jl` that batches mutations and flushes to `dom.jl` only on layout/query/HTML-parse? Almost all post-load DOM mutations already originate in JS (the only exception is `<select>` option picks in `web/browser.jl:1120-1121`), so making `window.jl` authoritative for live mutations is clean and eliminates per-op DOM FFI permanently.
- **Skia + OpenGL/Metal texture sharing for WebGL:** Need to verify which Skia C-API symbols (`gr_backendtexture_new_gl` / `sk_image_new_from_texture` / `IOSurface`) are exposed in our `Skia.jl` build before designing **C3**.
