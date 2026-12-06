# Wave Extension (`Wave.lad`) Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (or superpowers:subagent-driven-development) to implement this plan task-by-task.

**Goal:** Build the standalone `Wave.lad` Ladder extension (at `/Users/jake/Desktop/JuliaLang/Wave.lad`, symlinked at `~/.kip/repos/jkroso/Wave.lad`) and register it in Ladder's `KNOWN_EXTENSIONS`, providing a 100% pure-Julia waveform engine (`WaveDB`, VCD reader, native FST reader, SPI/I2C/UART decoders), an editable JSON5 WaveDrom timing diagram engine, a shared native Skia/SVG renderer, interactive `.vcd`/`.fst` and WaveDrom views, and full Ladder reactive integration.

**Architecture:**
1. Register `Wave.lad` in Ladder core's `KNOWN_EXTENSIONS` (`window/startup_page.jl`) and update `test/extensions_dir_test.jl`—all file-view, embed, syntax, and block hooks already exist in Ladder core.
2. Build a unified pure-Julia waveform core (`db.jl`, `vcd.jl`, `fst.jl`, `decode.jl`) where both IEEE 1364 `.vcd` files and GTKWave binary `.fst` files (using macOS `/usr/lib/libz.1.dylib` + pure-Julia LZ4 & FastLZ block decoders) load into the same columnar `WaveDB` store with binary-search lookup, zoom density aggregation, and SPI/I2C/UART protocol decoders.
3. Build the JSON5 WaveDrom parser + source-span surgical rewriter (`wavedrom.jl`) and shared Skia + SVG renderer (`draw.jl`), then wire interactive views (`wave_view.jl`, `diagram_view.jl`), syntax highlighting (`syntax.jl`), examples, and Ladder hooks (`view.jl` `__init__()` + `main.jl` `start(Ladder)`).

**Tech Stack:** Pure Julia (Kip `@use`, `Prospects.jl`, `UI.jl`, `Skia`, `MiniFB`, `URI.jl/FS`, `Colors`, `/usr/lib/libz.1.dylib`), Ladder's `ext_kit.jl`. Follow `@julia` skill conventions (2-space indent, no `_` prefixes on private functions, concise one-liners, always `--project=/Users/jake/Desktop/JuliaLang/Ladder` when running Julia).

---

### Task 1: Register `Wave.lad` in Ladder Core & Scaffold `Wave.lad` Repo

**Files:**
- Modify: `/Users/jake/Desktop/JuliaLang/Ladder/window/startup_page.jl:441-454`
- Modify: `/Users/jake/Desktop/JuliaLang/Ladder/test/extensions_dir_test.jl:127`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/.gitignore`
- Symlink: `~/.kip/repos/jkroso/Wave.lad -> /Users/jake/Desktop/JuliaLang/Wave.lad`

**Step 1: Update `test/extensions_dir_test.jl` to expect `"Wave.lad"`**

In `/Users/jake/Desktop/JuliaLang/Ladder/test/extensions_dir_test.jl:127`, append `"Wave.lad"` to the expected `KNOWN_EXTENSIONS` vector:
```julia
@test [c.name for c in K.KNOWN_EXTENSIONS] == [
  "Mail.lad", "Media.lad", "X.lad", "Centient.lad", "ArchLang.lad",
  "TSCircuit.lad", "Geo.lad", "Binary.lad", "Beam.lad", "Dyad.lad",
  "WireViz.lad", "Wave.lad",
]
```

**Step 2: Run test to verify it fails**

Run: `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/extensions_dir_test.jl`
Expected: FAIL on `KNOWN_EXTENSIONS` list mismatch.

**Step 3: Add `Wave.lad` to `KNOWN_EXTENSIONS` in `window/startup_page.jl`**

Append to `KNOWN_EXTENSIONS` in `/Users/jake/Desktop/JuliaLang/Ladder/window/startup_page.jl`:
```julia
  ExtensionChoice("Wave.lad", "github.com/jkroso/Wave.lad", "digital timing diagrams, VCD/FST waveforms & bus decoding"),
```

**Step 4: Run test to verify it passes**

Run: `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/extensions_dir_test.jl`
Expected: PASS.

**Step 5: Scaffold `Wave.lad` git repository & Kip symlink**

```bash
mkdir -p /Users/jake/Desktop/JuliaLang/Wave.lad/test /Users/jake/Desktop/JuliaLang/Wave.lad/examples
cd /Users/jake/Desktop/JuliaLang/Wave.lad && git init
printf ".DS_Store\n*.tmp\n" > /Users/jake/Desktop/JuliaLang/Wave.lad/.gitignore
mkdir -p ~/.kip/repos/jkroso
ln -sfn /Users/jake/Desktop/JuliaLang/Wave.lad ~/.kip/repos/jkroso/Wave.lad
```

**Step 6: Commit both repos**

Commit `window/startup_page.jl` + `test/extensions_dir_test.jl` in `Ladder`, and `.gitignore` in `Wave.lad`.

---

### Task 2: `WaveDB` Columnar Waveform Store & VCD Streaming Reader

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/db.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/vcd.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/test/vcd_test.jl`

**Step 1: Write the failing test (`Wave.lad/test/vcd_test.jl`)**

Cover:
- `Timescale` parsing & SI formatting (`1ns`, `10ps`, `100fs`, `1us`, `format_time(12_500, -9) == "12.5 µs"`, `parse_time_spec("10us", -9) == UInt64(10_000)`).
- IEEE 1364 VCD parsing:
  - `$date`, `$version`, `$timescale`, nested `$scope`/`$upscope` (`top.spi`, `top.cpu`), `$var` with `[7:0]` bit-slice suffix, shared alias codes pointing to the same canonical `Trace`.
  - `$dumpvars`, `#0`, `#10`, scalar changes (`0!`, `1!`, `x!`, `z!`), multi-bit binary vectors (`b10100101 "`, `b0 "`, `b1x0z "` left-padded to width, and `> 64`-bit wide vectors), and `real` changes (`r3.14159 #`).
  - Malformed/truncated VCD tail produces non-fatal warnings while preserving all valid prefix transitions.
- Queries on `Trace` / `WaveDB`:
  - `value_at(trace, t)` exact & between timestamps (`searchsortedlast`), returning 4-state `BitVal` / `(val, xz)` / wide string / `Float64`.
  - `format_value(trace, idx, radix)` across `:hex`, `:bin`, `:dec`, `:sdec`, `:ascii`, `:analog` (including `x`/`z` handling).
  - `prev_edge(trace, t)` and `next_edge(trace, t)`.
  - `signal_stats(trace, t0, t1, timescale)` returning transition count, frequency, and duty cycle.
  - `pixel_summary(trace, t0, t1, n_cols)` collapsing dense multi-transition bins accurately.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/vcd_test.jl`
Expected: FAIL (`db.jl` / `vcd.jl` missing).

**Step 3: Implement `db.jl` and `vcd.jl`**

- `db.jl`:
  - `@Enum SignalKind wire reg real event string`
  - `@Enum Radix hex bin dec sdec ascii analog`
  - `Timescale(factor::Int, exponent::Int)` (e.g. `10 ns` → `factor=10, exponent=-9`), `time_seconds(ts, t)`, `format_time(t, ts)`, `format_freq(hz)`, `parse_time_spec(text, ts)`.
  - `Scope(name, kind, children, signal_ids)` and `Signal(index, trace_id, name, full_name, width, kind, default_radix)`.
  - `Trace(id, width, kind, times::Vector{UInt64}, bits::Vector{UInt8}, vals::Vector{UInt64}, xz::Vector{UInt64}, wide::Vector{String}, reals::Vector{Float64})`.
  - `WaveDB(timescale, t_start, t_end, root, signals, traces, by_name, warnings, meta)`.
  - `push_bit!`, `push_vec!`, `push_real!` (deduplicating redundant identical values at the same timestamp).
  - `value_at`, `index_at`, `prev_edge`, `next_edge`, `format_value`, `signal_stats`, `pixel_summary`, `find_signal(db, query)`.
- `vcd.jl`:
  - Fast byte-buffer scanner (`parse_vcd(bytes::Vector{UInt8})` and `read_vcd(path::AbstractString)`).
  - Handles header declarations (`$timescale`, `$date`, `$version`, `$scope`, `$upscope`, `$var`, `$enddefinitions`) and body (`$dumpvars`, `$dumpall`, `$dumpoff`, `$dumpon`, `$comment`, `#timestamp`, `0`/`1`/`x`/`z`/`X`/`Z`, `b`/`B`, `r`/`R`).
  - Left-pads short binary strings per IEEE 1364 (`'0'` unless MSB is `'x'`/`'z'`, in which case MSB extends).

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/vcd_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `db.jl`, `vcd.jl`, `test/vcd_test.jl` in `Wave.lad`.

---

### Task 3: Native Pure-Julia FST Binary Reader (zlib + LZ4 + FastLZ)

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/fst.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/test/fst_test.jl`

**Step 1: Write the failing test (`Wave.lad/test/fst_test.jl`)**

Cover:
- Pure-Julia **LZ4 block** round-trip / decompression tests (literals, match copies, overlapping RLE matches, extended length bytes `>= 15`).
- Pure-Julia **FastLZ** level-1 & level-2 decompression tests.
- `libz` zlib & gzip decompression helpers (`zlib_inflate`, `gzip_inflate`).
- Built-in minimal FST fixture writer (`write_test_fst`) generating valid GTKWave FST files exercising:
  - `FST_BL_HDR` (timescale, start/end time, var/scope counts, writer string).
  - `FST_BL_GEOM` (1-bit, 8-bit vector, 80-bit wide vector, `real` float64).
  - `FST_BL_HIER` (gzip), `FST_BL_HIER_LZ4`, and `FST_BL_HIER_LZ4DUO` with nested scopes and signal aliases.
  - `FST_BL_VCDATA` and `FST_BL_VCDATA_DYN_ALIAS` / `FST_BL_VCDATA_DYN_ALIAS2` with zlib, LZ4, and FastLZ packed streams, initial value frame, delta-varint timestamps, 1-bit toggles, multi-bit vectors, and `real` values.
- Parity test: verify `parse_fst(bytes)` produces the exact same `WaveDB` scopes, signals, timestamps, and values as `parse_vcd(equivalent_vcd)`.
- Error handling: truncated header, bad magic/block length, or unknown section type returns a clear error/diagnostic without crashing.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/fst_test.jl`
Expected: FAIL (`fst.jl` missing).

**Step 3: Implement `fst.jl`**

- Compression layer:
  - `LIBZ = Sys.isapple() ? "/usr/lib/libz.1.dylib" : "libz"` with `inflate_zlib(src, out_len)` and `inflate_gzip(src)` via `inflateInit2_` (`windowBits = 15 + 32` for auto gzip/zlib).
  - `lz4_decompress(src::AbstractVector{UInt8}, uncompressed_len::Int)::Vector{UInt8}`.
  - `fastlz_decompress(src::AbstractVector{UInt8}, uncompressed_len::Int)::Vector{UInt8}`.
- FST binary decoding:
  - Big-endian header/section reader (`FST_BL_HDR = 0`, `FST_BL_VCDATA = 1`, `FST_BL_BLACKOUT = 2`, `FST_BL_GEOM = 3`, `FST_BL_HIER = 4`, `FST_BL_VCDATA_DYN_ALIAS = 5`, `FST_BL_HIER_LZ4 = 6`, `FST_BL_HIER_LZ4DUO = 7`, `FST_BL_VCDATA_DYN_ALIAS2 = 8`).
  - LEB128 unsigned & signed varint readers (`read_uleb128`, `read_sleb128`).
  - Geometry table, hierarchy stream (`FST_ST_VCD_SCOPE`, `FST_ST_VCD_UPSCOPE`, `FST_VT_VCD_*` + alias resolution), and value-change blocks (initial frame bits, position table with dynamic-alias chains, time table, per-signal value-change chains).
  - Public entrypoints: `parse_fst(bytes::Vector{UInt8})::WaveDB`, `read_fst(path::AbstractString)::WaveDB`, plus unified `read_waveform(path::AbstractString)::WaveDB` dispatching on `.vcd` vs `.fst`.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/fst_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `fst.jl` and `test/fst_test.jl` in `Wave.lad`.

---

### Task 4: SPI, I2C & UART Protocol Decoders

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/decode.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/test/decode_test.jl`

**Step 1: Write the failing test (`Wave.lad/test/decode_test.jl`)**

Cover:
- **SPI (`decode_spi`):**
  - All 4 modes (`mode=0..3`, covering CPOL ∈ `{0,1}` × CPHA ∈ `{0,1}`), MSB-first and LSB-first, 8-bit and 16-bit words, active-low `cs_n` framing (two separate transactions separated by CS high), MOSI-only and full-duplex MOSI+MISO.
- **I2C (`decode_i2c`):**
  - 7-bit write transaction (`START` → `0x48 W` + `ACK` → `0x01` + `ACK` → `0xA5` + `ACK` → `STOP`).
  - Combined write-then-read with Repeated START and final `NACK` before `STOP`.
  - NACKed address flagged with `error = true`.
- **UART (`decode_uart`):**
  - 8N1 ASCII `"Hi\n"` at explicit `baud = 115200` and with `baud = 0` (auto-baud from shortest pulse).
  - 8E1 (even parity) valid frame vs injected parity-error frame (`error = true`), and missing stop-bit framing error (`error = true`).
- **Config parser & auto-suggest:**
  - `parse_decode_spec("spi(clk=sclk, mosi=mosi, miso=miso, cs=cs_n, mode=0)")` and `i2c(...)` / `uart(...)`.
  - `suggest_decoders(db)` auto-detecting SPI/I2C/UART signal sets from common names.
  - `decoder_table(lane, timescale)` producing clean `Vector{Vector{String}}` rows for Ladder `embed_tables`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/decode_test.jl`
Expected: FAIL (`decode.jl` missing).

**Step 3: Implement `decode.jl`**

- Types: `BusSpan(t_start, t_end, label, detail, kind, error, fields::Dict{String,String})`, `DecoderConfig(protocol::Symbol, name::String, pins::Dict{Symbol,String}, params::Dict{Symbol,Any})`, `DecodedLane(config, spans, error_count, warning)`.
- `decode_spi`, `decode_i2c`, `decode_uart`, `run_decoder(db, cfg)`, `parse_decode_spec(text)`, `suggest_decoders(db)`, `decoder_table(lane, timescale)`.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/decode_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `decode.jl` and `test/decode_test.jl` in `Wave.lad`.

---

### Task 5: WaveDrom JSON5 Parser, Timing Model & Surgical Source Rewriter

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/wavedrom.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/test/wavedrom_test.jl`

**Step 1: Write the failing test (`Wave.lad/test/wavedrom_test.jl`)**

Cover:
- JSON5 parsing: unquoted keys, single-quoted and double-quoted strings, trailing commas, `//` and `/* */` comments, nested groups `["SPI", { name: "clk", wave: "p...." }, { name: "mosi", wave: "x.345.x", data: ["CMD", "ADDR", "DATA"] }]`, `{}` spacers.
- `${name}` substitution from `given::Dict{String,Any}` (e.g. `period: ${div}` or data labels `"${freq}"`).
- Full wave alphabet resolution (`p`/`P`/`n`/`N`/`l`/`L`/`h`/`H`/`0`/`1`/`x`/`z`/`u`/`d`/`=`/`2`–`9`/`.`/`|`), `period`, `phase`, `node` anchor coordinate computation, `edge` arrow parsing (`a~>b t_su`, `a->b`, `a<->b`, `a-|>b`, `a-~>b`), `head`/`foot` (`text`, `tick`, `tock`, `every`), `config.hscale`.
- Surgical edits preserving comments & formatting verbatim:
  - `set_wave_cycle(src, signal_idx, cycle_idx, ch)` toggling a single cycle (and handling `.` continuation splitting cleanly so following cycles stay unchanged!).
  - `paint_wave_span(src, signal_idx, c0, c1, ch)` writing `ch` followed by `.` continuations.
  - `set_data_label(src, signal_idx, data_idx, new_label)` updating both array `data: [...]` and space-separated string `data: "A B C"` forms.
  - `insert_wave_cycle` / `delete_wave_cycle` and `reorder_signal(src, from_idx, to_idx)`.
- Error diagnostics: malformed JSON5 returns `(nothing, ParseDiagnostic(message, line, col))` cleanly without throwing.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/wavedrom_test.jl`
Expected: FAIL (`wavedrom.jl` missing).

**Step 3: Implement `wavedrom.jl`**

- Span-preserving JSON5 recursive-descent parser (`JVal` carrying `start_byte`, `end_byte`, `line`, `col`).
- `WaveDromSignal`, `WaveDromGroup`, `WaveDromEdge`, `WaveDromHeader`, `WaveDromDoc`, `WaveDromDiag`.
- `parse_wavedrom(src; given=Dict{String,Any}())` returning `(doc, diag)`.
- Surgical source editors (`set_wave_cycle`, `paint_wave_span`, `set_data_label`, `insert_wave_cycle`, `delete_wave_cycle`, `reorder_signal`) using recorded byte spans.
- Table/name extractors (`wavedrom_tables(doc)`, `wavedrom_names(doc)`).

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/wavedrom_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `wavedrom.jl` and `test/wavedrom_test.jl` in `Wave.lad`.

---

### Task 6: Shared Native Skia & SVG Renderer (`draw.jl`)

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/draw.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/test/draw_test.jl`

**Step 1: Write the failing test (`Wave.lad/test/draw_test.jl`)**

Cover:
- Theme palette resolution for Ladder light (`Paper`), warm (`Sepia`), and dark (`Night`) palettes.
- `wavedrom_svg(doc; palette=...)`: emits well-formed `<svg ...>...</svg>` containing `<path>`, `<polygon>`, `<text>` for clocks (with rising/falling arrows), 1-bit transitions, `x` hatching, `z` center-line, colored data bricks with labels, group brackets, `head`/`foot` ticks, and `edge` Bézier arrows with haloed labels.
- `waveform_svg(db, rows, lanes, t0, t1; cursors=..., palette=...)`: emits well-formed `<svg>` for VCD/FST captures with 1-bit, multi-bit hex/bin/ascii buses, `real` analog traces, SPI/I2C/UART decoded lanes, time ruler, and dual cursors `A`/`B`.
- Off-screen Skia raster render smoke test (`Skia.sk_surface_new_raster` → `draw_wavedrom!` and `draw_waveform!`) confirming non-blank pixels in both light and dark themes and verifying hit-testing helpers (`hit_wavedrom_cycle`, `hit_wave_row`, `x_to_time` / `time_to_x`).

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/draw_test.jl`
Expected: FAIL (`draw.jl` missing).

**Step 3: Implement `draw.jl`**

- Unified color palette builder `wave_palette(pal)` derived from Ladder's `FALLBACK_PALETTE` / active theme (`bg`, `ink`, `dim`, `line`, `wave_hi`, `wave_bus`, `wave_x`, `wave_z`, `brick_fills` for `=`/`2`–`9`, `cursor_a`, `cursor_b`, `lane_start`, `lane_addr`, `lane_data`, `lane_ack`, `lane_err`).
- Shared geometry & layout helpers (`WaveDromLayout`, `WaveCanvasLayout`, `hit_wavedrom_cycle`, `hit_wave_row`, `time_to_x`, `x_to_time`).
- Dual-backend emitters:
  - Skia painters: `draw_wavedrom!(canvas, doc, rect, pal; selected=..., hover=..., hscale=...)` and `draw_waveform!(canvas, db, state, rect, pal)`.
  - SVG emitters: `wavedrom_svg(doc; pal=...)` and `waveform_svg(db, state; pal=...)`.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/draw_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `draw.jl` and `test/draw_test.jl` in `Wave.lad`.

---

### Task 7: Interactive Views (`wave_view.jl`, `diagram_view.jl`) & Syntax Highlighting (`syntax.jl`)

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/syntax.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/wave_view.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/diagram_view.jl`

**Step 1: Implement `syntax.jl`**

- Lightweight `Language` definitions for `wavedrom` (JSON5 keys, wave string literals, comments, numbers, `${name}` placeholders) and `vcd` (`$scope`/`$var`/`$timescale`/`$end` directives, `#timestamps`, `b...` vectors).

**Step 2: Implement `wave_view.jl`**

- `WaveRow(signal_idx, radix)` and `WaveView` mutable UI widget supporting both standalone `.vcd`/`.fst` files (`standalone=true`, `page_covers=true`) and ` ```view ` embeds (`standalone=false`, configured by `signals:`, `range:`, `cursors:`, `radix:`, `decode:`):
  - Collapsible left `$scope` tree with live search box and click-to-toggle signal checkboxes (auto-selects up to 12 signals on initial load if `signals:` not given).
  - Signal gutter with right-click radix menu (`Hex`, `Binary`, `Decimal`, `Signed`, `ASCII`, `Analog`, `Remove`), drag-to-reorder, and live formatted value at Cursor A (or hover).
  - Interactive Skia canvas: wheel/⌘-scroll/pinch zoom around pointer, drag/scroll pan, `f` zoom-to-fit, `[`/`]` prev/next edge on selected signal, click places Cursor A (with magnetic snap within 6 px of an edge), Shift/Option-click or B-handle drag places Cursor B.
  - Top toolbar: capture pill (`N signals · duration · timescale`), cursor readout (`A`, `B`, `Δt`, `freq`, selected duty/edges), tree toggle, Fit, `+ Decode` popup (SPI/I2C/UART with auto-suggested pins), `Export…` (SVG/PNG/CSV), and fullscreen button for embeds.
  - Reactive accessors: `wave_embed_tables(view)`, `wave_embed_names(view, stem)`, `wave_embed_html(view)`, version bump counter on cursor/decoder/reload changes.

**Step 3: Implement `diagram_view.jl`**

- `WaveDromView` mutable UI widget supporting ` ```wavedrom ` fenced blocks (`can_fill=true`, `block_outline`) and standalone `.wavedrom` files:
  - Modes: `Diagram` (default) | `Split` (side-by-side editable source + interactive diagram).
  - Direct manipulation: click cycle to select/toggle `0 ↔ 1`, keyboard `0`/`1`/`x`/`z`/`p`/`P`/`n`/`N`/`=`/`2`–`9`/`.`/`|`/`Delete` on selected cycle, drag across cycles to paint clean `ch...` runs, double-click data brick for inline label editing, right-click context menu (brick colors, insert/delete cycle, add/remove signal), drag left row handle to reorder signals.
  - Surgical write-back via `wavedrom.jl` committing single undoable edits to Ladder's buffer/file, plus `reload`/`leave` hooks for clean view ↔ text undo handoff.
  - Toolbar: signal/cycle pill (or dimmed last-valid diagram + line:col error badge on parse error), Diagram/Split toggle, `hscale` `-`/`+`, `Export…` (SVG/PNG), and fullscreen toggle.

**Step 4: Verify compilation of all modules**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder -e '@use "/Users/jake/Desktop/JuliaLang/Wave.lad/wave_view"; @use "/Users/jake/Desktop/JuliaLang/Wave.lad/diagram_view"; @use "/Users/jake/Desktop/JuliaLang/Wave.lad/syntax"; println("ok")'`
Expected: prints `ok` with zero errors.

**Step 5: Commit**

Commit `syntax.jl`, `wave_view.jl`, `diagram_view.jl` in `Wave.lad`.

---

### Task 8: Ladder Hooks (`view.jl`, `main.jl`), Examples & End-to-End Integration Tests

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/view.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/main.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/README.md`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/examples/spi_flash.vcd`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/examples/i2c_sensor.fst`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/examples/bus_timing.wavedrom`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/examples/timing_spec.md`
- Create: `/Users/jake/Desktop/JuliaLang/Wave.lad/test/integration_test.jl`
- Modify: `/Users/jake/Desktop/JuliaLang/Ladder/pages/settings/startup.md` (tick `[x] [Wave](~/.kip/repos/jkroso/Wave.lad)`)
- Modify: `/Users/jake/Desktop/JuliaLang/Ladder/.ladder/engineering-extensions.md` (tick `Wave.lad`)

**Step 1: Implement `view.jl` and `main.jl`**

- `view.jl` (`__init__()` + `start(Ladder)`):
  - Define file types `VcdFile`, `FstFile`, `WaveDromFile` and dispatch `file_object`, `has_file_view`, `file_view_label`, `file_preview`, `file_embed`, `embed_names`, `embed_names_version`, `embed_tables`, `embed_html`.
  - Register `wavedrom` block in `Ladder.BLOCKS` (`block_make`, `block_name`, `block_icon`, `block_insert`, `block_html`, `block_tables!`, `block_names`, `block_names_version`, `block_names_whole`, `block_safe = true`, `can_fill = true`, `block_outline`).
  - Register `wavedrom` and `vcd` syntax languages via `register_language!`.
  - Register palette commands: `new_wavedrom!`, `export_wave_svg!`, `export_wave_png!`, `export_wave_csv!`.
- `main.jl`: exports `start(Ladder)` delegating to `view.jl`.

**Step 2: Create rich examples (`examples/`)**

- `spi_flash.vcd`: realistic 1 MHz SPI flash read capture (`sclk`, `cs_n`, `mosi`, `miso`, `state[2:0]`, `vcc` real).
- `i2c_sensor.fst`: valid binary FST capture (generated via our FST builder) of an I2C temperature sensor write+repeated-start read transaction.
- `bus_timing.wavedrom`: SPI/memory timing diagram with clocks, colored data bricks, groups, and `edge` setup/hold arrows.
- `timing_spec.md`: end-to-end Ladder showcase page combining a ` ```wavedrom ` block driven by `${name}` page values, ` ```view ` embeds of `spi_flash.vcd` (with `decode: spi(...)` & cursors) and `i2c_sensor.fst` (with `decode: i2c(...)`), and a live Ladder `sheet` + `filter` consuming the decoded bus tables and cursor timing metrics.

**Step 3: Write and run `Wave.lad/test/integration_test.jl`**

Test inside a real off-screen Ladder `Editor` window:
- Opening `.vcd` and `.fst` files at waveform level + switching levels (`bits ↔ hex ↔ text ↔ waveform` for `.vcd`; `bits ↔ hex ↔ waveform` for `.fst`).
- Opening `.wavedrom` file and rendering ` ```wavedrom ` block in Markdown; click-to-edit a cycle, verify source update, and `⌘Z` undo restores original source cleanly.
- Rendering `timing_spec.md` with ` ```view ` embeds (`signals:`, `range:`, `cursors:`, `decode:`), confirming `embed_tables` feeds Ladder tables, `embed_names` feeds inline sums/sheets, and `block_html`/`embed_html` emit valid SVGs.
- Off-screen screenshot verification in both light (`Paper`) and dark (`Night`) themes.

Run all tests:
```bash
julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/vcd_test.jl
julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/fst_test.jl
julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/decode_test.jl
julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/wavedrom_test.jl
julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/draw_test.jl
KIP_FROZEN=1 julia -O0 --threads=2,1 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Wave.lad/test/integration_test.jl
KIP_FROZEN=1 julia -O0 --threads=2,1 --project=/Users/jake/Desktop/JuliaLang/Ladder test/extensions_dir_test.jl
```
Expected: ALL PASS.

**Step 4: Commit & update Ladder tracking docs**

- Commit all `Wave.lad` files.
- Tick `Wave.lad` in `/Users/jake/Desktop/JuliaLang/Ladder/.ladder/engineering-extensions.md` and enable `[x] [Wave](~/.kip/repos/jkroso/Wave.lad)` in `/Users/jake/Desktop/JuliaLang/Ladder/pages/settings/startup.md` (git-ignored).
