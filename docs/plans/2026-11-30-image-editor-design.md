# Ladder Image Editor — Design & Implementation Plan

A fast, non-destructive image editor built natively into Ladder using Skia and macOS ImageIO / Vision — designed for everyday image editing, screenshot annotation, photo adjustments, layered compositions, and agent-assisted editing.

> [!IMPORTANT]
> **Locked-in Design Decisions**
> - **Hybrid editing:** Direct editing on plain rasters (`.png`, `.jpg`, `.heic`, `.webp`, `.tiff`, `.bmp`, `.gif`) + plain-text layered `.art` projects dropping to source with `⌘E`.
> - **Folder type:** `ImageDirectory` (declared via `.ladder` / `OWN_KINDS`, `Show Folder As → Image`, `New Image`) holding `project.art` and all composition assets (pasted images, masks, source photos).
> - **Smart `⌘S`:** Overwrites raster in place when flat; prompts **Save Flattened** vs **Save as `.art` Project** when multiple layers or masks exist. `⌘⇧E` opens Export.
> - **v1 Scope:** Photo & Screenshot Powerhouse + Clean Layer Stack (crop/straighten/rotate/flip/resize, non-destructive adjustments & histogram, before/after, layers & blend modes, vector annotations, blur/pixelate redaction, macOS Vision Remove BG & Smart Text Redact, Screenshot Beautifier, Agent Mode).

---

## 1. Key Design Decisions to Align On

Tick the options you want in Ladder and save (`⌘S`) — my recommendation is listed first for each:

### Decision A: Opening Plain Images (`.png`, `.jpg`, `.heic`) vs. Layered Projects

- [x] **Hybrid: Direct edit on rasters + plain-text layered projects** *(Recommended)* — Opening any `.png`/`.jpg`/`.heic`/`.webp` opens `ImageView` directly (clean zoomable canvas by default, tools/inspector one click or shortcut away). Plain-text project files store full multi-layer non-destructive documents that drop to source with `⌘E`.
- [ ] **Sidecar-first (`.png` + hidden `.edits` recipe)** — Editing `photo.png` never overwrites `photo.png`; edits save to a plain-text sidecar file and only Export writes a baked image. Originals are always safe, though Finder/other apps won't see edits until exported.
- [ ] **Project-only (layered project files only)** — `.png`/`.jpg` stay in the current read-only `ZoomView` with an "Edit" button that creates a project file. Simplest model, but adds an extra step for quick screenshot crops/markups.

### Decision B: What `⌘S` Does When Editing a Plain `.png` / `.jpg` Directly

- [x] **Smart save in place** *(Recommended)* — `⌘S` overwrites the raster file in place (preserving format); if you added multiple layers or non-destructive masks, Ladder prompts **"Save Flattened" vs "Save as Layered Project"** so you never silently lose layers. `⌘⇧E` always opens **Export** (PNG, JPEG, WebP, HEIC, TIFF, or Copy to Clipboard).
- [ ] **Always overwrite flattened** — `⌘S` always writes a flattened raster back to the opened path; **Save as Project** creates a layered document explicitly.
- [ ] **Never overwrite original** — `⌘S` always saves a non-destructive layered project beside the original; only Export writes a raster file.

### Decision C: Scope of v1 Tools

- [x] **Photo & Screenshot Powerhouse + Clean Layer Stack** *(Recommended)* — Crop/Straighten/Rotate/Flip/Resize, Non-destructive Adjustments & Presets, Before/After compare, Layers & Blend Modes, Vector Annotations (arrows, boxes, callouts, numbered steps, text, freehand pen/highlighter), Blur/Pixelate Redaction, macOS Vision **Remove Background** & **Smart Text Redact**, Screenshot Beautifier (padding + gradient backdrop + shadow), and full **Agent Mode**.
- [ ] **Include bitmap pixel painting & selections in v1** — Also include soft raster brush/eraser on bitmap layers, lasso/magic-wand selection masks, clone/heal stamp, and flood fill in v1 (instead of scheduling them as Phase 2).

### Decision D: Project File Extension

- [ ] **`.pic`** *(Recommended)* — Short, Ladder-like (pairs with `.cut` and `.sc`), and avoids macOS Finder's `.img` DiskImageMounter association.
- [ ] **`.img`** — Short and obvious, though macOS associates `.img` with DiskImageMounter in Finder.
- [ ] **`.art`** — Clean, zero Finder conflict.
- [ ] **`.canvas`** — Descriptive, zero Finder conflict.
- [x] `.art` with a special folder type to contain all the assets in the layer composition

### Decision E: Folder Kind (`ImageDirectory`)

- [ ] **No new folder kind** *(Recommended)* — Standalone project files + direct raster editing + existing `PicturesDirectory` / `ScreenshotsDirectory` integration are enough.
- [x] **Add `ImageDirectory`** (via `.ladder` / `OWN_KINDS`, like `VideoDirectory`) — For multi-asset image projects with a folder holding source images and `project.<ext>`.

---

## 2. Architecture

```mermaid
flowchart LR
  File["ImageDirectory (.ladder + project.art) or Raster (.png/.jpg/.heic)"] --> Doc["image/doc.jl (Model, Parser & Formatter)"]
  Doc --> Cmds["image/commands.jl (Typed Edits + Batch Undo)"]
  UI["image/view.jl (Canvas, Tools, Inspector, Layers)"] --> Cmds
  Agent["image/agent.jl (for_agents.jl Offer Tools)"] --> Cmds
  IO["image/io.jl (ImageIO + Skia Decode/Encode + Pasteboard)"] --> Render
  Filters["image/filters.jl (Color Matrix, LUTs, Blur, Histogram)"] --> Render
  Vision["image/vision.jl (macOS Subject Mask & OCR Boxes)"] --> Cmds
  Cmds --> Render["image/render.jl (Skia Compositor & Offscreen Export)"]
  Render --> UI
  Render --> IO
```

### Core Architectural Principles
1. **Single Mutation Path:** Every edit — dragging a crop handle, moving an adjustment slider, drawing an arrow, running Vision background removal, or an Agent tool call — executes through `image/commands.jl`. Every change renders live in the canvas and rolls back cleanly with `⌘Z` / `⌘⇧Z`. Multi-step edits (like an agent redacting 5 secrets at once) wrap in `batch!(doc, label)` so they undo as a single step.
2. **Narrow Seam with `main.jl`:** Following [architecture-review.md](file:///Users/jake/Desktop/JuliaLang/Ladder/docs/architecture-review.md), all editor logic lives under `image/` with a single thin adapter `image/image_view.jl` hooking into Ladder's `page_view`, `page_fills`, `page_covers`, `crumb_in_page`, `page_edited`, `FILE_VIEWS`, and `Offer` protocols.
3. **Preview = Export Parity:** Live canvas preview and final export run the exact same `image/render.jl` Skia compositing pipeline (live preview renders at viewport resolution/zoom with cached source textures; export renders at full native canvas pixel dimensions).
4. **Zero Heavy External Dependencies:** Built entirely on `Skia.jl` (already in `Project.toml`) plus macOS native `ImageIO`, `CoreGraphics`, `AppKit`, and `Vision` (already used in [pictures.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/files/pictures.jl) and [picture_words.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/files/picture_words.jl)).

---

## 3. Plain-Text Recipe Format & Ladder of Abstraction (`⌘E`)

Every layered project is a human-readable, diffable plain-text file. Pressing `⌘E` steps down through `FILE_VIEWS` (`:file` → `:text` → `:hex` → `:bits`), letting you inspect or hand-edit exact coordinates, colours, or adjustment values, then `⌘E` back up to re-render immediately.

```yaml
size: 1600x1000
bg: #0f172a
crop: 0, 0, 1600, 1000
rotate: 0

layer backdrop
  fill: linear 135deg #1e293b #334155

layer shot
  image: screenshot.png
  pos: 80, 60
  size: 1440x880
  radius: 14
  shadow: 0, 18, 42, #00000055

layer tone
  adjust:
    exposure: 0.12
    contrast: 1.06
    saturation: 1.05
    warmth: 0.08
    sharpen: 0.25

layer hide-token
  effect: blur 20
  mask: rect 412, 188, 290, 28 radius 6

layer pointer
  arrow: 1080, 320 -> 890, 255
  color: #ef4444
  width: 4

layer step1
  badge: 1
  at: 1098, 320
  color: #ef4444
  size: 28

layer caption
  text: "Enable auto-save here"
  at: 1126, 306
  font: Helvetica Neue
  size: 22
  weight: 600
  color: #ffffff
  bg: #ef4444
  padding: 6, 12
  radius: 8
```

### Layer Kinds

| Kind | Fields | Purpose |
|---|---|---|
| `image` | `image` (path or inline asset), `fit`, `pos`, `size`, `rotate`, `flip`, `radius`, `shadow` | Base photo, pasted screenshot, overlay graphic, or cutout subject |
| `adjust` | `exposure`, `brightness`, `contrast`, `highlights`, `shadows`, `saturation`, `vibrance`, `warmth`, `tint`, `hue`, `sharpen`, `vignette`, `grayscale`, `sepia`, `invert`, `preset` | Non-destructive global or masked colour & tone grading |
| `effect` | `effect` (`blur <r>`, `pixelate <size>`, `solid <hex>`) + `mask` | Localized privacy redaction, depth blur, or mosaic |
| `shape` | `rect` / `oval` / `line` / `arrow`, `stroke`, `fill`, `width`, `radius`, `dash` | Callouts, highlights, framing, diagrams |
| `text` | `text`, `at`, `font`, `size`, `weight`, `color`, `bg`, `align`, `padding`, `radius`, `shadow` | Titles, labels, watermarks, annotations |
| `badge` | `badge` (number/letter), `at`, `size`, `color`, `text-color` | Numbered callout markers (`①`, `②`, `③`) for tutorials & bug reports |
| `stroke` | `pen` / `highlighter`, `points` (path coordinates), `color`, `width`, `softness` | Resolution-independent freehand drawing & highlighting |
| `fill` | `fill` (solid hex or `linear`/`radial` gradient) | Solid backgrounds, screenshot frames, colour washes |

**Common layer fields** (omitted when at defaults): `id`, `on` (`true`), `lock` (`false`), `opacity` (`1.0`), `blend` (`normal`, `multiply`, `screen`, `overlay`, `darken`, `lighten`, `soft-light`, `hard-light`, `difference`), `mask` (`rect`, `oval`, `path`, or `alpha <file.png>` with optional `invert: true`).

**Resilience:** `parse_doc(text)` returns `(doc, warnings)` so typos made in `⌘E` text mode show a non-fatal banner instead of breaking the canvas, and unknown keys round-trip safely in `extra`.

---

## 4. Rendering, Filters & macOS Vision Engine

### Skia Compositing Pipeline (`image/render.jl` & `image/filters.jl`)
1. **Viewport & Canvas:** Draws a subtle alpha checkerboard behind transparent areas, clipped to the active `crop` (or full canvas with darkened outside overlay while the Crop tool is active).
2. **Layer Walk (bottom → top):**
   - Skips hidden layers (`on == false`).
   - Applies layer `opacity` and `blend` mode via `SkPaint` + `sk_canvas_save_layer`.
   - Applies optional `mask` (rounded rect/ellipse clip, vector path clip, or alpha-channel `DST_IN` mask image such as a Vision foreground matte).
   - **Image layers:** Drawn from mtime-keyed `ImageCache` (`SkImage` decoded via Skia or macOS `ImageIO` for HEIC/TIFF/SVG with EXIF orientation normalized).
   - **Adjustment layers:** Combines:
     - A 4×5 **Skia Color Matrix** (`exposure`, `brightness`, `contrast`, `saturation`, `warmth`, `tint`, `hue`, `grayscale`, `sepia`, `invert`).
     - A 256-entry **Per-Channel LUT (`sk_colorfilter_new_table_argb`)** for smooth `highlights`, `shadows`, `vibrance`, and tone curves.
     - Optional **Image Filters** for `sharpen` (unsharp mask via blur-subtract / 3×3 convolution) and `vignette` (radial gradient multiply).
   - **Effect layers:** Captures the underlying backdrop inside `mask` (`sk_canvas_save_layer` backdrop filter for Gaussian blur, or downscale+nearest-upscale for crisp pixelate/mosaic).
   - **Vector / Text / Badge / Stroke layers:** Anti-aliased Skia paths, rounded rects, arrowheads, drop shadows, and `skia_font` text layout.
3. **Histogram & Sampling (`image/filters.jl`):** Computes 256-bin R, G, B, and Luma histograms from a fast downsampled composite (e.g., 256px max edge) on demand, plus exact `(x, y)` RGBA sampling for the Eyedropper loupe.

### Native macOS Vision Superpowers (`image/vision.jl`)
Reusing Ladder's proven `objc` FFI pattern from [picture_words.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/files/picture_words.jl):
- **Remove Background / Isolate Subject:** Calls `VNGenerateForegroundInstanceMaskRequest` (macOS 14+, gracefully disabled with an informative message on older macOS) on a background thread (`gc_safe=true`), extracts the alpha matte as a PNG mask, and attaches it non-destructively to the target layer's `mask`. Users can toggle, invert, or refine it—or drop a new gradient/image layer behind it!
- **Smart Text Redact:** Calls `VNRecognizeTextRequest` to return normalized bounding boxes + text strings for every text line in the image. Clicking a detected text box in the Redact tool (or asking the agent to redact emails/keys) adds a non-destructive `effect: blur` or `effect: solid` layer right over that box.

### Native Image I/O (`image/io.jl`)
- **Read:** PNG, JPEG, WebP, GIF, BMP via Skia; HEIC, HEIF, TIFF, SVG, ICO, ICNS, PSD via macOS `ImageIO` / `NSImage`, automatically normalizing EXIF rotation tags so portrait iPhone photos open upright.
- **Write / Export:** PNG (lossless, alpha), JPEG (quality slider 1–100), WebP (quality + alpha), HEIC (via `CGImageDestination` `public.heic`), TIFF, plus **Copy Flattened Image** to macOS Pasteboard (`NSPasteboard`).

---

## 5. Editor Layout & Interaction Design

Opening an image starts clean and uncluttered — the image takes centre stage with full zoom/pan support. Tools sit in a slim left rail; the right Inspector can collapse completely (`Tab` or toolbar toggle) for distraction-free viewing.

```sketch
box radius 8 10,10 710,432
line 10,44 710,44
text size 13 22,22 project.art
box radius 5 235,17 285,37
text size 11 247,22 100%
box radius 5 292,17 332,37
text size 11 303,22 Fit
box radius 5 339,17 424,37
text size 11 348,22 Before/After
box radius 5 blue 510,17 564,37
text size 11 blue 520,22 Inspect
box radius 5 green 572,17 632,37
text size 11 green 583,22 Export
box radius 5 640,17 698,37
text size 11 651,22 Undo

line 54,44 54,432
line 518,44 518,432

box radius 4 blue 17,56 47,82
text size 11 blue 27,63 V
box radius 4 17,90 47,116
text size 11 27,97 C
box radius 4 17,124 47,150
text size 11 27,131 B
box radius 4 17,158 47,184
text size 11 27,165 S
box radius 4 17,192 47,218
text size 11 27,199 T
box radius 4 17,226 47,252
text size 11 27,233 R
box radius 4 17,260 47,286
text size 11 27,267 1
box radius 4 17,294 47,320
text size 11 27,301 I

box radius 6 76,66 496,372
box radius 4 110,102 462,336
text size 13 218,205 Canvas (Skia Viewport)
box radius 3 orange 145,140 275,164
text size 11 orange 156,146 [blur redact]
arrow red width 2 390,260 288,195
oval red 392,250 416,274
text size 11 red 401,256 1

line 54,398 518,398
text size 11 68,408 1600 x 1000 px   ·   RGBA   ·   100%   ·   (412, 188)

text size 12 530,56 Adjustments
box radius 4 530,76 698,116
text size 10 572,90 RGB Histogram
text size 11 530,126 Exposure      +0.12
text size 11 530,144 Contrast      +6%
text size 11 530,162 Saturation    +5%
text size 11 530,180 Warmth        +8%
box radius 4 blue 530,202 622,224
text size 10 blue 540,208 Remove BG
box radius 4 628,202 698,224
text size 10 647,208 Auto

line 518,236 710,236
text size 12 530,246 Layers              +
box radius 4 blue 530,268 698,294
text size 11 blue 540,275 arrow   pointer
box radius 4 530,300 698,326
text size 11 540,307 effect  hide-token
box radius 4 530,332 698,358
text size 11 540,339 adjust  tone
box radius 4 530,364 698,390
text size 11 540,371 image   screenshot.png
text size 10 530,404 Blend: Normal   Op: 100%
```

### Tool Rail & Shortcuts

| Key | Tool / Action | Behaviour |
|---|---|---|
| `V` | **Select / Move** | Click to select layers, drag to move, drag 8 handles to resize, corner outer handle to rotate, double-click text to edit in place |
| `C` | **Crop & Straighten** | Interactive crop frame with rule-of-thirds grid, aspect presets (`Free`, `1:1`, `4:3`, `16:9`, `3:2`), straighten dial, `Return` apply / `Esc` cancel |
| `B` | **Pen / Highlighter** | Freehand vector strokes (smooth Catmull-Rom / quadratic curves); toggle solid pen vs. translucent highlighter; `[` / `]` adjust width |
| `S` | **Shape / Arrow** | Draw rectangles, rounded boxes, ovals, lines, arrows (`⇧` constrains squares/circles/45° angles) |
| `T` | **Text** | Click anywhere to type styled text or pill badges; live font/size/colour/bg controls |
| `R` | **Redact (Blur / Pixelate)** | Drag to obscure a region, or click **Detect Text** to highlight OCR boxes and click any box to redact it |
| `N` | **Step Badge** | Click to stamp auto-incrementing numbered markers (`1`, `2`, `3`, …) |
| `I` | **Eyedropper** | Magnified pixel loupe under cursor; click copies hex colour and sets active tool colour |
| `\` | **Before / After** | Hold to peek unedited original; toggle split-wipe bar in toolbar |
| `Space` + drag | **Pan** | Pan canvas from any tool (trackpad two-finger scroll & pinch-to-zoom also work natively) |
| `⌘+` / `⌘-` / `⌘0` / `⌘1` | **Zoom** | Zoom in, zoom out, fit to window, 100% actual pixels |
| `⌘[` / `⌘]` | **Layer Order** | Send backward / bring forward |
| `⌘D` / `⌫` | **Duplicate / Delete** | Duplicate or delete selected layer |
| `⌘V` / `⌘C` | **Paste / Copy** | Paste clipboard image as new layer; copy selected layer or flattened composite |
| `⌘Z` / `⌘⇧Z` | **Undo / Redo** | Full command history including batched agent edits |
| `⌘S` / `⌘⇧E` | **Save / Export** | Save document (`⌘S`); open Export sheet (`⌘⇧E`) |
| `⌘E` | **Source Level** | Step down to plain-text recipe (for `.art`) and back up |

---

## 6. Ladder Integration & Agent Mode

### Seamless Ladder Workflows
- **`ImageDirectory` folder type (`OWN_KINDS`):** Declared via `.ladder` (`Ladder.ImageDirectory`, via **Show Folder As → Image** or **New Image**). Holds `project.art` plus all composition assets (source photos, pasted layers, Vision alpha masks). Opening the folder opens `ImageView` directly on `project.art` (`page_first`, `page_view`, `page_fills`, `page_covers`, `page_edited`).
- **Standalone raster & `.art` files:** Opening any raster image (`.png`/`.jpg`/`.heic`/`.webp`/`.tiff`/`.bmp`/`.gif`) or standalone `.art` file fills the page card alongside Ladder's sidebar and Agent pane.
- **Smart `⌘S` promotion:** When saving a plain raster file that has multiple layers or non-destructive masks, Ladder offers **Save Flattened** vs. **Save as `.art` Project** (creating a clean `ImageDirectory` with the source image copied in and `project.art` ready).
- **Markdown embedded images (`![alt](diagram.png)`):** Hovering an image in a Markdown note offers an **Edit** action alongside fullscreen; saving updates the file on disk and Ladder's mtime-keyed `picture_key` cache refreshes the Markdown preview automatically.
- **Pictures & Screenshots folders:** Clicking any photo or screenshot in `PicturesDirectory` / `ScreenshotsDirectory` opens straight into `ImageView` for instant crop, markup, or background removal.
- **New Image command:** Command palette **`New Image`** (`new_image!`) creates a new `ImageDirectory` project folder with `.ladder` and starter `project.art`.

### Agent Mode (`image/agent.jl` via `for_agents.jl`)
Implements `Offer.about`, `Offer.status`, and `Offer.tools` ([for_agents.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/for_agents.jl)). All mutating functions execute on the main thread via `on_main`, update the canvas live, and share the user's undo stack.

| Category | Offered Agent Functions |
|---|---|
| **Inspect & perceive** | `info(shown)` (size, format, crop, unsaved state), `layers(shown)` (stack with IDs, kinds, bounds, visibility), `histogram(shown)` (channel stats & clipping), `sample_color(shown, x, y)`, `read_text(shown)` (Vision OCR boxes + strings), `render_preview(shown; max_side=1200)` (returns PNG path, plus `look()`) |
| **Geometry & tone** | `crop!(shown, x, y, w, h)`, `rotate!(shown, deg)`, `flip!(shown, axis)`, `resize!(shown, w, h)`, `adjust!(shown; exposure, contrast, saturation, warmth, highlights, shadows, sharpen, vignette, ...)` |
| **Layers & markup** | `add_image!(shown, path; pos, size, radius, shadow)`, `add_shape!(shown, kind; ...)`, `add_arrow!(shown, x1, y1, x2, y2; color, width)`, `add_text!(shown, text, x, y; ...)`, `add_badge!(shown, n, x, y; color)`, `blur_region!(shown, x, y, w, h; radius=18, mode="blur")`, `set_layer!(shown, id; ...)`, `move_layer!(shown, id, index)`, `delete_layer!(shown, id)` |
| **Smart macOS Vision** | `remove_background!(shown; layer=nothing)` (foreground matte mask), `redact_text!(shown, pattern; mode="blur")` (regex/substring match against OCR boxes, batched as one undo step), `beautify_screenshot!(shown; padding=64, radius=14, bg=...)` |
| **History & I/O** | `undo!(shown)`, `redo!(shown)`, `save!(shown)`, `export_image!(shown, out; format="png", quality=90)` |

---

## 7. Phased Implementation Plan

Once we lock in the decisions in Section 1, implementation proceeds task-by-task using TDD in `.worktrees/image-editor` (`feat/image-editor`):

### Module Layout

| File | Responsibility |
|---|---|
| `image/doc.jl` | Data model (`ImageDoc`, `Layer`, `Adjustments`, `Mask`), `.art` plain-text parser & canonical formatter |
| `image/commands.jl` | Typed commands, geometry/layer transforms, `batch!` transactions, undo/redo stack |
| `image/io.jl` | Skia + macOS ImageIO decode/encode (PNG/JPEG/WebP/HEIC/TIFF/SVG), EXIF orientation, pasteboard |
| `image/filters.jl` | Color matrices, 256-entry tone-curve LUTs, sharpen/blur/pixelate/vignette, RGB histogram, pixel sampling |
| `image/vision.jl` | macOS Vision FFI: `VNGenerateForegroundInstanceMaskRequest` + `VNRecognizeTextRequest` bounding boxes |
| `image/render.jl` | Skia live compositor + offscreen full-resolution PNG/JPEG/HEIC/WebP renderer + image cache |
| `image/view.jl` | `ImageView` UI: zoom/pan viewport, crop & transform handles, annotation/redaction tools, Inspector, Layers, Export sheet |
| `image/image_view.jl` | Ladder integration (`ImageDirectory`, `ArtFile`, raster `ImageView`, `OWN_KINDS`, `FILE_VIEWS` `⌘E`, `page_view`/`crumb_in_page`/`page_edited`, `new_image!`, Markdown hook) |
| `image/agent.jl` | `for_agents.jl` methods (`Offer.about`, `Offer.status`, `Offer.tools`) |

### Milestones & Tasks

- [x] **Task 1 — Document Model & Plain-Text Format (`image/doc.jl`)**
  - Define `ImageDoc`, `Layer` variants, `Adjustments`, `Mask`, canonical `.art` parser/serializer with warning recovery and `extra` key preservation.
  - *Verify:* `test/image_doc_test.jl` — parse/format round-trips, default omission, malformed line recovery.
- [x] **Task 2 — Command Engine & Batch Undo/Redo (`image/commands.jl`)**
  - Implement all typed mutations (crop, rotate, flip, resize, add/update/move/duplicate/delete layer, adjust, mask, batch transactions, undo/redo, dirty tracking).
  - *Verify:* Extend `test/image_doc_test.jl` — invariants and undo/redo symmetry for every command.
- [x] **Task 3 — Native Image I/O & Filter Math (`image/io.jl`, `image/filters.jl`)**
  - Multi-format decode/encode via Skia + ImageIO, EXIF orientation normalization, pasteboard read/write, color matrices, highlights/shadows LUTs, histogram, color sampler.
  - *Verify:* `test/image_render_test.jl` — PNG/JPEG/HEIC/WebP round-trips, EXIF rotation, matrix/LUT numerical checks, histogram accuracy.
- [x] **Task 4 — Skia Compositor & Offscreen Export (`image/render.jl`)**
  - Layer compositing with blend modes, opacity, rounded/vector/alpha masks, adjustment layers, backdrop blur/pixelate redaction, arrows/shapes/badges/text/strokes, drop shadows, full-res export.
  - *Verify:* Extend `test/image_render_test.jl` — headless pixel assertions for every layer kind, blend mode, adjustment, redaction region, and crop/rotate export.
- [x] **Task 5 — macOS Vision Smart Tools (`image/vision.jl`)**
  - On-device `VNRecognizeTextRequest` with bounding boxes (for smart text redaction) and `VNGenerateForegroundInstanceMaskRequest` (for one-click background removal), async/gc-safe with clean fallbacks.
  - *Verify:* Extend `test/image_render_test.jl` — OCR box detection on synthetic text PNG + mask attachment command test.
- [x] **Task 6 — `ImageView` Canvas & Core Tools (`image/view.jl`)**
  - Viewport (zoom, pinch, pan, checkerboard, Before/After compare, status bar), interactive Crop/Straighten overlay, Select/Move/Resize/Rotate handles, Shape/Arrow/Text/Badge/Pen/Redact/Eyedropper tools.
  - *Verify:* `test/image_view_test.jl` — headless window tests for zoom/pan, crop, tool drags, shortcuts, undo/redo.
- [x] **Task 7 — Inspector, Layers Panel & Export Sheet (`image/view.jl`)**
  - Adjustment sliders + presets + live RGB histogram, drag-reorderable Layers list with visibility/opacity/blend/mask controls, Vision action buttons (`Remove BG`, `Smart Redact`, `Beautify`), Export sheet.
  - *Verify:* Extend `test/image_view_test.jl` — slider drags, layer reordering, preset application, export output check.
- [x] **Task 8 — Ladder Integration & `⌘E` Source Mode (`image/image_view.jl`, `main.jl`)**
  - Wire `ImageDirectory`, `.art`, and raster files into Ladder (`page_view`, `page_fills`, `page_covers`, `crumb_in_page`, `page_edited`, `OWN_KINDS`, `FILE_VIEWS`, `new_image!`, unsaved close prompt, smart `⌘S` promotion, Markdown inline edit hook).
  - *Verify:* Extend `test/image_view_test.jl` — open raster, `ImageDirectory`, & `.art`, `⌘E` text edit round-trip, save reload, unsaved guard.
- [x] **Task 9 — Agent Mode Integration (`image/agent.jl`)**
  - Register `Offer.about`, `Offer.status`, `Offer.tools` with `on_main`, covering inspection, geometry, adjustments, annotations, Vision smart redaction/background removal, and export.
  - *Verify:* Extend `test/image_view_test.jl` — end-to-end agent tool calls + single-step undo verification.

---

## 8. Notes & Scratchpad (Edit Here Together)

*(Add your thoughts, changes, or preferred options right here in Ladder and let me know when you're ready to review!)*
