# Built-In Profiles, Flamegraphs & Structured Logs Design

## Overview

Build native profiling/tracing and structured log exploration directly into Ladder inside a dedicated `trace/` subsystem (mirroring `d2/`, `cad/`, `video/`), wired into Ladder's levels ladder, `file_ways`, `filter`/`chart`/`view` blocks, sheets, and Julia code runner:

- **Profiles & Traces (`trace/profile.jl`, `trace/flame_view.jl`):** Open `.cpuprofile`, Chrome Trace Event `.json` (auto-detected), folded stacks (`.folded`, `.stacks`), and Julia `.jlprof` files as interactive Skia flamegraphs, timelines, and Top-Down/Bottom-Up hotspot tables with `⌘`-click jump-to-source.
- **Live Julia Profiling (`trace/julia_profile.jl`):** Profile Julia code inline via `profview` / `@profview` (rendering an interactive `FlameView` directly in a `julia` block's `Outcome` box or `result` block), run **Profile Expression** on the expression under the caret, or run **Profile Ladder** to sample Ladder itself for 5 seconds and open the captured `.jlprof` in a new tab.
- **Structured Logs (`trace/logs.jl`, `trace/logs_view.jl`):** Fast streaming byte-offset indexer for `.jsonl` and `.ndjson` files (scaling to tens of MB), live tailing when files grow or rotate, an interactive Skia stacked time-bucket histogram with drag-to-brush time windowing, level/service filter chips, raw-byte/field/regex search, virtualized rows with inline `JSONTree` expansion, and direct `filter`/`chart`/`view`/sheet integration.

---

## 1. Repository Layout & Architecture

```text
trace/
├── profile.jl        # Unified TraceData model + .cpuprofile, Chrome trace .json, .folded, .jlprof parsers
├── flame_view.jl     # Skia FlameView widget (Flamegraph, Timeline, Hotspots table, search, zoom/pan, jump-to-source)
├── julia_profile.jl  # Stdlib Profile capture, frame classification (GC/dispatch/C/Base/User), profview/@profview, palette commands
├── logs.jl           # Streaming byte-offset .jsonl/.ndjson indexer, schema sniffer, live tailing, search/filter, tabular export
└── logs_view.jl      # Virtualized LogsView widget (Skia level histogram + time brush, chips, search, inline JSONTree rows)

test/
├── trace_profile_test.jl  # Unit tests for parsers, call-tree aggregation, search, and Julia Profile conversion
├── trace_logs_test.jl     # Unit tests for streaming indexer, sniffing, filters, live append/rotation, tabular export
└── trace_view_test.jl     # Offscreen Ladder window tests for FlameView, LogsView, file_ways, view/filter embeds, profview
```

All code follows Ladder's Julia conventions: 2-space indentation, Kip `@use` loading without module wrappers, `@def mutable struct` / `@Enum`, no underscore-prefixed private names, and theme-aware colours derived from Ladder's active `colours` palette (`Paper`, `Sepia`, `Night`).

---

## 2. Profiles & Traces (`trace/profile.jl`, `trace/flame_view.jl`)

### Supported Formats

1. **V8 / Node / Bun / Chrome `.cpuprofile`:** Parses `nodes`, `samples`, and `timeDeltas` into both an aggregated call tree (flamegraph) and sample-time spans (timeline).
2. **Chrome Trace Event `.json`:** Auto-detected by cheaply sniffing the first ~4 KB for `"traceEvents"` or a JSON array of objects with `"ph"` and `"ts"` (cached by `(path, mtime)`). Supports both `{"traceEvents": [...]}` and bare `[...]` arrays, pairing `B`/`E` events and reading `X` complete events and `M` metadata (`process_name`, `thread_name`) into per-thread timeline lanes plus an aggregated call tree.
3. **Folded stacks (`.folded`, `.stacks`):** Parses classic `frame1;frame2;frame3 42` lines (compatible with `perf`, `dtrace`, `samply`, and `FlameGraphs.jl`).
4. **Julia profiles (`.jlprof`):** Compact JSON format storing interned `frames` (function, file, line, module, flags), sample/call-tree records, and optional timestamps, enabling fast save/reopen from live captures.

### Unified `TraceData` Model

- `frames::Vector{TraceFrame}` — interned `(name, file, line, mod, kind)` where `kind` classifies `:user`, `:stdlib`, `:gc`, `:dispatch`, `:c`, `:other`.
- `nodes::Vector{FlameNode}` — flat array for the aggregated call tree (`frame_id`, `parent`, `first_child`, `next_sibling`, `depth`, `self_val`, `total_val`, `x0`, `x1`). Precomputed normalized `[x0, x1]` coordinates allow O(visible) rendering and instant re-rooting on zoom.
- `spans::Vector{TraceSpan}` — optional time-ordered spans (`lane_id`, `frame_id`, `depth`, `t0`, `t1`) with `lanes::Vector{TraceLane}` for Timeline mode.
- `unit::Symbol` (`:us`, `:ms`, `:samples`, `:bytes`), `total::Float64`, `source::String`, `problem::String`.
- Helper queries: `hotspots(td; by=:self)` (bottom-up aggregated per-frame self/total/% table), `trace_summary(td)` (total, sample/span count, GC %, runtime dispatch %, top frame), and `matching_frames(td, query)` (matched frame set + matched percentage).

### `FlameView` Widget

- **Toolbar:** Mode selector (**Flamegraph** / **Timeline** when spans exist / **Hotspots** table), **Left-Heavy / Time-Order** toggle (when timeline data exists), **Search** input (highlights matching frames and displays matched `%`), **Colour by** (`Category` vs `Package/File`), **Hide C** toggle (for Julia profiles), and **Reset Zoom** (`0` / double-click).
- **Skia Canvas:** Renders frames directly via Skia (`sk_canvas_draw_rect` + clipped monospaced text). Sub-pixel slivers `< 1.5px` are coalesced into compact hatched blocks so 100k+ frames render smoothly at 60 fps.
- **Navigation & Interaction:**
  - Click a frame to zoom/focus into its subtree (ancestors dim above the focused frame).
  - `⌘`-scroll / pinch zooms horizontally; drag or scroll pans; `Esc` / `0` / double-click resets zoom.
  - Hover displays a floating tooltip with `func`, `file:line`, `total`, `self`, `% of root`, and category flags.
  - `⌘`-click on a frame (or double-click in the Hotspots table) resolves the file path and jumps straight to that file and line in Ladder (`show_path!` + `show_line!`).

---

## 3. Live Julia Profiling (`trace/julia_profile.jl`)

Uses Julia's standard library `Profile` with zero external packages.

### Capture & Classification

- Converts `Profile.fetch()` + `Profile.getdict(data)` (with `C=true` so GC/C/dispatch frames are captured) into `TraceData`.
- Classifies each `StackTraces.StackFrame`:
  - **GC (`:gc`):** frames matching `jl_gc_*`, `gc_*`, `sweep_*`, `mark_*`.
  - **Runtime dispatch (`:dispatch`):** frames matching `jl_apply_generic`, `ijl_apply_generic`, `jl_invoke`, `dynamic_dispatch`.
  - **C / Foreign (`:c`):** `sf.from_c == true` (excluding GC/dispatch).
  - **Base / Stdlib (`:stdlib`):** files in Julia's `base/` or `stdlib/` or `Core`.
  - **User (`:user`):** workspace and package code.
- Supports a `hide_c::Bool` view filter (default `true` for Julia profiles) that collapses non-GC/non-dispatch C frames cleanly without discarding the underlying data.
- `save_jlprof(path, td::TraceData)` and `load_jlprof(path)` round-trip captures cleanly.

### Three Entry Points in Ladder

1. **Inline helper (`profview` / `@profview` / `ProfileResult`):**
   - `ProfileResult(data::TraceData)` wraps a capture and exposes `.data`, `.samples`, `.gc_pct`, `.dispatch_pct`, and `.hotspots` (usable by Ladder sheets and tables).
   - `profview(f; delay=0.001)` and `@profview expr` run under `Profile.@profile` and return a `ProfileResult`.
   - `code/run_code.jl` detects `ProfileResult` values and renders an interactive `FlameView` inside `Outcome.node` (and in `result` blocks), with a fullscreen expand button and a **Save `.jlprof`** button.
2. **Palette command `Profile Expression`:**
   - Available when the caret is in a `julia` block or `.jl` file. Runs the expression at the caret under `Profile.@profile` and attaches the resulting `FlameView` to that expression's `Outcome` without editing the source.
3. **Palette command `Profile Ladder` (and `Stop Profiling Ladder`):**
   - Starts background sampling on Ladder itself for 5 seconds (`Profile.init(delay=0.001)` + `Profile.start_timer()`), updating a live toast. On completion (or early stop), stops the timer, saves `/tmp/ladder-profile-<timestamp>.jlprof`, and opens it in a new tab as a `FlameView`.

---

## 4. Structured Logs (`trace/logs.jl`, `trace/logs_view.jl`)

### Streaming Byte-Offset Indexer (`trace/logs.jl`)

- Scans `.jsonl` / `.ndjson` files as raw byte lines without building `JSONObject` trees for every line.
- Stores a compact `LogIndex`:
  - `entries::Vector{LogEntry}` with `(offset::Int64, len::Int32, line_no::Int32, ts_ms::Float64, level::UInt8, service_id::UInt16, latency_ms::Float64, preview::String, is_json::Bool)`.
  - `services::Vector{String}` + `service_counts::Vector{Int}` and `level_counts::Vector{Int}`.
  - `indexed_bytes::Int64`, `mtime::Float64`, `min_ts::Float64`, `max_ts::Float64`.
  - Bounded `LRUCache` (~256 entries) of parsed `JSONObject`s keyed by `line_no`, loaded lazily from `(offset, len)` on row expand.
- **Automatic schema sniffing:**
  - Timestamp keys: `ts`, `timestamp`, `time`, `@timestamp`, `datetime`, `created_at`, `date` (ISO-8601 strings and Unix `s`/`ms`/`µs`/`ns`).
  - Level keys: `level`, `severity`, `lvl`, `status` (`trace`/`debug`/`info`/`warn`/`error`/`fatal` + Pino/Bunyan numbers `10..60`).
  - Service keys: `service`, `logger`, `component`, `module`, `app`, `source`, `name`, `role`, `type`.
  - Latency keys (optional, for summary metrics): `duration_ms`, `latency_ms`, `elapsed_ms`, `duration`, `latency`.
  - Message keys: `msg`, `message`, `event`, `summary`, `error` (falling back to compact `k=v` pairs).
- **Malformed lines:** Non-JSON lines (e.g., stray stack traces) are stored with `is_json=false` and `level=RAW` so nothing crashes or gets dropped.
- **Incremental live tailing (`refresh!(idx)`):**
  - If `filesize(path) > idx.indexed_bytes`, seeks to `idx.indexed_bytes` and scans only the newly appended complete lines.
  - If `filesize(path) < idx.indexed_bytes` (log rotation/truncation), resets and re-indexes from byte 0.
- **Filtering & queries:**
  - Supports level bitmask, selected service IDs, optional time-brush `[t0, t1]`, and search query (plain case-insensitive substring, `key=value`, `level:error`, or `/regex/` matched against raw line bytes from file/mmap or cached preview).
  - `logs_table(idx; limit=20_000)` extracts top-level flattened rows for `file_ways`, `filter`, and `chart` blocks.
  - `logs_summary(idx)` computes line count, error/warn counts, error rate, and latency `p50`/`p95`/`p99` when latency values exist.

### `LogsView` Widget (`trace/logs_view.jl`)

- **Toolbar:** Search box (`/` shortcut), clickable **level filter chips** with live counts (`⌥`-click to solo), **service filter chips/picker** (when >1 service exists), **Follow** live-tail toggle pill (polls `stat(path)` every ~500 ms via `redraw_in!`; auto-pauses when scrolling up, resumes at bottom), **Clear filters**, and count summary (`4,218 / 82,410 lines · 14.2 MB`).
- **Skia Time-Bucket Histogram:** Shown whenever timestamps are present. Draws stacked bars coloured by level across ~60–120 buckets, shows a hover tooltip with bucket range & counts, and supports horizontal **click-drag brushing** to zoom a time range (double-click or `Esc` clears).
- **Virtualized Rows & Inline `JSONTree`:** Only materializes visible rows (`timestamp`, level badge, service badge, message preview). Clicking a row (or pressing `Return`) expands its parsed JSON inline using Ladder's `JSONTree` widget (`⌘C` copies the selected row's JSON; `↑`/`↓` navigates rows).

---

## 5. Native Ladder Integration

### File Detection, Levels & `file_ways`

- `TRACES = (".cpuprofile", ".folded", ".stacks", ".jlprof")` and `LOGS = (".jsonl", ".ndjson")` exported and wired into `files/file_view.jl`, `files/long_file.jl`, `files/file_ways.jl`, `code/levels_view.jl`, and `folder_page.jl`.
- `is_trace_json(path)` cheaply sniffs `.json` files (cached by `(path, mtime)`).
- **Abstraction levels:**
  - `TRACES`: `Bits / Hex` ↔ `Text` ↔ `Trace` (`FILE_VIEWS`).
  - Chrome Trace `.json`: `Bits / Hex` ↔ `Text` ↔ Top rung with ways **`Trace` / `Tree` / `Table` / `Chart`** (defaults to `Trace`).
  - `LOGS`: `Bits / Hex` ↔ `Text` ↔ Top rung with ways **`Logs` / `Table` / `Chart` / `Tree`** (defaults to `Logs`).
- **Icons & Breadcrumb previews:** Register icons in `FILE_ICONS` / `folder_page.jl`, and add concise `peek` previews (top hotspot summary for traces, recent lines + counts for `.jsonl`).

### Blocks & Sheet Integration

- **`filter` & `chart` blocks (`blocks/filter_view.jl`, `blocks/rows_from.jl`, `files/media_view.jl`):** Include `LOGS` in `isfilterable` and `istable` so ` ```filter ` and ` ```chart ` blocks can read `.jsonl`/`.ndjson` directly via `from: app.jsonl`.
- **`view` block embeds (`blocks/view_block.jl`):**
  - Embedding any trace file or `.jsonl` file in a ` ```view ` block renders an inline interactive `FlameView` or `LogsView` (with fullscreen and open-file buttons).
  - Embedded traces expose summary metrics (`total`, `samples`, `gc_pct`, `dispatch_pct`) and a **Hotspots** table (`function`, `file`, `self`, `total`, `pct`) to sheets, `filter`, and `chart` blocks.
  - Embedded `.jsonl` logs expose summary metrics (`lines`, `errors`, `warns`, `error_rate`, `p50_ms`, `p95_ms`, `p99_ms`) and tabular rows.

---

## 6. Verification & Documentation

- **`test/trace_profile_test.jl`:** Parses `.cpuprofile`, Chrome Trace `.json` (object & array, `X`/`B`/`E`/`M` events), `.folded`, `.jlprof` save/load round-trip; verifies call-tree self/total aggregation, hotspots ranking, search match %, and Julia `Profile` frame classification & conversion.
- **`test/trace_logs_test.jl`:** Tests byte-offset indexing, timestamp/level/service/latency sniffing, malformed-line resilience, search (`text`, `key=val`, `/regex/`), level/service/time-brush filtering, histogram bucketing, incremental append & log-rotation truncation, and tabular extraction.
- **`test/trace_view_test.jl`:** Offscreen Ladder window tests verifying `.cpuprofile`, Chrome trace `.json`, and `.jsonl` opening in `FileView`, levels & `file_ways` switching (`Trace`↔`Tree`, `Logs`↔`Table`↔`Chart`), `FlameView` click-zoom/search/tabs, `LogsView` filter chips/histogram brush/row `JSONTree` expansion, `view` and `filter` embeds, and live `profview(...)` rendering in a `julia` block.
- **Docs:** Add short examples to `pages/welcome.md` and check off `Trace.lad / Logs.lad` (built-in) in `.ladder/engineering-extensions.md`.
