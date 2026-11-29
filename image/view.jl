# Core interactive UI for Ladder's image editor (`ImageView`):
# - Top toolbar (breadcrumb hook, zoom/fit, Before/After compare, Inspect toggle,
#   Export, Undo/Redo, Save)
# - Slim left tool rail (Select, Crop, Pen/Highlighter, Shape/Arrow, Text,
#   Redact, Step Badge, Eyedropper)
# - High-DPI Skia viewport with checkerboard alpha, cached layer composite,
#   interactive handles, crop/rule-of-thirds overlay, OCR box overlays,
#   split-wipe compare, pinch/scroll zoom, Space+drag pan, and file drop
# - Collapsible right Inspector (live RGB histogram, adjustment sliders,
#   presets, Vision Remove BG / Smart Redact / Beautify, Layers stack)
# - Export sheet (PNG/JPG/WebP/HEIC/TIFF + quality + Copy PNG) and
#   Smart Save prompt for promoting layered raster edits to `.art` projects.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Window Keys KeyPress KeyRelease MouseMove Typed onkey onmouse onscroll ontype onfiledrop flt
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode Image Text TextAlign width height GrowType Alignment radius ConcreteRect SemanticUI WrapMode describe reuse! window_of focus theme handled draw rect cursor redraw_in! MouseScroll Pinch onpinch with_clip ishovered show_tooltip! hide_tooltip! drag_window! skia_font Icon
@use Colors: Colorant, RGBA, RGB, @colorant_str, red, green, blue, alpha
@use Printf: @sprintf
@use Skia
@use "./doc" => Docs
@use "./commands" => Cmds
@use "./io" => ImageIO
@use "./filters" => Filters
@use "./render" => Render
@use "./vision" => Vision

# --- constants & theme helpers -------------------------------------------------------

const grow = GrowType.Grow
const CLEAR = RGBA(0.0, 0.0, 0.0, 0.0)

const TOPBAR_H = 44px
const RAIL_W = 48px
const INSPECTOR_W = 246px
const STATUS_H = 26px
const TOOL_BAR_H = 32px
const CANVAS_PAD = 24.0
const MIN_ZOOM = 0.05
const MAX_ZOOM = 16.0
const HANDLE_R = 5.0

const STAGE_BG_DARK = 0xff16171a
const STAGE_BG_LIGHT = 0xffe8e9ed
const ACCENT_BLUE = 0xff3b82f6
const ACCENT_ORANGE = 0xfff97316
const ACCENT_RED = 0xffef4444
const TIP_INK = colorant"rgb(236,236,238)"

const TOOL_GROUPS = (
  (
    (:select,     "cursor",         "Select & move layers  V"),
    (:crop,       "crop",           "Crop & straighten  C"),
  ),
  (
    (:pen,        "pencil",         "Freehand pen / highlighter  B"),
    (:shape,      "arrow-up-right", "Arrow, rectangle, oval, or line  S"),
    (:text,       "type",           "Add or edit text  T"),
    (:badge,      "1-circle",       "Stamp numbered step badges  N"),
  ),
  (
    (:redact,     "eye-slash",      "Blur / pixelate / OCR redaction  R"),
    (:eyedropper, "eyedropper",     "Sample pixel colour  I"),
  ),
)

const SWATCH_COLORS = (
  "#ef4444", "#f97316", "#facc15", "#22c55e",
  "#3b82f6", "#a855f7", "#ffffff", "#111827",
)

const ASPECT_PRESETS = (
  ("Free", 0.0),
  ("1:1",  1.0),
  ("4:3",  4.0 / 3.0),
  ("16:9", 16.0 / 9.0),
  ("3:2",  1.5),
  ("9:16", 9.0 / 16.0),
)

const PRESET_LIST = ("auto", "crisp", "warm", "cool", "vivid", "noir", "sepia", "none")

num(x) = Float64(hasproperty(x, :value) ? x.value : x)
faded(c::Colorant, a::Real) = RGBA(red(c), green(c), blue(c), clamp(alpha(c) * Float64(a), 0.0, 1.0))
bright(c::Colorant) = 0.299 * Float64(red(c)) + 0.587 * Float64(green(c)) + 0.114 * Float64(blue(c))
is_dark(t) = bright(t.surface) < 0.5
words(s, size=12px; color=theme().text, weight="") =
  Text(String(s), size=size, subfamily=weight, color=color, wrap=WrapMode.none)

tip_label(s, t=theme()) = Box(padding(8px, 5px), Text(String(s), size=11.5px, family=t.family, color=TIP_INK, wrap=WrapMode.none))

# --- reusable micro-widgets ----------------------------------------------------------

@def mutable struct Press <: SemanticUI
  look::Any = nothing
  act::Any = nothing
  other::Any = nothing
  tip::String = ""
  tip_side::Symbol = :bottom
  quiet::Bool = false
end

describe(p::Press) = (ishovered(p) || (p.quiet = false); p.look(ishovered(p)))
cursor(::Press) = :hand
onkey(p::Press, e::KeyPress{Keys.mouse_left}) = (p.quiet = true; hide_tooltip!(e.window); p.act === nothing || p.act(e); handled)
onkey(p::Press, e::KeyPress{Keys.mouse_right}) = (hide_tooltip!(e.window); p.other === nothing || p.other(e); handled)
onkey(::Press, ::KeyRelease{Keys.mouse_left}) = nothing
onmouse(p::Press, e::MouseMove) = begin
  Keys.mouse_left in e.window.keys && return nothing
  (p.quiet || isempty(p.tip) || rect(p) === nothing) ||
    show_tooltip!(e.window, tip_label(p.tip, theme(p)), p, placement=p.tip_side, gap=6px)
  handled
end

@def mutable struct Grip <: SemanticUI
  inside::Any = nothing
end
describe(g::Grip) = Row(width(grow=grow), height(grow=grow), Alignment.Center, g.inside)
onkey(g::Grip, ::KeyPress{Keys.mouse_left}) = (w = window_of(g); w === nothing || drag_window!(w); handled)
onkey(::Grip, ::KeyRelease{Keys.mouse_left}) = nothing

@def mutable struct OverlayCard <: SemanticUI
  look::Any = nothing
end
describe(c::OverlayCard) = c.look()
onkey(::OverlayCard, ::KeyPress{Keys.mouse_left}) = handled
onkey(::OverlayCard, ::KeyRelease{Keys.mouse_left}) = nothing
onkey(::OverlayCard, ::KeyPress{Keys.mouse_right}) = handled
onmouse(::OverlayCard, e::MouseMove) = Keys.mouse_left in e.window.keys ? nothing : handled

"Draggable horizontal slider control for Inspector adjustments & opacity."
@def mutable struct SliderBar <: SemanticUI
  label::String = ""
  val::Float64 = 0.0
  lo::Float64 = -1.0
  hi::Float64 = 1.0
  default_val::Float64 = 0.0
  fmt::Any = nothing
  onchange::Any = nothing
  dragging::Bool = false
end

describe(s::SliderBar) = Box(width(grow=grow), height(24px))
cursor(::SliderBar) = :hand

function _slider_val_at(s::SliderBar, mx)::Float64
  r = rect(s)
  r === nothing && return s.val
  left = num(r.left) + 6.0
  w = max(10.0, num(r.width) - 12.0)
  t = clamp((num(mx) - left) / w, 0.0, 1.0)
  s.lo + t * (s.hi - s.lo)
end

onkey(s::SliderBar, e::KeyPress{Keys.mouse_left}) = begin
  s.dragging = true
  nv = _slider_val_at(s, e.window.mouse[1])
  s.val = nv
  s.onchange === nothing || s.onchange(nv)
  handled
end

onkey(s::SliderBar, e::KeyRelease{Keys.mouse_left}) = (s.dragging = false; handled)

onkey(s::SliderBar, e::KeyPress{Keys.mouse_right}) = begin
  s.val = s.default_val
  s.onchange === nothing || s.onchange(s.default_val)
  handled
end

onmouse(s::SliderBar, e::MouseMove) = begin
  s.dragging || return nothing
  if !(Keys.mouse_left in e.window.keys)
    s.dragging = false
    return nothing
  end
  nv = _slider_val_at(s, e.window.mouse[1])
  s.val = nv
  s.onchange === nothing || s.onchange(nv)
  handled
end

function draw(canvas, _size, box::ConcreteRect, s::SliderBar)
  x = Float32(num(box.left))
  y = Float32(num(box.top))
  w = Float32(num(box.width))
  h = Float32(num(box.height))
  t = theme(s)
  dk = is_dark(t)

  # Track (inset by 6px so the 5px radius knob stays cleanly inside bounds)
  ty = y + h - 7.0f0
  track_h = 4.0f0
  pad_x = 6.0f0
  track_w = max(4.0f0, w - 2.0f0 * pad_x)
  p = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(p, true)
    Skia.sk_paint_set_color(p, dk ? 0xff363942 : 0xffd4d7de)
    tr = Ref(Skia.sk_rect_t(x + pad_x, ty, x + pad_x + track_w, ty + track_h))
    GC.@preserve tr Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(tr), 2.0f0, 2.0f0, p)

    frac = clamp((s.val - s.lo) / max(1e-6, s.hi - s.lo), 0.0, 1.0)
    def_frac = clamp((s.default_val - s.lo) / max(1e-6, s.hi - s.lo), 0.0, 1.0)
    x0 = x + pad_x + Float32(min(frac, def_frac)) * track_w
    x1 = x + pad_x + Float32(max(frac, def_frac)) * track_w
    Skia.sk_paint_set_color(p, ACCENT_BLUE)
    fr = Ref(Skia.sk_rect_t(x0, ty, max(x0 + 2.0f0, x1), ty + track_h))
    GC.@preserve fr Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(fr), 2.0f0, 2.0f0, p)

    kx = x + pad_x + Float32(frac) * track_w
    Skia.sk_paint_set_color(p, 0xffffffff)
    Skia.sk_canvas_draw_circle(canvas, kx, ty + track_h * 0.5f0, 5.0f0, p)
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(p, 1.2f0)
    Skia.sk_paint_set_color(p, ACCENT_BLUE)
    Skia.sk_canvas_draw_circle(canvas, kx, ty + track_h * 0.5f0, 5.0f0, p)

    # Label & formatted value above track
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)
    sf = skia_font("Helvetica Neue", px(10.5), "")
    Skia.sk_paint_set_color(p, dk ? 0xffd4d6dc : 0xff33363f)
    lbl = s.label
    GC.@preserve lbl Skia.sk_canvas_draw_simple_text(
      canvas, pointer(lbl), UInt64(ncodeunits(lbl)), Skia.SK_TEXT_ENCODING_UTF8,
      x + 2.0f0, y + 10.5f0, sf.raw, p,
    )
    vstr = s.fmt === nothing ? @sprintf("%.2f", s.val) : String(s.fmt(s.val))
    vw = Float32(GC.@preserve vstr Skia.sk_font_measure_text(
      sf.raw, pointer(vstr), UInt64(ncodeunits(vstr)), Skia.SK_TEXT_ENCODING_UTF8, C_NULL, C_NULL,
    ))
    Skia.sk_paint_set_color(p, dk ? 0xff9ca3af : 0xff6b7280)
    GC.@preserve vstr Skia.sk_canvas_draw_simple_text(
      canvas, pointer(vstr), UInt64(ncodeunits(vstr)), Skia.SK_TEXT_ENCODING_UTF8,
      x + w - 2.0f0 - vw, y + 10.5f0, sf.raw, p,
    )
  finally
    Skia.sk_paint_delete(p)
  end
  nothing
end

"Live RGB + Luminance histogram widget drawn in Skia."
@def mutable struct HistogramView <: SemanticUI
  hist::Any = nothing
end
describe(::HistogramView) = Box(width(grow=grow), height(52px))

function draw(canvas, _size, box::ConcreteRect, h::HistogramView)
  x = Float32(num(box.left))
  y = Float32(num(box.top))
  w = Float32(num(box.width))
  ht = Float32(num(box.height))
  dk = is_dark(theme(h))
  p = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(p, true)
    Skia.sk_paint_set_color(p, dk ? 0xff1c1e24 : 0xffeef0f4)
    br = Ref(Skia.sk_rect_t(x, y, x + w, y + ht))
    GC.@preserve br Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(br), 4.0f0, 4.0f0, p)

    hs = h.hist
    hs === nothing && return nothing
    peak = max(1, maximum(hs.luma), maximum(hs.r), maximum(hs.g), maximum(hs.b))
    # Cap extreme single-bin spikes so the curve stays legible
    scale_peak = max(1.0, min(Float64(peak), max(1.0, hs.pixels / 12.0)))

    for (bins, col) in ((hs.r, 0x70ef4444), (hs.g, 0x7022c55e), (hs.b, 0x703b82f6), (hs.luma, dk ? 0x99e5e7eb : 0x99374151))
      path = Skia.sk_path_new()
      try
        Skia.sk_path_move_to(path, x + 2.0f0, y + ht - 2.0f0)
        for i in 1:256
          px_i = x + 2.0f0 + Float32((i - 1) / 255.0) * (w - 4.0f0)
          frac = clamp(bins[i] / scale_peak, 0.0, 1.0)
          py_i = y + ht - 2.0f0 - Float32(frac) * (ht - 6.0f0)
          Skia.sk_path_line_to(path, px_i, py_i)
        end
        Skia.sk_path_line_to(path, x + w - 2.0f0, y + ht - 2.0f0)
        Skia.sk_path_close(path)
        Skia.sk_paint_set_color(p, col)
        Skia.sk_canvas_draw_path(canvas, path, p)
      finally
        Skia.sk_path_delete(path)
      end
    end
  finally
    Skia.sk_paint_delete(p)
  end
  nothing
end

# --- main ImageView & CanvasStage types ----------------------------------------------

"Interactive Skia canvas area handling pan, zoom, handles, drawing, crop, and OCR overlays."
@def mutable struct CanvasStage <: SemanticUI
  owner::Any = nothing
end

"Top-level Ladder Image Editor view for both `.art` projects and direct raster files."
@def mutable struct ImageView <: SemanticUI
  path::String = ""
  doc::Union{Nothing,Cmds.Document} = nothing
  disk_mtime::Float64 = 0.0
  problem::String = ""

  # Chrome & integration callbacks
  on_promote::Any = nothing        # optional callback (project_dir::String) -> nothing when promoted to ImageDirectory
  preview_only::Bool = false       # true inside `view` blocks / breadcrumb peeks (clean canvas without toolbars)
  fill::Bool = false               # true while filling the window from a `view` block
  height::px = 260px               # height in a `view` block when not filling the window

  # UI layout & panels
  inspector_open::Bool = false     # starts clean for plain rasters, open for .art
  inspector_tab::Symbol = :adjust  # :adjust or :layers (both stacked when tall, or toggled)
  export_open::Bool = false
  save_prompt::Bool = false
  status_msg::String = ""
  status_until::Float64 = 0.0

  # Viewport camera
  zoom::Float64 = 0.0              # 0.0 = fit to viewport
  pan::NTuple{2,Float64} = (0.0, 0.0)
  fits::Bool = true
  stage_box::NTuple{4,Float64} = (0.0, 0.0, 800.0, 600.0)

  # Before/After comparison
  peek_before::Bool = false
  compare_split::Bool = false
  split_pos::Float64 = 0.5         # 0..1 across image width

  # Active tool & tool settings
  tool::Symbol = :select           # :select, :crop, :pen, :shape, :text, :redact, :badge, :eyedropper
  selected_id::String = ""
  active_color::String = "#ef4444"
  active_bg::String = "#ef4444"
  stroke_width::Float64 = 4.0
  shape_kind::String = "arrow"     # "arrow", "rect", "oval", "line"
  stroke_kind::String = "pen"      # "pen", "highlighter"
  redact_mode::String = "blur"     # "blur", "pixelate", "solid"
  redact_amount::Float64 = 18.0
  crop_aspect::Float64 = 0.0       # 0.0 = free
  crop_draft::Union{Nothing,NTuple{4,Float64}} = nothing

  # Inline text typing state
  editing_text_id::String = ""

  # Vision OCR & background tasks
  ocr_boxes::Vector{Vision.TextBox} = Vision.TextBox[]
  vision_busy::Bool = false
  vision_task::Any = nothing
  vision_result::Any = nothing

  # Pointer interaction state
  drag_mode::Symbol = :none        # :none, :pan, :move_layer, :resize_layer, :draw_shape, :draw_stroke, :draw_redact, :crop_move, :crop_handle, :split_bar
  drag_start::NTuple{2,Float64} = (0.0, 0.0)      # screen coords
  drag_canvas_start::NTuple{2,Float64} = (0.0, 0.0)
  drag_orig_pan::NTuple{2,Float64} = (0.0, 0.0)
  drag_orig_bounds::NTuple{4,Float64} = (0.0, 0.0, 0.0, 0.0)
  drag_handle::Symbol = :none
  draft_points::Vector{NTuple{2,Float64}} = NTuple{2,Float64}[]
  draft_end::NTuple{2,Float64} = (0.0, 0.0)

  # Cursor readout (canvas coordinates + sampled pixel)
  hover_xy::Union{Nothing,Tuple{Int,Int}} = nothing
  hover_hex::String = ""

  # Export sheet state
  export_format::String = "png"
  export_quality::Int = 90
  export_path::String = ""

  # Render & histogram caches (owned C pointers cleaned up in close!)
  img_cache::ImageIO.ImageCache = ImageIO.ImageCache()
  preview_key::Any = nothing
  preview_img::Ptr{Skia.sk_image_t} = Ptr{Skia.sk_image_t}(C_NULL)
  before_key::Any = nothing
  before_img::Ptr{Skia.sk_image_t} = Ptr{Skia.sk_image_t}(C_NULL)
  rgba_key::Any = nothing
  rgba_buf::Vector{UInt8} = UInt8[]
  rgba_size::Tuple{Int,Int} = (0, 0)
  hist_key::Any = nothing
  hist_cache::Any = nothing

  # Retained child nodes
  stage::Any = nothing
  hist_widget::Any = nothing
  scroll_panel::Any = nothing
end

# --- chrome extension hooks (overridden by image/image_view.jl) ----------------------

file_part(v, room, ground) =
  words(isempty(v.path) ? "Untitled.art" : basename(v.path), 12px, weight="Semibold")
corner_room(v) = 0px
button_line(v) = nothing
edge_rounds(v) = nothing

# --- lifecycle: load, reload, save, close --------------------------------------------

base_dir(v::ImageView)::String = isempty(v.path) ? "" : dirname(abspath(v.path))

function _free_cached_images!(v::ImageView)
  if v.preview_img != C_NULL
    Skia.sk_image_unref(v.preview_img)
    v.preview_img = Ptr{Skia.sk_image_t}(C_NULL)
  end
  if v.before_img != C_NULL
    Skia.sk_image_unref(v.before_img)
    v.before_img = Ptr{Skia.sk_image_t}(C_NULL)
  end
  v.preview_key = nothing
  v.before_key = nothing
  v.rgba_key = nothing
  v.hist_key = nothing
  nothing
end

function close!(v::ImageView)
  _free_cached_images!(v)
  ImageIO.clear!(v.img_cache)
  nothing
end

function toast!(v::ImageView, msg::AbstractString; seconds::Float64=3.5)
  v.status_msg = String(msg)
  v.status_until = time() + seconds
  w = window_of(v)
  w === nothing || redraw_in!(v, 0.01)
  nothing
end

function _is_art_path(path::AbstractString)::Bool
  lowercase(splitext(String(path))[2]) == ".art"
end

function ensure_loaded!(v::ImageView)::Union{Nothing,Cmds.Document}
  v.doc !== nothing && return v.doc
  isempty(v.path) && return nothing
  p = abspath(v.path)
  v.problem = ""
  if _is_art_path(p)
    v.doc = Cmds.open_art_document(p)
    v.inspector_open = true
    v.disk_mtime = isfile(p) ? Float64(mtime(p)) : 0.0
    if !isempty(v.doc.warnings)
      toast!(v, "$(length(v.doc.warnings)) syntax warning(s) in .art")
    end
  else
    probed = ImageIO.probe_image(p)
    if probed === nothing
      v.problem = "Cannot read image file: $(basename(p))"
      return nothing
    end
    w, h, _ = probed
    v.doc = Cmds.open_raster_document(p, w, h)
    v.inspector_open = false
    v.disk_mtime = Float64(mtime(p))
  end
  v.export_path = _default_export_path(v, v.export_format)
  v.doc
end

function reload!(v::ImageView)
  _free_cached_images!(v)
  ImageIO.clear!(v.img_cache)
  v.doc = nothing
  v.selected_id = ""
  v.editing_text_id = ""
  v.ocr_boxes = Vision.TextBox[]
  ensure_loaded!(v)
  fit_view!(v)
  v
end

edited(v::ImageView)::Bool = v.doc !== nothing && Cmds.dirty(v.doc)

function _default_export_path(v::ImageView, fmt::AbstractString)::String
  isempty(v.path) && return joinpath(homedir(), "Desktop", "export.$fmt")
  dir = dirname(abspath(v.path))
  stem = splitext(basename(v.path))[1]
  joinpath(dir, "$(stem)-export.$fmt")
end

"Save a `.art` document directly to disk, or smart-save a raster file."
function save!(v::ImageView; force_flatten::Bool=false)::Bool
  doc = ensure_loaded!(v)
  doc === nothing && return false
  isempty(v.path) && return false

  if doc.mode === :art
    text = Docs.format_art(doc.art)
    ImageIO.write_bytes_atomic(v.path, Vector{UInt8}(codeunits(text)))
    Cmds.mark_saved!(doc)
    v.disk_mtime = Float64(mtime(v.path))
    toast!(v, "Saved $(basename(v.path))")
    return true
  end

  # Raster mode: smart save!
  if !force_flatten && !Docs.is_flat_raster_doc(doc.art)
    v.save_prompt = true
    return false
  end

  save_flattened!(v)
end

"Bake current edits directly into the opened raster file `v.path`."
function save_flattened!(v::ImageView)::Bool
  doc = ensure_loaded!(v)
  doc === nothing && return false
  v.save_prompt = false
  ext = lstrip(lowercase(splitext(v.path)[2]), '.')
  fmt = ext in ("png", "jpg", "jpeg", "webp", "heic", "heif", "tif", "tiff", "bmp") ? ext : "png"
  Render.export_art(doc.art, v.path; format=fmt, quality=92, base_dir=base_dir(v), image_cache=v.img_cache)
  ImageIO.clear!(v.img_cache)
  _free_cached_images!(v)
  # Reset raster document cleanly to the freshly saved image
  probed = ImageIO.probe_image(v.path)
  if probed !== nothing
    v.doc = Cmds.open_raster_document(v.path, probed[1], probed[2])
  else
    Cmds.mark_saved!(doc)
  end
  v.disk_mtime = Float64(mtime(v.path))
  v.selected_id = ""
  toast!(v, "Saved $(basename(v.path))")
  true
end

"""
Promote the current edited raster image into a full `ImageDirectory` folder
containing `.ladder`, the original source image, any generated assets, and `project.art`.
Returns the new project folder path.
"""
function promote_to_project!(v::ImageView; project_dir::Union{Nothing,AbstractString}=nothing)::String
  doc = ensure_loaded!(v)
  doc === nothing && error("No image loaded.")
  v.save_prompt = false
  src_path = abspath(v.path)
  parent_dir = dirname(src_path)
  stem = splitext(basename(src_path))[1]

  target_dir = if project_dir !== nothing
    abspath(String(project_dir))
  else
    cand = joinpath(parent_dir, stem)
    if ispath(cand)
      n = 2
      while ispath(joinpath(parent_dir, "$stem $n"))
        n += 1
      end
      joinpath(parent_dir, "$stem $n")
    else
      cand
    end
  end

  mkpath(target_dir)
  write(joinpath(target_dir, ".ladder"),
        "Ladder shows this folder as a kind of its own: Image.\n\n```julia\nLadder.ImageDirectory\n```\n")

  # Copy referenced local images/masks into the project folder
  new_art = Docs.clone_art(doc.art)
  old_base = base_dir(v)
  for l in new_art.layers
    if l.kind === :image && !isempty(strip(l.src))
      orig_file = ImageIO.resolve_path(l.src, old_base)
      if isfile(orig_file)
        dst_name = basename(orig_file)
        dst_file = joinpath(target_dir, dst_name)
        isfile(dst_file) || cp(orig_file, dst_file)
        l.src = dst_name
      end
    end
    if l.mask.kind === :alpha && !isempty(strip(l.mask.src))
      orig_mask = ImageIO.resolve_path(l.mask.src, old_base)
      if isfile(orig_mask)
        mkpath(joinpath(target_dir, "assets"))
        mname = basename(orig_mask)
        dst_mask = joinpath(target_dir, "assets", mname)
        isfile(dst_mask) || cp(orig_mask, dst_mask)
        l.mask = Docs.Mask(kind=:alpha, src=joinpath("assets", mname), invert=l.mask.invert)
      end
    end
  end

  proj_file = joinpath(target_dir, "project.art")
  ImageIO.write_bytes_atomic(proj_file, Vector{UInt8}(codeunits(Docs.format_art(new_art))))

  # Switch this view onto the new project.art
  _free_cached_images!(v)
  ImageIO.clear!(v.img_cache)
  v.path = proj_file
  v.doc = Cmds.Document(new_art; path=proj_file, mode=:art)
  v.disk_mtime = Float64(mtime(proj_file))
  v.inspector_open = true
  toast!(v, "Saved as .art project: $(basename(target_dir))")
  v.on_promote === nothing || v.on_promote(target_dir)
  target_dir
end

# --- render & histogram caching ------------------------------------------------------

function _ensure_preview!(v::ImageView; before::Bool=false)::Ptr{Skia.sk_image_t}
  doc = ensure_loaded!(v)
  doc === nothing && return Ptr{Skia.sk_image_t}(C_NULL)
  apply_crop = v.tool !== :crop
  key = (doc.version, apply_crop, v.path)
  if before
    if v.before_key == key && v.before_img != C_NULL
      return v.before_img
    end
    v.before_img != C_NULL && Skia.sk_image_unref(v.before_img)
    v.before_img = Render.render_art_to_skimage(doc.art; base_dir=base_dir(v), image_cache=v.img_cache,
                                                apply_crop=apply_crop, skip_edits=true)
    v.before_key = key
    return v.before_img
  else
    if v.preview_key == key && v.preview_img != C_NULL
      return v.preview_img
    end
    v.preview_img != C_NULL && Skia.sk_image_unref(v.preview_img)
    v.preview_img = Render.render_art_to_skimage(doc.art; base_dir=base_dir(v), image_cache=v.img_cache,
                                                 apply_crop=apply_crop, skip_edits=false)
    v.preview_key = key
    return v.preview_img
  end
end

function _ensure_rgba_cache!(v::ImageView)
  doc = ensure_loaded!(v)
  doc === nothing && return (UInt8[], 0, 0)
  key = (doc.version, v.tool !== :crop, v.path)
  if v.rgba_key == key && !isempty(v.rgba_buf)
    return (v.rgba_buf, v.rgba_size[1], v.rgba_size[2])
  end
  img = _ensure_preview!(v; before=false)
  img == C_NULL && return (UInt8[], 0, 0)
  buf, w, h = ImageIO.read_rgba_bytes(img)
  v.rgba_buf = buf
  v.rgba_size = (w, h)
  v.rgba_key = key
  (buf, w, h)
end

function _ensure_histogram!(v::ImageView)
  doc = ensure_loaded!(v)
  doc === nothing && return nothing
  key = (doc.version, v.path)
  if v.hist_key == key && v.hist_cache !== nothing
    return v.hist_cache
  end
  rgba, _, _ = Render.render_art_rgba(doc.art; base_dir=base_dir(v), image_cache=v.img_cache, max_side=256)
  v.hist_cache = Filters.compute_histogram(rgba)
  v.hist_key = key
  v.hist_cache
end

# --- viewport coordinate math --------------------------------------------------------

function _subject_dims(v::ImageView)::Tuple{Float64,Float64}
  doc = ensure_loaded!(v)
  doc === nothing && return (1.0, 1.0)
  if v.tool === :crop
    return (Float64(doc.art.width), Float64(doc.art.height))
  end
  ow, oh = Docs.output_size(doc.art)
  (Float64(ow), Float64(oh))
end

function _effective_zoom(v::ImageView)::Float64
  sw, sh = _subject_dims(v)
  _, _, bw, bh = v.stage_box
  avail_w = max(40.0, bw - 2 * CANVAS_PAD)
  avail_h = max(40.0, bh - 2 * CANVAS_PAD)
  fit_z = min(avail_w / max(1.0, sw), avail_h / max(1.0, sh))
  (v.fits || v.zoom <= 0.0) ? clamp(fit_z, MIN_ZOOM, MAX_ZOOM) : clamp(v.zoom, MIN_ZOOM, MAX_ZOOM)
end

"Screen rectangle `(x, y, w, h)` of the rendered image inside the window."
function _image_screen_rect(v::ImageView)::NTuple{4,Float64}
  sx, sy, bw, bh = v.stage_box
  sw, sh = _subject_dims(v)
  z = _effective_zoom(v)
  dw = sw * z
  dh = sh * z
  ix = sx + (bw - dw) * 0.5 + (v.fits ? 0.0 : v.pan[1])
  iy = sy + (bh - dh) * 0.5 + (v.fits ? 0.0 : v.pan[2])
  (ix, iy, dw, dh)
end

function _screen_to_canvas(v::ImageView, mx::Real, my::Real)::NTuple{2,Float64}
  ix, iy, dw, dh = _image_screen_rect(v)
  sw, sh = _subject_dims(v)
  z = max(1e-6, dw / max(1.0, sw))
  cx = (Float64(mx) - ix) / z
  cy = (Float64(my) - iy) / z
  # Account for crop offset when not in crop tool
  doc = v.doc
  if doc !== nothing && v.tool !== :crop && doc.art.crop !== nothing
    cx += doc.art.crop[1]
    cy += doc.art.crop[2]
  end
  (cx, cy)
end

function _canvas_to_screen(v::ImageView, cx::Real, cy::Real)::NTuple{2,Float64}
  ix, iy, dw, _ = _image_screen_rect(v)
  sw, _ = _subject_dims(v)
  z = max(1e-6, dw / max(1.0, sw))
  px_c = Float64(cx)
  py_c = Float64(cy)
  doc = v.doc
  if doc !== nothing && v.tool !== :crop && doc.art.crop !== nothing
    px_c -= doc.art.crop[1]
    py_c -= doc.art.crop[2]
  end
  (ix + px_c * z, iy + py_c * z)
end

function fit_view!(v::ImageView)
  v.fits = true
  v.zoom = 0.0
  v.pan = (0.0, 0.0)
  v
end

function set_zoom!(v::ImageView, new_z::Real; anchor::Union{Nothing,NTuple{2,Float64}}=nothing)
  old_z = _effective_zoom(v)
  nz = clamp(Float64(new_z), MIN_ZOOM, MAX_ZOOM)
  if anchor !== nothing
    ax, ay = anchor
    sx, sy, bw, bh = v.stage_box
    cx = sx + bw * 0.5
    cy = sy + bh * 0.5
    cur_pan = v.fits ? (0.0, 0.0) : v.pan
    ratio = nz / max(1e-6, old_z)
    v.pan = ((ax - cx) - ((ax - cx) - cur_pan[1]) * ratio,
             (ay - cy) - ((ay - cy) - cur_pan[2]) * ratio)
  elseif v.fits
    v.pan = (0.0, 0.0)
  end
  v.fits = false
  v.zoom = nz
  v
end

# --- tool & layer helpers ------------------------------------------------------------

function select_tool!(v::ImageView, t::Symbol)
  if v.tool === :crop && t !== :crop
    v.crop_draft = nothing
  end
  v.tool = t
  v.editing_text_id = ""
  if t === :crop
    doc = ensure_loaded!(v)
    if doc !== nothing
      v.crop_draft = doc.art.crop === nothing ? (0.0, 0.0, Float64(doc.art.width), Float64(doc.art.height)) : doc.art.crop
    end
  end
  v
end

function _apply_crop_draft!(v::ImageView)
  doc = ensure_loaded!(v)
  (doc === nothing || v.crop_draft === nothing) && return nothing
  cx, cy, cw, ch = v.crop_draft
  if cw >= 2.0 && ch >= 2.0
    Cmds.crop!(doc, cx, cy, cw, ch)
  end
  v.crop_draft = nothing
  v.tool = :select
  fit_view!(v)
  toast!(v, "Cropped to $(round(Int, cw))×$(round(Int, ch))")
  nothing
end

function _hit_test_layer(v::ImageView, cx::Float64, cy::Float64)::String
  doc = v.doc
  doc === nothing && return ""
  for l in Iterators.reverse(doc.art.layers)
    (!l.on || l.kind === :adjust || l.kind === :fill) && continue
    x, y, w, h = Docs.layer_bounds(doc.art, l)
    pad = l.kind in (:shape, :stroke, :badge) ? 8.0 : 0.0
    if cx >= x - pad && cx <= x + w + pad && cy >= y - pad && cy <= y + h + pad
      return l.id
    end
  end
  ""
end

function _handle_positions(x::Float64, y::Float64, w::Float64, h::Float64)
  (
    (:nw, x, y), (:n, x + w * 0.5, y), (:ne, x + w, y),
    (:w, x, y + h * 0.5), (:e, x + w, y + h * 0.5),
    (:sw, x, y + h), (:s, x + w * 0.5, y + h), (:se, x + w, y + h),
  )
end

function _hit_test_handles(v::ImageView, bounds::NTuple{4,Float64}, mx::Float64, my::Float64)::Symbol
  x, y, w, h = bounds
  for (sym, hx, hy) in _handle_positions(x, y, w, h)
    sx, sy = _canvas_to_screen(v, hx, hy)
    hypot(mx - sx, my - sy) <= HANDLE_R + 5.0 && return sym
  end
  :none
end

function _active_adjustments(v::ImageView)::Docs.Adjustments
  doc = v.doc
  doc === nothing && return Docs.Adjustments()
  idx = findlast(l -> l.kind === :adjust && Docs.is_default(l.mask), doc.art.layers)
  idx === nothing ? Docs.Adjustments() : doc.art.layers[idx].adjust
end

# --- macOS Vision actions (async background removal & OCR smart redaction) -----------

function run_detect_text!(v::ImageView)
  doc = ensure_loaded!(v)
  doc === nothing && return nothing
  tmp = tempname() * ".png"
  Render.export_art(doc.art, tmp; format="png", base_dir=base_dir(v), image_cache=v.img_cache)
  ow, oh = Docs.output_size(doc.art)
  boxes = Vision.detect_text_boxes(tmp, ow, oh)
  isfile(tmp) && rm(tmp; force=true)
  # Shift boxes into canvas coordinates if cropped
  if doc.art.crop !== nothing
    cx, cy, _, _ = doc.art.crop
    boxes = [Vision.TextBox(b.text, b.x + cx, b.y + cy, b.w, b.h) for b in boxes]
  end
  v.ocr_boxes = boxes
  toast!(v, isempty(boxes) ? "No text detected" : "Detected $(length(boxes)) text region(s) — click any box to redact")
  boxes
end

function run_remove_background!(v::ImageView; layer_id::Union{Nothing,AbstractString}=nothing)
  doc = ensure_loaded!(v)
  doc === nothing && return false
  target = if layer_id !== nothing
    Docs.layer_by_id(doc.art, layer_id)
  elseif !isempty(v.selected_id)
    sel_l = Docs.layer_by_id(doc.art, v.selected_id)
    (sel_l !== nothing && sel_l.kind === :image) ? sel_l : nothing
  else
    nothing
  end
  if target === nothing
    idx = findfirst(l -> l.kind === :image, doc.art.layers)
    target = idx === nothing ? nothing : doc.art.layers[idx]
  end
  if target === nothing
    toast!(v, "No image layer to remove background from")
    return false
  end
  src_file = ImageIO.resolve_path(target.src, base_dir(v))
  if !isfile(src_file)
    toast!(v, "Source image not found on disk")
    return false
  end

  png_bytes, reason = Vision.generate_foreground_mask_png(src_file)
  if png_bytes === nothing
    toast!(v, reason)
    return false
  end
  rel_mask = ImageIO.save_asset_bytes!(base_dir(v), "mask-$(target.id)", "png", png_bytes)
  Cmds.set_mask!(doc, target.id, Docs.Mask(kind=:alpha, src=rel_mask))
  toast!(v, "Background removed (non-destructive alpha mask)")
  true
end

function copy_to_clipboard!(v::ImageView)::Bool
  doc = ensure_loaded!(v)
  doc === nothing && return false
  bytes = Render.encode_art_bytes(doc.art; format="png", base_dir=base_dir(v), image_cache=v.img_cache)
  ok = ImageIO.copy_png_to_pasteboard(bytes)
  toast!(v, ok ? "Copied PNG to clipboard" : "Clipboard copy failed")
  ok
end

function paste_from_clipboard!(v::ImageView)::Bool
  doc = ensure_loaded!(v)
  doc === nothing && return false
  got = ImageIO.read_pasteboard_image()
  got === nothing && return false
  ext, bytes = got
  rel = ImageIO.save_asset_bytes!(base_dir(v), "paste", ext, bytes)
  full = ImageIO.resolve_path(rel, base_dir(v))
  probed = ImageIO.probe_image(full)
  pw, ph = probed === nothing ? (doc.art.width * 0.5, doc.art.height * 0.5) : (Float64(probed[1]), Float64(probed[2]))
  px0 = max(0.0, (doc.art.width - pw) * 0.5)
  py0 = max(0.0, (doc.art.height - ph) * 0.5)
  id = Cmds.add_image!(doc, rel; pos=(px0, py0), size=(pw, ph))
  v.selected_id = id
  toast!(v, "Pasted image as layer '$id'")
  true
end

# --- CanvasStage draw & interaction --------------------------------------------------

describe(::CanvasStage) = Box(width(grow=grow), height(grow=grow))

cursor(s::CanvasStage) = begin
  v = s.owner
  v.drag_mode === :pan && return :hand
  v.tool === :select && return :arrow
  v.tool === :text && return :ibeam
  :crosshair
end

function _draw_crop_overlay!(canvas::Ptr{Skia.sk_canvas_t}, v::ImageView)
  v.crop_draft === nothing && return nothing
  cx, cy, cw, ch = v.crop_draft
  sx0, sy0 = _canvas_to_screen(v, cx, cy)
  sx1, sy1 = _canvas_to_screen(v, cx + cw, cy + ch)
  ix, iy, iw, ih = _image_screen_rect(v)

  p = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(p, true)
    # Darken outside crop box
    Skia.sk_paint_set_color(p, 0x99000000)
    for r in (
      Skia.sk_rect_t(Float32(ix), Float32(iy), Float32(ix + iw), Float32(sy0)),
      Skia.sk_rect_t(Float32(ix), Float32(sy1), Float32(ix + iw), Float32(iy + ih)),
      Skia.sk_rect_t(Float32(ix), Float32(sy0), Float32(sx0), Float32(sy1)),
      Skia.sk_rect_t(Float32(sx1), Float32(sy0), Float32(ix + iw), Float32(sy1)),
    )
      rr = Ref(r)
      GC.@preserve rr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(rr), p)
    end

    # Rule-of-thirds grid
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(p, 1.0f0)
    Skia.sk_paint_set_color(p, 0x88ffffff)
    for k in (1.0 / 3.0, 2.0 / 3.0)
      gx = Float32(sx0 + (sx1 - sx0) * k)
      gy = Float32(sy0 + (sy1 - sy0) * k)
      Skia.sk_canvas_draw_line(canvas, gx, Float32(sy0), gx, Float32(sy1), p)
      Skia.sk_canvas_draw_line(canvas, Float32(sx0), gy, Float32(sx1), gy, p)
    end

    # White crop border
    Skia.sk_paint_set_stroke_width(p, 2.0f0)
    Skia.sk_paint_set_color(p, 0xffffffff)
    cr = Ref(Skia.sk_rect_t(Float32(sx0), Float32(sy0), Float32(sx1), Float32(sy1)))
    GC.@preserve cr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(cr), p)

    # 8 crop handles
    for (_, hx, hy) in _handle_positions(cx, cy, cw, ch)
      hsx, hsy = _canvas_to_screen(v, hx, hy)
      Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)
      Skia.sk_paint_set_color(p, 0xffffffff)
      Skia.sk_canvas_draw_circle(canvas, Float32(hsx), Float32(hsy), Float32(HANDLE_R), p)
      Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
      Skia.sk_paint_set_stroke_width(p, 1.5f0)
      Skia.sk_paint_set_color(p, ACCENT_BLUE)
      Skia.sk_canvas_draw_circle(canvas, Float32(hsx), Float32(hsy), Float32(HANDLE_R), p)
    end
  finally
    Skia.sk_paint_delete(p)
  end
  nothing
end

function draw(canvas, _size, box::ConcreteRect, s::CanvasStage)
  v = s.owner
  bx = num(box.left)
  by = num(box.top)
  bw = num(box.width)
  bh = num(box.height)
  v.stage_box = (bx, by, bw, bh)

  dk = is_dark(theme(s))
  Skia.sk_canvas_save(canvas)
  try
    clip_r = Ref(Skia.sk_rect_t(Float32(bx), Float32(by), Float32(bx + bw), Float32(by + bh)))
    GC.@preserve clip_r Skia.sk_canvas_clip_rect_with_operation(canvas, pointer_from_objref(clip_r), Skia.SK_CLIP_OP_INTERSECT, false)

    # Stage backdrop
    bg_p = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_color(bg_p, dk ? STAGE_BG_DARK : STAGE_BG_LIGHT)
      GC.@preserve clip_r Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(clip_r), bg_p)
    finally
      Skia.sk_paint_delete(bg_p)
    end

    doc = ensure_loaded!(v)
    if doc === nothing
      return nothing
    end

    ix, iy, dw, dh = _image_screen_rect(v)
    Render.draw_checkerboard!(canvas, (ix, iy, dw, dh); cell=10.0)

    # Draw composite (and optional Before / Split compare)
    main_img = _ensure_preview!(v; before=v.peek_before)
    if main_img != C_NULL
      paint = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_antialias(paint, true)
        Render._draw_img_rect!(canvas, main_img, Render._skrect(ix, iy, dw, dh), paint)
      finally
        Skia.sk_paint_delete(paint)
      end
    end

    if v.compare_split && !v.peek_before
      before_img = _ensure_preview!(v; before=true)
      split_x = ix + dw * clamp(v.split_pos, 0.05, 0.95)
      if before_img != C_NULL
        Skia.sk_canvas_save(canvas)
        sr = Ref(Skia.sk_rect_t(Float32(ix), Float32(iy), Float32(split_x), Float32(iy + dh)))
        GC.@preserve sr Skia.sk_canvas_clip_rect_with_operation(canvas, pointer_from_objref(sr), Skia.SK_CLIP_OP_INTERSECT, false)
        paint = Skia.sk_paint_new()
        try
          Render._draw_img_rect!(canvas, before_img, Render._skrect(ix, iy, dw, dh), paint)
        finally
          Skia.sk_paint_delete(paint)
        end
        Skia.sk_canvas_restore(canvas)
      end
      lp = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_antialias(lp, true)
        Skia.sk_paint_set_color(lp, 0xffffffff)
        Skia.sk_paint_set_stroke_width(lp, 2.0f0)
        Skia.sk_canvas_draw_line(canvas, Float32(split_x), Float32(iy), Float32(split_x), Float32(iy + dh), lp)
        Skia.sk_canvas_draw_circle(canvas, Float32(split_x), Float32(iy + dh * 0.5), 10.0f0, lp)
      finally
        Skia.sk_paint_delete(lp)
      end
    end

    # OCR text boxes overlay (for Smart Redaction)
    if !isempty(v.ocr_boxes) && v.tool === :redact
      op = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_antialias(op, true)
        for tb in v.ocr_boxes
          x0, y0 = _canvas_to_screen(v, tb.x, tb.y)
          x1, y1 = _canvas_to_screen(v, tb.x + tb.w, tb.y + tb.h)
          rr = Ref(Skia.sk_rect_t(Float32(x0), Float32(y0), Float32(x1), Float32(y1)))
          Skia.sk_paint_set_style(op, Skia.SK_PAINT_STYLE_FILL)
          Skia.sk_paint_set_color(op, 0x33f97316)
          GC.@preserve rr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(rr), op)
          Skia.sk_paint_set_style(op, Skia.SK_PAINT_STYLE_STROKE)
          Skia.sk_paint_set_stroke_width(op, 1.5f0)
          Skia.sk_paint_set_color(op, ACCENT_ORANGE)
          GC.@preserve rr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(rr), op)
        end
      finally
        Skia.sk_paint_delete(op)
      end
    end

    # Active crop overlay
    if v.tool === :crop
      _draw_crop_overlay!(canvas, v)
    end

    # Selected layer bounding box & 8 resize handles
    if v.tool === :select && !isempty(v.selected_id)
      sel = Docs.layer_by_id(doc.art, v.selected_id)
      if sel !== nothing && sel.on && sel.kind !== :adjust && sel.kind !== :fill
        lx, ly, lw, lh = Docs.layer_bounds(doc.art, sel)
        sx0, sy0 = _canvas_to_screen(v, lx, ly)
        sx1, sy1 = _canvas_to_screen(v, lx + lw, ly + lh)
        p = Skia.sk_paint_new()
        try
          Skia.sk_paint_set_antialias(p, true)
          Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
          Skia.sk_paint_set_stroke_width(p, 1.5f0)
          Skia.sk_paint_set_color(p, ACCENT_BLUE)
          rr = Ref(Skia.sk_rect_t(Float32(sx0), Float32(sy0), Float32(sx1), Float32(sy1)))
          GC.@preserve rr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(rr), p)
          for (_, hx, hy) in _handle_positions(lx, ly, lw, lh)
            hsx, hsy = _canvas_to_screen(v, hx, hy)
            Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)
            Skia.sk_paint_set_color(p, 0xffffffff)
            Skia.sk_canvas_draw_circle(canvas, Float32(hsx), Float32(hsy), Float32(HANDLE_R), p)
            Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
            Skia.sk_paint_set_stroke_width(p, 1.5f0)
            Skia.sk_paint_set_color(p, ACCENT_BLUE)
            Skia.sk_canvas_draw_circle(canvas, Float32(hsx), Float32(hsy), Float32(HANDLE_R), p)
          end
        finally
          Skia.sk_paint_delete(p)
        end
      end
    end

    # Live drag preview for shape / redact / stroke
    if v.drag_mode in (:draw_shape, :draw_redact, :draw_stroke)
      dp = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_antialias(dp, true)
        Skia.sk_paint_set_style(dp, Skia.SK_PAINT_STYLE_STROKE)
        Skia.sk_paint_set_stroke_width(dp, Float32(max(2.0, v.stroke_width * _effective_zoom(v))))
        col = v.drag_mode === :draw_redact ? ACCENT_ORANGE : Filters.rgba_to_skcolor(Filters.parse_hex_rgba(v.active_color))
        Skia.sk_paint_set_color(dp, col)
        if v.drag_mode === :draw_stroke && length(v.draft_points) >= 2
          path = Skia.sk_path_new()
          try
            sx0, sy0 = _canvas_to_screen(v, v.draft_points[1]...)
            Skia.sk_path_move_to(path, Float32(sx0), Float32(sy0))
            for pt in @view v.draft_points[2:end]
              pxs, pys = _canvas_to_screen(v, pt...)
              Skia.sk_path_line_to(path, Float32(pxs), Float32(pys))
            end
            Skia.sk_canvas_draw_path(canvas, path, dp)
          finally
            Skia.sk_path_delete(path)
          end
        else
          sx0, sy0 = _canvas_to_screen(v, v.drag_canvas_start...)
          sx1, sy1 = _canvas_to_screen(v, v.draft_end...)
          if v.drag_mode === :draw_shape && v.shape_kind in ("arrow", "line")
            Skia.sk_canvas_draw_line(canvas, Float32(sx0), Float32(sy0), Float32(sx1), Float32(sy1), dp)
          else
            rr = Ref(Skia.sk_rect_t(Float32(min(sx0, sx1)), Float32(min(sy0, sy1)), Float32(max(sx0, sx1)), Float32(max(sy0, sy1))))
            if v.drag_mode === :draw_shape && v.shape_kind == "oval"
              GC.@preserve rr Skia.sk_canvas_draw_oval(canvas, pointer_from_objref(rr), dp)
            else
              GC.@preserve rr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(rr), dp)
            end
          end
        end
      finally
        Skia.sk_paint_delete(dp)
      end
    end
  finally
    Skia.sk_canvas_restore(canvas)
  end
  nothing
end

function onkey(s::CanvasStage, e::KeyPress{Keys.mouse_left})
  v = s.owner
  focus(v)
  doc = ensure_loaded!(v)
  doc === nothing && return handled
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])
  cx, cy = _screen_to_canvas(v, mx, my)
  v.drag_start = (mx, my)
  v.drag_canvas_start = (cx, cy)
  v.draft_end = (cx, cy)

  # Split-wipe divider drag
  if v.compare_split
    ix, _, dw, _ = _image_screen_rect(v)
    split_x = ix + dw * clamp(v.split_pos, 0.05, 0.95)
    if abs(mx - split_x) <= 12.0
      v.drag_mode = :split_bar
      return handled
    end
  end

  # Space + drag always pans
  if Keys.space in e.window.keys
    v.drag_mode = :pan
    v.drag_orig_pan = v.fits ? (0.0, 0.0) : v.pan
    return handled
  end

  if v.tool === :crop
    if v.crop_draft === nothing
      v.crop_draft = (0.0, 0.0, Float64(doc.art.width), Float64(doc.art.height))
    end
    h = _hit_test_handles(v, v.crop_draft, mx, my)
    if h !== :none
      v.drag_mode = :crop_handle
      v.drag_handle = h
      v.drag_orig_bounds = v.crop_draft
    else
      v.drag_mode = :crop_move
      v.drag_orig_bounds = v.crop_draft
    end
    return handled
  elseif v.tool === :select
    # First check handles of currently selected layer
    if !isempty(v.selected_id)
      sel = Docs.layer_by_id(doc.art, v.selected_id)
      if sel !== nothing && !sel.lock
        b = Docs.layer_bounds(doc.art, sel)
        h = _hit_test_handles(v, b, mx, my)
        if h !== :none
          v.drag_mode = :resize_layer
          v.drag_handle = h
          v.drag_orig_bounds = b
          return handled
        end
      end
    end
    hit = _hit_test_layer(v, cx, cy)
    v.selected_id = hit
    v.editing_text_id = ""
    if !isempty(hit)
      sel = Docs.layer_by_id(doc.art, hit)
      if sel !== nothing && !sel.lock
        v.drag_mode = :move_layer
        v.drag_orig_bounds = Docs.layer_bounds(doc.art, sel)
      end
    else
      v.drag_mode = :pan
      v.drag_orig_pan = v.fits ? (0.0, 0.0) : v.pan
    end
    return handled
  elseif v.tool === :shape
    v.drag_mode = :draw_shape
    return handled
  elseif v.tool === :pen
    v.drag_mode = :draw_stroke
    v.draft_points = [(cx, cy)]
    return handled
  elseif v.tool === :redact
    # Click on a detected Vision OCR box redacts it in 1 click!
    for tb in v.ocr_boxes
      if cx >= tb.x && cx <= tb.x + tb.w && cy >= tb.y && cy <= tb.y + tb.h
        id = Cmds.add_effect!(doc, tb.x - 4, tb.y - 3, tb.w + 8, tb.h + 6;
                              mode=v.redact_mode, amount=v.redact_amount, color="#111827")
        v.selected_id = id
        toast!(v, "Redacted text region")
        return handled
      end
    end
    v.drag_mode = :draw_redact
    return handled
  elseif v.tool === :badge
    n = Cmds.next_badge_number(doc.art)
    id = Cmds.add_badge!(doc, n, cx, cy; bg=v.active_color, color="#ffffff", size=30.0)
    v.selected_id = id
    return handled
  elseif v.tool === :text
    id = Cmds.add_text!(doc, "Label", cx, cy; color="#ffffff", bg=v.active_color, size=26.0)
    v.selected_id = id
    v.editing_text_id = id
    return handled
  elseif v.tool === :eyedropper
    buf, rw, rh = _ensure_rgba_cache!(v)
    if !isempty(buf) && rw > 0 && rh > 0
      sx_px = clamp(round(Int, cx - (doc.art.crop === nothing ? 0.0 : doc.art.crop[1])), 0, rw - 1)
      sy_px = clamp(round(Int, cy - (doc.art.crop === nothing ? 0.0 : doc.art.crop[2])), 0, rh - 1)
      sp = Filters.sample_pixel(buf, rw, rh, sx_px, sy_px)
      v.active_color = sp.hex
      toast!(v, "Picked $(sp.hex)  (R:$(sp.r) G:$(sp.g) B:$(sp.b))")
    end
    return handled
  end
  handled
end

function onmouse(s::CanvasStage, e::MouseMove)
  v = s.owner
  doc = v.doc
  doc === nothing && return nothing
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])
  cx, cy = _screen_to_canvas(v, mx, my)

  # Update cursor status readout
  ix, iy, dw, dh = _image_screen_rect(v)
  if mx >= ix && mx <= ix + dw && my >= iy && my <= iy + dh
    v.hover_xy = (clamp(round(Int, cx), 0, doc.art.width - 1), clamp(round(Int, cy), 0, doc.art.height - 1))
    if v.tool === :eyedropper
      buf, rw, rh = _ensure_rgba_cache!(v)
      if !isempty(buf) && rw > 0 && rh > 0
        sp = Filters.sample_pixel(buf, rw, rh, clamp(v.hover_xy[1], 0, rw - 1), clamp(v.hover_xy[2], 0, rh - 1))
        v.hover_hex = sp.hex
      end
    end
  else
    v.hover_xy = nothing
  end

  v.drag_mode === :none && return nothing
  if !(Keys.mouse_left in e.window.keys)
    v.drag_mode = :none
    return nothing
  end

  if v.drag_mode === :split_bar
    v.split_pos = clamp((mx - ix) / max(1.0, dw), 0.05, 0.95)
    return handled
  elseif v.drag_mode === :pan
    dx = mx - v.drag_start[1]
    dy = my - v.drag_start[2]
    if v.fits
      v.zoom = _effective_zoom(v)
      v.fits = false
    end
    v.pan = (v.drag_orig_pan[1] + dx, v.drag_orig_pan[2] + dy)
    return handled
  elseif v.drag_mode === :draw_shape || v.drag_mode === :draw_redact
    v.draft_end = (cx, cy)
    return handled
  elseif v.drag_mode === :draw_stroke
    if isempty(v.draft_points) || hypot(cx - v.draft_points[end][1], cy - v.draft_points[end][2]) >= 2.0
      push!(v.draft_points, (cx, cy))
    end
    return handled
  elseif v.drag_mode === :crop_move && v.crop_draft !== nothing
    dx = cx - v.drag_canvas_start[1]
    dy = cy - v.drag_canvas_start[2]
    ox, oy, ow, oh = v.drag_orig_bounds
    nx = clamp(ox + dx, 0.0, max(0.0, Float64(doc.art.width) - ow))
    ny = clamp(oy + dy, 0.0, max(0.0, Float64(doc.art.height) - oh))
    v.crop_draft = (nx, ny, ow, oh)
    return handled
  elseif v.drag_mode === :crop_handle && v.crop_draft !== nothing
    ox, oy, ow, oh = v.drag_orig_bounds
    dx = cx - v.drag_canvas_start[1]
    dy = cy - v.drag_canvas_start[2]
    x0, y0, x1, y1 = ox, oy, ox + ow, oy + oh
    h = v.drag_handle
    h in (:nw, :w, :sw) && (x0 = clamp(ox + dx, 0.0, x1 - 16.0))
    h in (:ne, :e, :se) && (x1 = clamp(ox + ow + dx, x0 + 16.0, Float64(doc.art.width)))
    h in (:nw, :n, :ne) && (y0 = clamp(oy + dy, 0.0, y1 - 16.0))
    h in (:sw, :s, :se) && (y1 = clamp(oy + oh + dy, y0 + 16.0, Float64(doc.art.height)))
    nw = x1 - x0
    nh = y1 - y0
    if v.crop_aspect > 0.0
      nh = nw / v.crop_aspect
      if y0 + nh > doc.art.height
        nh = doc.art.height - y0
        nw = nh * v.crop_aspect
      end
    end
    v.crop_draft = (x0, y0, max(8.0, nw), max(8.0, nh))
    return handled
  elseif v.drag_mode === :move_layer && !isempty(v.selected_id)
    v.draft_end = (cx, cy)
    return handled
  elseif v.drag_mode === :resize_layer && !isempty(v.selected_id)
    v.draft_end = (cx, cy)
    return handled
  end
  handled
end

function onkey(s::CanvasStage, e::KeyRelease{Keys.mouse_left})
  v = s.owner
  mode = v.drag_mode
  v.drag_mode = :none
  doc = v.doc
  doc === nothing && return handled
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])
  cx, cy = _screen_to_canvas(v, mx, my)

  if mode === :move_layer && !isempty(v.selected_id)
    dx = cx - v.drag_canvas_start[1]
    dy = cy - v.drag_canvas_start[2]
    if hypot(dx, dy) > 0.5
      try Cmds.move_layer!(doc, v.selected_id, dx, dy) catch end
    end
  elseif mode === :resize_layer && !isempty(v.selected_id)
    ox, oy, ow, oh = v.drag_orig_bounds
    dx = cx - v.drag_canvas_start[1]
    dy = cy - v.drag_canvas_start[2]
    x0, y0, x1, y1 = ox, oy, ox + ow, oy + oh
    h = v.drag_handle
    h in (:nw, :w, :sw) && (x0 = min(ox + dx, x1 - 8.0))
    h in (:ne, :e, :se) && (x1 = max(ox + ow + dx, x0 + 8.0))
    h in (:nw, :n, :ne) && (y0 = min(oy + dy, y1 - 8.0))
    h in (:sw, :s, :se) && (y1 = max(oy + oh + dy, y0 + 8.0))
    sel = Docs.layer_by_id(doc.art, v.selected_id)
    if sel !== nothing && !sel.lock
      try
        if sel.kind === :effect && sel.mask.kind in (:rect, :oval)
          Cmds.set_mask!(doc, sel.id, Docs.Mask(kind=sel.mask.kind, rect=(x0, y0, x1 - x0, y1 - y0),
                                                radius=sel.mask.radius, invert=sel.mask.invert))
        elseif sel.kind in (:image, :shape) && !(sel.shape_kind in ("line", "arrow"))
          Cmds.set_layer!(doc, sel.id; pos=(x0, y0), size=(x1 - x0, y1 - y0))
        end
      catch end
    end
  elseif mode === :draw_shape
    x0, y0 = v.drag_canvas_start
    x1, y1 = cx, cy
    if hypot(x1 - x0, y1 - y0) >= 4.0
      id = if v.shape_kind in ("arrow", "line")
        Cmds.add_arrow!(doc, x0, y0, x1, y1; color=v.active_color, width=v.stroke_width, kind=v.shape_kind)
      else
        Cmds.add_shape!(doc, v.shape_kind, min(x0, x1), min(y0, y1), abs(x1 - x0), abs(y1 - y0);
                        color=v.active_color, width=v.stroke_width, radius=(v.shape_kind == "rect" ? 6.0 : 0.0))
      end
      v.selected_id = id
    end
  elseif mode === :draw_redact
    x0, y0 = v.drag_canvas_start
    x1, y1 = cx, cy
    if abs(x1 - x0) >= 6.0 && abs(y1 - y0) >= 6.0
      id = Cmds.add_effect!(doc, min(x0, x1), min(y0, y1), abs(x1 - x0), abs(y1 - y0);
                            mode=v.redact_mode, amount=v.redact_amount, color="#111827")
      v.selected_id = id
    end
  elseif mode === :draw_stroke
    if length(v.draft_points) >= 2
      id = Cmds.add_stroke!(doc, v.draft_points; kind=v.stroke_kind, color=v.active_color,
                            width=(v.stroke_kind == "highlighter" ? max(14.0, v.stroke_width * 3.0) : v.stroke_width))
      v.selected_id = id
    end
    empty!(v.draft_points)
  end
  handled
end

function onscroll(s::CanvasStage, ev::MouseScroll)
  v = s.owner
  w = window_of(s)
  cmd = w !== nothing && (Keys.cmd in w.keys || Keys.ctrl in w.keys)
  if cmd
    factor = num(ev.dy) > 0 ? 1.12 : 1.0 / 1.12
    anchor = w === nothing ? nothing : (num(w.mouse[1]), num(w.mouse[2]))
    set_zoom!(v, _effective_zoom(v) * factor; anchor=anchor)
  else
    if !v.fits
      v.pan = (v.pan[1] + num(ev.dx) * 18.0, v.pan[2] + num(ev.dy) * 18.0)
    end
  end
  handled
end

function onpinch(s::CanvasStage, ev::Pinch)
  v = s.owner
  w = window_of(s)
  anchor = w === nothing ? nothing : (num(w.mouse[1]), num(w.mouse[2]))
  set_zoom!(v, _effective_zoom(v) * Float64(ev.scale); anchor=anchor)
  handled
end

function onfiledrop(s::CanvasStage, files::Vector{String})
  v = s.owner
  doc = ensure_loaded!(v)
  doc === nothing && return handled
  for f in files
    ext = lowercase(splitext(f)[2])
    ext in ImageIO.SUPPORTED_READ_EXTS || continue
    probed = ImageIO.probe_image(f)
    probed === nothing && continue
    pw, ph = Float64(probed[1]), Float64(probed[2])
    rel = if doc.mode === :art && !isempty(base_dir(v))
      bytes = read(f)
      ImageIO.save_asset_bytes!(base_dir(v), splitext(basename(f))[1], lstrip(ext, '.'), bytes)
    else
      abspath(f)
    end
    id = Cmds.add_image!(doc, rel; pos=(max(0.0, (doc.art.width - pw) * 0.5), max(0.0, (doc.art.height - ph) * 0.5)), size=(pw, ph))
    v.selected_id = id
    toast!(v, "Added layer '$id'")
  end
  handled
end

# --- keyboard shortcuts on ImageView -------------------------------------------------

_has_cmd(w) = Keys.cmd in w.keys
_has_shift(w) = Keys.shft in w.keys

function ontype(v::ImageView, e::Typed)
  isempty(v.editing_text_id) && return nothing
  doc = v.doc
  doc === nothing && return nothing
  l = Docs.layer_by_id(doc.art, v.editing_text_id)
  l === nothing && return nothing
  ch = string(e.char)
  (isempty(ch) || first(ch) < ' ') && return nothing
  Cmds.set_layer!(doc, l.id; text=l.text * ch)
  handled
end

function onkey(v::ImageView, e::KeyPress{K}) where {K}
  doc = ensure_loaded!(v)
  doc === nothing && return nothing
  w = e.window
  cmd = _has_cmd(w)
  sh = _has_shift(w)

  # Inline text editing keys
  if !isempty(v.editing_text_id)
    l = Docs.layer_by_id(doc.art, v.editing_text_id)
    if K == Keys.escape || (K == Keys.enter && !sh)
      v.editing_text_id = ""
      return handled
    elseif K == Keys.backspace && l !== nothing && !isempty(l.text)
      Cmds.set_layer!(doc, l.id; text=l.text[1:prevind(l.text, lastindex(l.text))])
      return handled
    elseif K == Keys.enter && sh && l !== nothing
      Cmds.set_layer!(doc, l.id; text=l.text * "\n")
      return handled
    end
    return nothing
  end

  if cmd
    if K == Keys.z
      sh ? Cmds.redo!(doc) : Cmds.undo!(doc)
      return handled
    elseif K == Keys.s
      save!(v)
      return handled
    elseif K == Keys.e && sh
      v.export_open = !v.export_open
      return handled
    elseif K == Keys.c
      copy_to_clipboard!(v)
      return handled
    elseif K == Keys.v
      paste_from_clipboard!(v)
      return handled
    elseif K == Keys.d && !isempty(v.selected_id)
      try v.selected_id = Cmds.duplicate_layer!(doc, v.selected_id) catch end
      return handled
    elseif K == Keys.left_bracket && !isempty(v.selected_id)
      idx = Docs.layer_index(doc.art, v.selected_id)
      idx !== nothing && idx > 1 && Cmds.reorder_layer!(doc, v.selected_id, idx - 1)
      return handled
    elseif K == Keys.right_bracket && !isempty(v.selected_id)
      idx = Docs.layer_index(doc.art, v.selected_id)
      idx !== nothing && idx < length(doc.art.layers) && Cmds.reorder_layer!(doc, v.selected_id, idx + 1)
      return handled
    elseif K == Keys.equal
      set_zoom!(v, _effective_zoom(v) * 1.25)
      return handled
    elseif K == Keys.minus
      set_zoom!(v, _effective_zoom(v) / 1.25)
      return handled
    elseif K == getproperty(Keys, Symbol(0))
      fit_view!(v)
      return handled
    elseif K == getproperty(Keys, Symbol(1))
      set_zoom!(v, 1.0)
      return handled
    end
    return nothing
  end

  # Unmodified single-key shortcuts
  if K == Keys.escape
    if v.export_open
      v.export_open = false
    elseif v.save_prompt
      v.save_prompt = false
    elseif v.tool === :crop
      v.crop_draft = nothing
      v.tool = :select
    else
      v.selected_id = ""
      v.tool = :select
    end
    return handled
  elseif K == Keys.enter && v.tool === :crop
    _apply_crop_draft!(v)
    return handled
  elseif K == Keys.tab
    v.inspector_open = !v.inspector_open
    return handled
  elseif K == Keys.v
    select_tool!(v, :select); return handled
  elseif K == Keys.c
    select_tool!(v, :crop); return handled
  elseif K == Keys.b
    select_tool!(v, :pen); return handled
  elseif K == Keys.s
    select_tool!(v, :shape); return handled
  elseif K == Keys.t
    select_tool!(v, :text); return handled
  elseif K == Keys.r
    select_tool!(v, :redact); return handled
  elseif K == Keys.n
    select_tool!(v, :badge); return handled
  elseif K == Keys.i
    select_tool!(v, :eyedropper); return handled
  elseif K == Keys.backslash
    v.peek_before = true; return handled
  elseif K == Keys.left_bracket
    v.stroke_width = max(1.0, v.stroke_width - 1.0); return handled
  elseif K == Keys.right_bracket
    v.stroke_width = min(48.0, v.stroke_width + 1.0); return handled
  elseif (K == Keys.backspace || K == Keys.delete) && !isempty(v.selected_id)
    try
      Cmds.delete_layer!(doc, v.selected_id)
      v.selected_id = ""
    catch err
      toast!(v, sprint(showerror, err))
    end
    return handled
  end
  nothing
end

function onkey(v::ImageView, ::KeyRelease{Keys.backslash})
  v.peek_before = false
  handled
end

# --- UI layout builders --------------------------------------------------------------

function _chip(text::AbstractString, active::Bool, act::Function; tip::String="", accent=nothing)
  t = theme()
  dk = is_dark(t)
  Press(tip=tip, act=_ -> act(), look=hov -> begin
    bg = if accent !== nothing
      hov ? faded(accent, 0.24) : faded(accent, 0.16)
    elseif active
      faded(colorant"#3b82f6", dk ? 0.28 : 0.18)
    elseif hov
      faded(t.text, dk ? 0.12 : 0.08)
    else
      CLEAR
    end
    fg = accent !== nothing ? accent : active ? colorant"#3b82f6" : t.text
    Row(height(24px), padding(8px, 0px), radius(5px), background(bg), Alignment.Center,
        words(text, 11.5px, color=fg, weight=(active || accent !== nothing) ? "Semibold" : ""))
  end)
end

function _build_topbar(v::ImageView)
  t = theme()
  dk = is_dark(t)
  bg = dk ? colorant"#1e2026" : colorant"#f5f6f8"
  line_c = dk ? colorant"#2e313b" : colorant"#dfe2e8"
  doc = v.doc
  zpct = round(Int, _effective_zoom(v) * 100)

  Row(width(grow=grow), height(TOPBAR_H), background(bg),
      border(1px, :solid, line_c)[:bottom], padding(10px, 0px),
      Alignment.Center, child_gap=6px,
      Box(width(corner_room(v))),
      Grip(inside=file_part(v, 420px, bg)),
      _chip("$(zpct)%", !v.fits && abs(_effective_zoom(v) - 1.0) < 0.02, () -> set_zoom!(v, 1.0); tip="100% actual pixels (⌘1)"),
      _chip("Fit", v.fits, () -> fit_view!(v); tip="Fit to window (⌘0)"),
      _chip("Compare", v.compare_split, () -> (v.compare_split = !v.compare_split); tip="Toggle Before/After split (or hold \\)"),
      _chip("Inspect", v.inspector_open, () -> (v.inspector_open = !v.inspector_open); tip="Toggle Inspector & Layers (Tab)"),
      _chip("Undo", false, () -> (doc === nothing || Cmds.undo!(doc)); tip="Undo (⌘Z)"),
      _chip("Export", v.export_open, () -> (v.export_open = !v.export_open); tip="Export image (⌘⇧E)", accent=colorant"#22c55e"),
      _chip(edited(v) ? "Save*" : "Save", edited(v), () -> save!(v); tip="Save (⌘S)"))
end

function _build_tool_rail(v::ImageView)
  t = theme()
  dk = is_dark(t)
  bg = dk ? colorant"#1b1d22" : colorant"#f5f6f8"
  line_c = dk ? colorant"#2e313b" : colorant"#dfe2e8"
  dim_fg = faded(t.text, dk ? 0.78 : 0.72)

  items = Any[]
  for (gi, grp) in enumerate(TOOL_GROUPS)
    if gi > 1
      push!(items, Box(width(24px), height(1px), background(line_c)))
    end
    for (sym, icon_name, tip) in grp
      push!(items, Press(tip=tip, tip_side=:right, act=_ -> select_tool!(v, sym), look=hov -> begin
        active = v.tool === sym
        cbg = active ? faded(colorant"#3b82f6", dk ? 0.28 : 0.16) :
              hov ? faded(t.text, dk ? 0.10 : 0.07) : CLEAR
        bd = active ? border(1px, :solid, faded(colorant"#3b82f6", dk ? 0.45 : 0.30)) : border(1px, :solid, CLEAR)
        fg = active ? colorant"#3b82f6" : hov ? t.text : dim_fg
        Box(width(32px), height(32px), radius(7px), background(cbg), bd,
            Alignment.Center, justify=Alignment.Center,
            Icon(icon_name, size=15px, color=fg))
      end))
    end
  end

  # Active drawing / annotation colour indicator at the bottom of the rail
  rgba = Filters.parse_hex_rgba(v.active_color)
  swatch_c = RGBA(rgba[1] / 255, rgba[2] / 255, rgba[3] / 255, 1.0)
  push!(items, Box(height(grow=grow)))
  push!(items, Press(tip="Active colour: $(v.active_color) (click to cycle)", tip_side=:right, act=_ -> begin
    idx = something(findfirst(c -> lowercase(c) == lowercase(v.active_color), SWATCH_COLORS), 0)
    v.active_color = SWATCH_COLORS[mod1(idx + 1, length(SWATCH_COLORS))]
  end, look=hov ->
    Box(width(26px), height(26px), radius(13px),
        background(hov ? faded(t.text, dk ? 0.10 : 0.07) : CLEAR),
        Alignment.Center, justify=Alignment.Center,
        Box(width(18px), height(18px), radius(9px), background(swatch_c),
            border(1.5px, :solid, dk ? colorant"#ffffff44" : colorant"#00000028")))))

  Column(width(RAIL_W), height(grow=grow), background(bg),
         border(1px, :solid, line_c)[:right], padding(0px, 10px),
         Alignment.Center, child_gap=6px, items...)
end

function _build_tool_options(v::ImageView)
  t = theme()
  dk = is_dark(t)
  bg = dk ? colorant"#1e2026" : colorant"#f7f8fa"
  line_c = dk ? colorant"#2e313b" : colorant"#dfe2e8"
  doc = v.doc

  items = Any[]
  if v.tool === :crop
    push!(items, words("Crop:", 11px, weight="Semibold"))
    for (lbl, ar) in ASPECT_PRESETS
      push!(items, _chip(lbl, abs(v.crop_aspect - ar) < 1e-4, () -> begin
        v.crop_aspect = ar
        if ar > 0.0 && v.crop_draft !== nothing && doc !== nothing
          cx, cy, cw, _ = v.crop_draft
          nh = cw / ar
          if cy + nh > doc.art.height
            nh = doc.art.height - cy
            cw = nh * ar
          end
          v.crop_draft = (cx, cy, max(16.0, cw), max(16.0, nh))
        end
      end))
    end
    push!(items, _chip("Rotate 90°", false, () -> (doc === nothing || Cmds.rotate_canvas!(doc, 90; relative=true))))
    push!(items, _chip("Flip H", false, () -> (doc === nothing || Cmds.flip_canvas!(doc, :h))))
    push!(items, _chip("Flip V", false, () -> (doc === nothing || Cmds.flip_canvas!(doc, :v))))
    push!(items, _chip("Apply", true, () -> _apply_crop_draft!(v); accent=colorant"#22c55e"))
    push!(items, _chip("Cancel", false, () -> (v.crop_draft = nothing; v.tool = :select)))
  elseif v.tool === :shape
    for sk in Docs.SHAPE_KINDS
      push!(items, _chip(uppercasefirst(sk), v.shape_kind == sk, () -> (v.shape_kind = sk)))
    end
  elseif v.tool === :pen
    for sk in Docs.STROKE_KINDS
      push!(items, _chip(uppercasefirst(sk), v.stroke_kind == sk, () -> (v.stroke_kind = sk)))
    end
  elseif v.tool === :redact
    for mk in Docs.EFFECT_KINDS
      push!(items, _chip(uppercasefirst(mk), v.redact_mode == mk, () -> (v.redact_mode = mk)))
    end
    push!(items, _chip("Detect Text (OCR)", !isempty(v.ocr_boxes), () -> run_detect_text!(v); accent=colorant"#f97316"))
  end

  if v.tool in (:shape, :pen, :text, :badge)
    for hex in SWATCH_COLORS
      rgba = Filters.parse_hex_rgba(hex)
      c = RGBA(rgba[1] / 255, rgba[2] / 255, rgba[3] / 255, 1.0)
      sel = lowercase(v.active_color) == lowercase(hex)
      push!(items, Press(tip=hex, act=_ -> (v.active_color = hex), look=_ ->
        Box(width(16px), height(16px), radius(8px), background(c),
            border(sel ? 2px : 1px, :solid, sel ? colorant"#3b82f6" : faded(t.text, 0.25)))))
    end
    push!(items, _chip("−", false, () -> (v.stroke_width = max(1.0, v.stroke_width - 1.0))))
    push!(items, words("$(round(Int, v.stroke_width))px", 11px))
    push!(items, _chip("+", false, () -> (v.stroke_width = min(48.0, v.stroke_width + 1.0))))
  end

  isempty(items) && return Box(height(0px))
  Row(width(grow=grow), height(TOOL_BAR_H), background(bg),
      border(1px, :solid, line_c)[:bottom], padding(10px, 0px),
      Alignment.Center, child_gap=6px, items...)
end

function _build_inspector(v::ImageView)
  v.inspector_open || return Box(width(0px))
  t = theme()
  dk = is_dark(t)
  bg = dk ? colorant"#1b1d22" : colorant"#f5f6f8"
  line_c = dk ? colorant"#2e313b" : colorant"#dfe2e8"
  doc = v.doc
  doc === nothing && return Box(width(INSPECTOR_W), height(grow=grow), background(bg))

  adj = _active_adjustments(v)
  v.hist_widget === nothing && (v.hist_widget = HistogramView())
  v.hist_widget.hist = _ensure_histogram!(v)

  set_adj(k, val) = Cmds.set_adjustments!(doc; NamedTuple{(k,)}((val,))...)
  pct(x) = @sprintf("%+d%%", round(Int, (x - 1.0) * 100))
  signed_f(x) = @sprintf("%+.2f", x)
  unit_pct(x) = @sprintf("%d%%", round(Int, x * 100))

  preset_row1 = Row(width(grow=grow), child_gap=4px,
                    [_chip(uppercasefirst(pr), adj.preset == pr, () -> Cmds.apply_preset!(doc, pr)) for pr in PRESET_LIST[1:4]]...)
  preset_row2 = Row(width(grow=grow), child_gap=4px,
                    [_chip(uppercasefirst(pr), adj.preset == pr, () -> Cmds.apply_preset!(doc, pr)) for pr in PRESET_LIST[5:8]]...)

  smart_row = Row(width(grow=grow), child_gap=4px,
                  _chip("Remove BG", false, () -> run_remove_background!(v); tip="macOS Vision foreground isolation", accent=colorant"#3b82f6"),
                  _chip("Beautify", false, () -> Cmds.beautify_screenshot!(doc); tip="Add gradient frame & drop shadow"),
                  _chip("OCR", !isempty(v.ocr_boxes), () -> (select_tool!(v, :redact); run_detect_text!(v)); tip="Detect text for redaction"))

  # Layers list (top-most layer shown first)
  layer_rows = Any[]
  for idx in length(doc.art.layers):-1:1
    l = doc.art.layers[idx]
    sel = v.selected_id == l.id
    push!(layer_rows, Press(act=_ -> (v.selected_id = l.id), look=hov -> begin
      rbg = sel ? faded(colorant"#3b82f6", dk ? 0.25 : 0.16) :
            hov ? faded(t.text, dk ? 0.08 : 0.05) : CLEAR
      Row(width(grow=grow), height(26px), padding(6px, 0px), radius(5px), background(rbg),
          Alignment.Center, child_gap=5px,
          Press(tip="Toggle visibility", act=_ -> Cmds.set_layer!(doc, l.id; on=!l.on), look=_ ->
            Box(padding(2px, 0px), words(l.on ? "●" : "○", 10px, color=l.on ? colorant"#22c55e" : faded(t.text, 0.35)))),
          words(String(l.kind), 10px, color=faded(t.text, 0.55)),
          Box(width(grow=grow), words(l.id, 11px, weight=sel ? "Semibold" : "")),
          Press(tip="Lock/unlock", act=_ -> Cmds.set_layer!(doc, l.id; lock=!l.lock), look=_ ->
            Box(padding(2px, 0px), words(l.lock ? "L" : "·", 10px, color=l.lock ? colorant"#f97316" : faded(t.text, 0.35)))))
    end))
  end

  sel_layer = isempty(v.selected_id) ? nothing : Docs.layer_by_id(doc.art, v.selected_id)
  layer_controls = if sel_layer !== nothing
    idx = Docs.layer_index(doc.art, sel_layer.id)
    bidx = something(findfirst(==(sel_layer.blend), Docs.BLEND_MODES), 1)
    next_blend = Docs.BLEND_MODES[mod1(bidx + 1, length(Docs.BLEND_MODES))]
    Column(width(grow=grow), child_gap=4px,
           SliderBar(label="Opacity", val=sel_layer.opacity, lo=0.0, hi=1.0, default_val=1.0,
                     fmt=unit_pct, onchange=val -> try Cmds.set_layer!(doc, sel_layer.id; opacity=val) catch end),
           Row(width(grow=grow), child_gap=4px,
               _chip("Blend: $(sel_layer.blend)", false, () -> try Cmds.set_layer!(doc, sel_layer.id; blend=next_blend) catch end),
               _chip("↑", false, () -> (idx !== nothing && idx < length(doc.art.layers) && Cmds.reorder_layer!(doc, sel_layer.id, idx + 1))),
               _chip("↓", false, () -> (idx !== nothing && idx > 1 && Cmds.reorder_layer!(doc, sel_layer.id, idx - 1))),
               _chip("Dup", false, () -> try v.selected_id = Cmds.duplicate_layer!(doc, sel_layer.id) catch end),
               _chip("Del", false, () -> try Cmds.delete_layer!(doc, sel_layer.id); v.selected_id = "" catch end)))
  else
    Box(height(0px))
  end

  v.scroll_panel === nothing && (v.scroll_panel = Scroll(width(grow=grow), height(grow=grow)))
  Box(width(INSPECTOR_W), height(grow=grow), background(bg),
      border(1px, :solid, line_c)[:left],
      reuse!(v.scroll_panel, Column(width(grow=grow), padding(10px, 10px), child_gap=8px,
        words("Adjustments", 12px, weight="Semibold"),
        v.hist_widget,
        preset_row1,
        preset_row2,
        SliderBar(label="Exposure", val=adj.exposure, lo=-2.0, hi=2.0, default_val=0.0, fmt=signed_f, onchange=x -> set_adj(:exposure, x)),
        SliderBar(label="Contrast", val=adj.contrast, lo=0.2, hi=2.0, default_val=1.0, fmt=pct, onchange=x -> set_adj(:contrast, x)),
        SliderBar(label="Highlights", val=adj.highlights, lo=-1.0, hi=1.0, default_val=0.0, fmt=signed_f, onchange=x -> set_adj(:highlights, x)),
        SliderBar(label="Shadows", val=adj.shadows, lo=-1.0, hi=1.0, default_val=0.0, fmt=signed_f, onchange=x -> set_adj(:shadows, x)),
        SliderBar(label="Saturation", val=adj.saturation, lo=0.0, hi=2.0, default_val=1.0, fmt=pct, onchange=x -> set_adj(:saturation, x)),
        SliderBar(label="Warmth", val=adj.warmth, lo=-1.0, hi=1.0, default_val=0.0, fmt=signed_f, onchange=x -> set_adj(:warmth, x)),
        SliderBar(label="Sharpen", val=adj.sharpen, lo=0.0, hi=1.5, default_val=0.0, fmt=unit_pct, onchange=x -> set_adj(:sharpen, x)),
        SliderBar(label="Vignette", val=adj.vignette, lo=0.0, hi=1.0, default_val=0.0, fmt=unit_pct, onchange=x -> set_adj(:vignette, x)),
        smart_row,
        Box(width(grow=grow), height(1px), background(line_c)),
        Row(width(grow=grow), Alignment.Center,
            Box(width(grow=grow), words("Layers ($(length(doc.art.layers)))", 12px, weight="Semibold")),
            _chip("+Text", false, () -> (v.selected_id = Cmds.add_text!(doc, "Label", doc.art.width * 0.1, doc.art.height * 0.1; bg=v.active_color))),
            _chip("+BG", false, () -> (v.selected_id = Cmds.add_fill!(doc, "linear 135deg #1e293b #334155"; index=1)))),
        layer_rows...,
        layer_controls)))
end

function _build_status_bar(v::ImageView)
  t = theme()
  dk = is_dark(t)
  bg = dk ? colorant"#1b1d22" : colorant"#f2f3f6"
  line_c = dk ? colorant"#2e313b" : colorant"#dfe2e8"
  doc = v.doc
  info_str = if doc === nothing
    v.problem
  else
    ow, oh = Docs.output_size(doc.art)
    zpct = round(Int, _effective_zoom(v) * 100)
    pos_str = v.hover_xy === nothing ? "" : "   ·   ($(v.hover_xy[1]), $(v.hover_xy[2]))"
    hex_str = isempty(v.hover_hex) ? "" : " $(v.hover_hex)"
    "$(ow) × $(oh) px   ·   $(doc.mode === :art ? ".art" : "raster")   ·   $(zpct)%$(pos_str)$(hex_str)"
  end
  toast_active = !isempty(v.status_msg) && time() <= v.status_until

  Row(width(grow=grow), height(STATUS_H), background(bg),
      border(1px, :solid, line_c)[:top], padding(10px, 0px),
      Alignment.Center, child_gap=10px,
      Box(width(grow=grow), words(info_str, 11px, color=faded(t.text, 0.7))),
      toast_active ? words(v.status_msg, 11px, color=colorant"#3b82f6", weight="Semibold") : Box(width(0px)))
end

function _build_export_sheet(v::ImageView)
  v.export_open || return Box(width(0px), height(0px))
  t = theme()
  dk = is_dark(t)
  card_bg = dk ? colorant"#23262e" : colorant"#ffffff"
  line_c = dk ? colorant"#383c48" : colorant"#d5d9e0"
  doc = v.doc

  OverlayCard(look=() ->
    Box(width(grow=grow), height(grow=grow), background(RGBA(0, 0, 0, 0.35)), Alignment.Center,
      Column(width(340px), padding(16px, 16px), radius(10px), background(card_bg),
             border(1px, :solid, line_c), child_gap=10px,
             words("Export Image", 14px, weight="Semibold"),
             Row(width(grow=grow), child_gap=6px,
                 [_chip(uppercase(fmt), v.export_format == fmt, () -> begin
                    v.export_format = fmt
                    v.export_path = _default_export_path(v, fmt)
                  end) for fmt in ImageIO.EXPORT_FORMATS]...),
             v.export_format in ("jpg", "webp", "heic") ?
               SliderBar(label="Quality", val=Float64(v.export_quality), lo=10.0, hi=100.0, default_val=90.0,
                         fmt=x -> "$(round(Int, x))%", onchange=x -> (v.export_quality = round(Int, x))) :
               Box(height(0px)),
             words(basename(v.export_path), 11px, color=faded(t.text, 0.7)),
             Row(width(grow=grow), child_gap=8px,
                 _chip("Copy PNG", false, () -> (copy_to_clipboard!(v); v.export_open = false)),
                 Box(width(grow=grow)),
                 _chip("Cancel", false, () -> (v.export_open = false)),
                 _chip("Export", true, () -> begin
                   if doc !== nothing
                     out = Render.export_art(doc.art, v.export_path; format=v.export_format,
                                             quality=v.export_quality, base_dir=base_dir(v), image_cache=v.img_cache)
                     v.export_open = false
                     toast!(v, "Exported $(basename(out))")
                   end
                 end; accent=colorant"#22c55e")))))
end

function _build_save_prompt(v::ImageView)
  v.save_prompt || return Box(width(0px), height(0px))
  t = theme()
  dk = is_dark(t)
  card_bg = dk ? colorant"#23262e" : colorant"#ffffff"
  line_c = dk ? colorant"#383c48" : colorant"#d5d9e0"

  OverlayCard(look=() ->
    Box(width(grow=grow), height(grow=grow), background(RGBA(0, 0, 0, 0.35)), Alignment.Center,
      Column(width(380px), padding(16px, 16px), radius(10px), background(card_bg),
             border(1px, :solid, line_c), child_gap=10px,
             words("Save Layered Edits?", 14px, weight="Semibold"),
             words("This image has multiple layers or non-destructive masks.", 12px, color=faded(t.text, 0.8)),
             words("Save as a .art project folder to keep layers editable, or flatten into $(basename(v.path)).", 11.5px, color=faded(t.text, 0.65)),
             Row(width(grow=grow), child_gap=8px,
                 _chip("Cancel", false, () -> (v.save_prompt = false)),
                 Box(width(grow=grow)),
                 _chip("Save Flattened", false, () -> save_flattened!(v)),
                 _chip("Save as .art Project", true, () -> promote_to_project!(v); accent=colorant"#3b82f6")))))
end

function describe(v::ImageView)
  ensure_loaded!(v)
  if v.preview_only && v.doc !== nothing && isfile(v.path)
    mt = Float64(mtime(v.path))
    mt != v.disk_mtime && reload!(v)
  end
  v.stage === nothing && (v.stage = CanvasStage(owner=v))
  if v.preview_only
    t = theme()
    dk = is_dark(t)
    line_c = dk ? colorant"#2e313b" : colorant"#dfe2e8"
    return v.fill ?
      Box(width(grow=grow), height(grow=grow), clip=true, v.stage) :
      Box(width(grow=grow), height(v.height), radius(6px),
          border(1px, :solid, line_c), clip=true, v.stage)
  end
  er = edge_rounds(v)
  rad_prop = er === nothing ? radius(0px) : radius(er...)

  main_body = Column(width(grow=grow), height(grow=grow), rad_prop, clip=true,
    _build_topbar(v),
    _build_tool_options(v),
    Row(width(grow=grow), height(grow=grow),
        _build_tool_rail(v),
        Column(width(grow=grow), height(grow=grow),
               v.stage,
               _build_status_bar(v)),
        _build_inspector(v)))

  if v.export_open || v.save_prompt
    Stack(width(grow=grow), height(grow=grow),
          main_body,
          v.export_open ? _build_export_sheet(v) : _build_save_prompt(v))
  else
    main_body
  end
end
