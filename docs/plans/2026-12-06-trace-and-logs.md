# Built-In Profiles, Flamegraphs & Structured Logs Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (or superpowers:subagent-driven-development) to implement this plan task-by-task.

**Goal:** Build native CPU/trace flamegraph & timeline viewing (`.cpuprofile`, Chrome trace `.json`, `.folded`/`.stacks`, `.jlprof`, plus live Julia profiling) and streaming structured log exploration (`.jsonl`, `.ndjson` with live tailing, histogram, filters, inline `JSONTree`, and `filter`/`chart`/`view`/sheet integration) directly into Ladder.

**Architecture:** Place the pure-Julia engines and Skia UI widgets in a dedicated `trace/` folder (`profile.jl`, `julia_profile.jl`, `logs.jl`, `flame_view.jl`, `logs_view.jl`) mirroring `d2/`, `cad/`, and `video/`. Wire them natively into Ladder's file detection (`files/file_view.jl`, `files/long_file.jl`, `folder_page.jl`), multi-way top-rung levels (`files/file_ways.jl`, `code/levels_view.jl`), `filter`/`chart`/`view` blocks (`blocks/filter_view.jl`, `blocks/view_block.jl`, `files/media_view.jl`), Julia runner (`code/page_names.jl`, `blocks/live_view.jl`), and command palette (`window/commands.jl`).

**Tech Stack:** Pure Julia (`Profile`, `StackTraces`, `Dates`, `JSON.jl`), Kip `@use` modules, `UI.jl` (`SemanticUI`, `TextInput`, `Scroll`, `Icon`, `popup!`), Skia (`sk_canvas_draw_rect`, `sk_canvas_draw_line`, `sk_paint`), Ladder's existing `JSONTree`, `ChartView`, `FilterView`, and `ViewBlock`.

---

### Task 1: Core `TraceData` Model & Profile/Trace Parsers

**Files:**
- Create: `trace/profile.jl`
- Create: `test/trace_profile_test.jl`

**Step 1: Write failing unit tests in `test/trace_profile_test.jl`**

Cover:
- `TRACES` extensions tuple (`".cpuprofile"`, `".folded"`, `".stacks"`, `".jlprof"`).
- `is_trace_json(path)` returning `true` for Chrome trace object (`{"traceEvents": [...]}`) and array (`[{"ph":"X","ts":10,"dur":5,"name":"draw"}]`), and `false` for ordinary `.json` files (cached by `(path, mtime)`).
- `parse_folded(text)` building a merged call tree with accurate `self_val`, `total_val`, `depth`, and normalized `[x0, x1]` layout coordinates.
- `parse_cpuprofile(text)` parsing V8 `.cpuprofile` (`nodes`, `samples`, `timeDeltas`) into both aggregated `FlameNode` tree and time-ordered `TraceSpan` timeline spans with `:us` units.
- `parse_chrome_trace(text)` handling both object & array forms, pairing `B`/`E` events, reading `X` complete events and `M` `process_name`/`thread_name` metadata into per-thread `TraceLane`s and aggregated `FlameNode` call tree.
- `save_jlprof(path, td)` and `load_jlprof(path)` round-tripping frames, flags (`:gc`, `:dispatch`, `:c`, `:stdlib`, `:user`), nodes, and spans cleanly.
- `hotspots(td; by=:self)` and `hotspots(td; by=:total)` returning sorted bottom-up summaries; `matching_frames(td, query)` returning matched frame IDs and non-overlapping matched percentage; `trace_summary(td)` returning `total`, `samples`, `gc_pct`, `dispatch_pct`, and `top_name`.
- Malformed/empty inputs returning a `TraceData` with non-empty `problem` string instead of throwing.

**Step 2: Run test to verify it fails**

Run: `KIP_FROZEN=1 julia -O0 --project=. test/trace_profile_test.jl`
Expected: FAIL (module `trace/profile.jl` does not exist yet).

**Step 3: Implement `trace/profile.jl`**

Key types and functions:
- Constants: `TRACES = (".cpuprofile", ".folded", ".stacks", ".jlprof")`, `MOST_TRACE = 128_000_000`.
- `@Enum FrameKind user stdlib gc dispatch c other`
- `struct TraceFrame`: `name::String`, `file::String`, `line::Int`, `mod::String`, `kind::FrameKind`.
- `mutable struct FlameNode`: `frame::Int`, `parent::Int`, `first_child::Int`, `next_sibling::Int`, `depth::Int`, `self_val::Float64`, `total_val::Float64`, `x0::Float64`, `x1::Float64`.
- `struct TraceLane`: `id::Int`, `pid::Int`, `tid::Int`, `name::String`, `max_depth::Int`.
- `struct TraceSpan`: `lane::Int`, `frame::Int`, `depth::Int`, `t0::Float64`, `t1::Float64`.
- `@def mutable struct TraceData`: `frames`, `nodes`, `spans`, `lanes`, `unit::Symbol = :samples`, `total::Float64 = 0.0`, `t_min::Float64 = 0.0`, `t_max::Float64 = 0.0`, `source::String = ""`, `kind::Symbol = :unknown`, `problem::String = ""`.
- Functions: `is_trace_json`, `is_trace_file`, `load_trace`, `parse_folded`, `parse_cpuprofile`, `parse_chrome_trace`, `save_jlprof`, `load_jlprof`, `layout_flame!`, `hotspots`, `hotspots_table`, `trace_summary`, `matching_frames`, `format_trace_value`, `filter_c_frames`.
- Notice: use `JSON.jl` (`parse_json` / `json_value` / `write_json`) already in Ladder's dependencies.

**Step 4: Run tests to verify they pass**

Run: `KIP_FROZEN=1 julia -O0 --project=. test/trace_profile_test.jl`
Expected: PASS (all testsets green).

**Step 5: Commit**

```bash
git add trace/profile.jl test/trace_profile_test.jl
git commit -m "Add TraceData model and cpuprofile/Chrome trace/folded/jlprof parsers"
```

---

### Task 2: Live Julia Profiling Engine (`trace/julia_profile.jl`)

**Files:**
- Create: `trace/julia_profile.jl`
- Modify: `test/trace_profile_test.jl`

**Step 1: Add failing tests to `test/trace_profile_test.jl`**

Cover:
- `classify_julia_frame(sf)` accurately tagging GC (`jl_gc_pool_alloc`), runtime dispatch (`jl_apply_generic`), C (`from_c=true`), Base/stdlib (`base/array.jl`), and user code (`/Users/jake/.../app.jl`).
- `trace_from_profile(data, lidict)` converting raw `Profile.fetch()` / `Profile.getdict(data)` vectors into a valid `TraceData` with root-to-leaf call stacks, accurate sample total, and preserved GC/dispatch/C classifications.
- `filter_c_frames(td)` collapsing `:c` frames while retaining `:gc`, `:dispatch`, `:stdlib`, and `:user` frames and preserving total sample counts.
- `profview(() -> sum(sin, 1:50_000))` returning a `ProfileResult` with `.data::TraceData`, `.samples`, `.gc_pct`, `.dispatch_pct`, `.hotspots`, and clean `Base.show`.
- `@profview` macro working on an expression and returning a `ProfileResult`.
- `resolve_source_path(file)` resolving workspace paths and Julia Base/stdlib source paths when present on disk.

**Step 2: Run test to verify it fails**

Run: `KIP_FROZEN=1 julia -O0 --project=. test/trace_profile_test.jl`
Expected: FAIL (`trace/julia_profile.jl` missing).

**Step 3: Implement `trace/julia_profile.jl`**

Key types and functions:
- `struct ProfileResult`: wraps `data::TraceData`, `duration_s::Float64`, `label::String`; `@property` accessors for `.samples`, `.gc_pct`, `.dispatch_pct`, `.hotspots`, `.summary`.
- `classify_julia_frame(sf::StackTraces.StackFrame)::FrameKind`.
- `trace_from_profile(data::Vector{UInt}, lidict; source="Julia Profile")::TraceData` — walks `data` splitting on sentinel `0` (and handling Julia 1.8+ metadata `0, 0` / thread/task metadata entries via `Profile.is_block_metadata` if available or `lidict` lookup), builds bottom-to-top frame stacks reversed to root-to-leaf, interns `TraceFrame`s, and aggregates into `TraceData`.
- `profview(f; delay=0.001, label="Julia Profile")::ProfileResult` (protected by a `PROFILE_LOCK` `ReentrantLock` so concurrent profiles don't clobber each other).
- `@profview expr` macro forwarding to `profview(() -> expr; label=string(expr))`.
- Background Ladder self-profiler state (`LadderProfiler` with `active`, `started`, `seconds`, `timer`, `on_done`) plus `start_ladder_profile!(; seconds=5.0, on_done=nothing)` and `stop_ladder_profile!()` writing `/tmp/ladder-profile-<timestamp>.jlprof`.
- `resolve_source_path(file::AbstractString)` resolving existing local paths and `Base.find_source_file(file)`.

**Step 4: Run tests to verify they pass**

Run: `KIP_FROZEN=1 julia -O0 --project=. test/trace_profile_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add trace/julia_profile.jl test/trace_profile_test.jl
git commit -m "Add live Julia Profile capture, frame classification and profview helper"
```

---

### Task 3: Streaming `.jsonl` / `.ndjson` Log Indexer & Query Engine

**Files:**
- Create: `trace/logs.jl`
- Create: `test/trace_logs_test.jl`

**Step 1: Write failing unit tests in `test/trace_logs_test.jl`**

Cover:
- `LOGS = (".jsonl", ".ndjson")`, `is_log_file(path)`.
- Indexing well-formed `.jsonl` with mixed schemas (ISO-8601 `timestamp`, numeric Unix ms `ts`, Pino numeric levels `30`/`50`, string levels `INFO`/`WARN`/`ERROR`/`DEBUG`/`FATAL`/`TRACE`, `service`/`logger`/`component`, `duration_ms`/`latency_ms`, `msg`/`message`).
- Graceful handling of malformed/non-JSON lines (stored as `LogLevel.raw`, `is_json=false`, does not abort indexing).
- On-demand `read_log_json(idx, i)` returning parsed `JSONObject` via bounded LRU cache from `(offset, len)` without keeping all objects in memory.
- `filter_logs(idx; levels, services, t_min, t_max, query)` supporting:
  - level mask,
  - service subset,
  - time-brush `[t_min, t_max]`,
  - plain case-insensitive substring search (matching both preview and raw JSON bytes for nested keys!),
  - `key=value` / `level:error` / `service:auth` token queries,
  - `/regex/` queries (invalid regex degrades cleanly without throwing).
- `log_histogram(idx, matched; buckets=60)` returning stacked per-level counts per time bucket.
- `refresh_logs!(idx)` live tailing:
  - appending new lines to the file indexes only the new bytes and updates counts/min/max timestamps,
  - truncating/replacing the file with smaller content resets and re-indexes from byte 0.
- `logs_table(idx; limit=20_000)` extracting union of top-level keys into `Vector{Vector{String}}` rows for `filter`, `chart`, and `file_ways`.
- `logs_summary(idx)` returning `lines`, `errors`, `warns`, `error_rate`, and `p50_ms`/`p95_ms`/`p99_ms` when latency fields are present.

**Step 2: Run test to verify it fails**

Run: `KIP_FROZEN=1 julia -O0 --project=. test/trace_logs_test.jl`
Expected: FAIL (`trace/logs.jl` missing).

**Step 3: Implement `trace/logs.jl`**

Key types and functions:
- `@Enum LogLevel trace debug info warn error fatal raw` (mapped cleanly to `UInt8(1..7)` for compact storage and bitmask filtering).
- `struct LogEntry`: `offset::Int64`, `len::Int32`, `line_no::Int32`, `ts_ms::Float64`, `level::UInt8`, `service_id::UInt16`, `latency_ms::Float64`, `preview::String`, `is_json::Bool`.
- `@def mutable struct LogIndex`: `path`, `entries`, `services`, `service_map`, `service_counts`, `level_counts`, `indexed_bytes::Int64`, `mtime::Float64`, `min_ts::Float64`, `max_ts::Float64`, `has_ts::Bool`, `json_cache::LRUCache{Int,Any}`, `problem::String`.
- Fast single-pass line scanner (`scan_log_line!`) extracting top-level timestamp, level, service, latency, and message preview cleanly from raw bytes (falling back to compact `k=v` excerpt when no `msg`/`message` field exists).
- `index_logs(path)`, `refresh_logs!(idx)` (incremental append + truncation reset), `read_log_line(idx, i)`, `read_log_json(idx, i)`.
- `parse_log_query(q)` + `filter_logs(idx; ...)` + `log_histogram(idx, indices; buckets=80)`.
- `logs_table(idx; limit=20_000)`, `logs_summary(idx)`, `format_log_time(ts_ms, span_ms)`.

**Step 4: Run tests to verify they pass**

Run: `KIP_FROZEN=1 julia -O0 --project=. test/trace_logs_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add trace/logs.jl test/trace_logs_test.jl
git commit -m "Add streaming byte-offset .jsonl/.ndjson log indexer and query engine"
```

---

### Task 4: Skia `FlameView` Widget (`trace/flame_view.jl`)

**Files:**
- Create: `trace/flame_view.jl`

**Step 1: Implement `trace/flame_view.jl`**

Build a crisp, theme-aware Skia widget following Ladder's `SemanticUI` + `GeometricUI` drawing conventions (same patterns used in `blocks/chart_view.jl`, `blocks/json_view.jl`, and `ext_kit.jl`):
- `@def mutable struct FlameCanvas <: GeometricUI`: holds reference to `FlameView`, renders either **Flamegraph** (bottom-up or icicle top-down; icicle/flamegraph rows with coalesced `< 1.5px` slivers, dimmed ancestors above `focus_node`, search highlights, hover border) OR **Timeline** (per-lane horizontal span tracks with time-axis ticks and lane headers) directly via Skia `draw(c::FlameCanvas, canvas)`.
- Mouse & keyboard handling on `FlameCanvas`:
  - Hover hit-testing (`hit_flame` / `hit_span`) updating hovered node/span for floating status/tooltip bar.
  - Left-click zooms/focuses subtree (`focus_node`); `⌘`-click jumps to source (`jump_to_frame!(v, frame)` via `show_path!` + `show_line!`).
  - Double-click or `0`/`Esc` resets zoom (`view_x0 = 0.0`, `view_x1 = 1.0`, `focus_node = 0`).
  - Horizontal drag pans when zoomed; `⌘`-scroll zooms horizontally around pointer; plain wheel scrolls vertically (depth/lanes).
- `@def mutable struct FlameView <: SemanticUI`:
  - Toolbar: Mode pills (`Flamegraph`, `Timeline` when spans exist, `Hotspots`), `Left-Heavy`/`Time-Order` or `Hide C` toggle (for Julia profiles), `Colour` toggle (`Category`/`Package`), search `TextInput` showing matched `%`, `Reset` button, and optional `Save .jlprof` button (when showing an unsaved live `ProfileResult`).
  - Compact summary strip (total duration/samples, GC %, runtime dispatch %, hovered frame details `func · file:line · self · total (% of root)`).
  - Hotspots mode: virtualized sortable table (`Function`, `File`, `Self`, `Total`, `%`) where clicking headers sorts by self/total and double-click/`⌘`-click jumps to source.
  - `compact::Bool` mode for ` ```view ` embeds and `julia` block `Outcome` boxes (bounded height ~320px + fullscreen button via `fillable`).
- `present(p::ProfileResult) = FlameView(data=p.data, compact=true, unsaved=true)` so returning a `ProfileResult` in any `julia` block or `result` block renders inline automatically!

**Step 2: Smoke-test module load**

Run: `KIP_FROZEN=1 julia -O0 --project=. -e '@use "./trace/flame_view"; println("OK")'`
Expected: Prints `OK` with zero errors/warnings.

**Step 3: Commit**

```bash
git add trace/flame_view.jl
git commit -m "Add Skia FlameView widget for flamegraphs, timelines and hotspots"
```

---

### Task 5: Virtualized `LogsView` Widget (`trace/logs_view.jl`)

**Files:**
- Create: `trace/logs_view.jl`

**Step 1: Implement `trace/logs_view.jl`**

Build a crisp, virtualized log explorer following Ladder's `JSONTree` and `FilterView` UI idioms:
- `@def mutable struct LogHistogram <: GeometricUI`:
  - Renders stacked level-coloured bars across time buckets via Skia (`error`/`fatal` red, `warn` amber, `info` accent/blue, `debug`/`trace` dim), subtle time-axis labels at start/mid/end, active brush selection overlay, and hover cursor line.
  - Drag horizontally to set `brush_t0` / `brush_t1`; double-click clears brush; hover updates tooltip readout (`time range · total · errors · warns`).
- `@def mutable struct LogsView <: SemanticUI`:
  - Toolbar: Search `TextInput` (placeholder `"Search text, key=value, or /regex/"`), clickable level chips (`ERROR`, `WARN`, `INFO`, `DEBUG`, `TRACE` — showing only present levels + counts; click toggles, `⌥`-click solos), service filter chip/popup menu (when >1 service exists), **Follow** live-tail toggle pill (polls `refresh_logs!` every 0.5s via `redraw_in!`, pins scroll to bottom until user scrolls up), **Clear** button when filters are active, and right-aligned stats (`matched / total · size`).
  - Virtualized `Scroll` log rows: computes visible index range `[lo:hi]` so 100k+ entries cost O(visible).
  - Each row renders compact timestamp, coloured level pill, optional service badge, and monospaced message preview.
  - Clicking a row selects it and toggles inline expansion, rendering Ladder's own **`JSONTree`** (loaded lazily via `read_log_json(idx, entry_idx)`) directly beneath the row!
  - Keyboard shortcuts when focused: `↑`/`↓` move selection, `Return` expand/collapse, `/` focus search, `Esc` clear brush/blur, `⌘C` copy selected row's JSON to clipboard.
  - `compact::Bool` mode for ` ```view ` block embeds (bounded height ~360px + fullscreen via `fillable`).

**Step 2: Smoke-test module load**

Run: `KIP_FROZEN=1 julia -O0 --project=. -e '@use "./trace/logs_view"; println("OK")'`
Expected: Prints `OK` with zero errors/warnings.

**Step 3: Commit**

```bash
git add trace/logs_view.jl
git commit -m "Add virtualized LogsView widget with Skia histogram, live tail and JSONTree expansion"
```

---

### Task 6: Native Ladder Integration (Levels, `file_ways`, `filter`/`chart`/`view`, Julia Runner & Commands)

**Files:**
- Modify: `folder_page.jl` (export `TRACES`, `LOGS`; add icons in `file_icon`)
- Modify: `files/file_view.jl` (add icons to `FILE_ICONS`; wire `TRACES`, `LOGS`, and Chrome trace `.json` in `viewed`, `look`, `file_views`, `peek`, and multi-way `top_ways`/`top_way`/`shown_way`)
- Modify: `files/long_file.jl` (dispatch `TRACES`, Chrome trace `.json`, and `LOGS` in `viewer` and top-bar `about` placement in `describe(v::FileView)`)
- Modify: `files/file_ways.jl` (support `:trace` and `:logs` ways alongside `:tree`, `:table`, `:chart` for Chrome traces and `.jsonl`/`.ndjson`)
- Modify: `code/levels_view.jl` (add `TRACE_JSON_WAYS` and `LOG_WAYS` labels & way cycling on top rung)
- Modify: `blocks/filter_view.jl` & `files/media_view.jl` (add `LOGS` to `isfilterable`, `istable`, and `filter_file` via `logs_table`)
- Modify: `blocks/view_block.jl` (embed traces as `FlameView` and `.jsonl` as `LogsView` in `view` blocks; expose trace hotspots & summary and log rows & summary to sheets, `filter`, and `chart`)
- Modify: `code/page_names.jl` (expose `profview`, `@profview`, `ProfileResult` to `julia` code blocks and `.jl` files)
- Modify: `window/commands.jl` (add `Profile Expression`, `Profile Ladder`, and `Stop Profiling Ladder` commands; wire `profile_tick!` into frame loop)
- Modify: `main.jl` (`@use "./trace/flame_view"`, `@use "./trace/logs_view"`, `@use "./trace/julia_profile"`, tick Ladder self-profiler)

**Step 1: Apply each core wiring cleanly**

Pay special attention to:
- Existing tests for JSON/CSV `TOP_WAYS` and `levels_test.jl`: keep ordinary `.json`, `.toml`, `.csv`, `.tsv` behavior 100% identical! Only Chrome Trace `.json` gets the 4-way top rung (`Trace`, `Tree`, `Table`, `Chart`) and `.jsonl`/`.ndjson` gets (`Logs`, `Table`, `Chart`, `Tree`).
- `is_trace_json(path)` must be ultra-fast (< 0.1 ms, reading at most 4 KB) and cached by `(path, mtime, size)` so ordinary `.json` files have zero measurable slowdown.
- Keep `code/code_field.jl` (pre-existing unstaged edit from another session) completely untouched!

**Step 2: Smoke-test Ladder load & existing level/filter/file tests**

Run:
```bash
KIP_FROZEN=1 julia -O0 --project=. test/levels_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/json_view_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/filter_view_test.jl
```
Expected: All existing tests continue to PASS.

**Step 3: Commit**

```bash
git add folder_page.jl files/file_view.jl files/long_file.jl files/file_ways.jl code/levels_view.jl blocks/filter_view.jl files/media_view.jl blocks/view_block.jl code/page_names.jl window/commands.jl main.jl
git commit -m "Wire built-in trace/flamegraph and structured log viewers into Ladder"
```

---

### Task 7: Offscreen Window Integration Tests, Docs & Final Verification

**Files:**
- Create: `test/trace_view_test.jl`
- Modify: `pages/welcome.md`
- Modify: `.ladder/engineering-extensions.md`

**Step 1: Write comprehensive offscreen Ladder window tests in `test/trace_view_test.jl`**

Test end-to-end inside a real offscreen Ladder window (following `test/database_test.jl` and `test/d2_view_test.jl` patterns):
1. Opening `.cpuprofile`, `.folded`, `.jlprof`, and Chrome trace `.json` in Ladder → renders `FlameView` cleanly, top bar shows summary, levels ladder offers `Trace` / `Text` / `Hex` / `Bits` (and Chrome trace `.json` switches cleanly between `Trace` and `Tree` via `way!`).
2. `FlameView` interactions: click-to-zoom frame, search highlighting & match %, switching to Timeline & Hotspots modes, `Reset` zoom, and `⌘`-click jump-to-source opening the target `.jl` file at the target line.
3. Opening `.jsonl` in Ladder → renders `LogsView` cleanly with Skia histogram, level chips, search filtering, histogram time-brush filtering, clicking a row to expand its `JSONTree`, live-tail append picking up new lines, and switching top-rung ways (`Logs` ↔ `Table` ↔ `Chart` ↔ `Tree`).
4. ` ```filter ` and ` ```chart ` blocks reading `from: app.jsonl`.
5. ` ```view ` blocks embedding a `.cpuprofile` and a `.jsonl` file, exposing trace hotspots/metrics and log rows/latency percentiles to the page's tables and sheets.
6. Live Julia profiling: running `profview(() -> sum(sin, 1:100_000))` inside a ` ```julia ` block renders a `FlameView` inside the `Outcome` box!

**Step 2: Run full test suite for all new and touched areas**

Run:
```bash
KIP_FROZEN=1 julia -O0 --project=. test/trace_profile_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/trace_logs_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/trace_view_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/levels_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/json_view_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/filter_view_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/view_block_test.jl
```
Expected: ALL PASS with zero errors!

**Step 3: Update docs**

- Add concise sections for Profiles/Flamegraphs and Structured Logs (`.jsonl`) to `pages/welcome.md`.
- Mark `Trace.lad / Logs.lad` checked `[x]` (noting built-in) in `.ladder/engineering-extensions.md`.

**Step 4: Commit**

```bash
git add test/trace_view_test.jl pages/welcome.md .ladder/engineering-extensions.md
git commit -m "Add offscreen trace/log view tests and welcome documentation"
```
