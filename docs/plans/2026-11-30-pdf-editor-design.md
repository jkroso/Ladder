# Ladder PDF Editor & Form Filler Design

A native PDF editor and form-filling experience for Ladder designed to replace **PDF Expert** while fitting Ladder's minimalist aesthetic, keyboard-first editing, ladder of abstraction, and built-in agent workflow.

> [!IMPORTANT]
> **Key decisions locked in**
> - **Scope:** Full **Phase 1** (Core Viewer + AcroForm & Flat-Form Filling + Signing + Annotations + Page Organizer + Save/Flatten) and **Phase 2** (In-place Baked Text Editing, True Stream-Level Redaction, Vision OCR Searchable Layer, Compression, Password Lock/Unlock).
> - **Engine:** Option A — macOS **PDFKit + CoreGraphics** (zero external runtime deps, bundled cleanly in `Ladder.app`) + Skia UI canvas, with a clean content-stream / `mutool` backend for Phase 2 in-place text editing and true redaction.
> - **Save model:** Direct PDF save (`⌘S`) writing standard AcroForms, annotations, and page operations directly to the `.pdf` file, plus **Save Flattened Copy** and **Save As…**.
> - **UI chrome:** Quiet by default (clean canvas like Ladder's existing viewer, with collapsible Edit/Fill toolbar and collapsible Thumbnails/Outline/Notes sidebar).
> - **Profile & Signatures:** Stored in plain Markdown/YAML at `pages/settings/pdf-profile.md` (reusing Ladder's `signature` stroke format) so both user and agent can read/edit them.

---

## Open Decisions (For Us to Decide Together)

1. **MVP scope — what must work on Day 1 so you can ditch PDF Expert?**
   - [x] **Phase 1 (Core Viewer + Form Filling + Signing + Markup):** Smooth multi-page viewer, text selection & search (`⌘F`), interactive AcroForm filling, flat-form click-to-type / checkmarks, reusable signatures, annotations (highlight, underline, strikeout, text box, sticky note, shapes, freehand ink, stamps, images), page organizer (reorder, rotate, delete, insert, merge, split), save + flatten.
   - [x] **Phase 2 (Direct PDF Content Editing & OCR):** Edit existing baked text in-place, true content-removing redaction, Vision OCR searchable text layer for scanned PDFs, PDF compression, password lock/unlock.
   - *Question:* Which PDF Expert features do you reach for **every week**, and are there any you never touch?

2. **Existing baked-text editing & true redaction engine:**
   - [x] **Option A (Recommended):** macOS **PDFKit + CoreGraphics** for all Phase 1 features (zero extra dependencies, clean `Ladder.app` bundling), plus a **clean content-stream / optional `mutool`** backend for Phase 2 in-place text edits and true stream-level redaction.
   - [ ] **Option B:** PDFKit + CoreGraphics only — "Edit Text" uses smart background-matched cover + replacement text box, and "Redact" rasterizes/flattens redacted pages so underlying text is genuinely gone (zero external libraries ever).
   - [ ] **Option C:** Bundle `libmupdf` from day one for everything (heavier build + AGPL licensing implications).

3. **Save model when editing a `.pdf`:**
   - [x] **Direct PDF save (`⌘S`) (Recommended):** Writes standard AcroForm values, PDF annotations, and page edits directly into the `.pdf` file (100% compatible with Preview, Acrobat, browsers, and PDF Expert), plus **Save Flattened Copy** and **Save As…** in the toolbar/menu.
   - [ ] **Non-destructive sidecar (`.pdf.edit`):** Keeps original PDF untouched and exports a new PDF. *(Simpler undo across sessions, but annoying when attaching a filled form to an email.)*

4. **Default UI chrome when opening a `.pdf`:**
   - [x] **Quiet by default (Recommended):** Matches your current `plan.pdf` screenshot — clean canvas with the top bar path, plus a slim floating/collapsible **Edit / Fill** toolbar (or `⌘E` / toolbar button) and collapsible left sidebar (Thumbnails / Outline / Annotations) so reading stays distraction-free.
   - [ ] **Full editor toolbar always visible** like PDF Expert's top bar.

5. **Autofill profile & Signatures storage:**
   - [x] Store saved signatures (reusing Ladder's `signature` stroke format) and personal autofill fields (name, email, phone, address, initials, custom fields) as plain Markdown/YAML under Ladder's settings folder (`pages/settings/pdf-profile.md`) so both you and Ladder's agent can read/edit them.

---

## 1. Engine Comparison & Architecture

### Comparing the 3 Engine Approaches

| Approach | Rendering & Forms | Annotations & Pages | True Text Edit & Redaction | Ladder Fit |
|---|---|---|---|---|
| **A. PDFKit + CoreGraphics + Skia UI (Recommended)** | Native macOS `PDFKit` + `CGPDFPage` Retina tiles; full AcroForm read/write | Full standard PDF annotations + page reorder/rotate/insert/merge/split | Phase 2: page-flatten redaction or optional `mutool`/stream rewrite | 100% native Skia canvas, Ladder themes, inline `small_editor`, `look()`, zero runtime deps |
| **B. Embed native `PDFView` NSView** | Native Apple viewer | Basic Apple annotations | None | Breaks Ladder's single-canvas Skia window, custom shortcuts, themes, and agent `look()` |
| **C. Bundle `libmupdf` for everything** | MuPDF rasterizer + AcroForm | Full annotations + pages | Full low-level stream control | Heavy C dependency in `Ladder.app`, AGPL license concerns, duplicates macOS frameworks Ladder already uses |

**Why Option A wins for Ladder:**
Ladder already links **CoreGraphics** (`files/pictures.jl`: `CGPDFDocument`, `pdf_part` Retina tiling, `pdf_lines` vector path extraction), **PDFKit** (`page/printing.jl`), **Vision** (`files/picture_words.jl`: `VNRecognizeTextRequest` OCR), and compiled **Swift helpers** (`swift.jl`, `app/build.jl`). Option A builds directly on these proven primitives with **zero new external dependencies** in Phase 1.

### System Architecture

```mermaid
flowchart LR
  File[".pdf File"] --> Bridge["pdf/bridge.jl (PDFKit + CoreGraphics FFI / Swift helper)"]
  Bridge --> Doc["pdf/document.jl (Document Model, Pages, Fields, Annots)"]
  Doc --> Cmds["pdf/commands.jl (Typed Edits + Batch Undo/Redo)"]
  Forms["pdf/forms.jl (AcroForms + Flat-Form Detection + Autofill)"] --> Cmds
  UI["pdf/view.jl (Skia Canvas, Sidebars, Toolbar, Form Overlays)"] --> Cmds
  Agent["pdf/agent.jl (for_agents.jl Tools)"] --> Cmds
  Cmds --> Render["pdf/render.jl (Retina Tile Cache + Live Skia Overlays)"]
  Render --> UI
  Cmds --> Save["pdf/save.jl (PDFKit Write, Flatten, Merge/Split, OCR)"]
  Save --> File
```

Every mutation — mouse click, typing into a form field, placing a signature, reordering a page, or an agent filling out a form — goes through `pdf/commands.jl`. Everything shares a single undo/redo stack (`⌘Z` / `⌘⇧Z`), and multi-step agent operations wrap in `batch!(doc, label)`.

---

## 2. Form Filling (Interactive + Flat PDFs)

Form filling is treated as a first-class workflow rather than an afterthought.

### A. Interactive AcroForms (Native PDF Form Fields)
On open, Ladder inspects every page's widget annotations (`PDFAnnotation` with subtype `/Widget`) via PDFKit and maps them to typed Ladder form fields:

| PDF Widget Type | Behaviour in Ladder |
|---|---|
| **Text field** (single-line, multiline, comb/fixed-char boxes) | Click or `Tab` activates an inline Ladder `small_editor` positioned directly over the field rect, respecting font size, alignment, max length, and comb spacing |
| **Checkbox** | Single click or `Space` toggles checked/unchecked (`PDFWidgetCellState`); renders crisp check/cross matching the widget's appearance |
| **Radio button group** | Grouped by field name; clicking one selects it and deselects siblings |
| **Dropdown / Combo & Listbox** | Native Ladder popup menu listing the field's options (plus editable text if combo allows custom input) |
| **Signature field** | Click opens the **Signature Picker** (saved signatures, draw new, type, or image) and places the signature fitted cleanly inside the box |
| **Push button / Reset** | Supports reset-form actions safely (no arbitrary JavaScript execution by default for security) |

**Form UX details:**
- **Subtle form highlight:** Interactive fields show a gentle translucent blue tint (toggleable) so fillable areas are immediately obvious without obscuring the document.
- **Keyboard flow:** `Tab` / `⇧Tab` advances fields in visual reading order (top-to-bottom, left-to-right across pages), auto-scrolling the target field into view. `Return` commits single-line fields; `Esc` exits the active field.
- **Form bar banner:** When a PDF contains interactive form fields, a subtle slim bar offers **Fill with Profile**, **Clear Form**, and **Flatten Copy**.

### B. Flat / Non-Interactive Forms (Scanned or Printed PDFs)
Many real-world forms (leases, medical intake sheets, government scans) have **no AcroForm widgets**. Ladder makes filling them effortless:
- **Fill & Sign mode:**
  - Click anywhere to type text directly at the baseline (auto-sized to match nearby text height; quick `A-` / `A+` controls).
  - One-click stamps for `✓` (checkmark), `✕` (cross), `•` (dot), and today's date (`D`).
  - Drag any placed text, check, or signature to nudge its position (`↑↓←→` for 1pt fine positioning).
- **Smart Blank Detection (using Ladder's existing `pdf_lines` + Vision OCR):**
  - Optional **"Detect Fields"** action scans horizontal underline segments and small empty squares (`☐`) from `pdf_lines` (vector PDFs) or Vision layout analysis (scanned PDFs), turning them into temporary tabbable fill targets with inferred labels (e.g. `Full Name:`, `Date:`)!

### C. Signatures & Personal Autofill Profile
- **Saved Signatures:** Stored in `pages/settings/pdf-profile.md` using Ladder's existing `blocks/signature.jl` vector stroke format (`pen x,y ...`), plus typed cursive signatures or transparent PNGs. Smooth vector ink scales sharply at any zoom or print DPI.
- **Autofill Profile:** Plain Markdown key-value pairs (`name`, `initials`, `email`, `phone`, `address`, `company`, `abn`, etc.). Clicking **Fill with Profile** (or asking Ladder's agent) matches AcroForm field names & nearby labels to populate fields in one undoable batch, highlighting auto-filled fields for quick review.

---

## 3. PDF Editor, Annotations & Page Organization

### Reading & Navigation
- **View modes:** Continuous vertical scroll (default), Single Page, Two-Page Spread; smooth trackpad pinch zoom, `⌘+` / `⌘-`, Fit Width (`⌘1`), Fit Page (`⌘0`), Actual Size.
- **Crisp Retina rendering:** Viewport-only tiled rendering via `CGPDFPage` (`files/pictures.jl` `pdf_part` approach) with a fast low-res preview pass + sharp 2×/Retina tile pass so 500-page PDFs open instantaneously and zoom stays razor sharp.
- **Real text selection & search:** `PDFSelection` hit-testing lets you select, highlight, and `⌘C` copy text across lines and pages; `⌘F` opens Ladder's find bar with live match highlights across the document and `⌘G` / `⌘⇧G` navigation.
- **Collapsible Left Sidebar (3 tabs):**
  1. **Thumbnails** — drag to reorder pages, multi-select (`⌘`-click / `⇧`-click), right-click or toolbar to rotate 90° CW/CCW, duplicate, delete, insert blank page, insert from another PDF, or extract selected pages into a new `.pdf`.
  2. **Outline (TOC)** — collapsible tree from `PDFOutline`; click to jump.
  3. **Annotations & Fields** — searchable list of all highlights, notes, markup, and form fields grouped by page; click to jump or delete.

### Annotation & Markup Tools
All annotations save as **standard PDF annotations** (`PDFAnnotation`), so they remain editable in Preview, Acrobat, and PDF Expert:
- **Text Markup:** Highlight, Underline, Strikethrough (5-color palette, snapped to text selection quads; can either select-then-click or pick-tool-then-drag).
- **Text Box (`T`):** FreeText annotation with font, size, color, alignment, and optional background/border.
- **Sticky Note (`N`):** Pop-up comment icon attached to a point or text highlight.
- **Shapes (`S`):** Line, Arrow, Rectangle, Rounded Rect, Oval — configurable stroke width, stroke color, fill color, and opacity.
- **Freehand Ink (`P`) & Eraser (`E`):** Smooth vector strokes simplified cleanly (reusing `blocks/sketch.jl` smoothing).
- **Signature (`G`) & Stamps / Images:** Saved signatures, standard/custom stamps (`APPROVED`, `CONFIDENTIAL`, `DRAFT`, date stamp), and drag-and-drop image placement (PNG/JPEG).

### Direct Content Editing & Utilities (Phase 2)
- **Edit Existing Text:** Click a paragraph/line in **Edit** mode to modify text directly (preserving font/size/alignment as closely as possible).
- **True Redaction:** Draw redaction boxes, preview masked areas, then **Apply Redactions** — permanently removes underlying text/graphics in those regions before saving.
- **OCR Scanned PDFs:** Runs Apple Vision (`VNRecognizeTextRequest` with bounding boxes, extending `files/picture_words.jl`) in a background task and embeds an invisible searchable/selectable text layer into the PDF.
- **Document Utilities:** Merge PDFs (drag-and-drop a `.pdf` onto the Thumbnails sidebar), Split / Extract pages, Crop pages, Flatten PDF (bakes all forms & annotations into page content), Compress / Optimize images, Password Protect / Unlock.

---

## 4. UI Layout & Ladder Integration

### Interface Sketch

```sketch
box radius 8 10,10 730,450
line 10,46 730,46
text size 12 22,22 ~/.../plan.pdf  — edited
box radius 5 blue 215,17 265,37
text size 11 blue 226,21 Fill
box radius 5 273,17 340,37
text size 11 282,21 Annotate
box radius 5 348,17 400,37
text size 11 360,21 Sign
box radius 5 408,17 462,37
text size 11 418,21 Pages
box radius 5 470,17 518,37
text size 11 482,21 Edit
box radius 5 612,17 666,37
text size 11 624,21 Export
box radius 5 674,17 720,37
text size 11 686,21 Find

line 158,46 158,450
line 586,46 586,450

text size 11 22,58 [Pages] [TOC] [Notes]
box radius 4 blue 24,84 142,176
text size 11 blue 66,124 Page 1
box radius 4 24,188 142,280
text size 11 66,228 Page 2
text size 4 24,292 142,384
text size 11 66,332 Page 3
text size 11 24,424 + Insert  Rotate  Del

box radius 3 188,64 556,412
text size 13 280,92 APPLICATION FORM
box radius 3 blue 212,126 530,152
text size 11 blue 220,133 Name:  Jake Rosoman|
box radius 3 blue 212,164 360,190
text size 11 blue 220,171 Date:  30 Nov 2026
box radius 3 blue 376,164 530,190
text size 11 blue 384,171 [x] Agree to terms
box radius 4 green 212,336 410,388
text size 12 green 258,356 ~ Signature ~

text size 11 288,426 1 / 3    [-] 100% [+]   [Fit]

text size 12 600,58 Inspector
text size 11 600,84 Tool: Text Box
text size 11 600,110 Font: Helvetica  12pt
text size 11 600,136 Color:  ● ● ● ● ●
text size 11 600,162 Opacity: [=====-] 100%
line 596,196 720,196
text size 11 600,210 Autofill Profile
box radius 4 blue 600,232 716,256
text size 11 blue 616,238 Fill from Profile
box radius 4 600,264 716,288
text size 11 614,270 Flatten & Save…
```

### Ladder Integration Hooks
Following the clean full-page editor pattern established by `cad/design_view.jl` and `video/video_view.jl`:
- **Replaces read-only `file_zoom` for `.pdf`:** Register `PDFFile = Union{FS.File{:pdf},FS.File{:PDF}}` with `page_view`, `page_fills`, `page_covers`, `crumb_in_page`, `page_edited`, and `CloseAsk` unsaved-changes prompts on close/quit (`⌘W`, `⌘Q`).
- **Keep `ZoomView` / `Pages` working** for inline `.pdf` previews inside breadcrumbs and markdown gallery thumbnails, while clicking/opening a `.pdf` file opens the full `PDFEditorView`.
- **Ladder of Abstraction (`⌘E` / Level Slider):**
  - `:file` — Interactive PDF Editor & Form Filler
  - `:text` — **Structured Form & Text View**: shows all AcroForm fields (`field_name: value`) and page text as editable text — edit fields in bulk (or paste values), hit `⌘E` to jump straight back to the rendered PDF!
  - `:hex` — Hex bytes
  - `:bits` — Bits
- **Keyboard Shortcuts:**
  - `⌘F` Find, `⌘G` / `⌘⇧G` Next/Prev match
  - `⌘S` Save, `⌘⇧S` Save As / Flatten Copy, `⌘P` Print, `⌘Z` / `⌘⇧Z` Undo/Redo
  - `Tab` / `⇧Tab` Next/Prev form field
  - `V` Select/Hand, `H` Highlight, `T` Text Box, `N` Note, `P` Pen, `G` Signature, `S` Shape
  - `⌘+` / `⌘-` / `⌘0` Zoom in/out/fit, `⌘[` / `⌘]` Rotate page, `⌘E` Toggle structured form/text level

### Built-in Agent Tools (`pdf/agent.jl` via `for_agents.jl`)
With Ladder's agent pane open beside a PDF, the agent can inspect and manipulate the document safely through the shared undo stack:

| Category | Offered Functions |
|---|---|
| **Inspect** | `info(shown)`, `page_text(shown, page)`, `search(shown, query)`, `form_fields(shown)`, `annotations(shown; page=nothing)`, `outline(shown)` (plus `look()`) |
| **Form Filling** | `set_field!(shown, name, value)`, `fill_fields!(shown, pairs)`, `place_text!(shown, page, x, y, text; size=12)`, `place_check!(shown, page, x, y)`, `place_signature!(shown, page, x, y, w, h; name="default")` |
| **Annotate** | `highlight!(shown, page, query_or_rects; color="yellow", note="")`, `add_note!(shown, page, x, y, text)`, `add_stamp!(shown, page, x, y, label)` |
| **Pages & Output** | `reorder_pages!(shown, order)`, `rotate_page!(shown, page, degrees)`, `delete_pages!(shown, pages)`, `merge_pdf!(shown, path; after=nothing)`, `extract_pages!(shown, pages, out_path)`, `ocr!(shown; pages=nothing)`, `flatten_save!(shown, out_path)`, `undo!(shown)`, `redo!(shown)`, `save!(shown)` |

*Example workflow:* Open a 12-page contract or tax PDF in Ladder, open the agent pane, and type: *"Fill out sections A and B using my details in `pdf-profile.md`, put today's date next to the signature line, and highlight any cancellation fees."* Everything updates live in front of you and undoes with one `⌘Z`.

---

## 5. Module Layout & Testing Plan

Following Ladder's clean module boundaries (deep modules, one-way seam into `main.jl` — avoiding monkey-patched globals per `docs/architecture-review.md`):

| File | Responsibility |
|---|---|
| `pdf/bridge.swift` + `pdf/bridge.jl` | Compiled Swift/C helper (or direct ObjC FFI) wrapping `PDFKit` + `CoreGraphics` + `Vision` for reading/writing AcroForms, annotations, outlines, text selections, page ops, flattening, and OCR |
| `pdf/document.jl` | Pure Julia document model: pages, geometry (PDF points ↔ view coords), form widgets, annotations, outline tree |
| `pdf/commands.jl` | Typed undoable commands (`SetField`, `AddAnnotation`, `MoveAnnotation`, `DeleteAnnotation`, `ReorderPages`, `RotatePage`, `InsertPages`, `DeletePages`, `Batch`) |
| `pdf/forms.jl` | Form field ordering, validation, flat-form blank detection (`pdf_lines` + OCR), autofill profile matching (`pdf-profile.md`), saved signatures (`blocks/signature.jl`) |
| `pdf/render.jl` | Retina viewport tile cache (`CGPDFPage`), annotation/form Skia overlay renderer, thumbnail generator |
| `pdf/view.jl` | `PDFEditorView` UI: continuous/single/spread canvas, floating/top toolbar, collapsible left sidebar (Thumbnails/Outline/Notes), right inspector, inline `small_editor` for form fields & text boxes, Find bar |
| `pdf/pdf_view.jl` | Ladder integration: `PDFFile`, `page_view`, `page_fills`, `page_covers`, `crumb_in_page`, `page_edited`, `FILE_VIEWS` (`⌘E` structured view), unsaved close guard |
| `pdf/agent.jl` | `Offer.about`, `Offer.status`, `Offer.tools` for Ladder's agent pane |

### Testing Strategy
- **`test/pdf_model_test.jl`** — Fast windowless unit tests: coordinate transforms (including 90°/180°/270° rotated pages), command execution & batch undo/redo, reading-order tab sorting, profile-to-field matching, structured `:text` view round-trips.
- **`test/pdf_bridge_test.jl`** — Headless round-trip tests on generated fixture PDFs (AcroForm text/checkbox/radio/dropdown PDFs, multi-page PDFs, `pages/plan.pdf`): verify filled values, annotations, page reordering/rotation/merge/split, and flattened output survive save → reopen and verify rendered pixels.
- **`test/pdf_view_test.jl`** — Headless Ladder window tests: opening `.pdf`, tabbing through form fields, typing values, toggling checkboxes, placing a signature, `⌘F` search, `⌘S` save, `⌘E` structured view round-trip, unsaved close prompt, and `pdf/agent.jl` tool calls.
