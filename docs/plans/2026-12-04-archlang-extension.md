# ArchLang Extension Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (or superpowers:subagent-driven-development) to implement this plan task-by-task.

**Goal:** Build the standalone `ArchLang.lad` Ladder extension (at `/Users/jake/Desktop/JuliaLang/ArchLang.lad`, symlinked at `~/.kip/repos/jkroso/ArchLang.lad`) plus the minimal general file-viewer and syntax extension hooks in Ladder core so `.arch` files and ` ```archlang ` / ` ```arch ` Markdown blocks render interactive 2D floor plans, lazy 3D GLB models, split code editing, live drag-to-resize source rewrites, lint diagnostics, exports, and Ladder sheet/sum/table integration.

**Architecture:**
1. Add five small, extension-agnostic hooks to Ladder core (`has_file_view`, `file_view_label`, `file_preview`, `leave_file_view!` / `reload_file_view!`, `register_language!`) and add `ArchLang.lad` to `KNOWN_EXTENSIONS`.
2. Build `ArchLang.lad` around a **lazily-spawned** persistent Node/Bun JSON-lines worker (`worker/worker.mjs`) wrapping `@chanmeng666/archlang` and `@chanmeng666/archlang-3d` with off-UI-thread coalesced compiles and SHA-256 caching.
3. Render both `.arch` files (`FS.File{:arch}`) and ` ```archlang ` / ` ```arch ` blocks through a shared `ArchView` widget combining zoom-aware SVG rasterization, a Skia hit-test/selection/drag-handle overlay, surgical unit-preserving `.arch` source rewrites, native `STLViewer` 3D GLB, Split code editor, and Ladder `block_names` / `block_tables!` / `block_html` / `add_command!` integration.

**Tech Stack:** Julia (Kip `@use`, `UI.jl`, `Skia`, `MiniFB`, `URI.jl/FS`, `JSON`), Node/Bun ESM worker (`@chanmeng666/archlang`, `@chanmeng666/archlang-3d`). Follow `@julia` skill conventions (2-space indent, no `_` prefixes on functions, concise one-liners, always `--project=.` when running Julia).

---

### Task 1: General File-Viewer & Syntax Hooks in Ladder Core

**Files:**
- Modify: `host.jl` (declare & export `has_file_view`, `file_view_label`, `file_preview`, `leave_file_view!`, `reload_file_view!`)
- Modify: `code/highlight.jl` (add `register_language!(names, lang::Language)`)
- Modify: `main.jl` (import & export `Language`, `register_language!` from `./code/highlight`)
- Modify: `files/file_view.jl` (consult `has_file_view` in `look(path)` and `file_views(b)`, and `file_preview` in `peek`)
- Modify: `code/levels_view.jl` (consult `file_view_label` in `levels(d::Document)`)
- Modify: `blocks/json_view.jl` (call `leave_file_view!` / `reload_file_view!` in `file_level!`)
- Modify: `window/startup_page.jl` (add `ArchLang.lad` to `KNOWN_EXTENSIONS`)
- Modify: `test/extensions_dir_test.jl` (update expected `KNOWN_EXTENSIONS` list)
- Create: `test/file_view_hooks_test.jl`

**Step 1: Write the failing test** (`test/file_view_hooks_test.jl`)

Create `test/file_view_hooks_test.jl` verifying:
- `K.has_file_view(FS.File("/tmp/demo.demoext")) == false` by default
- Adding `K.has_file_view(::FS.File{:demoext}) = true`, `K.file_view_label(::FS.File{:demoext}) = "the demo view"`, `K.file_preview(l, ::FS.File{:demoext}, note) = (note("demo preview"); K.label("ok", 12px))` makes:
  - `K.look(tmpfile)` open with `view == :file`
  - `K.file_views(Buffer(path=tmpfile, view=:file))` return `K.FILE_VIEWS` (all 4 levels)
  - `K.levels(doc)` use `"the demo view"` for the top level
  - `K.file_level!(e, :text)` / `K.file_level!(e, :file)` invoke `leave_file_view!` and `reload_file_view!`
- `K.register_language!(("demoext", "demolang"), K.Language("room wall", "true", comment="#"))` highlights keywords/comments via `K.tokens("demoext", "room a # hi")` and invalidates `STATEFUL`.
- `"ArchLang.lad"` is in `[c.name for c in K.KNOWN_EXTENSIONS]`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/file_view_hooks_test.jl`
Expected: FAIL (`UndefVarError: has_file_view not defined`).

**Step 3: Implement the minimal hooks in Ladder core**

1. In `host.jl`:
   Export and define defaults:
   ```julia
   "True when an extension provides a `:file` page view for `o` on top of its text/bytes levels"
   has_file_view(::Any) = false

   "Tooltip for the `:file` level on the Ladder of Abstraction slider for `o`, or empty for the default"
   file_view_label(::Any) = ""

   "Breadcrumb preview node for `o`, or nothing to fall back to built-in previews"
   file_preview(l, o, note) = nothing

   "Called before stepping down from `:file` to `:text`/`:hex`/`:bits` so an extension can save edits"
   leave_file_view!(e, o) = nothing

   "Called after returning to `:file` from `:text` so an extension can reload edits"
   reload_file_view!(e, o) = nothing
   ```
2. In `code/highlight.jl`:
   ```julia
   "Register syntax highlighting for one or more language/extension names."
   register_language!(names, language::Language) = begin
     for raw in names
       name = lowercase(String(raw))
       LANGUAGES[name] = language
       delete!(STATEFUL, name)
     end
     language
   end
   ```
   And import/export `Language, register_language!` in `main.jl`.
3. In `files/file_view.jl`:
   Add a small helper `file_object(path) = isfile(path) ? (try FS.File(path) catch; nothing end) : nothing` (guarding `Base.invokelatest`):
   - In `peek`: before built-in checks (or after `mac`), check `o = file_object(path); o !== nothing && (pv = Base.invokelatest(file_preview, l, o, note); pv !== nothing && return pv)`.
   - In `look(path; tree=true)`: add `elseif tree && (o = file_object(path); o !== nothing && Base.invokelatest(has_file_view, o))` returning `Buffer(path=path, view=:file)`.
   - In `file_views(b::Buffer)`: include `(o = file_object(b.path); o !== nothing && Base.invokelatest(has_file_view, o))` among the conditions returning `FILE_VIEWS`.
4. In `code/levels_view.jl`:
   In `levels(d::Document)`, check `o = isfile(b.path) ? (try FS.File(b.path) catch; nothing end) : nothing; custom = o === nothing ? "" : Base.invokelatest(file_view_label, o)` and use `custom` when non-empty.
5. In `blocks/json_view.jl`:
   In `file_level!(e, view::Symbol)`:
   - When `b.view == :file && view != :file`, call `o = isfile(b.path) ? (try FS.File(b.path) catch; nothing end) : nothing; o === nothing || Base.invokelatest(leave_file_view!, e, o)`.
   - When `view == :file`, call `o = isfile(b.path) ? (try FS.File(b.path) catch; nothing end) : nothing; o === nothing || Base.invokelatest(reload_file_view!, e, o)`.
6. In `window/startup_page.jl`:
   Add `ExtensionChoice("ArchLang.lad", "github.com/jkroso/ArchLang.lad", "floor plans as code")` to `KNOWN_EXTENSIONS`, and update `test/extensions_dir_test.jl`.

**Step 4: Run tests to verify they pass**

Run:
- `julia -O0 --project=. test/file_view_hooks_test.jl`
- `julia -O0 --project=. test/extensions_dir_test.jl`
Expected: PASS.

**Step 5: Commit Ladder core hooks**

```bash
git add host.jl code/highlight.jl main.jl files/file_view.jl code/levels_view.jl blocks/json_view.jl window/startup_page.jl test/file_view_hooks_test.jl test/extensions_dir_test.jl
git commit -m "feat: add general FS.File view and syntax extension hooks"
```

---

### Task 2: Initialize `ArchLang.lad` Repo, Kip Symlink & Inspect Official ArchLang API

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/ArchLang.lad/.gitignore`
- Create: `/Users/jake/Desktop/JuliaLang/ArchLang.lad/worker/package.json`
- Symlink: `~/.kip/repos/jkroso/ArchLang.lad -> /Users/jake/Desktop/JuliaLang/ArchLang.lad`

**Step 1: Initialize git repo & symlink**

Create `/Users/jake/Desktop/JuliaLang/ArchLang.lad`, run `git init`, add `.gitignore` (ignoring `worker/node_modules/`, `*.tmp`, `.DS_Store`), and symlink into `~/.kip/repos/jkroso/ArchLang.lad`.

**Step 2: Install `@chanmeng666/archlang` and `@chanmeng666/archlang-3d` in `worker/` & inspect real exports**

Create `worker/package.json` with `"type": "module"` and install `@chanmeng666/archlang` (and `@chanmeng666/archlang-3d` if published as a separate npm package; inspect actual exports, AST structure, `compile`/`lint`/`describe`/`finish`/3D GLB/DXF/PDF/PNG APIs directly from `node_modules` with a quick `node -e` inspection!).

**Step 3: Commit scaffold**

Commit `.gitignore` and `worker/package.json` + `worker/package-lock.json` inside `ArchLang.lad`.

---

### Task 3: Lazy Persistent Node/Bun Worker (`worker/worker.mjs`, `model.jl`, `engine.jl`)

**Files:**
- Create: `ArchLang.lad/worker/worker.mjs`
- Create: `ArchLang.lad/model.jl`
- Create: `ArchLang.lad/engine.jl`
- Create: `ArchLang.lad/test/worker_test.jl`

**Step 1: Write the failing test (`ArchLang.lad/test/worker_test.jl`)**

Test:
- Loading `engine.jl` spawns **zero** child processes (`ArchEngine.running() == false`).
- `compile_sync(sample_arch)` lazily starts the worker (`ArchEngine.running() == true`), returns a `PlanResult` with:
  - Non-empty SVG string (`occursin("<svg", res.svg)`) and valid `viewBox::NTuple{4,Float64}`
  - Non-empty `rooms::Vector{RoomInfo}` with names, areas (`m²`), bounding boxes (mm), and source line numbers
  - `walls`, `openings`, `lint::Vector{LintIssue}`, `total_area > 0`
- Invalid `.arch` source returns structured error/lint diagnostics without crashing the worker, and subsequent valid compile succeeds on the same warm process.
- `compile_glb_sync(sample_arch)` returns `Vector{UInt8}` starting with `b"glTF"`.
- `export_file_sync(sample_arch, outpath, :svg | :dxf | :pdf | :glb)` writes non-empty files.
- `finish_sync(sample_arch)` returns completed `.arch` source.
- Async `request_compile!` coalesces rapid updates and caches repeated identical source.
- `stop_worker!()` cleanly terminates the child (`ArchEngine.running() == false`).

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/ArchLang.lad/test/worker_test.jl`
Expected: FAIL.

**Step 3: Implement `worker/worker.mjs`, `model.jl`, and `engine.jl`**

- `worker/worker.mjs`:
  - Reads JSON lines from `process.stdin`, writes `{id, ok, data | error}` lines to `process.stdout` (never printing stray logs to stdout!).
  - Supports ops: `ping`, `compile`, `compile_glb`, `export`, `finish`.
  - Uses actual `@chanmeng666/archlang` API discovered in Task 2 to extract:
    - SVG output + parsed `viewBox` + plan-to-SVG coordinate mapping
    - Rooms (id, name, label, x, y, width, depth, area_m2, doors, windows, line, col, dim_spans)
    - Walls, doors, windows, furniture with geometry & source line spans
    - Lint diagnostics (`severity`, `code`, `message`, `line`, `col`, `hint`)
    - Summary (`total_area`, `room_count`, `door_count`, `window_count`, `adjacency`)
- `model.jl`: Clean `@def struct` definitions (`PlanElement`, `RoomInfo`, `WallInfo`, `OpeningInfo`, `LintIssue`, `PlanResult`).
- `engine.jl`:
  - Lazy singleton worker (starts only on first request, auto-detects `node`/`bun`, checks `worker/node_modules`, restarts up to 2 times on unexpected exit).
  - Background async dispatch queue with per-key request coalescing (so dragging a room handle never queues 60 stale compiles).
  - Bounded SHA-256 LRU cache for `PlanResult` and `.glb` bytes.
  - `install_deps_async!(on_done)` helper for one-click `npm install` when `node_modules` is absent.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/ArchLang.lad/test/worker_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `worker/worker.mjs`, `model.jl`, `engine.jl`, `test/worker_test.jl` in `ArchLang.lad`.

---

### Task 4: Surgical Source Rewriting & Syntax Highlighting (`source_edit.jl`, `syntax.jl`)

**Files:**
- Create: `ArchLang.lad/source_edit.jl`
- Create: `ArchLang.lad/syntax.jl`
- Create: `ArchLang.lad/test/source_edit_test.jl`

**Step 1: Write the failing test (`ArchLang.lad/test/source_edit_test.jl`)**

Test pure functions against real ArchLang syntax (confirmed in Task 2):
- Parsing dimension literals (`4.2m`, `360cm`, `4200mm`, `4m`) into mm and formatting back preserving original unit & precision (`format_dim(4500.0, "m") == "4.5m"`, `format_dim(3500.0, "cm") == "350cm"`, `format_dim(3550.0, "mm") == "3550mm"`).
- Grid snapping (`snap_mm(3534.0; fine=false) == 3500.0`, `snap_mm(3534.0; fine=true) == 3530.0`, minimum room size clamp `>= 600mm`).
- Locating a room's width/depth dimension token on its source line (with comments and unrelated tokens intact).
- `rewrite_room_dimension(source, room_info, axis::Symbol, new_mm::Float64)` returns updated source changing ONLY the target dimension literal while keeping comments, indentation, trailing text, and units untouched.
- `starter_plan()` returns valid `.arch` source that compiles cleanly with zero errors.
- `slugify_room("Living Room (Main)") == "living_room_main"`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/ArchLang.lad/test/source_edit_test.jl`
Expected: FAIL.

**Step 3: Implement `source_edit.jl` and `syntax.jl`**

- `source_edit.jl`: Pure dimension parsing, unit-preserving formatting, snapping, line/token lookup, surgical string replacement, room-name slugifier, and `starter_plan()`.
- `syntax.jl`: `archlang_language(Ladder)` returning a `Ladder.Language` populated with ArchLang's real keywords, element types, units, literals, and comment syntax discovered in Task 2.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/ArchLang.lad/test/source_edit_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `source_edit.jl`, `syntax.jl`, `test/source_edit_test.jl` in `ArchLang.lad`.

---

### Task 5: Interactive 2D Canvas (`canvas.jl`) & Shared `ArchView` (`arch_view.jl`)

**Files:**
- Create: `ArchLang.lad/canvas.jl`
- Create: `ArchLang.lad/arch_view.jl`

**Step 1: Implement `canvas.jl` (`ArchCanvas <: SemanticUI`)**

- Renders the compiled SVG via Ladder's `picture(cached_svg_path, bucketed_side)` (writing SVG to a content-hashed temp file only when hash changes; re-rasterizing cleanly on zoom bucket change).
- Maintains pan `(ox, oy)` and `zoom` with fit-to-canvas calculation, drag-to-pan on empty background, and pinch / ⌘-scroll zoom.
- Coordinate transforms: `plan_to_screen(c, x_mm, y_mm)` and `screen_to_plan(c, sx, sy)` using the SVG `viewBox` and plan bounds returned by `worker.mjs`.
- Skia `draw(c::ArchCanvas, ctx, rect)` draws:
  1. The rasterized SVG image positioned & scaled cleanly (dimmed slightly when stale/errored).
  2. Hover highlight fill + stroke for the room/wall/opening under cursor, plus a crisp floating metric pill (`Name · W × D · Area m²`).
  3. Selection outline + draggable edge handles (small circles on right/bottom/left/top edges for rooms with editable dimensions in `source_edit.jl`).
  4. Active drag rubber-band preview + live snapped dimension badge (`4.2m`).
- Mouse interaction (`onkey` / `onmove` / `onscroll` / `onpinch`):
  - Hit-test handles first → begin edge drag (calling `on_drag_preview(new_source)` live and `on_drag_commit(new_source)` on mouse up).
  - Hit-test rooms/openings/walls → select element & invoke `on_select(element)` (click-to-jump / highlight source line; double-click triggers `on_jump_source(line)`).
  - Drag background → pan.

**Step 2: Implement `arch_view.jl` (`ArchView <: SemanticUI`)**

- Holds state for both `.arch` files (`path != ""`) and Markdown blocks (`block_mode = true`):
  - `mode::Symbol` (`:plan2d`, `:plan3d`, `:split`), `split_sub::Symbol` (`:plan2d` or `:plan3d`), `drawer::Symbol` (`:none`, `:lint`, `:rooms`)
  - `source::String`, `saved_source::String`, `result::Union{Nothing,PlanResult}`, `last_good::Union{Nothing,PlanResult}`, `error_msg::String`, `compiling::Bool`, `result_version::UInt`
  - `canvas::ArchCanvas`, `viewer3d::Union{Nothing,STLViewer}`, `glb_hash::String`, `glb_loading::Bool`
  - `code_editor`: embedded Ladder code editor (`Buffer` / sub-editor with `arch` syntax highlighting and ⌘S save) for Split mode, synced bidirectionally with 150ms compile debounce when typing and live updates when dragging on `canvas`.
- Toolbar row:
  - Mode segmented pills: **2D** | **3D** | **Split**
  - Area & room count summary (`54.2 m² · 5 rooms`)
  - Lint status pill (`✓` green or `N warnings / M errors` amber/red) toggling the **Lint & Rooms** drawer
  - Fit button, **Export…** popup (`SVG`, `DXF`, `PDF`, `PNG`, `GLB`), and fullscreen toggle (in block mode)
  - Missing-deps banner with **"Install ArchLang Compiler"** button when `worker/node_modules` isn't present.
- Drawer (`:lint` / `:rooms`):
  - **Lint tab:** Lists errors & warnings with line number, code, message, and hint; clicking jumps to that line (switches to Split or highlights in `:text`).
  - **Rooms tab:** Lists each room with dimensions, area (`m²`), doors/windows; clicking highlights it on the 2D canvas and jumps to its source line.
- `tick!(v::ArchView, e)`: Polls completed background `compile` / `compile_glb` results, triggers `redraw_in!`, and handles debounced Split-editor recompiles.

**Step 3: Commit**

Commit `canvas.jl` and `arch_view.jl` in `ArchLang.lad`.

---

### Task 6: Wire Ladder Integration (`view.jl`, `main.jl`) & End-to-End Tests

**Files:**
- Create: `ArchLang.lad/view.jl`
- Create: `ArchLang.lad/main.jl`
- Create: `ArchLang.lad/test/integration_test.jl`

**Step 1: Implement `view.jl` and `main.jl`**

Follow Ladder's `.lad` precompile-cache contract (`__init__()` in `view.jl`, `start(Ladder)` in `main.jl`):
- **File type registration (`ArchFile = Union{FS.File{:arch}, FS.File{:ARCH}}`):**
  - `Ladder.has_file_view(::ArchFile) = true`
  - `Ladder.file_view_label(::ArchFile) = "the floor plan for the file"`
  - `Ladder.entry_icon(::ArchFile) = "grid-1x2"` (or custom icon in `icons/`)
  - `Ladder.page_view(e, o::ArchFile)` → returns cached `ArchView` node for `string(o.path)`
  - `Ladder.page_covers(e, ::ArchFile) = true`
  - `Ladder.page_edited(e, o::ArchFile)` → `true` when `ArchView` has unsaved Split/drag edits
  - `Ladder.leave_file_view!(e, o::ArchFile)` → saves unsaved `ArchView` edits before stepping down to `:text`/`:hex`/`:bits`
  - `Ladder.reload_file_view!(e, o::ArchFile)` → reloads file text & recompiles when returning to `:file`
  - `Ladder.file_preview(l, o::ArchFile, note)` → renders cached SVG thumbnail + room/area note for breadcrumbs
- **Markdown block registration (`ArchBlock` for `"archlang"` and `"arch"`):**
  - `Ladder.BLOCKS["archlang"] = ArchBlock`, `Ladder.BLOCKS["arch"] = ArchBlock`
  - `block_name(::Type{ArchBlock}) = "Floor plan"`, `block_icon(::Type{ArchBlock}) = "grid-1x2"`
  - `block_insert(::Type{ArchBlock}) = ("Floor plan (ArchLang)", split(starter_plan(), '\n'), (2, 0))`
  - `block_outline(::Type{ArchBlock}, ...)` → shows plan title or `"Floor plan"`
  - `block_names_whole(::Type{ArchBlock}) = true`
  - `block_names_version(::Type{ArchBlock}, e, n::Int)` → returns `view.result_version`
  - `block_names(::Type{ArchBlock}, e, lines, n::Int)` → emits `("total_area", "$(area)m²")`, `("room_count", "$(count)")`, and per-room `("$(slug)_area", "$(r.area)m²")`, `("$(slug)_width", "$(r.width_m)m")`, `("$(slug)_depth", "$(r.depth_m)m")`
  - `block_tables!(::Type{ArchBlock}, e, i, t, under, out)` → emits `Rooms` table with columns `["Room", "Width", "Depth", "Area", "Doors", "Windows"]`
  - `block_html(::Type{ArchBlock}, e, lang, s, t)` → returns compiled inline SVG wrapped in a clean container
  - `reread!`, `block_tick!`, `before_save!`, `can_fill`, `full!`
- **Syntax, frame ticks, quit hook & palette commands:**
  - `Ladder.register_language!(("arch", "archlang"), archlang_language(Ladder))`
  - `Ladder.EACH_FRAME[:archlang] = archlang_tick!`
  - `Ladder.AT_QUIT[:archlang] = () -> stop_worker!()`
  - `add_command!` for `export_arch!`, `lint_arch!`, `finish_arch!`, `new_floor_plan!`, `install_archlang_compiler!`

**Step 2: Write `ArchLang.lad/test/integration_test.jl`**

End-to-end test loading Ladder + `ArchLang.lad`:
- Verifies `ArchLang.start(Ladder)` succeeds and **does not spawn** the worker at startup (`!ArchEngine.running()`).
- Opens a temporary `.arch` file: verifies `look(path).view == :file`, `file_views(b) == FILE_VIEWS`, `levels(doc)[4] == "the floor plan for the file"`, syntax highlighting tokens for `.arch`, and stepping `:file → :text → :file`.
- Creates a Markdown page with a ` ```archlang ` block + inline sum `` !`total_area` `` + a `sheet` referencing room area:
  - Compiles block, verifies `block_names` populates `total_area` and per-room areas, verifies `block_tables!` populates the `Rooms` table, verifies `block_html` contains `<svg`.
- Tests `export_arch!` writing `.svg` / `.glb` files and cleans up worker on shutdown.

**Step 3: Run full test suite across both repos**

Run:
- `julia -O0 --project=. test/file_view_hooks_test.jl` (in `Ladder`)
- `julia -O0 --project=. test/extensions_dir_test.jl` (in `Ladder`)
- `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/ArchLang.lad/test/worker_test.jl`
- `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/ArchLang.lad/test/source_edit_test.jl`
- `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/ArchLang.lad/test/integration_test.jl`

**Step 4: Final commit in `ArchLang.lad`**

Commit `view.jl`, `main.jl`, `test/integration_test.jl` and verify clean `git status` in both `Ladder` and `ArchLang.lad`.
