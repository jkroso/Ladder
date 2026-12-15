# Editor performance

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

## 5. Next architectural priorities (proposed)

Prioritize renderer compositing and rich-Markdown virtualization ahead of text-storage migration:

1. **Dirty-rect / static-layer compositing in UI.jl / MiniFB.jl.** Today, every caret blink or hover repaints the entire window on the CPU (~2.5–3.0 ms even when 0 nodes re-describe). Caching static composited layers or clipping repaints to dirty rectangles directly targets the remaining steady-frame floor.
2. **Rich Markdown layout virtualization.** Extend chunked virtualization (as in Stage 3 `FileLayout`) to long Markdown documents with tables, fenced code blocks, and live blocks so edits and scroll avoid O(N) full-document item assembly.
3. **Evaluate persistent text storage (deferred).** Keep `Vector{String}` as the baseline until the two items above are addressed or measurements isolate array/line-copy cost on 100k+ line files or megabyte single lines. When evaluated, introduce a small line-lookup/iteration/range-replace interface, prototype a persistent chunked tree (or byte-chunk rope if long single lines dominate), preserve zero-based character columns, UTF-8 boundaries, CRLF round trips, multicaret edits and saved-version semantics, and adopt only if measured gains beat today's shared undo chunks without regressing ordinary typing or small-file memory.

## Additional architectural experiments

- **Typed state.** Profile dynamic lookups in `e.flows` and `e.nodes`. Move frequently accessed, stable data into concrete fields where measurements show a benefit. Keep extension-defined state flexible.
- **Background analysis.** Run expensive indexing on immutable snapshots with a buffer identity, revision and configuration key. Discard stale results on the UI thread. Coalesce pending requests and cap in-flight snapshots so a slow analysis cannot retain every version.
- **Startup and native memory.** Bounded native handle caches (including `FontOwner`-finalized `sk_font_t`/`CTFontRef` eviction in [web/text.jl](../web/text.jl) and finalizer-backed Skia overlay images in [look.jl](../look.jl) and [window/palette.jl](../window/palette.jl)) prevent long-session native leaks. Continue measuring time to first editable frame, first use of optional editors, process resident memory, and `PAGE_MODULES` retention.
- **Measurement discipline.** Keep small, medium and large fixtures. Report warm median and tail latency, allocated bytes, retained Julia objects and process memory separately. Use forced recomputation as the correctness reference for every incremental cache.
