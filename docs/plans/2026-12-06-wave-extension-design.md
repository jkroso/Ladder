# Wave Extension Design (`Wave.lad`)

## Overview

Create a standalone Ladder extension (`Wave.lad`, located at `/Users/jake/Desktop/JuliaLang/Wave.lad` and symlinked at `~/.kip/repos/jkroso/Wave.lad`) that brings **digital timing diagrams and logic waveform analysis** into Ladder with a 100% pure-Julia engine and native Skia/SVG rendering (zero Node/CLI dependencies):

- **Standalone `.vcd` and `.fst` files** with full Ladder of Abstraction levels (`bits ↔ hex ↔ text ↔ waveform` for `.vcd`; `bits ↔ hex ↔ waveform` for `.fst`), breadcrumb previews, and ` ```view ` embeds (`file_embed`, `embed_names`, `embed_tables`, `embed_html`) supporting `signals:`, `range:`, `cursors:`, `radix:`, and `decode:` options.
- **Interactive ` ```wavedrom ` blocks and `.wavedrom` files** with direct click-to-edit cycle manipulation, Split source mode, fullscreen mode, sidebar outline entries, `${name}` parameter injection from page sheets/sums, and themed SVG/PNG/HTML export.
- **Built-in pure-Julia VCD & FST readers and protocol decoders** (SPI, I2C, UART) backed by a unified columnar `WaveDB` store for 60 fps pan/zoom, dual measurement cursors, decoded bus overlay lanes, and live reactive tables/metrics exposed to Ladder sheets and charts.

## 1. Repository Layout, File Types & Ladder Integration

### `Wave.lad` Structure

Follows Ladder's `.lad` Kip precompile-cache contract (`main.jl` + `view.jl` with `__init__()`):

```text
Wave.lad/
├── main.jl           # Entrypoint: exports `start(Ladder)`, loads submodules
├── view.jl           # `__init__()` / `start(Ladder)` registration: BLOCKS, file objects, embeds, syntax, commands
├── db.jl             # `WaveDB` columnar waveform store, `Scope`, `Signal`, binary-search lookup, zoom density bins
├── vcd.jl            # Streaming pure-Julia IEEE 1364 VCD parser (4-state logic, vectors, real, aliases, timescale)
├── fst.jl            # Native pure-Julia GTKWave FST reader (libz + pure-Julia LZ4 & FastLZ block decoders)
├── decode.jl         # Protocol decoders: SPI, I2C, UART → typed `BusTransaction` spans + summary metrics
├── wavedrom.jl       # JSON5 WaveDrom parser with source spans, timing model, and surgical cycle/label write-back
├── draw.jl           # Shared native Skia + SVG waveform primitives (bits, bus bevels, clocks, X/Z hatch, arrows, lanes)
├── wave_view.jl      # Interactive `.vcd`/`.fst` viewer widget (signal tree, pan/zoom canvas, dual cursors, decoder bar)
├── diagram_view.jl   # Interactive WaveDrom widget (direct click-to-edit cycles, Split source mode, Export SVG/PNG)
├── syntax.jl         # Syntax highlighting for `.vcd` and `.wavedrom`
├── examples/         # Sample `.vcd`, `.fst`, `.wavedrom`, and Markdown spec pages (SPI/I2C/UART + timing rollup)
└── test/             # Unit, FST round-trip, decoder, WaveDrom edit, SVG, and Ladder integration tests
```

### Supported Formats & Ladder Levels

- **`.vcd` and `.fst` files** (`VcdFile` / `FstFile` via `file_object`):
  - Full Ladder of Abstraction levels: `bits ↔ hex ↔ text ↔ waveform` (`.vcd` is plain text with syntax highlighting at `text`; `.fst` is binary with `bits ↔ hex ↔ waveform`).
  - Breadcrumb previews (`file_preview`), ` ```view ` embeds (`file_embed`), and reactive tables/names (`embed_tables`, `embed_names`, `embed_names_version`, `embed_html`).
  - `view` block options for embeds (`signals:`, `range:`, `cursors:`, `radix:`, `decode:`) so a Markdown spec can pin a focused slice of a capture.
- **` ```wavedrom ` fenced blocks & `.wavedrom` files**:
  - Inline interactive timing diagram with direct click-to-edit, Split mode, fullscreen toggle, sidebar outline entry, `${name}` injection from page sheets/sums, and HTML SVG export (`block_html`).

### Ladder Core Touchpoint

All required extension hooks (`BLOCKS`, `file_object`, `has_file_view`, `file_view_label`, `file_preview`, `file_embed`, `embed_names`, `embed_names_version`, `embed_tables`, `embed_html`, `block_file`, `register_language!`, `add_command!`) already exist in Ladder core. The only core change is registering `Wave.lad` in `KNOWN_EXTENSIONS` (`window/startup_page.jl`):

```julia
ExtensionChoice("Wave.lad", "github.com/jkroso/Wave.lad", "digital timing diagrams, VCD/FST waveforms & bus decoding")
```

and updating `test/extensions_dir_test.jl`.

## 2. Core Waveform Store (`WaveDB`), VCD & FST Readers, and Protocol Decoders

### `WaveDB` (`db.jl`)

- **Metadata & Hierarchy:** `Timescale` (power-of-10 exponent + SI unit formatting `fs`/`ps`/`ns`/`µs`/`ms`/`s`), recursive `Scope` tree (`:module`, `:task`, `:function`, etc.), and `Signal` entries (`id`, `name`, `full_name`, `width`, `kind` ∈ `:wire`/`:reg`/`:real`/`:event`/`:string`, display `radix`).
- **Deduplicated Columnar Traces:** Aliased signals share one canonical `Trace` slot:
  - `times::Vector{UInt64}` (monotonic timestamps in timescale units).
  - **1-bit:** `bits::Vector{UInt8}` (`0`, `1`, `x`, `z`).
  - **2–64 bit vectors:** packed `(val::Vector{UInt64}, xz::Vector{UInt64})` for zero-allocation 4-state lookup and fast radix formatting (`hex`, `bin`, `dec`, `sdec`, `ascii`, `analog`), falling back to `Vector{String}` for `> 64`-bit buses.
  - **`real`:** `reals::Vector{Float64}` drawn as analog step/line traces.
- **Fast Queries & Zoom Aggregation:**
  - `value_at(trace, t)`, `prev_edge(trace, t)`, and `next_edge(trace, t)` via `searchsortedlast` for cursor snapping, edge-to-edge stepping, and timing measurements.
  - `pixel_summary(trace, t0, t1, n_cols)` collapses dense intervals past ~1 px per transition into solid/hatched transition bands (or min/max envelopes for `real`) so large captures stay at 60 fps.

### Streaming VCD Reader (`vcd.jl`)

- Single-pass byte scanner (no regexes in the value-change loop) supporting IEEE 1364 VCD: `$timescale`, `$date`, `$version`, nested `$scope`/`$upscope`, `$var` (including `[msb:lsb]` slices and alias IDs), `$enddefinitions`, `$dumpvars`/`$dumpall`/`$dumpoff`/`$dumpon`, `#time`, scalar (`0!`/`1!`/`x!`/`z!`), vector (`b...`), and `real` (`r...`) changes.
- Tolerates Verilator, Icarus Verilog, GHDL, and PulseView quirks; collects non-fatal warnings without blocking render.

### Native Pure-Julia FST Reader (`fst.jl`)

- Decodes GTKWave's FST binary format directly with zero external binaries:
  - **Header (`FST_BL_HDR`)**, **Geometry (`FST_BL_GEOM`)**, **Hierarchy (`FST_BL_HIER` / `FST_BL_HIER_LZ4` / `FST_BL_HIER_LZ4DUO`)**, and **Value-Change blocks (`FST_BL_VCDATA` / `FST_BL_VCDATA_DYN_ALIAS` / `FST_BL_VCDATA_DYN_ALIAS2`)**.
  - Uses macOS `/usr/lib/libz.1.dylib` for zlib/gzip streams (matching Ladder's `code/kate.jl`) plus compact pure-Julia **LZ4 block** and **FastLZ** decompressors.
  - Populates the exact same `WaveDB` structure as VCD so all downstream rendering, cursors, decoders, and sheet hooks are format-agnostic.

### Protocol Decoders (`decode.jl`)

Pure-Julia state machines operating on `WaveDB` traces and emitting typed `BusTransaction` spans (`t_start`, `t_end`, `label`, `kind`, `fields`, `error`) rendered as color-coded overlay lanes and exported as tables:

- **SPI:** `clk`, `mosi`, `miso`, optional `cs` (active-low/high), `mode` 0–3 (`CPOL`/`CPHA`), bit width (default 8), MSB/LSB order → byte/word frames grouped by CS assertion.
- **I2C:** `scl`, `sda` → START / Repeated-START / STOP, 7-bit & 10-bit addresses + R/W, ACK/NACK badges, and data bytes grouped per transaction.
- **UART:** single line (`tx`/`rx`), explicit baud or auto-baud from shortest pulse, 5–9 data bits, parity (`none`/`even`/`odd`), stop bits, polarity → hex/ASCII byte frames plus parity/framing-error flags.
- **Auto-suggest:** The `+ Decode` menu pre-fills likely pin mappings whenever common signal names (`sclk`/`mosi`/`miso`/`cs`, `scl`/`sda`, `tx`/`rx`) exist.

## 3. WaveDrom Engine, Direct Editing & Shared Skia/SVG Renderer

### WaveDrom Parser & Surgical Rewriter (`wavedrom.jl`)

- **Full JSON5 / JS-Object DSL:** Supports unquoted keys, single/double quotes, trailing commas, `//` & `/* */` comments, plus `${name}` substitution from Ladder page sheets/sums.
- **Supported Spec Features:**
  - `signal` array with nested named groups `["Group", { ... }]` and `{}` spacers.
  - Complete wave alphabet: clocks (`p`, `P`, `n`, `N`, `l`, `L`, `h`, `H`), 4-state & weak logic (`0`, `1`, `x`, `z`, `u`, `d`), colored data bricks (`=`, `2`–`9`) consuming `data` (array or space-delimited string), `.` continuations, and `|` gap squiggles.
  - Per-signal `period` & `phase`, `node` anchors + `edge` arrows (`~>`, `->`, `<->`, `-|>`, `~-`, etc. with labels), `head`/`foot` (`text`, `tick`, `tock`, `every`), and `config.hscale`.
- **Source-Span Preservation:** Every `wave` string, `data` entry, signal object, and group records exact source byte offsets so direct edits surgically rewrite only the modified token—preserving comments, formatting, and `${name}` expressions verbatim.

### Direct Manipulation on WaveDrom (`diagram_view.jl`)

- **Click / Drag Cycles:** Clicking a cycle selects it and toggles `0 ↔ 1` (or press `0`/`1`/`x`/`z`/`p`/`n`/`=`/`.`/`|` while selected); dragging across cycles paints a clean leading character plus `.` continuations so the source stays idiomatic.
- **Data Labels & Colors:** Double-clicking a data brick edits its label inline; right-clicking offers brick color (`=`/`2`–`9`), insert/delete cycle, or add/remove signal.
- **Row Reorder:** Dragging a signal's left label handle reorders signals in the source array.
- **Undo/Redo:** Each edit commits one clean undoable transaction to Ladder's buffer/file history.

### Shared Native Skia + SVG Renderer (`draw.jl`)

- A single drawing layer targets both **Skia** (for 60 fps interactive views) and clean standalone **SVG** (for Export SVG/PNG and `block_html`/`embed_html`), adapting automatically to Ladder's active theme (`Paper`, `Sepia`, `Night`).
- **Shared Primitives:**
  - Crisp 1-bit logic waveforms with rising/falling clock arrows, subtle vertical grid ticks, diagonal hatching for `x`, dashed center-line for `z`, and beveled hexagonal bricks for buses/data with auto-elided labels.
  - Analog step/linear trace drawing for `real` VCD/FST signals.
  - Color-coded **decoder lanes** (chevron badges for SPI bytes, I2C `START`/`ADDR`/`ACK`/`NACK`/`DATA`/`STOP`, UART frames & framing errors).
  - Smooth Bézier & orthogonal `edge` timing arrows with background-haloed labels so annotations stay legible across signals.

## 4. Interactive Views, Reactive Integration, Error Handling & Testing

### Interactive `.vcd` / `.fst` Viewer (`wave_view.jl`)

Shared widget for standalone `.vcd`/`.fst` files (`page_covers = true`) and ` ```view ` embeds:

- **Layout:** Collapsible left `$scope` signal tree (with search filter, width/kind badges, click to toggle traces; auto-loads the first 12 signals on open) + signal gutter (name, right-click radix `hex`/`bin`/`dec`/`signed`/`ascii`/`analog`, drag-to-reorder, live value at cursor) + 60 fps zoomable waveform canvas (⌘-scroll/pinch zoom, pan, `f` fit, `[`/`]` edge-step).
- **Dual Measurement Cursors (`A` & `B`):** Click places **A** (with magnetic edge-snap near transitions); Shift/Option-click or drag places **B**. Top bar displays `A`, `B`, `Δt`, `1/Δt` frequency (SI units), plus edge count and duty cycle of the selected signal in `[A, B]`.
- **Protocol Decoder Bar:** `+ Decode` adds SPI, I2C, or UART lanes inline (auto-suggesting pins from signal names). Clicking a decoded frame highlights/zooms its time span.
- **Toolbar:** Capture summary pill (`14 signals · 0–42.5 µs · 1 ns`), fit, tree toggle, `+ Decode`, **Export…** (`SVG`, `PNG`, `CSV`), and fullscreen toggle for embeds.

### Interactive WaveDrom View (`diagram_view.jl`)

Used for ` ```wavedrom ` blocks (`can_fill = true`, `block_outline`) and standalone `.wavedrom` files:

- **Modes:** **Diagram** (default, direct click-to-edit) | **Split** (live editable source alongside the interactive diagram).
- **Toolbar:** Signal/cycle pill, `hscale` zoom, **Export…** (`SVG`, `PNG`), and fullscreen toggle.

### Reactive Ladder Integration (`view.jl`)

- **`view` embed options for `.vcd`/`.fst`:** Supports `signals:`, `range:` (`10us..45us`), `cursors:` (`12.5us, 20.5us`), `radix:`, and `decode:` (`spi(...)`, `i2c(...)`, `uart(...)`) so Markdown docs can pin a focused window and decoder configuration.
- **Live Tables (`embed_tables` / `block_tables!`):**
  - `.vcd`/`.fst`: one decoded-transactions table per active decoder (`spi`, `i2c`, `uart`) plus a signal/timing summary table (`Signal`, `Width`, `Transitions`, `At A`, `At B`, `Freq`, `Duty`).
  - `wavedrom`: signals table and timing-edges table.
- **Live Names (`embed_names` / `block_names` + version counter):** Exposes `wave_duration`, `wave_signals`, `cursor_a`, `cursor_b`, `cursor_dt`, `cursor_freq`, `bus_frames`, `bus_errors`, and per-signal `<sig>_freq`/`<sig>_duty` to Ladder inline sums and `sheet` blocks.
- **HTML & Commands:** `block_html`/`embed_html` emit themed SVGs; Insert menu gets `"Timing diagram (WaveDrom)"`; palette registers `new_wavedrom!`, `export_wave_svg!`, `export_wave_png!`, `export_wave_csv!`.

### Error Handling & Testing Strategy

- **Error Handling:**
  - Malformed WaveDrom JSON5 keeps the last valid diagram dimmed with a line/column diagnostic pill (and gutter marker in Split mode).
  - Truncated or quirky VCD files parse all valid prefix data and display a non-blocking warning badge; corrupt/unsupported FST blocks or decoder mismatches show clear inline diagnostics without crashing.
- **Tests (`Wave.lad/test/` + Ladder `test/extensions_dir_test.jl`):**
  1. **`Wave.lad/test/vcd_test.jl`:** Scalar/vector/real parsing, nested `$scope`, aliases, `$timescale` units, malformed-input tolerance, `value_at` / `prev_edge` / `next_edge` / `pixel_summary`.
  2. **`Wave.lad/test/fst_test.jl`:** Built-in FST fixture writer covering `FST_BL_HDR`, `FST_BL_GEOM`, `FST_BL_HIER` (zlib + LZ4), and `FST_BL_VCDATA` (zlib + LZ4 + FastLZ, 1-bit + multi-bit + real + aliases), verifying exact `WaveDB` parity against equivalent VCD.
  3. **`Wave.lad/test/decode_test.jl`:** Synthetic waveforms for SPI (modes 0–3, CS framing, MSB/LSB), I2C (7-bit write/read, repeated START, NACK), and UART (explicit + auto-baud, even/odd parity, framing error detection).
  4. **`Wave.lad/test/wavedrom_test.jl`:** JSON5 parsing, `${name}` injection, surgical click/drag/label/reorder edits preserving comments & formatting, and SVG validity.
  5. **`Wave.lad/test/integration_test.jl`:** End-to-end inside Ladder (`.vcd` & `.fst` levels, ` ```wavedrom ` block + edit/undo, ` ```view ` embed + `embed_tables`/`embed_names`/`embed_html`, light/dark render checks) + Ladder's `test/extensions_dir_test.jl` verifying `KNOWN_EXTENSIONS`.
