# Editor performance

The first two stages make edits cheaper while keeping the current line array. The next experiment is to retain less layout data for offscreen code. A change of text storage comes later, once measurements isolate its cost.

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

## 3. Virtualize source-file layout (proposed next)

Start with unwrapped monospaced code in [long_file.jl](../files/long_file.jl). Today even a short offscreen line can own a `Flow`, a vector of `VLine` and a vector of `Seg`. In a development probe on `pdf/view.jl`, the source line vector occupied 369,635 bytes and retaining the layout added another 2,679,541 bytes. These figures measure reachable Julia objects with shared strings counted once. Native allocations are outside this measurement.

1. Separate geometry from drawing. Use line number and pitch for uniform rows. Keep full flows only for the viewport, a small margin and lines explicitly requested for hit testing or navigation.
2. For wrapped lines, store row counts or measured heights in chunks with cumulative totals. Support both line-to-height and height-to-line lookup. Preserve the top visible line and pixel offset while refining estimates.
3. Invalidate changed chunks from the journal. Width, font, zoom and wrap changes invalidate the relevant measurements. Bound the flow cache by retained bytes and discard closed tabs' data.
4. Compare against the existing full layout before extending the approach to Markdown. Tables, live blocks, folded spans and columns can put several source lines in one item or multiple items at the same height.

Measure first visible frame, memory after opening and after scrolling end to end, scroll latency, resize, jump to line, caret placement, selection and undo. Check that scrolling thousands of lines does not eventually retain an entire file of detailed flows.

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
