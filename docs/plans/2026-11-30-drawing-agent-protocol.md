# Drawing Agent Mode Protocol Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Implement Ladder's Agent Mode protocol (`Offer.about`, `Offer.status`, `Offer.tools`) for both `SketchView` (` ```sketch `) and `CanvasView` (` ```canvas `), render fullscreen blocks inside `PageCard` during Agent Mode, provide cropped coordinate-grid Skia snapshots, animate AI strokes progressively with single-step undo, add an optional Live watch auto-turn toggle, and include a zero-dependency pure-Julia PenGPT handwriting engine.

**Architecture:**
- `agent/session.jl`, `agent/pane.jl`, `agent/window.jl`, and `window/showed_before.jl` gain block-level `agent_shown` discovery (fullscreen block first, then focused/active inline `SketchView`/`CanvasView`), Markdown `<ladder>` status & stroke-delta reporting, and `PageCard` hosting for expanded blocks during Agent Mode.
- `blocks/pengpt.jl` implements a clean pure-Julia `.npy` reader (using Ladder's existing `folders/zip.jl`) and forward pass for Sam Greydanus's PenGPT handwriting model (`hand.npz`, 6M params, UTF-8 byte context, int8 weights, RMSNorm, RoPE, KV cache, BPE grid-walk + Chaikin curve decoding), lazily downloaded on first use to `~/Library/Caches/Ladder/models/pengpt/hand.npz`.
- `blocks/drawing_agent.jl` implements `Offer.about`, `Offer.status`, and `Offer.tools` for both `SketchView` and `CanvasView`, plus offscreen Skia `snapshot(shown; region, grid, max_side)`, progressive stroke animation, `batch!`, and `handwrite!`.
- `blocks/sketch_view.jl` and `blocks/canvas_view.jl` gain minimal transient fields for active pen animation, batch suppression, Live watch state (with idle debounce), and last-user-turn stroke tracking.

**Tech Stack:** Julia, `Skia.jl`, `UI.jl`, `LinearAlgebra`, `Downloads`, `folders/zip.jl` (`Zips`), `image/io.jl` (`ImageIO.encode_skimage`), `agent/for_agents.jl` (`Offer`).

---

### Task 1: Expose Active Drawing Blocks in Agent Mode & Host Fullscreen Blocks in `PageCard`

**Files:**
- Modify: `agent/window.jl` (`describe(c::PageCard)`)
- Modify: `window/showed_before.jl` (`takeoff_over(e)`)
- Modify: `agent/session.jl` (`active_block(e)`, `agent_shown(e)`)
- Modify: `agent/pane.jl` (`page_context(e)` — include `Offer.status(agent_shown(e))` on Markdown pages when active)
- Modify: `blocks/sketch_view.jl` & `blocks/canvas_view.jl` (record last-interacted drawing block on editor/state; adjust `full_room` for `PageCard` height in agent mode)
- Test: `test/drawing_agent_test.jl`

**Steps:**
1. Add `active_drawing_block(e)` helper:
   - Priority 1: `fb = full_block(e)` if `fb !== nothing && (!isempty(Offer.about(fb)) || !isempty(Offer.tools(fb)))`.
   - Priority 2: currently focused widget's owning `SketchView` or `CanvasView` (`SketchArea` / `CanvasArea` / `TextInput` inside one).
   - Priority 3: last interacted `SketchView` or `CanvasView` on the current `e.buf.path`, or the block enclosing `e.buf.caret[1]`, or if the page has a single `SketchView`/`CanvasView` block, that view.
2. Update `agent_shown(e)` in `agent/session.jl`: check `active_drawing_block(e)` first before falling back to `page_object(e)` / `page_view(e, o)`.
3. Update `page_context(e)` in `agent/pane.jl`: in Markdown view, if `shown = agent_shown(e)` has non-empty `Offer.status(shown)`, append `now` inside `<ladder>...</ladder>`.
4. Update `describe(c::PageCard)` in `agent/window.jl` and `takeoff_over(e)` in `window/showed_before.jl`:
   - When `agent_shows(e)` and `full_block(e) !== nothing`: render `full_block(e)` inside `PageCard` (under its top bar spacer) and have `takeoff_over(e)` return `()` so the Agent Pane stays visible beside the expanded canvas/sketch!
5. Run existing `test/sketch_view_test.jl`, `test/canvas_view_test.jl`, `test/agent_mode_test.jl` to verify zero regressions, plus new tests in `test/drawing_agent_test.jl`.

---

### Task 2: Core `blocks/drawing_agent.jl` Protocol (`Offer` for `SketchView` & `CanvasView`) + Offscreen `snapshot`

**Files:**
- Create: `blocks/drawing_agent.jl`
- Modify: `blocks/sketch_view.jl` (add `batching::Bool = false`, `batch_dirty::Bool = false`, `user_seen::Int = 0`, `agent_count::Int = 0`, `last_user_bounds::Any = nothing`, `last_user_at::Float64 = 0.0`, and batch-aware `commit!`)
- Modify: `blocks/canvas_view.jl` (same lightweight fields + batch-aware `commit!` + expose `pen` width preservation)
- Modify: `main.jl` (`@use "./blocks/drawing_agent" => DrawingTools`)
- Test: `test/drawing_agent_test.jl`

**Steps:**
1. Implement `SketchView` tools:
   - `info(v)`, `shapes(v; since=0)`, `snapshot(v; region=nothing, grid=true, grid_step=0, max_side=1200)`
   - `pen!(v, points; colour="ink", width=2.0, simplify=true, animate=true)`
   - `strokes!(v, stroke_list; colour="ink", width=2.0, simplify=true, animate=true)`
   - `line!`, `arrow!`, `box!`, `oval!`, `text!`, `move!`, `style!`, `delete!`, `clear!`, `batch!`, `undo!`, `redo!`
2. Implement `CanvasView` tools:
   - `info(v)`, `strokes(v; region=nothing, since=0)`, `cards(v; region=nothing)`, `viewport(v)`
   - `snapshot(v; region=nothing, grid=true, grid_step=0, max_side=1200)`
   - `pan_to!(v, x, y; zoom=nothing)`, `fit!(v; region=nothing)`
   - `pen!`, `strokes!`, `add_note!`, `add_text!`, `add_picture!`, `add_page!`, `add_link!`, `join!`, `unjoin!`
   - `move_card!`, `move_stroke!`, `delete_card!`, `delete_stroke!`, `clear!`, `batch!`, `undo!`, `redo!`
3. Implement offscreen Skia `snapshot` renderer:
   - Allocates an `sk_surface_make_raster_n32_premul` surface sized cleanly up to `max_side`.
   - Draws background, optional subtle labeled coordinate grid (`grid=true`, automatic nice step size like 50/100/200), and all shapes/cards/joins/strokes in the requested world region (defaults to full sketch for `SketchView`, or visible viewport / extent for `CanvasView`).
   - Encodes PNG via `ImageIO.encode_skimage(img, "png")` into `agent_looks()` cache directory and returns a `Dict("path" => path, "region" => [x1, y1, x2, y2], "width" => px_w, "height" => px_h)`.
4. Implement `Offer.about`, `Offer.status`, and `Offer.tools` for both `SketchView` and `CanvasView`.
5. Test every tool through `Repls.Repl` (`run_code`) in `test/drawing_agent_test.jl`, verifying `⌘Z` single-step undo, `batch!`, coordinate accuracy, and non-empty valid PNG snapshots.

---

### Task 3: Live Progressive Stroke Animation & Optional "Live" Watch Toggle

**Files:**
- Modify: `blocks/sketch_view.jl` (transient `animating` state, draw animated strokes + moving pen dot, advance in `block_tick!`, finish immediately on user pointer press; `live::Bool`, `live_due::Float64`, `live_pending::Int`, toolbar Live toggle button + auto-send debounce hook)
- Modify: `blocks/canvas_view.jl` (same transient `animating` + Live toggle + debounce hook)
- Modify: `blocks/drawing_agent.jl` (`enqueue_strokes!`, `finish_animation!`, `animate=true` playback)
- Modify: `agent/pane.jl` (`send_live_drawing!(e, v, summary, snapshot_path)` helper that sends a compact user-stroke turn only when Agent Mode has an active non-busy session)
- Test: `test/drawing_agent_test.jl`

**Steps:**
1. Define `StrokeAnimation` struct holding queued `Vector{Sketches.Shape}` + cumulative arc-lengths + `start_time::Float64` + `speed::Float64` (canvas units/sec) + `committed::Bool`.
2. When `pen!`, `strokes!`, or `handwrite!` is called with `animate=true` (and outside `batch!`, when a window is attached), enqueue into `v.animating` instead of committing immediately; `draw` renders the revealed prefix + a subtle glowing pen tip dot; `block_tick!` schedules `redraw_in!(v, 0.016)` until complete, then commits all animated strokes to `v.data` in a **single** `commit!(v)` (one `⌘Z` undo step!).
3. If the user clicks/draws or another mutation starts mid-animation, `finish_animation!(v)` flushes remaining strokes immediately so nothing is ever lost.
4. Add a quiet **Live** toggle button (`broadcast` / `sparkles` / `record-circle` icon + `"Live"` label) to the `SketchView` and `CanvasView` toolbars when in Agent Mode (or always toggleable):
   - When `v.live` is true and the user finishes a stroke (`drop!` / `canvas_drop!`), increment `v.live_pending`, update `v.last_user_bounds`, and set `v.live_due = time() + 1.8`.
   - Starting another stroke resets the timer (`v.live_due = 0.0`).
   - In `block_tick!`, once `time() >= v.live_due`, if the agent session exists and is not busy, render a fresh `snapshot(v; grid=true)` and dispatch a concise turn to the Agent Pane automatically!
5. Test progressive animation frames, mid-animation flush, single-step undo, and Live debounce trigger/cancel/busy-guard in `test/drawing_agent_test.jl`.

---

### Task 4: Native Pure-Julia PenGPT Handwriting Engine (`blocks/pengpt.jl`)

**Files:**
- Create: `blocks/pengpt.jl`
- Modify: `blocks/drawing_agent.jl` (wire `handwrite!` and `writers` tools into `SketchView` & `CanvasView`)
- Modify: `main.jl` (`@use "./blocks/pengpt" => PenGPT`)
- Test: `test/pengpt_test.jl`

**Steps:**
1. Implement pure-Julia `.npy` parser (`read_npy(bytes::Vector{UInt8})`) supporting `|u1`, `|i1`, `<i2`, `<i4`, `<i8`, `<f4`, `<f8`, `<U<N>` (UTF-32 strings for `meta` and `writers`!), Fortran/C-order reshape, and `.npz` loader built directly on `Zips.contents` + `Zips.bytes`.
2. Implement exact 1:1 port of `greydanus/pengpt/inference/pen.py` for handwriting (`hand.npz`):
   - Lazy model download from `https://github.com/greydanus/pengpt/releases/download/models-2026-11-16/hand.npz` to `~/Library/Caches/Ladder/models/pengpt/hand.npz` (atomic `.part` rename).
   - Weight dequantization (`Float32.(int8_w) .* scale`), BPE merge table reconstruction (`paths`, `deltas`), RoPE (`cos`, `sin`, `pen_rotary`), Fourier pen position bands (`pen_pos_proj`).
   - Exact forward pass with KV cache: `rms`, `resid_scale`/`x0_scale`, self-attention with `q_norm`/`k_norm`, cross-attention over UTF-8 byte context + `writer_emb`, squared ReLU MLP, logit soft-capping `15 * tanh(logits / 15)`, greedy/temperature/top-k sampling.
   - Grid-walk token decoder + 3-point moving average + corner-preserving Chaikin curve smoothing + word layout with `max_width` wrapping.
3. Expose `handwrite!(shown, text, x, y; writer="", height=28.0, colour="blue", width=2.0, max_width=nothing, temperature=0.0, seed=0, animate=true)` and `writers(shown; filter="")` in `blocks/drawing_agent.jl`:
   - Scales PenGPT strokes to the requested `height`, places top-left at `(x, y)`, runs `Sketches.simplify` with height-proportional slack so Markdown blocks stay clean, animates/commits as a single undoable batch, and returns `Dict("bounds" => [x1, y1, x2, y2], "strokes" => n, "writer" => w)`.
4. Write unit tests in `test/pengpt_test.jl`:
   - Synthetic `.npy`/`.npz` round-trip tests (all dtypes including `<U`, int8+scale dequantization).
   - Tiny synthetic PenGPT model forward-pass & grid-walk/Chaikin decoder tests (runs offline in milliseconds with zero network!).
   - Optional integration smoke test verifying real `hand.npz` if cached/downloadable.

---

### Task 5: Demo Page, End-to-End Verification & Final Polish

**Files:**
- Create: `pages/drawing-demo.md` (ready-to-open demo page with an infinite ` ```canvas ` and a ` ```sketch ` + brief instructions for handwriting, tic-tac-toe, pictionary, and collaborative doodling)
- Test: Run full relevant test suites:
  - `julia -O0 --project=. test/pengpt_test.jl`
  - `julia -O0 --project=. test/drawing_agent_test.jl`
  - `julia -O0 --project=. test/sketch_view_test.jl`
  - `julia -O0 --project=. test/canvas_view_test.jl`
  - `julia -O0 --project=. test/agent_mode_test.jl`
  - `julia -O0 --project=. test/sketch_level_test.jl`
