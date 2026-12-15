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

## 4. Invalidate UI regions selectively (proposed)

[Window description](../window/windows.jl) currently visits many subsystems and calls layout every frame. Profile those costs separately before changing UI.jl. Give the document, selection overlay, toolbar, sidebar and popups independent revision keys. First try reusing document geometry on a caret blink or toolbar hover. Preserve updates for input, animations, timers, live blocks, background completions and file changes.

| Event | Minimum expected work |
|---|---|
| Caret blink | Repaint the caret overlay |
| Scroll | Update visible rows and dependent scroll indicators |
| Local edit | Recompute affected syntax, geometry, selections and dependent views |
| Background result | Invalidate its owning view and any changed geometry |
| Font or width change | Invalidate affected measurements and re-anchor the viewport |

Compare frame time and allocations for an idle window, typing, rapid scrolling and switching between 40 tabs. Validate keyboard focus, popup placement, hit testing and stale pixels against a forced full redraw. Keep the full path for components that cannot yet declare their dependencies.

## 5. Evaluate persistent text storage (proposed)

Keep `Vector{String}` as the baseline. Introduce a small interface for line lookup, sequential iteration, range replacement, snapshots and position conversion before migrating callers. Prototype a persistent balanced tree of line chunks. Each node can summarize line count, byte count and character count. A snapshot can retain a root and edits can share unchanged branches. Use an iterator that walks leaves in order so a full scan stays linear.

A tree of whole lines still copies a million-character line on edit. Include a byte-chunk rope or piece tree in the comparison if long single lines matter. Preserve zero-based character columns, UTF-8 boundaries, empty trailing lines, CRLF round trips, multicaret edits and saved-version semantics. Keep document summaries independent of window-specific wrapping and zoom.

Benchmark ordinary files, 10k to 1M lines, long single lines, distant edits, undo depth, and background snapshot lifetimes. Compare against today's shared undo chunks. Adopt the tree only if the measured gains justify migration and ordinary typing, sequential access and small-file memory remain competitive.

## Additional architectural experiments

- **Typed state.** Profile dynamic lookups in `e.flows` and `e.nodes`. Move frequently accessed, stable data into concrete fields where measurements show a benefit. Keep extension-defined state flexible.
- **Background analysis.** Run expensive indexing on immutable snapshots with a buffer identity, revision and configuration key. Discard stale results on the UI thread. Coalesce pending requests and cap in-flight snapshots so a slow analysis cannot retain every version.
- **Startup and native memory.** Measure time to the first editable frame, first use of optional editors, process resident memory and native resource lifetimes. Lazy loading can shift a startup pause to the first interaction. Test both paths.
- **Measurement discipline.** Keep small, medium and large fixtures. Report warm median and tail latency, allocated bytes, retained Julia objects and process memory separately. Use forced recomputation as the correctness reference for every incremental cache.
