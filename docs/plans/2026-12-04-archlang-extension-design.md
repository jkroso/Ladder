# ArchLang Extension Design (`ArchLang.lad` + Ladder File Hooks)

## Overview

Create a standalone Ladder extension (`ArchLang.lad`, located at `/Users/jake/Desktop/JuliaLang/ArchLang.lad` and symlinked at `~/.kip/repos/jkroso/ArchLang.lad`) that brings **ArchLang** (architecture-as-code floor plans) into Ladder as both:

- **Standalone `.arch` files** with full Ladder of Abstraction levels (`bits ↔ hex ↔ text ↔ rendered floor plan`) and breadcrumb previews.
- **Markdown fenced blocks** (` ```archlang ` and ` ```arch `) with inline rendering, fullscreen mode, sidebar outline entries, HTML export, and live integration with Ladder's sheets, inline sums, and tables.

Alongside `ArchLang.lad`, add a small set of general, extension-agnostic hooks to Ladder core so any `.lad` extension can own a text-backed file format cleanly.

## 1. Repository Layout & Ladder Core Hooks

### `ArchLang.lad` Structure

Follows Ladder's `.lad` precompile-cache rules (`main.jl` + `view.jl` with `__init__()`):

```
ArchLang.lad/
├── main.jl           # Entrypoint: exports `start(Ladder)`, loads submodules
├── view.jl           # Registration in `__init__()` / `start(Ladder)` (blocks, file views, commands, syntax, ticks)
├── engine.jl         # Lazy persistent Node/Bun worker lifecycle, JSON-lines RPC, caching, auto-restart
├── model.jl          # Parsed PlanResult types (SVG, GLB bytes, rooms, walls, openings, lint, source spans)
├── source_edit.jl    # Pure `.arch` dimension/span lookup and surgical source rewrites for drag-to-resize
├── canvas.jl         # Interactive 2D plan widget (zoom/pan, SVG render + Skia hit-test/selection/drag overlay)
├── arch_view.jl      # Shared viewer for `.arch` files & ```archlang blocks (2D / 3D / Split / Lint / Rooms)
├── syntax.jl         # ArchLang `Language` syntax highlighting definition
├── worker/
│   ├── package.json  # `@chanmeng666/archlang` + `@chanmeng666/archlang-3d`
│   └── worker.mjs    # Long-lived stdio JSON-lines compiler/linter/describer/exporter
├── icons/            # Custom SVG icon(s) if needed
└── test/             # Unit & integration tests (worker, source rewrites, block/file hooks, UI)
```

### General Hooks Added to Ladder Core

Ladder already dispatches `page_view(e, o::FS.File{:ext})`, `page_covers`, `page_edited`, `entry_icon`, `BLOCKS`, `EACH_FRAME`, and `add_command!`. Four small general hooks complete first-class file extension support for all `.lad` extensions:

1. **`has_file_view(o::FS.File) = false`** (`files/file_view.jl` / `host.jl`): Checked by `look(path)` and `file_views(b)` so an extension-owned text file opens at `:file` by default and exposes `FILE_VIEWS` (`bits → hex → text → rendered view`) on the Ladder of Abstraction slider.
2. **`file_view_label(o::FS.File) = ""`** (`code/levels_view.jl`): Supplies the slider tooltip for the `:file` level (e.g. `"the floor plan for the file"`).
3. **`file_preview(l::Breadcrumb, o::FS.File, note) = nothing`** (`files/file_view.jl`): Checked in `peek` so extensions can render live previews under file breadcrumbs.
4. **`register_language!(names, lang::Language)`** (`code/highlight.jl`): Registers syntax highlighting rules into `LANGUAGES` and invalidates `STATEFUL` for those language names.
5. **`KNOWN_EXTENSIONS`** (`window/startup_page.jl`): Add `ExtensionChoice("ArchLang.lad", "github.com/jkroso/ArchLang.lad", "floor plans as code")`.

## 2. Lazy Compiler Worker & Data Pipeline

### Worker Lifecycle (`engine.jl` + `worker/worker.mjs`)

- **Strictly lazy spawn:** Loading `ArchLang.lad` spawns zero child processes. A single long-lived Node (or Bun, auto-detected via `PATH` / `/opt/homebrew/bin`) worker spawns only on the first `compile`, `compile_glb`, or `export` request.
- **JSON-lines RPC over stdio:** Each request has `{id, op, source, options}` and returns `{id, ok, data | error}`.
- **Non-blocking & coalescing:** Requests run off Ladder's UI thread and wake the frame loop via `EACH_FRAME` / `redraw_in!`. Newer edits supersede queued compiles so rapid edits and live dragging never build a backlog.
- **Clean shutdown & recovery:** Shuts down on `Ladder.AT_QUIT` and auto-restarts (with a retry cap) if the child exits unexpectedly.

### Worker Operations

- **`compile`** (fast path, ~5–20 ms warm): Parses, validates, runs `lint` and `describe`, renders 2D SVG, and extracts structured `elements` (`rooms`, `walls`, `doors`, `windows`, `furniture`) with plan-space coordinates (mm), SVG `viewBox`, computed areas, and source line/column spans. Cached in Julia by `(sha256(source), theme_opts)`.
- **`compile_glb`** (lazy 3D path): Invoked only when the user opens the **3D** view or exports GLB. Uses `@chanmeng666/archlang-3d` to return base64 `.glb` bytes (cached by `sha256(source)`), rendered in Ladder's native `STLViewer`.
- **`export` / `finish`**: Exports `svg`, `dxf`, `pdf`, `png`, or `glb` to a target path, and supports running ArchLang's `finish` pass to return completed source text.

### Error Handling & Bootstrap

- Syntax/compile errors preserve the last good floor plan preview (slightly dimmed) while surfacing line-numbered diagnostics in the lint banner and code gutter.
- Missing `worker/node_modules` shows an actionable inline button and palette command (`Install ArchLang Compiler`) running `npm install` asynchronously with toast feedback. Missing Node/Bun displays a clear setup message.

## 3. Interactive UI & Direct Manipulation

### Shared `ArchView` Widget

Used both for standalone `.arch` files (`ArchFile = Union{FS.File{:arch}, FS.File{:ARCH}}`, `page_covers = true`) and fenced Markdown blocks (`BLOCKS["archlang"] = ArchBlock`, `BLOCKS["arch"] = ArchBlock`, with `can_fill` fullscreen support and `block_outline`).

### Toolbar & Modes

- **View tabs:** **2D** | **3D** | **Split** (side-by-side editable `.arch` code pane + live 2D/3D canvas).
- **Status & Lint pill:** Shows total area & room count (e.g. `54.2 m² · 5 rooms`) plus lint status (`✓` or issue count) toggling the **Lint & Rooms** drawer. Clicking any lint diagnostic or room row selects it on the plan and jumps to its source line.
- **Actions:** Zoom fit, **Export…** menu (`SVG`, `DXF`, `PDF`, `PNG`, `GLB`), and fullscreen toggle (for blocks).

### 2D Interactive Canvas (`canvas.jl`) & Surgical Source Rewrites (`source_edit.jl`)

- **SVG rendering:** Rasterizes compiled SVG via Ladder's native macOS `picture()` at zoom-bucketed resolution, with smooth pan and pinch/⌘-scroll zoom.
- **Skia overlay:** Maps plan mm coordinates through the SVG `viewBox` to canvas pixels:
  - **Hover:** Highlights the room/wall/opening under the cursor with a floating dimension/area pill.
  - **Click-to-jump:** Selects the element and jumps to its source line (immediately in Split mode; via quick action / double-click to `:text` in `.arch` file mode; or focusing Split / block line in Markdown).
  - **Drag-to-resize:** Draws grab handles on editable edges of selected rooms/elements. Dragging shows a 60 fps rubber-band + snapped readout (`10cm` default, `10mm` with ⇧), surgically rewrites only the matching dimension literal in source (preserving `m`/`cm`/`mm` units, comments, and formatting), coalesces live worker recompiles during drag, and commits a single undoable edit on release.

### 3D View & Split Mode

- **3D view:** Reuses Ladder's `STLViewer` with lazily compiled `.glb` bytes and refreshes automatically on source changes while active.
- **Split mode:** Embeds an editable `.arch` code sub-editor (`Buffer` with ArchLang syntax highlighting, lint markers, and ⌘S save) synced bidirectionally with the live 2D/3D canvas (~150 ms compile debounce while typing).

## 4. Ladder Integration & Testing

### Reactive Data & HTML Export

- **`block_names`, `block_names_version`, `block_names_whole = true`:** Exposes `total_area` (`m²`), `room_count`, and per-room slugified measurements (`<room>_area` in `m²`, `<room>_width` / `<room>_depth` in `m`) to Ladder sheets and inline sums anywhere on the page.
- **`block_tables!`:** Contributes a live `Rooms` schedule table (`Room`, `Width`, `Depth`, `Area (m²)`, `Doors`, `Windows`) queryable by `chart`, `filter`, and `sheet` blocks.
- **`block_html`:** Embeds compiled SVG directly in HTML exports.

### Commands & Insert Menu

- `block_insert(::Type{ArchBlock})`: Adds `"Floor plan (ArchLang)"` starter block to the Insert menu.
- Palette commands via `add_command!`: `export_arch!`, `lint_arch!`, `finish_arch!`, `new_floor_plan!`, `install_archlang_compiler!`.

### Testing Strategy

1. **Ladder core (`test/file_view_hooks_test.jl`):** Tests `has_file_view`, `file_view_label`, `file_preview`, `register_language!`, and `KNOWN_EXTENSIONS` using an isolated dummy file type.
2. **`ArchLang.lad/test/worker_test.jl`:** Verifies lazy spawning (zero child processes on load), `compile` (SVG, rooms, lint, describe), `compile_glb` (`glTF` magic bytes), exports (`svg`/`dxf`/`pdf`), error preservation, coalescing, and clean shutdown.
3. **`ArchLang.lad/test/source_edit_test.jl`:** Pure unit tests for surgical dimension rewrites, unit preservation (`m`/`cm`/`mm`), snapping, comments/formatting preservation, and bounds safety.
4. **`ArchLang.lad/test/integration_test.jl`:** End-to-end test loading `ArchLang.lad` into Ladder — `.arch` level transitions (`bits ↔ hex ↔ text ↔ file`), ` ```archlang ` block rendering, `block_names` feeding inline sums/sheets, `block_tables!` room schedule, and `block_html`.
