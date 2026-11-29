# Drawing Agent Mode Protocol — Collaborative Design

Bringing Ladder's agent mode protocol ([agent/for_agents.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/for_agents.jl)) to Ladder's drawing components — **Sketches** (` ```sketch `, [SketchView](file:///Users/jake/Desktop/JuliaLang/Ladder/blocks/sketch_view.jl)) and **Infinite Canvases** (` ```canvas `, [CanvasView](file:///Users/jake/Desktop/JuliaLang/Ladder/blocks/canvas_view.jl)) — so an agent can see what you draw and draw/handwrite back live beside you, replicating [Zain Shah's PenGPT infinite-canvas demo](https://x.com/zan2434/status/2127169806348775781):

- Writing back and forth naturally on a shared canvas
- Drawing a tic-tac-toe board that the AI recognizes and plays right inside the grid
- Switching to pictionary and taking turns drawing & guessing
- Doodling a scene (like a house) collaboratively stroke by stroke

---

## 1. Key Design Decisions to Align On

Tick the options you want in Ladder and save (`⌘S`), or add comments inline — my recommendation is listed first for each:

### Decision A: How `SketchView` & `CanvasView` Become `shown` in Agent Mode
Currently, [agent_shown(e)](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/session.jl#L1050-L1055) only resolves whole-file/folder views (`DesignView`, `PDFEditorView`, `VideoView`, `ImageView`). Markdown pages return `FS.File{:md}`, so neither `SketchView` nor `CanvasView` is ever exposed as `shown`, and [page_context(e)](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/pane.jl#L668-L672) skips `Offer.status` for Markdown buffers.

- [x] **Fullscreen block first, then focused/active inline block** *(Recommended)* — `agent_shown(e)` checks `full_block(e)` first; if no block fills the window, it checks the focused or most recently interacted `SketchView` / `CanvasView` on the current Markdown page (or the block under the caret). When a drawing block is active, `<ladder>` includes its `Offer.status` alongside the page path, and `<ladder-guide>` injects its tools automatically on first use.
- [ ] **Fullscreen (`full_block`) only** — A `sketch` or `canvas` only becomes `shown` when expanded via its fullscreen button. Simplest mentally, but forces an extra click for small inline sketches.
- [ ] **Also support standalone `.canvas` / `.sketch` files** — In addition to Markdown blocks, allow dedicated `.canvas` / `.sketch` files (like `.art` / `.cut`) that open straight into a full-page `CanvasView` / `SketchView` without Markdown fences.

### Decision B: Fullscreen Block Layout in Agent Mode
Right now, [takeoff_over(e)](file:///Users/jake/Desktop/JuliaLang/Ladder/window/showed_before.jl#L219-L223) renders `full_block(e)` in `window_over(e)`, which covers the **entire window** — hiding the Agent Pane on the left.

- [x] **Fill the Page Card beside the Agent Pane** *(Recommended)* — When `agent_shows(e)` is true, an expanded `full_block(e)` renders inside `PageCard` (just like `DesignView`, `ImageView`, `VideoView`, and `PDFEditorView`), keeping the Agent Pane visible on the left while giving the drawing/canvas the entire right card. Outside agent mode, `full_block(e)` keeps filling the whole window as today.
- [ ] **Keep covering the whole window** — Expanding a block hides the Agent Pane; you only collaborate inline on the page card.

### Decision C: PenGPT Handwriting & Sketch Generation
Sam Greydanus's [PenGPT](https://github.com/greydanus/pengpt) has two tiny transformer models distributed as plain `.npy` weights:
- **Handwriting model:** ~6M params (~6 MB) — generates natural print/cursive strokes in ~1,200 writer styles (and can match a writer's style from a sample).
- **Drawing model:** ~54M params (~50 MB) — generates text-conditioned line sketches stroke by stroke.

How should we integrate handwriting / stroke generation?

- [ ] **Phase 1: Pure drawing protocol first (no ML model built in)** — Expose crisp stroke/shape/card/camera/preview/animation tools (`pen!`, `strokes!`, `line!`, `box!`, `oval!`, `text!`, `snapshot`, etc.). The agent can draw directly with coordinates or run `pengpt` externally via shell and pass its stroke polylines into `strokes!`.
- [x] **Native Pure-Julia PenGPT engine** *(Recommended if we want the true magic demo out of the box)* — Implement a small, zero-Python pure-Julia forward pass for PenGPT's `.npy` weights (BLAS/Accelerate makes a 6M transformer run in milliseconds per word), lazily downloading weights on first use to `~/Library/Caches/Ladder/models/pengpt/`. Exposes `handwrite!(shown, text, x, y; writer="sam", height=28, colour=:blue, animate=true)` (and optionally `doodle!(shown, prompt, x, y; size=180)`).
- [ ] **Thin Python subprocess adapter for `greydanus/pengpt`** — Shell out to a local `pengpt` install (`python inference/pen.py ...`), parse its SVG polylines, and draw them onto the canvas. Faster to prototype, but depends on a Python/NumPy environment.
- [ ] **Lightweight built-in vector/Hershey stroke font** — Zero weights or downloads; converts text into natural-looking slightly jittered single-stroke polylines for `handwrite!`. Doesn't match PenGPT's realism, but works offline with zero setup.

### Decision D: Live Stroke-by-Stroke Animation ("Watching the AI Draw")
A huge part of why Zain's demo feels magical is watching the AI's pen move smoothly across the canvas instead of shapes popping in instantaneously.

- [x] **Animated pen playback by default (with `animate=true/false`)** *(Recommended)* — `pen!`, `strokes!`, and `handwrite!` animate a live ink cursor progressively revealing strokes across frames via `block_tick!` (e.g. ~350–500 canvas units/sec, ~0.5–1.5s for a word or doodle), then commit the final strokes to the Markdown block in a **single undoable step** (`⌘Z` removes the agent's whole turn cleanly). Passing `animate=false` (or calling inside `batch!`) commits immediately for tests and bulk diagrams.
- [ ] **Instant commit only** — Strokes appear immediately in one frame; simpler and zero animation state.

### Decision E: Conversational Turn-Taking ("Immediately Recognizes and Plays")
In the demo, you draw a tic-tac-toe board (or a move, or a pictionary doodle) and the AI responds immediately — or you speak aloud ("let's play pictionary").

- [x] **Manual chat + Optional "Live / Auto-turn" toggle on the canvas toolbar** *(Recommended)* — By default, normal Agent Mode chat works as usual (you draw, then type or press send). Turning on a quiet **Live** toggle on the canvas/sketch toolbar watches for user strokes: ~1.8s after you lift the pen (idle debounce, cancelled if you start another stroke), Ladder automatically sends a compact turn to the active Agent Pane session (`"User drew 3 new strokes in region (x1,y1)–(x2,y2)"` + fresh snapshot) so back-and-forth tic-tac-toe, handwriting, and collaborative doodling happen hands-free!
- [ ] **Manual chat turns only** — Keep Agent Mode strictly user-prompted; no auto-trigger after drawing.
- [ ] **Add push-to-talk voice input in the same milestone** — Hold a hotkey (or click a mic button on the canvas bar) to speak aloud into the Agent Pane using macOS Speech / existing audio infrastructure, so you can say *"let's switch to pictionary"* while drawing.

### Decision F: Visual Grounding & Coordinate Precision (`snapshot`)
For tic-tac-toe and collaborative doodling, the agent needs both **pixels** (to visually recognize rough hand-drawn shapes) and **exact canvas coordinates** (to place an `O` squarely inside the center cell or attach a chimney to the right spot on a roof).

- [x] **Dedicated `snapshot(shown; region=nothing, grid=true, max_side=1200)` tool + `look()`** *(Recommended)* — Renders the sketch or current canvas viewport (or an explicit `[x1, y1, x2, y2]` region) directly to a clean cropped PNG via Skia — **without** window chrome or sidebar — with an optional subtle labeled coordinate grid (`grid=true` by default) so a vision model can read off exact `(x, y)` coordinates directly from the image! `look()` remains available for full-window context.
- [ ] **Rely on `look()` + structured geometry only** — No dedicated canvas snapshot renderer; agent uses `look()` (whole window screenshot) plus `shapes(shown)` / `strokes(shown)` coordinate lists.

### Decision G: Infinite Canvas (`CanvasView`) Shape & Stroke Capabilities
Right now:
- `SketchView` supports `:pen`, `:line`, `:arrow`, `:box`, `:oval`, `:text` (fixed 720px width, grows vertically).
- `CanvasView` is a true infinite 2D pan/zoom canvas, supporting cards (`:note`, `:text`, `:picture`, `:page`, `:link`), `:join` curves, and `:pen` strokes — **with no `width` control on `pen` in the UI toolbar** (though `Sketches.Shape` already stores `width`, so `pen red width 4 ...` already round-trips in `canvas.jl`!).

- [x] **Keep `canvas` format clean (`pen` strokes + cards + joins) + full `pen` colour/width support** *(Recommended)* — `CanvasView` already parses and renders `pen <colour> width <w> x,y ...` via `Sketches.Shape`. That's already everything needed for infinite-canvas handwriting, tic-tac-toe, pictionary, and doodling, while `SketchView` covers structured diagrams (`line`, `arrow`, `box`, `oval`, `text`, `pen`).
- [ ] **Also add geometric shapes (`line`, `arrow`, `box`, `oval`) to `CanvasView`** — Unify `Sketch`'s shapes into `Canvas` so an infinite canvas can hold boxes/arrows/ovals too.

---

## 2. Architecture

### How It Fits Ladder's Existing Protocol

Ladder already has a clean, uniform agent protocol in [agent/for_agents.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/for_agents.jl) used by CAD ([cad/agent.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/cad/agent.jl)), PDF ([pdf/agent.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/pdf/agent.jl)), Video ([video/agent.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/video/agent.jl)), and Image ([image/agent.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/image/agent.jl)).

Every component implements three methods:
- `Offer.about(v)` — concise guide explaining coordinate system, persistence, and best practices
- `Offer.status(v)` — live snapshot injected into `<ladder>` on every user message
- `Offer.tools(v)` — `Vector{Tool}` exposed directly in the agent's sandboxed Julia REPL (`shown` is bound to `v`)

```mermaid
flowchart LR
  User["User Drawing / Chat / Live Toggle"] --> View["SketchView / CanvasView (in PageCard)"]
  View --> Buf["Markdown Buffer (```sketch / ```canvas + ⌘Z Undo)"]
  Agent["Agent Session (MCP julia tool)"] --> Repl["agent/repl.jl (shown = SketchView | CanvasView)"]
  Repl --> Proto["blocks/drawing_agent.jl (Offer.about / status / tools)"]
  Proto --> Anim["Live Stroke Animator (block_tick! progressive playback)"]
  Proto --> Pen["PenGPT Engine (optional pure-Julia .npy inference)"]
  Proto --> Snap["Offscreen Skia Snapshot (clean crop + optional coord grid)"]
  Anim --> View
  Pen --> Anim
  View --> Snap
  Snap --> Agent
```

### Key Codebase Touchpoints

1. **`agent_shown(e)` in [agent/session.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/session.jl#L1050-L1055):**
   - Today: only resolves `page_object(e)` → `page_view(e, o)`.
   - Change: check `active_block(e)` (1. `full_block(e)` if set; 2. currently focused block view; 3. block containing the caret or last interacted `SketchView`/`CanvasView` on the page) when it implements `Offer.tools`, before falling back to `page_view(e, o)`.
   - Bonus: when switching between a `SketchView` and `CanvasView` (or from Markdown text into a drawing block), `guide_once!` automatically injects `<ladder-guide>` for the newly active view type!
2. **`page_context(e)` in [agent/pane.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/pane.jl#L656-L692):**
   - Today: only calls `Offer.status(agent_shown(e))` when `!(b.view in (:markdown, :code))`.
   - Change: if `b.view == :markdown` and `shown = agent_shown(e)` has a non-empty `Offer.status(shown)`, include it in `<ladder>` (e.g., `"Active canvas (block #1, 4 cards, 12 strokes, viewport [x1,y1]–[x2,y2])"`).
   - Also track stroke-change delta since the last turn (`since_last_turn`) so `<ladder>` can explicitly tell the agent *"3 new strokes added by user since your last turn, bounds (120, 80)–(340, 290)"*!
3. **Fullscreen block in Agent Mode ([agent/window.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/window.jl#L375-L384) & [window/showed_before.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/window/showed_before.jl#L219-L223)):**
   - When `agent_shows(e)` and `full_block(e) !== nothing`: render `full_block(e)` inside `PageCard` (replacing `node!(Page, e, :page)`) instead of `takeoff_over(e)` covering the whole window.
   - This keeps the Agent Pane live and interactive beside an expanded `CanvasView` or `SketchView` — matching how `DesignView`, `ImageView`, `PDFEditorView`, and `VideoView` work in Agent Mode.
4. **Single-commit undo & live redraw:**
   - All mutations run on the main thread via `Offer.on_main`.
   - Every mutating tool updates `v.data` and commits via `commit!(v)` (`write_block!`), automatically syncing the Markdown buffer and pushing one clean undo step onto `e.buf`'s `⌘Z` stack.
   - `batch!(shown) do ... end` suppresses intermediate `commit!` calls and writes once at the end so multi-stroke drawings (like a whole handwritten sentence or a house) undo with a single `⌘Z`.

---

## 3. Proposed Agent Mode Tool Surface

### A. Shared Drawing & Perception Tools (both `SketchView` and `CanvasView`)

| Function | Signature | What It Does |
|---|---|---|
| `info` | `info(shown)` | Returns canvas kind, coordinate bounds/viewport, colour palette (`:ink`, `:red`, `:blue`, `:green`, `:orange`), counts, selection, and recent user stroke bounds. |
| `snapshot` | `snapshot(shown; region=nothing, grid=true, grid_step=0, max_side=1200)` | Renders a clean offscreen Skia PNG of the drawing (or `region=(x1,y1,x2,y2)`), optionally overlaid with a faint labeled `(x, y)` coordinate grid so the agent can visually recognize hand-drawn content and read exact coordinates. Returns PNG file path + `Dict` of mapped bounds. |
| `pen!` | `pen!(shown, points; colour="ink", width=2.0, simplify=true, animate=true)` | Draws a single freehand stroke through `points` (vector of `(x, y)` or `[x, y]`). Returns shape/stroke index & bounds. |
| `strokes!` | `strokes!(shown, stroke_list; colour="ink", width=2.0, animate=true)` | Draws multiple polylines in one undoable batch (and optional sequential pen animation) — ideal for letters, tic-tac-toe `X`/`O`, or multi-stroke doodles. |
| `batch!` | `batch!(f, shown)` | Groups any sequence of drawing mutations into a single buffer commit & `⌘Z` undo step. |
| `undo!` / `redo!` | `undo!(shown)` / `redo!(shown)` | Steps the underlying document undo/redo stack. |
| `clear!` | `clear!(shown)` | Clears all items from the drawing (single undoable step). |

### B. `SketchView`-Specific Tools (`blocks/sketch_agent.jl`)

Coordinate space: `x ∈ [0, 720]`, `y ≥ 0` (grows vertically automatically).

| Function | Signature | What It Does |
|---|---|---|
| `shapes` | `shapes(shown; since=0)` | Lists shapes as plain Dicts (`index`, `kind`, `colour`, `width`, `radius`, `size`, `bounds`, `points`/`text`). `since` filters to shapes added after index `since`. |
| `line!` | `line!(shown, x1, y1, x2, y2; colour="ink", width=2.0)` | Adds a straight line segment. |
| `arrow!` | `arrow!(shown, x1, y1, x2, y2; colour="ink", width=2.0)` | Adds a directed arrow from `(x1, y1)` to `(x2, y2)`. |
| `box!` | `box!(shown, x1, y1, x2, y2; colour="ink", width=2.0, radius=3.0)` | Adds a rectangle (with optional corner radius). |
| `oval!` | `oval!(shown, x1, y1, x2, y2; colour="ink", width=2.0)` | Adds an ellipse inscribed in `(x1, y1)–(x2, y2)`. |
| `text!` | `text!(shown, words, x, y; colour="ink", size=16.0)` | Adds typed text at baseline `(x, y)`. |
| `move!` | `move!(shown, index, dx, dy)` | Translates shape `index` by `(dx, dy)`. |
| `style!` | `style!(shown, index; colour=nothing, width=nothing, radius=nothing, size=nothing, text=nothing)` | Updates properties of shape `index`. |
| `delete!` | `delete!(shown, index)` | Deletes shape `index` (or a list of indices). |

### C. `CanvasView`-Specific Tools (`blocks/canvas_agent.jl`)

Coordinate space: **unbounded infinite 2D plane** (`x, y ∈ ℝ`), with live camera (`pan`, `zoom`).

| Function | Signature | What It Does |
|---|---|---|
| `strokes` | `strokes(shown; region=nothing, since=0)` | Lists hand-drawn pen strokes with `index`, `colour`, `width`, `bounds`, `point_count`, and sampled/full points. |
| `cards` | `cards(shown; region=nothing)` | Lists cards (`index`, `kind`, `colour`, `at`, `size`, `bounds`, `content`) and `joins`. |
| `viewport` | `viewport(shown)` | Returns the exact world-coordinate rectangle `[x1, y1, x2, y2]` currently visible to the user (plus `pan` and `zoom`), so the agent always draws where the user is actually looking! |
| `pan_to!` | `pan_to!(shown, x, y; zoom=nothing)` | Smoothly centers the canvas camera on `(x, y)` (and optionally sets zoom). |
| `fit!` | `fit!(shown; region=nothing)` | Fits the whole canvas (or a specific `[x1, y1, x2, y2]` region) into view. |
| `add_note!` | `add_note!(shown, text, x, y; colour="ink", width=220.0)` | Places a sticky note card. |
| `add_text!` | `add_text!(shown, text, x, y; colour="ink", size=20.0, width=0.0)` | Places frameless text directly on the infinite canvas. |
| `add_picture!` | `add_picture!(shown, path, x, y; width=240.0)` | Places an image card on the canvas. |
| `join!` / `unjoin!` | `join!(shown, from_idx, to_idx)` | Connects/disconnects two cards with a mind-map curve. |
| `move_card!` / `move_stroke!` | `move_card!(shown, idx, dx, dy)` | Moves a card or stroke by `(dx, dy)`. |
| `delete_stroke!` / `delete_card!` | `delete_stroke!(shown, idx)` | Deletes a stroke (or list of indices) or card (plus its joins). |

### D. Optional PenGPT Tools (if Decision C includes PenGPT)

| Function | Signature | What It Does |
|---|---|---|
| `handwrite!` | `handwrite!(shown, text, x, y; writer="sam", height=28.0, colour="blue", width=2.0, max_width=nothing, animate=true)` | Generates natural stroke-by-stroke handwriting via PenGPT, scales/places it starting at `(x, y)` (wrapping lines if `max_width` is set), animates the pen live, and commits as `pen` strokes. Returns bounding box `[x1, y1, x2, y2]`. |
| `doodle!` | `doodle!(shown, prompt, x, y; size=180.0, colour="blue", width=2.0, animate=true)` | Generates a multi-stroke sketch from `prompt` via PenGPT's drawing model, fits it into a `size × size` box centered at `(x, y)`, and draws it stroke by stroke. |
| `writers` | `writers(shown; filter="")` | Lists available PenGPT handwriting style names / IDs. |

---

## 4. How the 4 Scenes from Zain's Demo Work in Ladder

Once wired up, here is how each moment in Zain Shah's demo plays out naturally inside Ladder:

1. **Writing back and forth:**
   - Open a Markdown page with a ` ```canvas ` block, enter **Agent Mode**, expand the canvas into `PageCard`, and toggle **Live** (or chat normally).
   - You handwrite `"Hey! What should we draw?"` on the canvas with trackpad/tablet/mouse.
   - Ladder detects pen-up + 1.8s pause → sends turn to agent with `<ladder>` status (`5 new strokes in [80, 120]–[410, 165]`) and `snapshot(shown; grid=true)`.
   - Agent reads your handwriting visually, picks a spot directly underneath `(80, 210)`, and calls `handwrite!(shown, "Let's play tic-tac-toe or doodle!", 80, 210; colour="blue")`.
   - You watch the blue ink write itself across the canvas stroke by stroke!

2. **Tic-tac-toe:**
   - You sketch a 3×3 grid and an `X` in the top-left square.
   - Agent calls `snapshot(shown; grid=true)` (cropped tightly around the active viewport/new strokes), sees the 3×3 grid lines and exact coordinates of the center cell `(240, 240)`, and draws a natural hand-drawn `O` with `pen!` (or `strokes!`) in blue ink right inside that cell.
   - Back and forth until someone wins — and the agent can strike a line through the winning row!

3. **Pictionary:**
   - You say (in chat or via voice) *"Let's play pictionary — you draw first, don't tell me what it is!"*
   - Agent pans to a fresh spot on the infinite canvas (`pan_to!`) and draws stroke-by-stroke using `doodle!` (or `strokes!`) while hiding the answer in chat; when you guess right (handwritten or typed), it celebrates with `handwrite!`.
   - Switch turns: you start doodling, Live mode sends incremental snapshots after pauses, and the agent guesses live!

4. **Doodling a house together:**
   - You sketch the walls and roof.
   - Agent inspects `snapshot(shown; grid=true)`, sees where the roof slope and left wall are, and adds a smoking chimney, windows, a door, and a little tree beside the house — aligned accurately to your existing strokes using the coordinate grid.

---

## 5. Technical Notes & Edge Cases to Watch

- **Markdown buffer size with many strokes:** PenGPT handwriting strokes can have dense points. We should always run `Sketches.simplify(pts, slack)` (scaled to font height / zoom) before committing so the Markdown ` ```canvas ` block stays compact, fast to parse, and clean in `⌘E` view.
- **Coordinate grid overlay (`snapshot`):** Rendering a subtle, semi-transparent grid with axis numbers directly onto the offscreen Skia snapshot (never on the user's visible canvas!) dramatically improves VLM spatial accuracy for tic-tac-toe and collaborative drawing — much better than guessing pixel-to-world ratios from a whole-window `look()`.
- **Live stroke animation & concurrent edits:** During animated playback, keep animated strokes in a transient `animating` field on `SketchView`/`CanvasView` (drawn on top of `v.data` in `draw`). If the user starts drawing mid-animation, immediately finish & commit the animated strokes so nothing is ever lost or interleaved weirdly.
- **Live / Auto-turn guardrails:**
  - Never auto-trigger while the agent is already mid-turn (`s.busy`).
  - Only auto-trigger for **user** strokes (not strokes committed by the agent!).
  - Show a subtle quiet status pill on the canvas toolbar (`Live · watching` / `Sending in 1.5s…` / `Thinking…`) with one-click pause so it never feels runaway.
- **PenGPT in Pure Julia vs Python (if chosen):**
  - Before locking in pure Julia, we should inspect `greydanus/pengpt`'s exact weight format & BPE/grid-walk tokenizer (it's a small repo, ~few hundred lines of NumPy). If the handwriting model is indeed standard GPT + NumPy `.npy` + tiny tokenizer, porting the forward pass to pure Julia is ~150–250 lines and gives instant zero-dependency startup inside `Ladder.app`. The 54M drawing model also needs SigLIP 2 text embeddings, which is heavier — so we could do **pure-Julia PenGPT for handwriting** and either optional local helper or direct agent-planned strokes for doodling!

---

## 6. Suggested Phased Rollout

1. **Phase 1 — Core Agent Mode Protocol & Layout**
   - Expose `SketchView` & `CanvasView` via `agent_shown(e)` and `<ladder>` status.
   - Render `full_block(e)` inside `PageCard` when in Agent Mode.
   - Implement `blocks/drawing_agent.jl` (`Offer.about`, `Offer.status`, `Offer.tools`) with full inspect/draw/card/camera/`batch!`/`undo!` tools.
   - Implement offscreen Skia `snapshot(shown; region, grid, max_side)` renderer.
   - Headless test suite covering `SketchView`, `CanvasView`, `Repl` execution, undo parity, and snapshot output.
2. **Phase 2 — Live Stroke Animation & Turn-Taking**
   - Progressive pen animation in `block_tick!` with single-step undo commit.
   - Optional toolbar **Live** toggle with idle debounce after user strokes + stroke-delta tracking in `<ladder>`.
3. **Phase 3 — PenGPT Handwriting (& Optional Sketch Model)**
   - Implement `handwrite!` (and `writers` / optional `doodle!`) using the approach selected in Decision C.
   - Add a demo page (or section in `pages/`) ready to run the tic-tac-toe / pictionary / collaborative doodle workflow.

---

*Edit/tick your preferences above in Ladder, save (`⌘S`), and tell me when you're ready to lock in the plan and start building!*
