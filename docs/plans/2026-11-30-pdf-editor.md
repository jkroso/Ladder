# Ladder PDF Editor & Form Filler Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Build a native macOS PDF editor and form-filling experience in Ladder (both Phase 1 core viewer/form-filling/signing/annotations/page-organizer and Phase 2 in-place text editing, true stream-level redaction, Vision OCR, compression, and password lock/unlock) that replaces PDF Expert while integrating with Ladder's minimalist chrome, `⌘E` ladder of abstraction, and agent tools.

**Architecture:** Opening any `.pdf` file in Ladder mounts `PDFEditorView` via `page_view`/`page_covers`/`crumb_in_page` (while inline breadcrumb/gallery previews keep `Pages`/`ZoomView`). A compiled Swift helper (`pdf/bridge.swift`, built via `swift.jl` and bundled in `app/build.jl`) wraps macOS `PDFKit`, `CoreGraphics`, and `Vision` for inspecting/writing AcroForms, standard PDF annotations, outlines, text selections, page manipulation, flattening, and searchable OCR, while `pdf/content_edit.jl` uses `mutool` (with clean high-DPI flatten fallback) for true stream-level redaction and in-place baked text edits. All UI, Retina viewport tile caching (`files/pictures.jl` `pdf_part`), live Skia overlays, inline `small_editor` form inputs, and `pdf/agent.jl` (`for_agents.jl`) mutations flow through typed undoable commands in `pdf/commands.jl`.

**Tech Stack:** Julia (Kip `@use` module loader), `UI.jl` (`SemanticUI`, `Skia`, `objc`, `Levels`), `MiniFB.jl`, `Colors.jl`, `JSON.jl`, macOS `PDFKit` / `CoreGraphics` / `Vision` via Swift (`swift.jl`), Ladder's `blocks/signature.jl` & `files/pictures.jl`, optional `mutool` for Phase 2 content-stream editing & redaction.

**Design Doc:** [docs/plans/2026-11-30-pdf-editor-design.md](2026-11-30-pdf-editor-design.md)

---

### Task 1: Pure Julia PDF Document Model, Coordinate Transforms & `:text` View Format

**Files:**
- Create: `pdf/document.jl`
- Test: `test/pdf_model_test.jl`

**Step 1: Write the failing test**

Create `test/pdf_model_test.jl` testing:
1. PDF bottom-left ↔ view top-left point & rect coordinate transforms across all 4 page rotations (`0`, `90`, `180`, `270`).
2. Reading-order form field sorting (by page, visual top-to-bottom band within tolerance, then left-to-right).
3. Canonical `:text` structured form/text serializer (`format_pdf_text(doc)`) and parser (`parse_pdf_text_updates(text)`) round-tripping text fields, checkboxes (`true`/`false`), radio choices, dropdowns, and preserving unknown lines cleanly.

```julia
# Windowless tests for the PDF editor's data model, coordinate transforms,
# typed commands, form autofill matching, and structured :text view.
# Run with: `julia -O0 --project=. test/pdf_model_test.jl`

@use Test: @test, @testset
@use "../pdf/document" => PDFDoc

@testset "coordinate transforms with rotation" begin
  p0 = PDFDoc.PageInfo(index=1, width=612.0, height=792.0, rotation=0)
  vx, vy = PDFDoc.pdf_to_view(p0, 72.0, 720.0)
  @test vx ≈ 72.0 && vy ≈ 72.0
  px, py = PDFDoc.view_to_pdf(p0, vx, vy)
  @test px ≈ 72.0 && py ≈ 720.0

  for rot in (0, 90, 180, 270)
    p = PDFDoc.PageInfo(index=1, width=612.0, height=792.0, rotation=rot)
    r = PDFDoc.Rect(100.0, 200.0, 150.0, 40.0)
    vr = PDFDoc.pdf_rect_to_view(p, r)
    back = PDFDoc.view_rect_to_pdf(p, vr)
    @test back.x ≈ r.x atol=1e-6
    @test back.y ≈ r.y atol=1e-6
    @test back.w ≈ r.w atol=1e-6
    @test back.h ≈ r.h atol=1e-6
  end
end

@testset "reading-order field sorting" begin
  f1 = PDFDoc.FormField(id="f1", name="zip", page=1, rect=PDFDoc.Rect(300, 600, 80, 20))
  f2 = PDFDoc.FormField(id="f2", name="name", page=1, rect=PDFDoc.Rect(50, 700, 200, 20))
  f3 = PDFDoc.FormField(id="f3", name="city", page=1, rect=PDFDoc.Rect(50, 602, 200, 20))
  f4 = PDFDoc.FormField(id="f4", name="sig", page=2, rect=PDFDoc.Rect(50, 700, 200, 40))
  pages = [PDFDoc.PageInfo(index=1, width=612, height=792), PDFDoc.PageInfo(index=2, width=612, height=792)]
  ordered = PDFDoc.sorted_fields([f1, f2, f3, f4], pages)
  @test [f.name for f in ordered] == ["name", "city", "zip", "sig"]
end

@testset "structured :text view round-trip" begin
  doc = PDFDoc.Document(
    path="/tmp/form.pdf",
    pages=[PDFDoc.PageInfo(index=1, width=612, height=792)],
    fields=[
      PDFDoc.FormField(id="f1", name="full_name", kind=:text, page=1, value="Jake Rosoman"),
      PDFDoc.FormField(id="f2", name="agree", kind=:checkbox, page=1, checked=true),
      PDFDoc.FormField(id="f3", name="plan", kind=:choice, page=1, value="Pro", options=["Free", "Pro"]),
    ],
    page_texts=["Application Form\nPlease sign below."]
  )
  txt = PDFDoc.format_structured_text(doc)
  @test occursin("full_name: Jake Rosoman", txt)
  @test occursin("agree: true", txt)
  @test occursin("plan: Pro", txt)

  edited = replace(txt, "full_name: Jake Rosoman" => "full_name: Ada Lovelace", "agree: true" => "agree: false")
  updates = PDFDoc.parse_structured_updates(edited)
  @test updates["full_name"] == "Ada Lovelace"
  @test updates["agree"] == "false"
  @test updates["plan"] == "Pro"
end
```

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/pdf_model_test.jl`
Expected: FAIL (`pdf/document.jl` does not exist yet).

**Step 3: Implement `pdf/document.jl`**

Create `pdf/document.jl` defining:
- `Rect` (`x`, `y`, `w`, `h` in `Float64`), `PageInfo` (`index`, `source_index`, `source_path`, `width`, `height`, `rotation`, `crop_box`, `blank`), `FormField` (`id`, `name`, `label`, `kind`, `page`, `rect`, `value`, `checked`, `on_state`, `options`, `multiline`, `comb`, `max_len`, `font_size`, `align`, `read_only`, `synthetic`), `Annot` (`id`, `kind`, `page`, `rect`, `quads`, `text`, `color`, `fill_color`, `stroke_width`, `opacity`, `font_name`, `font_size`, `align`, `strokes`, `stamp_label`, `image_path`, `author`, `created`, `modified`), `OutlineNode`, `TextSpan`, `SearchHit`, `TextEdit`, `Redaction`, `Document`.
- Visual dimensions helper `display_size(p::PageInfo)` (swapping `width`/`height` on 90°/270°).
- Exact `pdf_to_view`, `view_to_pdf`, `pdf_rect_to_view`, `view_rect_to_pdf` transforms handling `0, 90, 180, 270` degrees.
- `sorted_fields(fields, pages; band_tol=10.0)` sorting by `(page, row_band, view_x)`.
- `format_structured_text(doc)` and `parse_structured_updates(text)` for the `⌘E` `:text` abstraction level.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/pdf_model_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add pdf/document.jl test/pdf_model_test.jl
git commit -m "Add PDF document model, rotated geometry transforms, and :text format"
```

---

### Task 2: Typed Undoable Command Layer (`pdf/commands.jl`)

**Files:**
- Create: `pdf/commands.jl`
- Modify: `test/pdf_model_test.jl`

**Step 1: Write the failing tests**

Append tests to `test/pdf_model_test.jl` covering:
- `set_field!` (text, checkbox, radio group exclusivity, dropdown), `clear_form!`
- `add_annot!`, `update_annot!`, `move_annot!`, `delete_annot!`
- `reorder_pages!`, `rotate_page!`, `insert_blank_page!`, `insert_pdf_pages!`, `delete_pages!` (verifying annotations & form fields follow page indices cleanly!)
- `crop_page!`, `add_text_edit!`, `mark_redaction!`, `clear_redactions!`
- `batch!(state, label)` collapsing multi-step edits into one undo step, full `undo!`/`redo!` stack integrity, `edited(state)` tracking against `saved_version`, and `mark_saved!(state)`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/pdf_model_test.jl`
Expected: FAIL (`pdf/commands.jl` not found).

**Step 3: Implement `pdf/commands.jl`**

Create `pdf/commands.jl` with:
- `EditState` wrapping `doc::PDFDoc.Document`, `undo::Vector{UndoStep}`, `redo::Vector{UndoStep}`, `version::Int`, `saved_version::Int`, `batch_stack`.
- Snapshot/delta undo steps for every command so page reorders/deletions restore exact page-indexed fields & annotations without drift.
- Radio-group enforcement inside `set_field!`: setting a `:radio` widget `checked=true` automatically unchecks sibling widgets sharing the same `name`.
- `edited(s::EditState) = s.version != s.saved_version` and `mark_saved!(s)`.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/pdf_model_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add pdf/commands.jl test/pdf_model_test.jl
git commit -m "Add typed PDF editing commands and batch undo/redo stack"
```

---

### Task 3: Native macOS PDFKit + CoreGraphics + Vision Swift Bridge (`pdf/bridge.swift`, `pdf/bridge.jl`)

**Files:**
- Create: `pdf/bridge.swift`
- Create: `pdf/bridge.jl`
- Test: `test/pdf_bridge_test.jl`

**Step 1: Write the failing test**

Create `test/pdf_bridge_test.jl` that:
1. Generates a real multi-page AcroForm test PDF fixture (with text field, multiline text field, checkbox, radio group, dropdown choice, signature box, and real body text) using `PDFBridge.make_test_form(path)`.
2. Calls `PDFBridge.inspect(path)` and verifies page counts/dimensions, all AcroForm widgets, and text extraction (`PDFBridge.page_text`, `PDFBridge.search`, `PDFBridge.select_text`).
3. Applies form fills (`full_name`, `agree=true`, radio choice, dropdown), adds Highlight + FreeText + Note + Ink + Line/Arrow + Rect + Stamp + Image annotations, rotates page 2 by 90°, reorders pages, saves via `PDFBridge.save_pdf`, and reloads with `PDFBridge.inspect` to verify every field value, annotation, and page transform survived round-trip!
4. Tests `PDFBridge.flatten_pdf`, `PDFBridge.extract_pages`, `PDFBridge.merge_pdf`, `PDFBridge.compress_pdf`, `PDFBridge.ocr_pdf` (on a rasterized scanned page, verifying Vision OCR embeds selectable text!), and `PDFBridge.encrypt_pdf` / `PDFBridge.unlock_pdf`.
5. Also tests `PDFBridge.inspect("pages/plan.pdf")` to ensure Ladder's bundled sample PDF works cleanly.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/pdf_bridge_test.jl`
Expected: FAIL (`pdf/bridge.jl` does not exist).

**Step 3: Implement `pdf/bridge.swift` and `pdf/bridge.jl`**

- `pdf/bridge.swift` (`import Foundation`, `import PDFKit`, `import CoreGraphics`, `import AppKit`, `import Vision`):
  - Clean subcommand CLI (compiled with `Swift.compile` / `Swift.command` from `swift.jl`, cached in `~/Library/Caches/Ladder/` during dev and bundled into `Ladder.app` via `app/build.jl`):
    - `inspect <pdf> [--password <pw>]`: dumps JSON with `pages`, `fields` (full AcroForm widget attributes), `annotations` (all standard subtypes, colors, rects, quads, ink paths, contents, author), `outline`, `locked`, `encrypted`, `title`, `author`.
    - `text <pdf> <page>`: dumps JSON array of text lines/spans with PDF-point bounding rects + full page string.
    - `search <pdf> <query>`: runs `PDFDocument.findString(_:withOptions: .caseInsensitive)` and returns page + selection quads + snippet.
    - `select <pdf> <page> <x1> <y1> <x2> <y2>`: calls `PDFPage.selection(from:to:)` and returns selected string + line quads.
    - `save <in.pdf> <out.pdf> <ops.json>`: loads `PDFDocument`, executes page mutations (merge external PDFs, insert blank pages, reorder, rotate, crop, delete), updates AcroForm widget values (`widgetStringValue`, `buttonWidgetState`), synchronizes annotations (creates standard `PDFAnnotation` for every kind including vector ink `UIBezierPath`/`NSBezierPath` and custom appearance streams for signatures/stamps/images), writes atomically (with optional owner/user password options).
    - `flatten <in.pdf> <out.pdf>`: renders each page (including widget appearances & annotations) via `PDFPage.draw(with: .cropBox, to: cgContext)` into a fresh `CGPDFContext` so values & ink become permanent page content with zero remaining widgets/annots.
    - `extract <in.pdf> <out.pdf> <1,3,4>`: writes a new `PDFDocument` containing the specified 1-based pages.
    - `ocr <in.pdf> <out.pdf> [--pages 1,2]`: renders target pages at 250 DPI, runs `VNRecognizeTextRequest` (`.accurate`, language correction enabled), and composites an invisible selectable PDF text layer (`cgContext.setTextDrawingMode(.invisible)`) aligned to Vision's normalized bounding boxes!
    - `compress <in.pdf> <out.pdf> [--dpi 150 --quality 0.72]`: downsamples oversized raster pages / images cleanly.
    - `make-fixture <out.pdf>`: constructs a valid multi-page AcroForm PDF with text, checkbox, radio, dropdown, and signature widgets for automated testing.
- `pdf/bridge.jl`:
  - Wraps `Swift.command` & `Swift.compile` (exporting `compile(out)` for `app/build.jl`).
  - Parses JSON into `PDFDoc.Document` and serializes `PDFDoc.Document` mutations into `ops.json`.
  - Clean error handling for missing/corrupt/locked PDFs.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/pdf_bridge_test.jl`
Expected: PASS (all round-trips, AcroForm writes, flatten, OCR, extract, merge, compress, and password lock/unlock pass).

**Step 5: Commit**

```bash
git add pdf/bridge.swift pdf/bridge.jl test/pdf_bridge_test.jl
git commit -m "Add Swift PDFKit/CoreGraphics/Vision bridge for forms, annotations, pages, flatten, and OCR"
```

---

### Task 4: Phase 2 Direct Content Editing & True Stream-Level Redaction (`pdf/content_edit.jl`)

**Files:**
- Create: `pdf/content_edit.jl`
- Modify: `test/pdf_bridge_test.jl`

**Step 1: Write the failing test**

Add testsets to `test/pdf_bridge_test.jl`:
1. **True Redaction:** Create a PDF containing `"CONFIDENTIAL SSN: 123-45-6789"` and `"Public Header"`. Mark a redaction rect over `"123-45-6789"`, run `ContentEdit.apply_redactions!(in_pdf, out_pdf, redactions)`. Verify:
   - `"Public Header"` is still selectable/searchable in `out_pdf`.
   - `"123-45-6789"` is **completely absent** from `PDFBridge.page_text(out_pdf, 1)` AND from `PDFBridge.search(out_pdf, "123-45-6789")` AND from raw uncompressed text streams!
   - The redacted region renders solid black in `pdf_part`.
2. **In-Place Text Edit:** Create a PDF with `"Invoice Total: $100.00"`. Run `ContentEdit.extract_text_blocks(in_pdf, 1)` to locate the block, then `ContentEdit.apply_text_edits!(in_pdf, out_pdf, [TextEdit(...)])` replacing `"$100.00"` with `"$250.00"`. Verify `PDFBridge.page_text(out_pdf, 1)` contains `"$250.00"` and no longer contains `"$100.00"`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/pdf_bridge_test.jl`
Expected: FAIL (`pdf/content_edit.jl` does not exist).

**Step 3: Implement `pdf/content_edit.jl`**

- Detects `mutool` (via `Sys.which("mutool")` or `/opt/homebrew/bin/mutool`) for crisp PDF content-stream inspection (`mutool draw -F stext` / `mutool run` JS API with MuPDF's native `page.applyRedactions()` + text replacement!) when installed.
- Provides a rock-solid **zero-dependency macOS fallback** (via `bridge.swift` CoreGraphics raster-mask-and-flatten for redacted pages and background-sampled cover+vector-text draw for edits) so redaction ALWAYS truly destroys underlying text even on a Mac without Homebrew `mutool`!
- Exposes `extract_text_blocks(path, page)`, `apply_text_edits!(in_pdf, out_pdf, edits)`, `apply_redactions!(in_pdf, out_pdf, redactions)`, `has_mutool()`.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/pdf_bridge_test.jl`
Expected: PASS (both `mutool` path and zero-dep fallback pass true redaction and text replacement checks).

**Step 5: Commit**

```bash
git add pdf/content_edit.jl test/pdf_bridge_test.jl
git commit -m "Add Phase 2 in-place text editing and true content-removing redaction"
```

---

### Task 5: Form Intelligence, Flat-Form Blank Detection, Autofill Profile & Saved Signatures (`pdf/forms.jl`)

**Files:**
- Create: `pdf/forms.jl`
- Modify: `test/pdf_model_test.jl`
- Modify: `test/pdf_bridge_test.jl`

**Step 1: Write the failing tests**

Add tests for:
1. `pdf-profile.md` load/save round-trip: personal fields (`name`, `email`, `phone`, `address`, `initials`, custom fields) + multiple named signatures serialized in `blocks/signature.jl` ` ```signature ` fenced blocks!
2. `match_profile(fields, profile; today=Date(2026, 11, 30))`: matches AcroForm field names (`Applicant_Name`, `EmailAddress`, `Date_Signed`, `Phone_No`, `Initials`) and nearby labels cleanly without clobbering unrelated fields.
3. `detect_flat_fields(path, page, text_spans)`: given a flat vector PDF with horizontal lines (`Name: _________`, `Date: _____`) and small empty squares (`☐ Yes  ☐ No`), detects text-line fields and checkbox fields with inferred labels via `files/pictures.jl` `pdf_lines`.

**Step 2: Run tests to verify failure**

Run: `julia -O0 --project=. test/pdf_model_test.jl`
Expected: FAIL (`pdf/forms.jl` does not exist).

**Step 3: Implement `pdf/forms.jl`**

- `PDFProfile` struct (`fields::Dict{String,String}`, `signatures::Vector{SavedSignature}` with `:drawn` reusing `blocks/signature.jl` `Signature`, `:typed`, `:image`).
- `profile_path()` resolving to Ladder's settings directory (`pdf-profile.md`), `load_profile(path)`, `save_profile(path, profile)`.
- `match_profile(fields, profile; today=Dates.today())` with synonym normalization table (`full_name`/`applicant`/`your_name` → `name`, `email`/`e_mail` → `email`, `tel`/`phone`/`mobile` → `phone`, `date`/`today`/`signed_date` → formatted `today`, etc.).
- `detect_flat_fields(path, page, text_spans)` scanning `pdf_lines(path, page)` for:
  - Horizontal segments (`|y2 - y1| < 1.5`, `width >= 40pt`) → synthetic `:text` field sitting just above the line, labeled by nearest left/above `TextSpan`.
  - Closed or 4-sided squares (`7pt <= w, h <= 22pt`, `0.75 <= w/h <= 1.33`) → synthetic `:checkbox` field, labeled by nearest right `TextSpan`.

**Step 4: Run tests to verify they pass**

Run: `julia -O0 --project=. test/pdf_model_test.jl && julia -O0 --project=. test/pdf_bridge_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add pdf/forms.jl test/pdf_model_test.jl test/pdf_bridge_test.jl
git commit -m "Add pdf-profile.md autofill/signature store and flat-form field detection"
```

---

### Task 6: Retina Tiled Renderer & Live Skia Overlay Engine (`pdf/render.jl`)

**Files:**
- Create: `pdf/render.jl`
- Modify: `test/pdf_bridge_test.jl`

**Step 1: Write the failing test**

Add headless rendering tests to `test/pdf_bridge_test.jl`:
- `PDFRender.page_tile` returns crisp pixel buffers for `pages/plan.pdf` and respects zoom factor & rotation.
- `PDFRender.thumbnail_key` caches page thumbnails and invalidates on `invalidate_page!`.
- `PDFRender.render_page_overlays!` draws form highlights, checked boxes, highlights, text boxes, ink strokes, signatures, and redaction masks onto an offscreen Skia surface without error and produces visible non-white pixels at expected positions.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/pdf_bridge_test.jl`
Expected: FAIL (`pdf/render.jl` does not exist).

**Step 3: Implement `pdf/render.jl`**

- `TileCache` with bounded LRU memory cap (evicting off-screen tiles via `forget_picture` / Skia image release) keyed by `(source_path, source_index, mtime, rotation, scale_bucket, tile_rect)`.
- Two-tier rendering: fast page preview (`pdf_page`) for instant scroll, upgraded to crisp 2× Retina viewport tiles (`pdf_part`) for visible pages.
- `draw_overlays!(ctx, doc, page_idx, origin_x, origin_y, scale; active_field_id, selected_annot_id, search_hits, active_hit, selection_quads, show_form_tint, live_stroke, draft_rect)` drawing every annotation, form field state, signature stroke (`blocks/signature.jl`), and 8-handle selection box in Skia.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/pdf_bridge_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add pdf/render.jl test/pdf_bridge_test.jl
git commit -m "Add Retina viewport tile cache and Skia annotation/form overlay renderer"
```

---

### Task 7: Core `PDFEditorView` — Canvas, Quiet Chrome, Search, Selection & Inline Form Filling (`pdf/view.jl` Part 1)

**Files:**
- Create: `pdf/view.jl`

**Step 1: Implement `PDFEditorView` core layout & interaction**

Build `pdf/view.jl` cleanly following `video/view.jl` and `cad/view.jl` patterns (one-way host hooks via `file_part`, `corner_room`, `button_line`, `edge_rounds`, `make_field`):
- **Quiet-by-default chrome:**
  - Top bar matches Ladder's clean style (`file_part` breadcrumb on left, subtle collapsible mode buttons `Fill`, `Annotate`, `Sign`, `Pages`, `Edit`, `Export`, `Find` + sidebar toggle).
  - Bottom-center translucent status pill: `Page X / N`, `- 100% +`, `Fit Width`, `Fit Page`, view mode toggle (`Scroll` / `Single` / `Spread`).
  - Subtle **Form Bar** slides in automatically when a PDF has AcroForm fields (with `Fill with Profile`, `Detect Fields`, `Clear Form`, `Flatten Copy`).
- **Canvas & Viewport (`PDFCanvas <: SemanticUI`):**
  - Continuous vertical scroll (plus Single Page and Two-Page Spread layout math), trackpad scroll & pinch-to-zoom (`onpinch`), pan when zoomed, `⌘+` / `⌘-` / `⌘0` / `⌘1`.
  - Real PDF text selection (click-drag queries `PDFBridge.select_text`, renders translucent blue quads, `⌘C` copies to clipboard).
  - `⌘F` Find bar (live `PDFBridge.search`, highlights all matches in soft yellow and active match in bright orange, `Return`/`⌘G` next, `⇧Return`/`⌘⇧G` prev, `Esc` dismiss).
- **Interactive Form Filling:**
  - Click or `Tab` / `⇧Tab` focuses form fields in reading order (`PDFDoc.sorted_fields`) and auto-scrolls the field into view.
  - Text fields mount an inline Ladder `small_editor` (via `make_field` host hook, matching `cad/design_view.jl`!) right over the field rect; commits live to `PDFCommands.set_field!` on blur / `Return` / `Tab`.
  - Checkboxes & radio buttons toggle on click or `Space`.
  - Choice/dropdown widgets open a native Ladder popup menu.
  - Signature widgets open the Signature Picker popover.
  - `Fill with Profile` runs `PDFForms.match_profile` inside `PDFCommands.batch!`, highlighting filled fields briefly.
  - `Detect Fields` runs `PDFForms.detect_flat_fields` on the current page (or all pages) to turn flat forms into tabbable fill targets!

**Step 2: Smoke-test module load**

Run: `julia -O0 --project=. -e 'using Kip; @use "./pdf/view" => PDFViews; @assert isdefined(PDFViews, :PDFEditorView)'`
Expected: Exits 0 cleanly with zero syntax/load errors.

**Step 3: Commit**

```bash
git add pdf/view.jl
git commit -m "Add core PDFEditorView canvas, quiet chrome, text search/selection, and form filling"
```

---

### Task 8: Full Annotation Tools, Signatures, Sidebars, Page Organizer & Phase 2 UI (`pdf/view.jl` Part 2)

**Files:**
- Modify: `pdf/view.jl`

**Step 1: Add the full PDF Expert toolset, sidebars, inspector, and Phase 2 sheets**

Extend `pdf/view.jl` with:
- **Collapsible Left Sidebar (3 tabs):**
  1. **Pages:** Lazy Retina thumbnails, click to jump, `⌘`-click / `⇧`-click multi-select, drag-and-drop reorder, footer actions (`+ Blank`, `+ Insert PDF`, `Rotate ↻`, `Extract…`, `Delete`), plus drag-and-drop `.pdf` file onto sidebar to merge.
  2. **Outline (TOC):** Collapsible hierarchy from `doc.outline`; click jumps to destination page.
  3. **Notes & Fields:** Filterable list of all annotations & form fields grouped by page; click jumps & selects; delete button.
- **Collapsible Right Inspector:**
  - Contextual controls for active tool or selected annotation: font family, font size (`A-`/`A+`), color palette (Yellow, Green, Blue, Pink, Red, Ink, Black), stroke width, opacity, sticky note text editor, delete/duplicate buttons.
  - Autofill Profile section: quick preview of `pdf-profile.md`, button to open `pdf-profile.md` in Ladder, `Fill from Profile`, `Detect Flat Fields`.
- **Interactive Tool Handlers:**
  - `Select` (`V`): select text, select/drag/resize existing annotations (8 handles), arrow-key 1pt nudge (`⇧`-arrow 10pt), `Backspace` delete.
  - `Fill & Sign` (`F`): click anywhere on flat PDF to place typed text, `✓`, `✕`, `•`, or today's date (`D`).
  - `Highlight` (`H`), `Underline` (`U`), `Strikeout` (`K`): works both select-then-click and drag-over-text!
  - `Text Box` (`T`): click/drag to place FreeText box with inline editor.
  - `Sticky Note` (`N`): click to drop note icon and open inline comment popover.
  - `Shapes` (`S`): Line, Arrow, Rectangle, Oval with live drag preview.
  - `Pen` (`P`) & `Eraser` (`E`): freehand vector ink smoothed with `Sketches.simplify` and hit-tested eraser.
  - `Signature` (`G`): popover showing saved signatures from `pdf-profile.md`, **Draw** pad (trackpad/mouse canvas), **Type** (cursive script), **Image** picker, and **Save to Profile** toggle; click page to place and resize.
  - `Stamp & Image`: standard stamps (`APPROVED`, `DRAFT`, `CONFIDENTIAL`, `FINAL`, `VOID`, `REVIEWED`, date stamp) + insert image file.
  - **Phase 2 `Edit` Mode:**
    - `Edit Text`: highlights detected text blocks on hover; clicking opens inline edit box and records `TextEdit` via `PDFCommands.add_text_edit!`.
    - `Redact`: drag to mark redaction regions (striped red preview box) + prominent **Apply Redactions…** confirmation button calling `ContentEdit.apply_redactions!` permanently.
  - **Export & Tools Menu / Sheet:**
    - `Save` (`⌘S`), `Save As…` (`⌘⇧S`), `Save Flattened Copy…`, `Export Pages as PNG…`, `Run OCR (Searchable Text)…` (async background task with progress bar), `Compress PDF…`, `Set / Remove Password…`, `Print` (`⌘P`).

**Step 2: Smoke-test module load**

Run: `julia -O0 --project=. -e 'using Kip; @use "./pdf/view" => PDFViews; @assert isdefined(PDFViews, :PDFEditorView)'`
Expected: Exits 0 cleanly.

**Step 3: Commit**

```bash
git add pdf/view.jl
git commit -m "Add annotation tools, signature pad, sidebars, page organizer, and Phase 2 edit/redact/OCR UI"
```

---

### Task 9: Ladder Integration (`pdf/pdf_view.jl`, `main.jl`, `files/file_view.jl`, `files/long_file.jl`, `cad/design_view.jl`, `window/windows.jl`, `app/build.jl`)

**Files:**
- Create: `pdf/pdf_view.jl`
- Modify: `main.jl`
- Modify: `files/file_view.jl`
- Modify: `files/long_file.jl`
- Modify: `cad/design_view.jl`
- Modify: `window/windows.jl`
- Modify: `code/levels_view.jl`
- Modify: `app/build.jl`

**Step 1: Create `pdf/pdf_view.jl`**

Mirror `video/video_view.jl` & `cad/design_view.jl` cleanly:
- Define `const PDFFile = Union{FS.File{:pdf},FS.File{:PDF}}`.
- `pdf_part(e, path)`: caches `PDFViews.PDFEditorView(path=p)` under `e.nodes[(:pdf_editor, p)]`, reloads cleanly if file changed on disk while unmodified, manages focus between popup/editor/PDF view.
- Hook `PDFViews.make_field` to Ladder's `small_editor` (just like `Designs.new_field` in `cad/design_view.jl`!) so inline form inputs & text boxes have native Ladder editing, copy/paste, and selection.
- Hook `PDFViews.file_part`, `PDFViews.corner_room`, `PDFViews.button_line`, `PDFViews.edge_rounds` for `crumb_in_page` and Agent Mode (`page_card_round`).
- Register Ladder page hooks:
  - `page_view(e, o::PDFFile) = pdf_part(e, string(o.path))`
  - `page_fills(e, ::PDFFile) = true`
  - `page_covers(e, ::PDFFile) = true`
  - `crumb_in_page(e, ::PDFFile) = true`
  - `page_edited(e, o::PDFFile)`
- Register `pdfs(e)`, `unsaved_pdfs(e)`, `close_pdfs!(e)`, `pdf_tick!(e)`.
- Register command-palette actions: `Flatten PDF Copy`, `Run OCR on PDF`, `Compress PDF`, `Fill PDF Form from Profile`, `Detect Flat Form Fields`.

**Step 2: Wire Ladder touchpoints**

- `files/long_file.jl`: remove `.pdf` from `file_fill(path)` so full-page `.pdf` files open via `page_view(::PDFFile)` instead of read-only `file_zoom` (while inline breadcrumb/gallery `ZoomView` and `Pages` previews remain untouched!).
- `files/file_view.jl` & `code/levels_view.jl`: include `pdf_page(b)` in `FILE_VIEWS` so `⌘E` / level slider switches cleanly between `:file` (interactive PDF editor), `:text` (editable structured AcroForm fields + extracted text, applying field edits back when stepping up to `:file`!), `:hex`, and `:bits`.
- `cad/design_view.jl`: include `unsaved_pdfs(e)` alongside `unsaved_designs(e)` in `closes!(e, w)` and `CloseAsk` so closing a window or quitting Ladder with unsaved PDF edits prompts Save / Don't Save / Cancel.
- `window/windows.jl`: call `close_pdfs!(e)` in `onclose` and `pdf_tick!(e)` in window tick loop.
- `main.jl`: `@use "./pdf/pdf_view" exports...` and `@use "./pdf/agent" => PDFTools`.
- `app/build.jl`: compile `PDFBridge.compile(pdf_bridge)` into `helpers`, and add `com.adobe.pdf` (`Alternate` rank) to `CFBundleDocumentTypes` so Finder offers "Open With → Ladder" for PDF files.

**Step 3: Smoke-test Ladder load**

Run: `julia -O0 --project=. -e 'using Kip; @use "./main" => L; @assert isdefined(L, :PDFFile)'`
Expected: Exits 0 cleanly.

**Step 4: Commit**

```bash
git add pdf/pdf_view.jl main.jl files/file_view.jl files/long_file.jl cad/design_view.jl window/windows.jl code/levels_view.jl app/build.jl
git commit -m "Integrate PDFEditorView, ⌘E structured view, unsaved prompts, and Finder PDF open into Ladder"
```

---

### Task 10: Agent Tools (`pdf/agent.jl`)

**Files:**
- Create: `pdf/agent.jl`
- Modify: `test/pdf_view_test.jl`

**Step 1: Implement `pdf/agent.jl`**

Implement `Offer.about(::PDFEditorView)`, `Offer.status(::PDFEditorView)`, and `Offer.tools(::PDFEditorView)` via `agent/for_agents.jl`:
- All mutating tools run inside `on_main` and `PDFCommands.batch!` so an entire agent form fill or review pass undoes with a single `⌘Z`.
- Tools:
  - Inspect: `info`, `page_text`, `search`, `form_fields`, `annotations`, `outline`
  - Form filling: `set_field!`, `fill_fields!`, `fill_from_profile!`, `detect_flat_fields!`, `place_text!`, `place_check!`, `place_signature!`
  - Annotate: `highlight!`, `add_note!`, `add_stamp!`
  - Pages & Phase 2: `reorder_pages!`, `rotate_page!`, `delete_pages!`, `merge_pdf!`, `extract_pages!`, `edit_text!`, `redact!`, `ocr!`, `compress!`, `flatten_save!`, `undo!`, `redo!`, `save!`

**Step 2: Commit**

```bash
git add pdf/agent.jl
git commit -m "Add for_agents.jl tools for inspecting, filling, annotating, and editing PDFs"
```

---

### Task 11: End-to-End Headless Window Integration Tests & Full Verification (`test/pdf_view_test.jl`)

**Files:**
- Create: `test/pdf_view_test.jl`

**Step 1: Write comprehensive headless Ladder window tests**

Create `test/pdf_view_test.jl` covering:
1. Opening `pages/plan.pdf` opens `PDFEditorView` (not read-only `file_zoom`), `crumb_in_page` is true, and default chrome is quiet (sidebars collapsed).
2. Opening a generated AcroForm PDF: form fields are discovered and sorted in reading order; `Tab` advances fields; typing into a text field updates its value; toggling checkbox & radio updates states; `Fill from Profile` populates fields from a temp `pdf-profile.md`; `⌘Z` undoes the entire batch in one step.
3. Placing a signature, adding a highlight + text box + sticky note, rotating/reordering pages, and saving (`⌘S`): reopen file from disk and assert every filled form value, annotation, and page rotation persisted!
4. `⌘F` find locates matches and steps through them.
5. `⌘E` drops to structured `:text` level, editing a field line and pressing `⌘E` applies the edit back to the PDF view cleanly.
6. Unsaved PDF edits trigger `closes!(e, w) == false` (`CloseAsk` prompt).
7. `Offer.guide(v)`, `Offer.status(v)`, and agent tool calls (`form_fields`, `fill_fields!`, `highlight!`, `place_signature!`, `redact!`, `flatten_save!`, `undo!`, `save!`) work end-to-end.

**Step 2: Run the entire PDF test suite & check existing Ladder tests**

Run:
- `julia -O0 --project=. test/pdf_model_test.jl`
- `julia -O0 --project=. test/pdf_bridge_test.jl`
- `julia -O0 --project=. test/pdf_view_test.jl`
- Verify existing PDF-related tests (`test/takeoff_test.jl`, `test/gallery_test.jl`, etc.) still pass with zero regressions!

**Step 3: Commit**

```bash
git add test/pdf_view_test.jl
git commit -m "Add end-to-end Ladder window and agent tests for PDF editor and form filler"
```
