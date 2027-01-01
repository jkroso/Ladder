# Editor performance

> The web engine moved from `web/` in Ladder to `Interface/Web/` in UI.jl on 2026-12-27. A path here like `web/style.jl` is now `Interface/Web/style.jl` there. `web/agent.jl`, `web/browser_menu.jl` and `web/hiddenpage.jl` are still in Ladder.

The first two stages make edits cheaper while keeping the current line array. Stage 3 reduces the layout data retained for offscreen code. A change of text storage comes later, once measurements isolate its cost.

## 1. Share edit ranges across consumers (implemented)

[Buffer](../buffer.jl) records the last 64 edits as whole-line ranges. Each entry contains both revision stamps, the old and new line counts, the number of unaffected lines at either end, and a flag for changes that can affect earlier Markdown. The log contains no document text. Undo grouping and analysis have different lifetimes, so even characters typed in one undo group get individual records.

A consumer calls `change_since(b, version, rows)` with the revision and length it last processed. The answer describes a **conservative** range. For example, if the first 12 and last 20 rows survive an edit, recompute rows 13 through `length(b.lines) - 20`. When several edits intervene, the smallest prefix and suffix across those edits are safe. This includes everything between two distant carets. A consumer that needs the exact changed lines can use `unchanged(b, version, previous_lines)`. It checks the boundaries first, including the case where a new line is inserted before an intact line.

- Stamps are shared across buffers. Follow the recorded revisions instead of subtracting stamp values.
- A gap, a mismatched length or an expired entry gives `nothing`. Rebuild or compare against a saved snapshot. A cache shared by path must also allow for different new buffers starting at revision zero.
- Undo, redo and external refresh invalidate the chain. Code that replaces a document directly must assign a fresh version. Never edit `b.lines` behind the buffer without advancing its version.
- [File layout](../files/long_file.jl), [page layout](../page/page_layout.jl) and [name lookup](../code/code_names.jl) can use the same journal at different rates. Some consumers still keep line snapshots for fallback. The journal is bounded independently of those snapshots.

## 2. Reuse Markdown and syntax state (implemented)

[Markdown classification](../markdown.jl) uses the same scanner for full and incremental reads. It backs up to a boundary outside a quote or block. It can stop in the unchanged suffix once both the old and new scans are outside a block and a quote. An ordinary edit within one line of fenced code can keep its existing kind. If the affected kinds match, the old vector survives. When kinds change, the classifier copies the unchanged ends into a new vector so earlier consumers can still read the old one.

A closing `%%` or `$$` can activate an earlier opener. Front matter can become valid after a later key or delimiter changes. These cases take a conservative full path. Foreign and sandboxed pages also keep the full classification and policy checks.

The multiline scanner starts with the saved state entering the edit. It stops when it reaches unchanged text and kinds with the same incoming state. It shares the old quote vector until a value changes, since layout still needs the old colours for comparison. The Markdown layout cache checks the incoming syntax state as well as the text. Deleting a triple quote must recolour a following line even if that line's text stayed identical.

C, C++ and Arduino code is read by tree-sitter, a whole block or file at a time: see [code/tree.jl](../code/tree.jl). After an edit it reads only the part that changed, and only the lines that it now reads in another way get new colours. These can be above the edit. So for these languages the layout compares every line of a piece that it keeps, and not only the piece's first line. A letter typed in a sketch of 1,867 lines costs about 1 ms more than before.

This leaves some linear costs. Inserting a row can move array entries. Changing a kind or a quote can require a new array. An unclosed fence can affect the entire remaining document. A repeated full-frame layout still visits lines outside the viewport.

### How to measure

Run these from the repository root.

```sh
KIP_FROZEN=1 julia -O0 --project=. test/benchmarks/incremental.jl
KIP_FROZEN=1 julia -O0 --project=. test/incremental_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/docstring_colour_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/long_page_test.jl
KIP_FROZEN=1 julia -O0 --project=. test/long_file_test.jl
```

The benchmark warms each buffer, then takes the median of 51 insert/delete pairs. Each operation reads line kinds and multiline state. Typing is grouped. The timing excludes drawing, independent undo snapshots and the rest of the UI. Compare the same script, Julia version, flags and input files on both revisions. Check retained memory separately from cumulative allocation.

A local Julia 1.13.4 run with `-O0` measured the following medians against `16c32567`. These are favourable cases where a single-line edit leaves the surrounding syntax intact.

| Workload | Before | After | Allocated bytes before → after |
|---|---:|---:|---:|
| Markdown, 10,000 lines | 3,192 µs | 3.2 µs | 5,878,848 → 1,536 |
| `pdf/view.jl`, 7,080 lines | 84.9 µs | 2.5 µs | 191,936 → 2,752 |
| Ten copies of that source, 70,800 lines | 782 µs | 2.4 µs | 1,740,032 → 2,560 |

A separate hidden-window run measured typing and deleting a character, with one full frame per key. On a 1,862-line Markdown document with 50 tables and 100 code blocks, mean time across ten pairs changed from 17.55 to 17.10 ms and allocations fell from 8,743 to 8,205 KiB per pair. On `pdf/view.jl`, the mean across 15 pairs went from 10.88 to 10.98 ms and allocations fell from 4,602 to 4,416 KiB. Markdown width changes took 6.82 ms versus 6.49 ms previously. Treat small timing differences in a single run as inconclusive. Full-frame costs remain the priority for stages 3 and 4.

## 3. Virtualize source-file layout (implemented)

[FileLayout](../editor_type.jl) exposes one item per source line. [The layout builder](../files/long_file.jl) uses it for monospaced code files with at least 512 lines. Short files, proportional fonts, Markdown and byte views keep the existing layout. Inline diffs that need extra vertical space can still build a full item vector.

- Each chunk holds up to 128 lines. Uniform rows need only a pitch. Chunks with wrapped rows also store local line bottoms. The index stores cumulative line counts and heights, so drawing and hit testing can locate rows without constructing intervening flows.
- Widths and heights are exact under the existing layout rules. Unicode, tabs and ambiguous word breaks still use the full measurement path. There is no later refinement that could shift the viewport.
- An edit reuses complete chunks before and after the changed span, including shifted chunks. A change to multiline string state can invalidate more rows. Changes to font, width, zoom, indentation or wrapping rebuild the index.
- Quick and syntax-coloured flows share a 512 KiB estimated payload budget per layout. Text and incoming quote state key the cache, so identical rows can share flows. A single oversized entry bypasses it. The estimate includes text and segment storage. Dictionary capacity and allocator overhead can increase the measured total. Closing a tab removes its layout from the editor's cache.
- A single ASCII edit that preserves row height and chunk width can update the snapshot in place. Other edits still copy a vector of string references. Large edits, a file full of complex lines and UI code that explicitly iterates the entire layout remain worth profiling.

[Long-file tests](../test/long_file_test.jl) compare line breaks and geometry with full measurement at three widths, exercise chunk boundaries and shifted edits, and check cache growth after walking the file. Keep tables, live blocks, folds and columns on the existing Markdown path until there is a separate index for overlapping items and multi-line blocks.

### Source layout measurements

Run `KIP_FROZEN=1 julia -O0 --project=. test/benchmarks/source_layout.jl` from the repository root. The [benchmark](../test/benchmarks/source_layout.jl) opens a temporary copy of `pdf/view.jl` in a 1200 × 800 hidden window. For the baseline, run the same script in a checkout of `c8f80a4`. Both runs reached buffer row 7,081, including the final empty line.

| Measurement | Wrap off, before → after | Wrap on, before → after |
|---|---:|---:|
| Initial retained bytes | 2,656,384 → 157,992 | 3,074,166 → 244,875 |
| Retained bytes at end of scroll | 3,451,475 → 628,189 | 3,586,398 → 561,082 |
| Layout rebuild, allocated bytes | 4,423,536 → 1,537,248 | 4,785,104 → 2,170,880 |
| Layout rebuild, ms | 3.26 → 2.28 | 3.64 → 3.06 |
| First frame with empty layout cache, ms | 9.88 → 8.66 | 9.75 → 9.54 |
| Steady frame, ms | 5.37 → 5.70 | 5.45 → 5.55 |
| Scroll frame, ms | 6.47 → 6.43 | 6.20 → 6.21 |
| Type and delete, ms | 13.96 → 13.14 | 13.11 → 12.76 |
| Half width and restore, ms | 6.76 → 4.47 | 11.70 → 11.43 |
| Jump to end and back, ms | 9.78 → 9.83 | 9.20 → 9.16 |

Retained bytes use `Base.summarysize` for the layout and flow dictionary, subtracting shared source lines. These snapshots exclude native allocations and other editor state. Both caches periodically evict entries, so the end-of-scroll figure depends on where the scroll stops. Timings are warm medians over 15 samples or one full pass in 650 px steps for scrolling. The first-frame measurement excludes process startup and compilation. Baseline and candidate ran concurrently on the same machine. The clearest wins are memory and rebuilding layout. Steady frames were slightly slower and scroll times were similar.

## 4. Invalidate UI regions selectively (implemented)

Ladder uses UI.jl's `inputs` methods to describe what changes a component's geometry. The window still processes input, timers, live controls and background updates every frame. The renderer paints the frame using any geometry it can reuse.

| Region | What it reuses | What invalidates it |
|---|---|---|
| [Markdown layout](../page/page_layout.jl) | The last ordinary text item vector after checking that every row has a matching static flow (including footnote-stamped rows) | Buffer or version, selection and markup state, footnote stamp, typography, available space, mode, cache reset or code reload |
| [Document](../page/page_draw.jl) | Visible static text blocks (`Paragraph`, `Heading`, `List`, `Quote`, `CodeBlock`, `Rule`) keyed by monotonic block sequence, including unchanged blocks across scroll and on rich Markdown pages with tables or live blocks | Edit, width/theme/look/colour change, wide-code layout change, or block replacement |
| [Source selection](../page/caret_glide.jl) | One set of visible selection rectangles in a virtual file | Revision, endpoints, viewport, width or page origin. The caret and highlight colour are painted afresh. |
| [Outline](../agent/pane.jl) | Heading entries (skipped on prose-only edits via `change_since`), heading rows per outline and fold set, positions per layout, incremental chunked word counts, and viewport-sliced guide polyline rendering | Heading/fence/code edits, folds, layout changes, or scroll range changes |
| [Sidebar](../window/tabs.jl) and [toolbar](../window/top_bar.jl) | Virtualized visible tab rows (even when the active tab holds folder files), cached tab string paths, pure git-aware inactive tab labels (`TabLabel`), and simple toolbar buttons | Hover, state, text, shortcuts, git marks/tallies, available room and colours. Agent activity, extension buttons and waiting indicators keep their own refresh paths. |
| [Command palette](../window/palette.jl) and [panel shadows](../look.jl) | Visible choice/command rows, offscreen cached `PaletteFrost` blurred backdrop, and device-pixel-aligned cached offscreen overlays for `PaletteLens`, `OutlineShadow`, and sidebar `page_shadow` | Query, selection, theme, geometry, scroll, buffer state, or backdrop changes |
| [Incremental page analysis](../code/givers.jl) | Incremental `inline_lines`, pointer-identity `block_instances`, and `change_since`-guarded `name_givers`, `given_and_sums`, `page_bounds`, and `TitlePathState` outline/stat caches | Edits touching fences, code blocks, headings, inline `!` sums, or `BLOCKS` changes |

The Markdown eligibility check runs on a repeat frame, so consecutive edits don't pay for a separate scan. Tables, live nodes, columns, embedded pages, slides and inline diffs retain their own layout paths while sibling static text blocks on the same page still reuse their geometry via per-block `inputs`. Preserve the document's child list on cache hits; block selection and hit testing use that list even when the displayed pixels are identical.

[Region tests](../test/regions_test.jl) compare cached Markdown, rich Markdown, sidebar, palette, and code frames pixel for pixel against frames with UI.jl skipping disabled and the editor's flow cache cleared. They also check block identity, scrolling, editing, undo, selection placement, popup row invalidation, and incremental outline/word-count parity.

### Frame measurements

Run `KIP_FROZEN=1 julia -O0 --project=. test/benchmarks/regions.jl`. It measures 25 warm samples in a hidden 1200 × 800 window on 1,500 Markdown sections (`text.md`), a copy of `pdf/view.jl` (`code.jl`), and 40 open tabs with the sidebar visible (`1.md`). A typing pair inserts and deletes a character with a frame per key. Allocation counts measure Julia allocations per operation, separate from retained memory and native graphics resources.

A local Julia 1.13.4 run with `-O0` measured the following medians comparing initial Stage 4 (`inputs`-only region skipping) against the completed Stage 4 (adding per-block rich-Markdown caching, 40-tab virtualization, viewport-sliced outline drawing, incremental word/outline/inline/giver analysis, and offscreen Skia backdrop/shadow caching):

| Workload | Initial Stage 4 | Completed Stage 4 | Allocated bytes before → after |
|---|---:|---:|---:|
| `text.md` layout | 0.011 ms | 0.015 ms | 2,128 → 2,144 |
| `text.md` idle | 4.052 ms | 3.255 ms | 1,097,584 → 496,608 |
| `text.md` scroll | 5.148 ms | 4.643 ms | 1,300,880 → 555,040 |
| `text.md` typing pair | 29.745 ms | 12.753 ms | 22,274,000 → 3,563,728 |
| `text.md` palette | 12.710 ms | 6.376 ms | 1,260,304 → 690,992 |
| `code.jl` idle | 3.851 ms | 4.022 ms | 737,520 → 552,848 |
| `code.jl` typing pair | 11.396 ms | 12.652 ms | 3,991,440 → 3,622,608 |
| `code.jl` palette | 11.553 ms | 7.676 ms | 899,680 → 746,800 |
| `1.md` (40 tabs) idle | 6.952 ms | 4.730 ms | 1,224,608 → 724,880 |
| `1.md` (40 tabs) scroll | 7.564 ms | 4.777 ms | 1,224,608 → 724,880 |
| `1.md` (40 tabs) typing pair | 14.988 ms | 10.072 ms | 2,514,736 → 1,510,384 |
| `1.md` (40 tabs) palette | 13.664 ms | 8.289 ms | 1,402,400 → 934,432 |

With `describe` (~0.7 ms) and `layout` (~0.2 ms) now well under 1 ms on steady frames, the remaining ~2.3–3.0 ms steady-frame floor is full-window CPU Skia repainting in UI.jl/MiniFB.jl.

## 5. Stage 5 architectural upgrades (implemented)

With Stage 4 idle `describe` and `layout` under 1 ms, Stage 5 addressed the remaining bottlenecks across `MiniFB.jl`, `UI.jl`, and `Ladder`: full-window CPU rasterization, GPU-retained compositing, chunked Markdown virtualization, top-level chrome memoization + zero-scan ticks + incremental `_rects`, and typed per-buffer caches + world-age-cached extension dispatch.

### 5.1 Dirty-rect repainting and scroll-blit compositing (`MiniFB.jl` / `UI.jl` / `Ladder`)

- **Retained pixel buffer + dirty-rect clipping.** [MiniFB.jl/skia.jl](../../MiniFB.jl/skia.jl) retains the previous frame buffer (`cpu_valid`) and clips Skia painting to the planned dirty rectangles (`clip_dirty!`). [UI.jl/Interface/draw.jl](../../UI.jl/Interface/draw.jl) builds structural `NodeSnap` trees (with double-buffered O(1) `SnapCache` reuse for unchanged `ConcreteRect` subtrees and fast style hashing), diffs against the previous frame, merges dirty rects without L-shaped area blow-up, and skips painting entirely when `dirty` is empty.
- **Scroll-blit for `Scroll` viewports.** When a `Scroll` shifts by `Δoffset` with matching rigid children (`try_scroll_blit!`, `finalize_scroll_blit!`), `MiniFB.jl` shifts the overlapping pixels in-place (`blit_cpu_rect!` via C `memmove` or `blit_gpu_rect!` via GPU FBO snapshot with `SK_BLEND_MODE_SRC`), trims opaque full-height side panels (`Sidebar`, `OutlinePane`) and top/bottom overlays, and repaints only the newly exposed band and floating overlays.
- **Fine-grained custom-draw invalidation.** `paint_key`, `paint_bounds`, `paint_dirty`, and `tool_draws` protocols in [UI.jl/Interface/abstract.jl](../../UI.jl/Interface/abstract.jl) let custom-drawn nodes (`Document`, `OutlineLine`, `Sidebar`, `PaletteLens`, `PaletteFrost`, `CodePicker`, `Icon`, `SVG`, `Tipped`) report exact dirty bounds (e.g., <0.04% screen area on caret blink, a strip as wide as the outline's line goes in when its dot moves).

### 5.2 GPU-retained offscreen FBO and GPU-resident overlays (`MiniFB.jl` / `Ladder`)

- **Retained GPU FBO surface.** Live macOS windows already use GPU-backed Skia over OpenGL (`gr_direct_context_make_gl`, preserving compatibility with `ModernGL` in `cad/gl.jl` and `UI.jl` 3D views since `Skia.jl` lacks C-API Metal bindings). [MiniFB.jl/skia.jl](../../MiniFB.jl/skia.jl) now maintains a retained GPU-backed offscreen FBO (`GPU.retained` via `sk_surface_make_surface`), supports GPU-to-GPU dirty-rect and scroll-blit updates (`blit_gpu_rect!`), and exposes `current_gpu_ctx`.
- **GPU-resident offscreen overlays.** [look.jl](../look.jl) (`make_offscreen_surface`, bounded `OVERLAY_CACHE`) and [window/palette.jl](../window/palette.jl) (`PaletteFrost`) create GPU-backed offscreen surfaces when `current_gpu_ctx[] != C_NULL`, keying caches by `(tag, UInt(current_gpu_ctx[]))` so blurred backdrops and shadows composite without CPU readback.

### 5.3 Chunked virtualization for rich Markdown (`PageLayout`)

- **Chunked local-coordinate layout.** [PageChunk and PageLayout](../editor_type.jl) (`<: AbstractVector{Item}`) partition eligible Markdown pages (≥256 lines) into ~64-line chunks storing chunk-local line indices (`1..lines`) and chunk-local `top` offsets (`0px..height`), indexed by cumulative `ends`, `line_ends`, and `bottoms` prefix arrays for O(log chunks) `getindex`, `page_item_at_line`, `page_top_of_line`, and `page_row` queries.
- **O(edited chunks) incremental updates.** On edits, inserts, or deletes in [page/page_layout.jl](../page/page_layout.jl), untouched static prefix and suffix `PageChunk`s are reused by reference without shifting or reallocating their `Item`s, re-laying out only the dirty chunk(s) and rebuilding the ~120-element prefix-sum arrays. Idle and scroll frames return the existing `PageLayout` instance in O(1).

### 5.4 Event-driven invalidation, chrome memoization, and incremental `_rects`

- **Incremental reusable `_rects`.** [UI.jl/Interface/draw.jl](../../UI.jl/Interface/draw.jl) replaces per-frame `delete!(_rects, id)` with a reusable `RectIndex` that skips re-indexing when the `ConcreteRect` scene identity is unchanged and reuses its backing `IdDict` storage via `empty!` when dirty.
- **Top-level chrome memoization.** `TopBar` ([window/bar_row.jl](../window/bar_row.jl)), `Sidebar` ([window/tabs.jl](../window/tabs.jl)), `OutlinePane`, and `OutlineLine` ([agent/pane.jl](../agent/pane.jl)) implement `inputs` so idle, scrolling, typing, and palette frames reuse their geometry and `ConcreteRect` subtrees without rebuilding 40-tab lists or top-bar rows.
- **Zero-scan idle ticks.** `pdf_tick!` ([pdf/pdf_view.jl](../pdf/pdf_view.jl)), `video_tick!` ([video/video_view.jl](../video/video_view.jl)), `image_tick!` ([image/image_view.jl](../image/image_view.jl)), `file_checks_tick!` ([blocks/check_view.jl](../blocks/check_view.jl)), and `session_tick!` ([agent/pane.jl](../agent/pane.jl)) short-circuit without scanning `e.nodes` or allocating temporary vectors when their subsystems are inactive.

### 5.5 Concrete typed caches and world-age-cached extension dispatch

- **Typed per-buffer `PageCache` and `FlowStore`.** [buffer.jl](../buffer.jl) and [editor_type.jl](../editor_type.jl) move hot per-document caches (plain/code/file flow dicts, notes, inline lines, spelling, `PlainCache`, `TextRegion`, `PageLayout`, `Laid`, `visible_blocks`, `selection_boxes`, `page_names`) onto a concrete `PageCache` struct on `Buffer`, guarded by `FlowStore.gen` (with `FlowStore(false)` isolating secondary column/wide-block widths) and `Editor.states::IdDict{DataType,Any}`. Closing a tab releases its `PageCache` automatically.
- **World-age-cached hook dispatch.** [shared.jl](../shared.jl) adds `HookCache` and `hook_is_default` (2-slot zero-allocation inline cache keyed by `Base.get_world_counter()` and argument types), wired into `window_view`, `side_menu`, `bread_crumb`, `entry_marks`, `tab_summary`, `folder_view`, `page_side`, `text_side`, `page_foot`, `page_covers`, `page_edited`, `page_top`, `page_margin`, `page_fills`, `page_bottom`, and `lists_files` to skip `Base.invokelatest` when no custom extension overrides the default method.

### Stage 5 measured results

Warm medians from `KIP_FROZEN=1 julia --project=. test/benchmarks/regions.jl` (default optimization, 25 samples, 1200 × 800 hidden window):

| Workload | Pre-Stage 5 (full repaint) | After 5.1 + 5.2 | After 5.1 – 5.5 | Allocated bytes (5.1 – 5.5) |
|---|---:|---:|---:|---:|
| `text.md` layout | 0.015 ms | 0.007 ms | 0.006 ms | 2,176 |
| `text.md` idle | 4.92 ms | 1.30 ms | 1.025 ms | 767,408 |
| `text.md` scroll | 15.65 ms | 3.57 ms | 3.309 ms | 1,215,600 |
| `text.md` typing pair | 14.37 ms | 9.34 ms | 6.936 ms | 2,807,104 |
| `text.md` palette | 9.57 ms | 1.82 ms | 1.264 ms | 973,136 |
| `code.jl` layout | 0.015 ms | 0.007 ms | 0.005 ms | 1,616 |
| `code.jl` idle | 5.20 ms | 1.35 ms | 0.930 ms | 910,944 |
| `code.jl` scroll | 18.08 ms | 4.89 ms | 4.211 ms | 2,194,960 |
| `code.jl` typing pair | 14.22 ms | 9.91 ms | 8.415 ms | 5,060,064 |
| `code.jl` palette | 9.48 ms | 1.74 ms | 1.267 ms | 1,118,416 |
| `1.md` (40 tabs) layout | 0.015 ms | 0.010 ms | 0.007 ms | 2,672 |
| `1.md` (40 tabs) idle | 6.53 ms | 1.95 ms | 1.623 ms | 1,052,592 |
| `1.md` (40 tabs) scroll | 6.32 ms | 1.84 ms | 1.479 ms | 1,052,592 |
| `1.md` (40 tabs) typing pair | 9.54 ms | 5.45 ms | 4.113 ms | 2,298,528 |
| `1.md` (40 tabs) palette | 10.67 ms | 2.24 ms | 1.814 ms | 1,273,152 |

## 6. Stage 6 architectural refinements (implemented)

Building on Stage 5, Stage 6 tightened frame-level caching, Skia FFI overhead, source/table block granularity, and background/budgeted analysis across `MiniFB.jl`, `UI.jl`, and `Ladder`:

1. **Bucketed source blocks and cross-edit static block reuse (`Ladder`).** [page/page_draw.jl](../page/page_draw.jl) splits visible source/text lines (`:code`, `:text`) into 4-line aligned blocks (`CODE_BUCKET = 4`) so typing or scrolling only rebuilds affected buckets instead of an entire visible block, and allows `reuse_block` to reuse unchanged static `Paragraph`, `Heading`, `List`, `CodeBlock`, and `Rule` blocks across edits (updating shifted `top` coordinates in-place and dropping `b.version` from static block `inputs`).
2. **`SkTextBlob` caching, cached `SkiaFont.metrics`, and scratch `sk_paint_t` (`MiniFB.jl` / `UI.jl` / `Ladder`).** [MiniFB.jl/skia.jl](../../MiniFB.jl/skia.jl) caches font metrics on `SkiaFont` (zero C FFI per text draw), maintains a bounded main-thread `TextBlobHandle` cache (4,096 entries, pinning `SkiaFont` to prevent pointer recycling, finalized via `sk_textblob_unref`), and provides reusable `with_fill_paint` / `with_stroke_paint` helpers wired through `MiniFB.jl/skia.jl`, `UI.jl/Interface/draw.jl`, `UI.jl/Interface/Semantic/SVG.jl`, and `page/page_extras.jl`.
3. **`paint_key_pure` and stationary/caret-blink `Editor`/`Page`/`Document`/`TopBar` memoization (`UI.jl` / `Ladder`).** [UI.jl/Interface/abstract.jl](../../UI.jl/Interface/abstract.jl) and [UI.jl/Interface/draw.jl](../../UI.jl/Interface/draw.jl) add `paint_key_pure(node)` so `Icon`, `SVG`, and `Tipped` subtrees hit `SnapCache` in O(1). [window/windows.jl](../window/windows.jl), [window/bar_row.jl](../window/bar_row.jl), and [page/page_draw.jl](../page/page_draw.jl) add `inputs` on `Editor`, `Page`, and `Document` and replace `isempty(BAR_PARTS)` with `STD_BAR_PARTS` + `!in_browser(b.path)` so built-in bar hooks no longer disable `Editor` and `TopBar` memoization on local files.
4. **Incremental `notes(e)` and zero-alloc empty `inline_codes` (`Ladder`).** [buffer.jl](../buffer.jl) and [page/page_extras.jl](../page/page_extras.jl) maintain `PageCache.notes_lines` incrementally via `change_since` so prose edits skip full-document footnote scans; [page/peek_cards.jl](../page/peek_cards.jl) returns a shared `EMPTY_INLINE_CODES` vector when a page has no inline `!` sums.
5. **`tab_place` cache and active-tab `TabLabel` memoization (`Ladder`).** [window/tabs.jl](../window/tabs.jl) adds a bounded 512-entry directory cache for `tab_place` (avoiding repeated `git_top`/`relpath` work) and extends `inputs(::TabLabel)` to memoize the active tab when unhovered and `files !== nothing`.
6. **Static Markdown `Grid` chunks in `PageLayout` (`Ladder`).** [editor_type.jl](../editor_type.jl), [page/page_layout.jl](../page/page_layout.jl), [shared.jl](../shared.jl), and [rich.jl](../rich.jl) track per-chunk `grids::Int` on `PageChunk`, check `table_view` via `TABLE_VIEW_HOOK` (`hook_is_default`), mark pure static Markdown tables eligible for prefix/suffix chunk reuse (shifting `Grid.rows` on line inserts/deletes), and hoist `has_pic` scans out of `grid`'s per-cell loop.
7. **Frame-budgeted spellcheck and off-thread large-file outline parsing (`Ladder`).** [page/page_extras.jl](../page/page_extras.jl) returns a shared `NO_MISSPELLINGS` vector for unchecked lines and caps uncached main-thread `NSSpellChecker` calls to `SPELL_FRAME_BUDGET = 4` lines per frame on live open windows (scheduling immediate progressive follow-up frames while remaining synchronous in headless tests). [code/code_names.jl](../code/code_names.jl) and [agent/pane.jl](../agent/pane.jl) add `file_bounds_async` to parse ≥512-line Julia files off the UI thread on live multi-threaded windows.
8. **Native Metal Skia backend (blocked upstream).** Inspecting the prebuilt `Skia_jll` `libskia.dylib` shows C++ `GrMtl*` internals are linked, but no C-API Metal entry points (`gr_direct_context_make_metal`, `gr_backendrendertarget_new_mtl`) are exported and no C++ headers are shipped; live windows therefore continue using the Stage 5 GPU-retained OpenGL Skia backend (`gr_direct_context_make_gl`) until `Skia_jll`/`Skia.jl` expose Metal C-API bindings.

### Stage 6 measured results

Warm medians from `KIP_FROZEN=1 julia --project=. test/benchmarks/regions.jl` (uncontended, 25 samples, 1200 × 800 hidden window):

| Workload | Stage 5 (5.1 – 5.5) | Stage 6 | Allocated bytes (Stage 5 → Stage 6) |
|---|---:|---:|---:|
| `text.md` layout | 0.006 ms | 0.006 ms | 2,176 → 2,192 |
| `text.md` idle | 1.025 ms | 0.698 ms | 767,408 → 691,952 |
| `text.md` scroll | 3.309 ms | 3.169 ms | 1,215,600 → 1,232,256 |
| `text.md` typing pair | 6.936 ms | 6.687 ms | 2,807,104 → 2,585,376 |
| `text.md` palette | 1.264 ms | 1.224 ms | 973,136 → 961,024 |
| `code.jl` layout | 0.005 ms | 0.005 ms | 1,616 → 1,632 |
| `code.jl` idle | 0.930 ms | 0.858 ms | 910,944 → 898,784 |
| `code.jl` scroll | 4.211 ms | 4.049 ms | 2,194,960 → 1,898,528 |
| `code.jl` typing pair | 8.415 ms | 9.136 ms | 5,060,064 → 4,489,184 |
| `code.jl` palette | 1.267 ms | 1.327 ms | 1,118,416 → 1,115,632 |
| `1.md` (40 tabs) layout | 0.007 ms | 0.008 ms | 2,672 → 2,688 |
| `1.md` (40 tabs) idle | 1.623 ms | 1.310 ms | 1,052,592 → 1,023,248 |
| `1.md` (40 tabs) scroll | 1.479 ms | 1.305 ms | 1,052,592 → 1,023,248 |
| `1.md` (40 tabs) typing pair | 4.113 ms | 4.260 ms | 2,298,528 → 2,239,136 |
| `1.md` (40 tabs) palette | 1.814 ms | 1.869 ms | 1,273,152 → 1,247,712 |

## 7. Stage 7 direct-drawn text, caret-glide dirty rects, and dynamic-leaf fast path (implemented)

Profiling post-Stage-6 frame stages revealed three dominant remaining costs: 390–695 per-token `Text`/`Box`/`Row`/`Column` UI elements in text viewports, `:always` full-window invalidation triggered by the 70 ms caret glide on every keystroke (`dirty = -1`), and full-tree `snap_node` walks on unchanged scenes. Stage 7 addressed all six profiled bottlenecks across `MiniFB.jl`, `UI.jl`, and `Ladder`:

1. **Direct Skia painting for plain `Flow` text blocks (`Ladder`).** [page/page_draw.jl](../page/page_draw.jl) renders static plain-text `Paragraph`, `Heading`, `List`, `Quote`, `CodeBlock`, and `Rule` blocks (no inline widgets, to-do checkboxes, chips, highlights, or footnote superscripts) as single leaf `Box` nodes painted directly in Skia (`SkiaDraw.text` using cached `SkTextBlob`s + `SkiaFont.metrics` + scratch `SkPaint`), with `paint_key_pure(::DirectBlock) = true` for O(1) `SnapCache` and scroll-blit matching. Collapses scene element counts on `code.jl` from ~600–695 down to ~207–232 and cuts allocations by 35–53%.
2. **Line-scoped and caret-glide dirty rects on `Document` (`Ladder`).** [page/caret_glide.jl](../page/caret_glide.jl) splits `Document`'s `paint_key` into environment vs. revision/caret/glide state, computes tight bounding rects for gliding carets (`doc_caret_info`) instead of returning `:always` during `e.by_step` / 70 ms caret glides, and returns line-scoped dirty bands (`doc_line_band`) for single-line edits without height, line-count, or syntax-state shifts—turning typing repaints from full-window (`dirty = -1`) to single-band (`dirty = 1`).
3. **Custom-leaf fast path in `plan_paint!` and cached `elements` (`UI.jl`).** [UI.jl/Interface/draw.jl](../../UI.jl/Interface/draw.jl) records dynamic nodes (`!paint_key_pure` custom leaves, `Scroll`, `Image`) on `WindowSnap` alongside cached `elements` counts, allowing `try_fast_plan_paint!` to verify unchanged `prev.scene === scene` frames in O(dynamic leaves) without walking or reallocating `NodeSnap` trees, and skips `follow!` allocation when no popups are open.
4. **O(1) comment fast path in `file_bounds` and stable `OutlinePane` entries (`Ladder`).** [code/code_names.jl](../code/code_names.jl) short-circuits same-line-count pure `#` comment edits in `file_bounds` in-place (skipping 7k-line copies, `JuliaSyntax.parseall`, and `part_names`), and [agent/pane.jl](../agent/pane.jl) reuses unchanged `Vector{Entry}` by identity in `page_outline` so `OutlinePane` stays memoized across comment and function-body edits.
5. **Shared text-width measurement cache (`MiniFB.jl` / `UI.jl`).** [MiniFB.jl/skia.jl](../../MiniFB.jl/skia.jl) adds a bounded 8,192-entry main-thread `measure_width` cache wired into `measure_text` and [UI.jl/Interface/Specific/main.jl](../../UI.jl/Interface/Specific/main.jl) to eliminate redundant `sk_font_measure_text` C calls.
6. **Sidebar hover guard and `PanelEdge` memoization (`Ladder`).** [window/tabs.jl](../window/tabs.jl) replaces `w.mouse[1] <= wide + 12px` with `ishovered(s)` in `inputs(::Sidebar)` (so default `(0, 0)` mouse coordinates no longer disable sidebar memoization) and [window/sidebar.jl](../window/sidebar.jl) adds `inputs(::PanelEdge) = ()`.

### Stage 7 measured results

Warm medians from `KIP_FROZEN=1 julia --project=. test/benchmarks/regions.jl` (uncontended, 25 samples, 1200 × 800 hidden window):

| Workload | Pre-Stage 5 | Stage 6 | Stage 7 | Allocated bytes (Stage 6 → Stage 7) |
|---|---:|---:|---:|---:|
| `text.md` layout | 0.015 ms | 0.006 ms | **0.005 ms** | 2,192 → 2,192 |
| `text.md` idle | 4.92 ms | 0.698 ms | **0.570 ms** | 691,952 → 509,056 |
| `text.md` scroll | 15.65 ms | 3.169 ms | **2.630 ms** | 1,232,256 → 953,472 |
| `text.md` typing pair | 14.37 ms | 6.687 ms | **3.690 ms** | 2,585,376 → 1,781,088 |
| `text.md` palette | 9.57 ms | 1.224 ms | **1.035 ms** | 961,024 → 781,664 |
| `code.jl` layout | 0.015 ms | 0.005 ms | **0.004 ms** | 1,632 → 1,632 |
| `code.jl` idle | 5.20 ms | 0.858 ms | **0.427 ms** | 898,784 → 423,792 |
| `code.jl` scroll | 18.08 ms | 4.049 ms | **2.623 ms** | 1,898,528 → 974,576 |
| `code.jl` typing pair | 14.22 ms | 9.136 ms | **2.809 ms** | 4,489,184 → 2,585,136 |
| `code.jl` palette | 9.48 ms | 1.327 ms | **0.899 ms** | 1,115,632 → 646,256 |
| `1.md` (40 tabs) layout | 0.015 ms | 0.008 ms | **0.006 ms** | 2,688 → 2,688 |
| `1.md` (40 tabs) idle | 6.53 ms | 1.310 ms | **1.271 ms** | 1,023,248 → 1,019,248 |
| `1.md` (40 tabs) scroll | 6.32 ms | 1.305 ms | **1.228 ms** | 1,023,248 → 1,019,248 |
| `1.md` (40 tabs) typing pair | 9.54 ms | 4.260 ms | **3.663 ms** | 2,239,136 → 2,188,608 |
| `1.md` (40 tabs) palette | 10.67 ms | 1.869 ms | **1.853 ms** | 1,247,712 → 1,260,192 |

## 8. Stage 8 end-to-end scene reuse, `SnapCache` fix, incremental analysis, and allocation pruning (implemented)

Profiling post-Stage-7 frames revealed four major remaining bottlenecks: (1) `same_scene` hit rate was `0%` on every idle and palette frame because `ToolButton`, `Title`, `Mode`, `ListTree`, `TextInput`, and `CommandPalette` lacked `inputs(...)`, defeating `resolve_layout` caching and `try_fast_plan_paint!`; (2) `UI.jl`'s `grow_heights!` cleared `cui.reused = false` before checking `cui.height == cui.final_height`, giving `SnapCache` a `0%` hit rate; (3) non-comment edits in large Julia files still rebuilt `part_names` + `copy(lines)` + `code_places` (~750 KB) and scanned all 7k–9k lines in `file_checks_tick!` and `has_comments`; and (4) hashing 30–61 element `inputs` tuples plus per-node `ambient` closures allocated ~55–100 KB on every idle frame. Stage 8 addressed all of these across `UI.jl` and `Ladder`:

1. **`SnapCache` reuse fix, `resolve_layout` position skip, `inline_tag`, `refresh!` `reuse!` safety, and zero-alloc `signature`/`ambient` (`UI.jl`).**
   - [UI.jl/Interface/Specific/main.jl](../../UI.jl/Interface/Specific/main.jl) preserves `cui.reused = true` in `grow_heights!` when `cui.height == cui.final_height`, enabling `SnapCache` O(1) subtree reuse in `snap_node`.
   - [UI.jl/Interface/draw.jl](../../UI.jl/Interface/draw.jl) skips redundant full-tree `position!(geo, cui)` walks in `resolve_layout` when `ws.scene === cui` and `scroll_offsets_unchanged(ws)`, and replaces closure-allocating `any(n -> same(n, node), ...)` in `ambient` / `ishovered` with a zero-alloc `hovered_in` loop.
   - [UI.jl/Interface/abstract.jl](../../UI.jl/Interface/abstract.jl) adds `inline_tag` (used by `TreeItem` in [UI.jl/Interface/Semantic/ListTree.jl](../../UI.jl/Interface/Semantic/ListTree.jl)) so hit-test tag nodes recurse into real `SemanticUI` children during `adopt_inline!`, fixes `refresh!` via `relink!` so unmemoized children whose `describe` calls `reuse!` on their own root stay linked in memoized parents, and adds iterative `hash_inputs` for large `inputs` tuples.
   - [UI.jl/Interface/Semantic/ListTree.jl](../../UI.jl/Interface/Semantic/ListTree.jl) adds an optional `memo_key` for `inputs(::ListTree)`, and [UI.jl/Interface/Semantic/TextInput.jl](../../UI.jl/Interface/Semantic/TextInput.jl) adds `inputs(::TextInput)` (with `pure_look`) and moves caret-blink `redraw_in!` out of `describe` into `paint_key`.
2. **Full idle and command-palette scene reuse (`Ladder`).**
   - [window/top_bar.jl](../window/top_bar.jl), [window/title_path.jl](../window/title_path.jl), [code/levels_view.jl](../code/levels_view.jl), [window/tabs.jl](../window/tabs.jl), [window/palette.jl](../window/palette.jl), [window/windows.jl](../window/windows.jl), and [page/page_draw.jl](../page/page_draw.jl) complete `inputs` coverage across `ToolButton` (`:panel`/`:right_panel`), `Title`, `Mode`, `Sidebar`/`ListTree`, `CommandPalette`/`PaletteBar`/`PaletteCatch`/`PaletteFrost`/`PaletteLens`, `Editor` (including stationary `:commands` palette and folder-theme invalidation), and `Document` (dropping output-only `e.shown`/`e.spill` and avoiding redundant `unlist!` on cache-hit `layout!`).
   - [window/tabs.jl](../window/tabs.jl) marks `paint_key_pure(::TabItem) = true` (removing 40 tab nodes from `WindowSnap.dynamic`), drops `dirty(b)` from `sidebar_inputs` (since `TabLabel` tracks dirty state per tab, keeping `Sidebar` and `ListTree` memoized across keystrokes), and folds large `inputs` tuples (`Editor`, `TopBar`, `Sidebar`, `TabLabel`) via chunked `hash(...)` while avoiding per-frame allocations in `tab_tally_words`, `tab_folder`, `agents`, `julia_part`, and `Mode`.
3. **In-place `file_bounds` identity fast path, incremental `file_checks_tick!` / `has_comments`, and clip-culled overlays (`Ladder`).**
   - [code/code_names.jl](../code/code_names.jl) checks `bound_matches` / `same_part_names` on same-line-count edits in `file_bounds` and updates `old.lines` + `ps` in place when top-level definitions are unchanged, returning `old.found` by identity (`===`) so `part_names`, `copy(lines)`, `code_places`, and `OutlinePane` all stay O(1).
   - [blocks/check_view.jl](../blocks/check_view.jl) (`file_checks_tick!`) and [page/page_extras.jl](../page/page_extras.jl) (`has_comments`) update their line indices incrementally via `change_since` instead of scanning the whole buffer on every keystroke.
   - [code/julia_levels.jl](../code/julia_levels.jl) (`draw_numbers`) and [page/page_extras.jl](../page/page_extras.jl) (`annotate`) clip-cull against `Skia.sk_canvas_get_local_clip_bounds` (with direct `FileLayout` iteration in `draw_numbers`), and [window/title_path.jl](../window/title_path.jl) shares `EMPTY_ENTRIES` in `focus_parts`.

### Stage 8 measured results

Warm medians from `KIP_FROZEN=1 julia --project=. test/benchmarks/regions.jl` (uncontended, 25 samples, 1200 × 800 hidden window):

| Workload | Pre-Stage 5 | Stage 7 | **Stage 8** | Speedup vs Stage 7 | Allocated bytes (Stage 7 → Stage 8) |
|---|---:|---:|---:|---:|---:|
| `text.md` layout | 0.015 ms | 0.005 ms | **0.005 ms** | 1.0× | 2,192 → 2,192 |
| `text.md` idle | 4.92 ms | 0.570 ms | **0.129 ms** | **4.4×** | 509,056 → **140,720** (−72%) |
| `text.md` scroll | 15.65 ms | 2.630 ms | **2.755 ms** | 0.95× | 953,472 → **752,896** (−21%) |
| `text.md` typing pair | 14.37 ms | 3.690 ms | **2.788 ms** | **1.32×** | 1,781,088 → **1,643,712** (−8%) |
| `text.md` palette | 9.57 ms | 1.035 ms | **0.167 ms** | **6.2×** | 781,664 → **155,664** (−80%) |
| `code.jl` layout | 0.015 ms | 0.004 ms | **0.005 ms** | 0.8× | 1,632 → 1,632 |
| `code.jl` idle | 5.20 ms | 0.427 ms | **0.108 ms** | **4.0×** | 423,792 → **112,768** (−73%) |
| `code.jl` scroll | 18.08 ms | 2.623 ms | **2.877 ms** | 0.91× | 974,576 → 970,704 (−0.4%) |
| `code.jl` typing pair | 14.22 ms | 2.809 ms | **1.427 ms** | **1.97×** | 2,585,136 → **612,656** (−76%) |
| `code.jl` palette | 9.48 ms | 0.899 ms | **0.147 ms** | **6.1×** | 646,256 → **126,976** (−80%) |
| `1.md` (40 tabs) layout | 0.015 ms | 0.006 ms | **0.007 ms** | 0.9× | 2,688 → 2,688 |
| `1.md` (40 tabs) idle | 6.53 ms | 1.271 ms | **0.252 ms** | **5.0×** | 1,019,248 → **119,600** (−88%) |
| `1.md` (40 tabs) scroll | 6.32 ms | 1.228 ms | **0.289 ms** | **4.2×** | 1,019,248 → **155,440** (−85%) |
| `1.md` (40 tabs) typing pair | 9.54 ms | 3.663 ms | **2.280 ms** | **1.61×** | 2,188,608 → **1,139,136** (−48%) |
| `1.md` (40 tabs) palette | 10.67 ms | 1.853 ms | **0.307 ms** | **6.0×** | 1,260,192 → **134,384** (−89%) |

On the 7,081-line `test/benchmarks/source_layout.jl` benchmark (`KIP_FROZEN=1 julia --project=.`), steady frames drop to **0.082–0.091 ms** (105–111 KB) and type-and-delete pairs drop to **1.52–1.60 ms** (630–660 KB).

## 9. Stage 9 pages with blocks: paint keys, one read of the page, learned code, and less garbage (implemented)

Stages 1 to 8 were measured on pages of text and of code. Stage 9 measured the pages that people build: `welcome.md`, a page of prose with 100 inline sums and columns, and a design page of 551 lines with `fea`, `beam`, `simulation`, `pressbrake`, `view` and `sheet` blocks. Those pages stayed slow for six reasons, and each has its own fix:

1. **Parts that were painted on each frame.** A node with its own `draw` and no `paint_key` is painted on each frame, with all that's under it.
   - The page's own key had the place of the mouse and the keys that are down in it, so each move of the mouse painted the whole page. [page/caret_glide.jl](../page/caret_glide.jl) now has them in the key only while ⌘ alone is held, which is when a mark follows the mouse.
   - `Equation` ([blocks/math_view.jl](../blocks/math_view.jl)), a design that's only shown ([cad/view.jl](../cad/view.jl)), a sleeping block ([blocks/sleep.jl](../blocks/sleep.jl)), `Checkbox` and `Toggle` (UI.jl), and the pictures of Beam.lad, FEA.lad and PressBrake.lad have a `paint_key` now.
2. **A scroll that painted the whole window.** A scroll moves the pixels that the last frame drew, and paints only what came into view.
   - `try_scroll_blit!` in UI.jl gave that up when under 40% of the height looked the same, so one tall block with a button under the mouse was enough. `moved_dirty!` now finds the part of the block that changed, and the scroll moves pixels unless more than 60% of the area must be painted.
   - The mouse on a row of a table marks the same thing in the rest of the page, and the page was painted on each frame while it did. The marks (`pointed_marks` in [page/marked_things.jl](../page/marked_things.jl)) are in the page's key now, and only those that come and go are painted.
   - A key must not hold where its part is on the screen. A part that only moved then keeps its key. What a `draw` records for the mouse, like the box of a picture, is set in `paint_key` too, because a scroll doesn't call `draw`.
3. **The page was read once for each sheet, and for each key.** [code/givers.jl](../code/givers.jl) reads the page once for all of its sheets (`GivenScan`), and keeps the name that each sum gives (`SUM_NAMES`). [blocks/result_block.jl](../blocks/result_block.jl) and [code/page_import.jl](../code/page_import.jl) keep the counts of a page's runs by its path, where each question looked at the disk before.
4. **Layout and blocks that weren't used again.** A line with sums is laid out again only when one of its sums shows something else (`line_sums` in [rich.jl](../rich.jl)), and a page with columns uses its unchanged blocks again, as other pages do ([blocks/columns_view.jl](../blocks/columns_view.jl), [page/page_draw.jl](../page/page_draw.jl)).
5. **Julia compiled code while the page opened.** The app's image holds the machine code for what its build ran. It can't know which blocks a person uses, with which values. [app/learned.jl](../app/learned.jl) has Julia write down each method that it compiles, and how long that took. The next start compiles the slow ones in the background, into a package that each start after that loads with the extensions. A method that an extension makes as it starts is in no file, so no package can hold its code. The app learns the methods that it calls in its place. It's all in `~/Library/Application Support/Ladder/learned`, and stays on the Mac.
6. **Garbage of the solver's thread stopped the window.** Julia stops all its threads to collect garbage. FEA.lad's mesher made 2.7 million big integers for one part, and its solver a small list for each point of the mesh, so each of about 85 stops took 11 ms and up to 57 ms. The exact tests of [predicates.jl](../../FEA.lad/predicates.jl) now write over sets of numbers that they use again, and `Blocks` in [solve.jl](../../FEA.lad/solve.jl) builds the matrix's pattern with no lists. The mesh and the results are the same to the last bit, and a stop takes 2.5 ms.

### Stage 9 measured results

Two built apps on one Mac with 14 cores, one before (d3f6adb5) and one after, each in a window that isn't on the screen. Such a window draws with the CPU. The one on the screen draws with the GPU, so its frames are shorter. A number is the usual time of a frame in ms. The mouse is over the page for all of them. A screen of 120 Hz has 8.3 ms for a frame.

| Page and window | Still | Mouse moves | Scroll | Type a letter | Backspace |
|---|---:|---:|---:|---:|---:|
| Design page, 3840 × 1620 | 10.3 → **3.1** | 20.4 → **3.8** | 22.0 → **9.7** | 16.2 → **8.7** | 13.3 → **5.5** |
| Design page, 1600 × 1000 | 8.9 → **2.8** | 12.7 → **3.5** | 12.8 → **7.0** | 17.2 → **10.4** | 14.7 → **6.3** |
| `welcome.md`, 1600 × 1000 | 6.5 → **3.0** | 7.8 → **3.2** | 8.2 → **5.2** | 15.0 → **9.2** | 12.8 → **6.5** |
| `space-data-centres.md`, 1600 × 1000 | 2.7 → **1.7** | 5.4 → **1.5** | 5.1 → **4.0** | 16.4 → **6.5** | 14.5 → **4.3** |

At 3840 × 1620, the frames over 40 ms while the design page opened added up to 3.4 to 5.5 s, and to 0.7 to 1.2 s on the first way down the page. Once the app has learned what the page needs, they add up to 0.65 s and 0.1 s, and the page is complete 0.9 s after the start. The first start after an update is as slow as before, because the app learns then.

### What to keep in mind

- Give a node with its own `draw` a `paint_key`, with all that `draw` reads and without its place on the screen. See [test/still_page_test.jl](../test/still_page_test.jl) for how to check that the window still shows the right thing.
- Measure in a window of the size that people use, with the mouse over the page.
- A thread that makes many small objects slows the window, however little the window itself does.

## 10. Typing, finding text and opening folders

The timings below compare the source at `d661c6de` with the changes here on the same Mac using Julia 1.15.0-DEV. All are warm medians in milliseconds. Frame tests use a hidden 1200 × 800 window with CPU drawing. They exclude startup, JIT compilation and display latency.

| Action | Before | After |
|---|---:|---:|
| Type and backspace in Markdown, two frames | 4.31 | 2.57 |
| Type and backspace in Julia, two frames | 3.76 | 1.04 |
| Idle frame with 40 tabs | 0.52 | 0.23 |
| Down arrow in an expanded sidebar with 2,000 files | 25.93 | 0.97 |
| Scroll the expanded sidebar by 140 pixels | 29.49 | 2.61 |
| Open the finder in a folder with 4,000 files, handler only | 32.23 | 0.22 |
| Publish the 4,000-file listing on the window thread | 12.58 | 0.02 |
| Type the next letter in the finder, including one frame | 19.66 | 3.32 |
| Type the next letter in the folder table, including one frame | 13.96 | 4.99 |
| Filter 4,000 names in a table sorted by name, search only | 118.23 | 2.31 |
| Find `f` in 70,730 lines of Julia, search only | 11.56 | 3.05 |
| Extend `f` to `fu`, search only | 11.84 | 1.88 |
| Extend `fun` to `func`, search only | 11.22 | 0.45 |
| Find 20,000 matches on a single Unicode line, search only | 393.59 | 0.13 |

Typing reuses the existing syntax classification when an edit leaves line kinds unchanged and there were no tree-sitter blocks. Find narrows the search to previously matching lines when a query grows. It counts UTF-8 columns from the previous match, so a line with many matches takes linear time. Markdown search keeps a bounded cache of formatted lines while its popup is open.

The finder accepts input while its recursive scan runs. A worker builds the sidebar listing, including the path index, before the window swaps it in. The sidebar keeps the full list for arrow keys and file commands. It lays out only the visible rows and a small margin on either side. The finder benchmark uses a temporary folder without a saved project history.

The medians hide some longer frames. Across 11 sidebar scrolls, the 95th percentile went from 30.6 ms to 15.4 ms, still over the 8.3 ms budget for a 120 Hz display. Allocations per scroll fell from 28 MB to 1.2 MB. Markdown document scrolling varied between 2.3 and 3.0 ms across runs, close to the original 2.7 ms.

The folder table reuses the column order across keystrokes and keeps existing rows usable during background refreshes. On 1,000 files, the first read previously took 69 ms on the window thread. With four workers the new read used 0.13 ms of window time and took 48 ms including worker completion and polling. These measurements exclude drawing the rows. Custom folder listing methods still run on the window thread.

Run from the repository root with the default optimization level.

```sh
KIP_FROZEN=1 julia --project=. test/benchmarks/regions.jl
KIP_FROZEN=1 julia --project=. test/benchmarks/search.jl
KIP_FROZEN=1 julia --project=. test/benchmarks/sidebar.jl
KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/navigation.jl
KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/folder_refresh.jl
```

### 5.6 Persistent text storage (deferred)

Keep `Vector{String}` as the baseline until the priorities above are addressed or measurements isolate array/line-copy cost on 500k+ line files or multi-megabyte single lines. Today's chunked undo, `change_since`, incremental `classify`, and `FileLayout` already keep edits on 1k–50k line files fast. When evaluated later, introduce a small line-lookup/iteration/range-replace interface, prototype a persistent chunked tree (or byte-chunk rope if long single lines dominate), preserve zero-based character columns, UTF-8 boundaries, CRLF round trips, multicaret edits and saved-version semantics, and adopt only if measured gains beat shared undo chunks without regressing ordinary typing or small-file memory.

## 11. Going from tab to tab, and the command palette (implemented)

A switch has three parts: the press, the first frame of the other page, and the frames while the tab slides to its new place. A screen that draws 120 frames a second gives each frame 8.3 ms.

These are medians of three rounds, in milliseconds, before (`64c56111`) and after. The window is 3840 × 1620 points and draws with the graphics card. Both columns use the new UI.jl, and other programs kept the Mac busy.

| Going to | First frame | Slide, median | Slide, worst |
|---|---:|---:|---:|
| `welcome.md` | 95.4 → 14.1 | 12.4 → 7.3 | 32.1 → 12.5 |
| A page with diagrams and tables | 15.9 → 6.3 | 5.6 → 5.0 | 13.0 → 9.3 |
| A page with many tables | 12.4 → 7.0 | 4.7 → 3.9 | 14.2 → 7.1 |
| A file of Julia | 9.5 → 6.1 | 4.5 → 3.1 | 8.5 → 5.7 |
| A CSV file | 5.0 → 4.9 | 6.1 → 3.6 | 12.1 → 9.2 |
| A folder | 4.6 → 5.8 | 4.3 → 3.5 | 7.4 → 5.9 |

`test/benchmarks/tabs.jl` draws with the CPU, so its first frames take longer. It goes to the next tab as soon as the slide ends. At 1600 × 1000, `welcome.md` went from 625 to 14 ms there.

What made a switch slow, and what each fix is:

1. **A page forgot what its sums gave.** The window kept one run of the sums, so a page that you came back to ran all of them again before it was laid out. Each page keeps its run now ([code/page_run.jl](../code/page_run.jl)). Its values show at once. The steps run again `BACK_WAIT` seconds later, because a file that they read can have changed, and only a value that came out different makes the page lay itself out again.
2. **Two pages of different widths emptied each other's layouts.** Text is 780 wide and a file of code 999. `FlowStore` ([editor_type.jl](../editor_type.jl)) and `Buffer.parked` ([buffer.jl](../buffer.jl)) keep the layouts of the last few widths.
3. **The slide painted the whole sidebar.** `TabCutout` and `Sidebar` ([window/tabs.jl](../window/tabs.jl)) paint only the room round the cutout's old place and its new one, which is 2% of the window. The shadow at the sidebar's edge comes from kept pictures. The last frame paints the whole sidebar once, because the edge of a painted part can cut through an icon and leave a few of its dots lighter.
4. **Parts that were painted on each frame.** Mermaid diagrams and the frame of a CSV table have a `paint_key` now.
5. **A block that worked its answer out again made the page lay itself out again**, even when the answer was the same. `calc_run!` takes `same`, which says when two answers are.
6. **A page's module took a frame to make.** The first sum of a page needs a module with about 530 names, and each name was a piece of code of its own. `alike_names` ([code/run_code.jl](../code/run_code.jl)) makes one module with the 440 names that are the same in each page, and a page's own module uses that. It went from 9.4 to 3.9 ms.
7. **An opening page filled in for 12 ms of each frame.** What's out of sight now gets 4 ms (`UNSEEN_BUDGET`), and the window waits 40 ms at most for the values of a page that it shows for the first time (`FIRST_WAIT`).

The command palette blurs the page under its bar. Over a page with a table or a sheet nobody could say whether the page under it had changed, so each frame painted the whole window: 8 to 10 ms for as long as the palette was open. UI.jl's `reads_under(node)` now says how far a node reads the pixels that are already there. When something that near is painted again, UI.jl paints the node again too, and only then. A still frame with the palette open takes 2 ms.

UI.jl also read each container's border and shadow through a type that Julia didn't know, and copied them to the heap several times a frame. `snap_rect` is compiled for each kind of container. A still frame takes 6 to 18% less time, and allocates 15 to 25% less.

Three rules came out of this:

- While the steps of a page run again after you come back, nothing shows that they do, so each step must keep its own last value till then. `again!` looks for that value by the step first, and by the name that it gives only after that, because two sums can give one name.
- A key that has the place of something that slides needs a `paint_dirty` too, or each frame of the slide paints all of the node.
- At the time of this measurement, `columns` turned off reuse of the whole layout. A still frame of `welcome.md` took 3 ms, where other pages took 1 to 1.5 ms. Section 18 covers the later change for text and tables.

```sh
KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/tabs.jl 1600 1000
```

## 12. Finding text and matching file names

Find compares up to 32 ASCII characters directly against the bytes of an ASCII line. When the first letter appears only once in the previous query, its matches cannot overlap. Find can check just the new letters at those positions and skip any result that overlaps the previous one. For a query such as `aa`, it scans matching lines again because extending to `aab` can reveal a new start in `aaab`. Unicode lines keep their character-based search.

The finder and folder table score the earliest sequence of matching letters directly. If a letter repeats before the next match or the last letter repeats later, the full scorer compares the possible sequences. This keeps the same ranking and highlights.

Warm medians in milliseconds against `ed934ac9` on Julia 1.15.0-DEV. The code sample has 70,730 lines and the folder has 4,000 files. Only the last two rows include drawing a frame in a hidden 1200 × 800 window.

| Action | Before | After |
|---|---:|---:|
| Find `f` | 3.212 | 2.717 |
| Extend `f` to `fu` | 1.954 | 0.328 |
| Extend `fun` to `func` | 0.501 | 0.029 |
| Paste `function` | 11.954 | 2.231 |
| Backspace from `func` to `fun` | 12.216 | 2.471 |
| Extend `p` to `pr` in the finder | 1.841 | 1.030 |
| Same in the folder table sorted by name | 2.261 | 1.548 |
| Finder keystroke and frame | 3.294 | 2.735 |
| Folder table keystroke and frame | 5.187 | 4.945 |

Pasting `function` allocated 563,440 bytes, down from 27,800,560. Its 95th percentile fell from 14.95 to 2.31 ms. The full folder table frame changed little. Use the updated search script on both revisions for the paste and backspace cases.

```sh
KIP_FROZEN=1 julia --project=. test/benchmarks/search.jl
KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/navigation.jl
```

## 13. Selecting files in an expanded folder

Dragging a selection box used to lay out every file so the table could check which row rectangles the box touched. All rows are the same height. The table now measures the first row in the current layout and calculates the range the box touches, including rows that have scrolled out of view. A click only checks the rows in the layout.

Ordinary rows reuse their layout until their labels, colours, highlights or interaction state change. Rows with a rename field or extension marks still update each frame. Scrolling through a long list periodically drops old rows from the cache.

The [folder benchmark](../test/benchmarks/folder_table.jl) expands a folder of 1,000 files in a hidden 1200 × 800 window. Each sample includes a full frame. It scrolls 51 rows in total, returns to the top and moves a selection box back and forth by one row. The table kept 83 rows at the end, down from 1,000.

| Frame | Median before → after (ms) | Allocated bytes before → after |
|---|---:|---:|
| Idle | 0.795 → 0.383 | 787,856 → 249,456 |
| Hover | 0.976 → 0.621 | 842,768 → 347,120 |
| Scroll 84 px | 2.831 → 2.577 | 1,417,536 → 966,736 |
| Drag selection | 18.234 → 1.185 | 16,039,376 → 412,992 |

Across 15 samples the 95th percentile for dragging dropped from 29.77 to 1.40 ms. Scroll times changed little at the high end, with a 95th percentile of 3.19 ms before and 3.33 ms after.

```sh
KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/folder_table.jl
KIP_FROZEN=1 julia -O0 --project=. test/folder_rows_test.jl
```

## 14. Scrolling through an expanded folder

Two empty spacers and the document's paint key made the renderer compare a folder as one block. Whenever a row entered or left the layout, the whole window could be repainted. The document now leaves the table to paint its own rows when it has no selection or other overlay to draw. The renderer can move the pixels of matching rows and repaint the exposed strip and any rows whose appearance changed.

Clipping SVG paths at the edge of the strip changed the antialiasing on a few pixels. The table now renders a whole icon into Ladder's existing overlay cache and clips the resulting image. The [row tests](../test/folder_rows_test.jl) compare each scroll with a full redraw, pixel for pixel, in both directions.

The [folder benchmark](../test/benchmarks/folder_table.jl) also measures 31 consecutive frames per step size, starting 600 px down the list with the pointer over the rows. The repaint area is a fraction of the full window. For this comparison a temporary harness switched between the old document layout with direct SVG drawing and the new path in the same Julia process. Times are the median of five runs' median frame times for each path. The reuse counts were identical across runs for each path.

| Scroll step | Median before → after (ms) | Median area repainted | Frames reusing pixels |
|---|---:|---:|---:|
| 8 px | 2.209 → 1.257 | 100% → 2.7% | 13 → 31 |
| 84 px | 2.342 → 1.517 | 100% → 24.9% | 0 → 31 |

In the same comparison, the 84 px scroll starting from the top took 1.400 ms, down from 2.381 ms. Hover and drag timings stayed close to their previous values.

## 15. Mixed file types and scrolling during a rename

Scrolling far from a rename field used to keep every row between the field and the viewport in the layout. The table now keeps the field at its original position and uses spacers for the gaps on either side. In a 1,000-file folder, scrolling from the first file to near the bottom kept 48 nearby rows and the field, down from 987 rows. The [row tests](../test/folder_rows_test.jl) check the draft, keyboard focus and position in both directions.

Each file extension has its own Julia type. A folder with more than two types could evict the answers to the previous rows' extension lookups before the next frame. The two inline entries now have a bounded table behind them that clears when Julia loads new methods. For ordinary files the icon lookup uses the last component of the path, saving a full path conversion.

The mixed [folder benchmark](../test/benchmarks/folder_table.jl) cycles through eight file types. These are warm medians from separate runs on the same machine. The metadata sample updates the rows near the top without drawing them. The rename sample includes a full frame per 8 px step.

| Work | Before (ms) | After (ms) | Allocated bytes before → after |
|---|---:|---:|---:|
| Row metadata | 0.330 | 0.089 | 120,576 → 25,344 |
| Scroll during rename | 22.186 | 1.871 | 6,612,192 → 603,472 |

The subtitle above a folder or repository table keeps its counts and formatted size until the listing revision, item count or total bytes change. For 100,000 synthetic entries, a repeated read took under 0.01 μs and allocated zero bytes, down from 83.73 μs and 1,104 bytes at `00bd7c62`. The benchmark times 100 reads together and reports the cost per read. Empty folders and pending first reads still show their current status immediately.

```sh
KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/folder_table.jl 1000 mixed
KIP_FROZEN=1 julia --project=. test/hook_cache_test.jl
```

## 16. Sidebar labels and narrowing a file search

Plain sidebar files reuse their labels across frames. An edit, a change in the active file, a waiting agent or a change in the label's colours updates the affected label. A rename field or an extension that supplies marks or its own icon still gets a fresh description. For 2,000 files, the [sidebar benchmark](../test/benchmarks/sidebar.jl) measured 0.849 → 0.638 ms and 624,736 → 353,568 bytes for Down. The median scroll frame changed little at 2.943 → 2.863 ms.

The folder table collects display names on the first search of each filtered listing. Extending a query checks only the previous matches. Each ranking includes the original index in column order, so a new tie has the same order as a fresh search. The finder reuses scratch space for character positions and scores local filenames directly from the end of their paths. Both sort compact tuples of integers.

Warm medians for the [navigation benchmark](../test/benchmarks/navigation.jl) with 4,000 files. The last two rows include a frame. The others measure the search alone.

| Action | Before (ms) | After (ms) | Allocated bytes before → after |
|---|---:|---:|---:|
| Finder, `p` to `pr` | 1.041 | 0.392 | 2,233,312 → 35,808 |
| Folder sorted by name, `p` to `pr` | 1.459 | 0.412 | 2,801,616 → 582,800 |
| Same folder, `12` to `123` | 0.750 | 0.027 | 274,224 → 6,192 |
| Finder keystroke and frame | 2.339 | 1.646 | 2,690,848 → 493,328 |
| Folder keystroke and frame | 3.881 | 2.076 | 3,943,264 → 1,724,496 |

A later pass kept the sorted folder results as a view over the listing. Each search owns its index order, and a row gets its own highlight positions when it comes into view. With all 4,000 files matching, extending `p` to `pr` in name order went from 0.412 to 0.288 ms and 582,800 to 33,552 bytes. The full keystroke frame changed little at 2.076 → 2.039 ms, with 1,392,272 bytes allocated.

## 17. Backspace, editing with Find open and the Markdown popup

Find keeps up to eight previous prefixes with a combined budget of 2 MiB for query bytes and match positions. A backspace to a saved prefix restores its matches. Deleting a letter after a paste still requires a fresh search (2.52 ms). After an edit, Find discards the prefixes and uses the buffer's change journal to rescan affected lines and shift the matches below them. If the journal no longer covers the edit, Find scans the whole page.

The Markdown popup keeps the first 200 results and counts the rest. Short literal queries use the same case-insensitive ASCII comparison as page Find. Unicode text and long words still use Julia's lowercase and substring search.

Warm medians for [search work alone](../test/benchmarks/search.jl) on 70,730 lines of code or 1,500 Markdown sections. The edit row includes the edit itself and compares clearing the journal with keeping it in the same run.

| Action | Before (ms) | After (ms) | Allocated bytes before → after |
|---|---:|---:|---:|
| Backspace from `func` to `fun` | 2.732 | 0.00017 | 563,424 → 240 |
| Seven backspaces after typing `function` | 18.478 | 0.00117 | 5,625,392 → 1,824 |
| Insert `function ` on line 10,000 | 2.214 | 0.00258 | 563,696 → 49,728 |
| Markdown popup, first letter | 1.158 | 0.249 | 3,000,832 → 116,192 |
| Markdown popup, next letter | 0.886 | 0.153 | 2,570,592 → 69,952 |

An edit can also leave every match in place. Comparing only the changed lines before copying any matches reduced the cost of appending `!` to a line with Find set to `e` from 0.293 ms and 3,834,336 bytes to 0.00038 ms and 448 bytes. This includes the edit and the search. Earlier match lists remain unchanged.

## 18. Unchanged Markdown columns

The page keeps the positions and heights of its column groups with the layout that calculated them. When the page contains only text flows and grids, scrolling can use that layout again. The check includes the buffer, selection, width, zoom, styles and calculation versions. A fresh layout is still needed for interactive widgets. A group can span multiple chunks, so the page only reuses a complete layout.

Warm medians in a hidden 1200 × 800 window for [60 pairs of columns](../test/benchmarks/columns.jl), each with a formatted paragraph beside a list.

| Action | Before (ms) | After (ms) | Allocated bytes before → after |
|---|---:|---:|---:|
| Unchanged layout | 0.597 | 0.010 | 459,968 → 3,488 |
| Idle frame | 1.697 | 0.795 | 820,256 → 330,112 |
| Scroll frame | 3.748 | 2.969 | 1,183,968 → 709,936 |

The [column tests](../test/columns_view_test.jl) compare group positions and item heights with a fresh layout, and compare the pixels after scrolling with a full redraw.

The parser lists the columns and folded headers in source order, without overlaps. Binary search finds the last start at or before a line and checks whether the line is inside that span. On the 600-group fixture, looking up every line fell from 2.370 to 0.116 ms. Layout after moving the caret fell from 11.52 to 8.77 ms.

The first scroll through the 60 groups had three slow samples. The rectangle around the caret used to change the type of the document's paint key when the caret went offscreen. Keeping the optional rectangle inside a fixed type removed two compilation pauses. The benchmark reports compilation time on slow samples and repeats the same scroll after warmup. In the comparison below the first scroll's 95th percentile fell from 55.5 to 7.5 ms. The first measured frame still spent 53.5 ms compiling.

Moving a collapsed caret between ordinary rich paragraphs changes the pixels of the caret but leaves the line geometry alone. The layout still checks exact positions for selections, plain-text editing, grid cells, standalone comments and embedded content.

Warm medians against `00bd7c62` using the same benchmark for both runs. The arrow keys alternate between Right and Left at the start of the first paragraph. Those rows include event handling and drawing. Machine load was higher during the second run.

| Action | Before (ms) | After (ms) | Allocated bytes before → after |
|---|---:|---:|---:|
| 60 groups, arrow key and frame | 3.056 | 1.557 | 897,248 → 390,176 |
| 600 groups, arrow key and frame | 17.208 | 1.936 | 5,832,608 → 443,552 |
| 600 groups, layout within a paragraph | 12.882 | 0.081 | 4,850,464 → 7,520 |
| 600 groups, layout between paragraphs | 13.460 | 0.084 | 4,847,808 → 4,960 |
| 600 groups, idle frame | 3.348 | 1.783 | 746,768 → 345,840 |

```sh
KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/columns.jl 60
KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/columns.jl 600
```

## Additional architectural experiments

- **Background analysis.** Run expensive indexing on immutable snapshots with a buffer identity, revision and configuration key. Discard stale results on the UI thread. Coalesce pending requests and cap in-flight snapshots so a slow analysis cannot retain every version.
- **Startup and native memory.** Bounded native handle caches (including `FontOwner`-finalized `sk_font_t`/`CTFontRef` eviction in [web/text.jl](https://github.com/jkroso/UI.jl/blob/main/Interface/Web/text.jl) and finalizer-backed Skia overlay images in [look.jl](../look.jl) and [window/palette.jl](../window/palette.jl)) prevent long-session native leaks. Continue measuring time to first editable frame, first use of optional editors, process resident memory, and `PAGE_MODULES` retention.
- **Measurement discipline.** Keep small, medium and large fixtures. Report warm median and tail latency, allocated bytes, retained Julia objects and process memory separately. Use forced recomputation as the correctness reference for every incremental cache.
