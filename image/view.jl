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
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode Image Text TextAlign width height GrowType Alignment radius ConcreteRect SemanticUI WrapMode describe reuse! window_of focus theme handled draw rect cursor redraw_in! MouseScroll Pinch onpinch with_clip ishovered show_tooltip! hide_tooltip! drag_window! skia_font Icon click_starts! click_ends!
@use Colors: Colorant, RGBA, RGB, @colorant_str, red, green, blue, alpha
@use Printf: @sprintf
@use Skia
@use "../look" SANS TOPBAR_H colours dark_page tint label fixed grow clear num key_tip
@use "./doc" => Docs
@use "./commands" => Cmds
@use "./io" => ImageIO
@use "./holds_more" holds_more
@use "../files/whole_file" write_beside
@use "./filters" => Filters
@use "./render" => Render
@use "./vision" => Vision

# --- constants & theme helpers -------------------------------------------------------

const CLEAR = clear

const RAIL_W = 42px
const LAYERS_W = 220px
const INSPECTOR_W = 248px
const BOTTOM_PILL_H = 32px
const TOOL_BAR_H = 34px
const CANVAS_PAD = 24.0
const MIN_ZOOM = 0.05
const MAX_ZOOM = 16.0
const HANDLE_R = 5.0

const ACCENT_ORANGE = 0xfff97316
const TIP_INK = colorant"rgb(240,240,240)"

const TOOL_GROUPS = (
  (
    (:select,     "cursor",         "Select layers, drag a box to select many, or middle-drag to pan  V"),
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

faded(c::Colorant, a::Real) = RGBA(red(c), green(c), blue(c), clamp(alpha(c) * Float64(a), 0.0, 1.0))
bright(c::Colorant) = 0.299 * Float64(red(c)) + 0.587 * Float64(green(c)) + 0.114 * Float64(blue(c))
is_dark(t) = bright(t.surface) < 0.5

function _mix(a::Colorant, b::Colorant, t::Real)::RGBA{Float64}
  ca = convert(RGBA{Float64}, a)
  cb = convert(RGBA{Float64}, b)
  f = clamp(Float64(t), 0.0, 1.0)
  RGBA(ca.r + (cb.r - ca.r) * f,
       ca.g + (cb.g - ca.g) * f,
       ca.b + (cb.b - ca.b) * f,
       ca.alpha + (cb.alpha - ca.alpha) * f)
end

function _color_to_argb(c::Colorant)::UInt32
  k = convert(RGBA{Float64}, c)
  a = round(UInt8, clamp(k.alpha, 0.0, 1.0) * 255.0)
  r = round(UInt8, clamp(k.r, 0.0, 1.0) * 255.0)
  g = round(UInt8, clamp(k.g, 0.0, 1.0) * 255.0)
  b = round(UInt8, clamp(k.b, 0.0, 1.0) * 255.0)
  (UInt32(a) << 24) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(b)
end

function _hex_to_rgba(hex::AbstractString; a::Real=1.0)::RGBA{Float64}
  rgba = Filters.parse_hex_rgba(String(hex))
  RGBA{Float64}(rgba[1] / 255.0, rgba[2] / 255.0, rgba[3] / 255.0, clamp(Float64(a), 0.0, 1.0))
end

"""
Resolve Ladder-native colours across Light/Paper, Sepia, and Dark/Night themes,
matching SolidCraft (`cad/view.jl`), PDF (`pdf/view.jl`), and Canvas (`blocks/sketch_view.jl`).
"""
function _palette(node=nothing)
  t = node === nothing ? theme() : theme(node)
  dk = is_dark(t) || dark_page()
  canvas = dk ? _mix(colours.bg, colorant"rgb(18,18,20)", 0.35) :
                _mix(colours.bg, colours.line, 0.22)
  panel = tint(colours.float, 0.97)
  well = _mix(colours.bg, colours.ink, dk ? 0.08 : 0.045)
  (
    dark = dk,
    bg = colours.bg,
    canvas = canvas,
    float = colours.float,
    panel = panel,
    well = well,
    ink = colours.ink,
    dim = colours.dim,
    faint = colours.faint,
    line = colours.line,
    hover = colours.hover,
    active = colours.active,
    accent = colours.accent,
    on_accent = colorant"rgb(255,255,255)",
    select = colours.select,
    added = colours.added,
    removed = colours.removed,
    theme = t,
  )
end

words(s, size=12px; color=colours.ink, weight="") =
  label(String(s), size; color=color, weight=weight)

tip_label(s, _t=nothing) =
  Box(padding(10px, 6px), Text(key_tip(String(s)), size=12px, family=SANS, color=TIP_INK, wrap=WrapMode.none))

function _own!(parent, child)
  setfield!(child, :parent, parent)
  child
end

function _part!(make, owner, key)
  get!(owner.parts, key) do
    _own!(owner, make())
  end
end

# --- reusable micro-widgets ----------------------------------------------------------

@def mutable struct Press <: SemanticUI
  look::Any = nothing
  act::Any = nothing
  other::Any = nothing
  tip::String = ""
  tip_side::Symbol = :bottom
  disabled::Bool = false
  quiet::Bool = false
end

describe(p::Press) = (ishovered(p) || (p.quiet = false); p.look(!p.disabled && ishovered(p)))
cursor(p::Press) = p.disabled ? :arrow : :hand
# A click acts when the mouse button comes up over the part: see UI.jl's `click_starts!`
onkey(p::Press, e::KeyPress{Keys.mouse_left}) = begin
  p.disabled && return handled
  p.quiet = true
  hide_tooltip!(e.window)
  click_starts!(p, e)
  handled
end
onkey(p::Press, e::KeyPress{Keys.mouse_right}) = begin
  p.disabled && return handled
  hide_tooltip!(e.window)
  p.other === nothing || p.other(e)
  handled
end
onkey(p::Press, e::KeyRelease{Keys.mouse_left}) = (click_ends!(() -> p.disabled || p.act === nothing || p.act(e), p, e); handled)
onmouse(p::Press, e::MouseMove) = begin
  Keys.mouse_left in e.window.keys && return nothing
  (p.quiet || isempty(p.tip) || rect(p) === nothing) ||
    show_tooltip!(e.window, tip_label(p.tip, theme(p)), p, placement=p.tip_side, gap=6px)
  handled
end

@def mutable struct Grip <: SemanticUI
  inside::Any = nothing
end
describe(g::Grip) = Row(width(grow=grow), height(28px), align=Alignment.Center, justify=Alignment.Center, Box(g.inside))
onkey(g::Grip, ::KeyPress{Keys.mouse_left}) = (w = window_of(g); w === nothing || drag_window!(w); handled)
onkey(::Grip, ::KeyRelease{Keys.mouse_left}) = handled

"Floating panel card over the canvas that absorbs pointer, scroll, and pinch events."
@def mutable struct OverlayCard <: SemanticUI
  look::Any = nothing
end
describe(c::OverlayCard) = c.look isa Function ? c.look() : c.look
cursor(::OverlayCard) = :arrow
onkey(::OverlayCard, ::KeyPress{Keys.mouse_left}) = handled
onkey(::OverlayCard, ::KeyRelease{Keys.mouse_left}) = handled
onkey(::OverlayCard, ::KeyPress{Keys.mouse_middle}) = handled
onkey(::OverlayCard, ::KeyRelease{Keys.mouse_middle}) = handled
onkey(::OverlayCard, ::KeyPress{Keys.mouse_right}) = handled
onmouse(::OverlayCard, e::MouseMove) = (Keys.mouse_left in e.window.keys || Keys.mouse_middle in e.window.keys) ? nothing : handled
onscroll(::OverlayCard, ::MouseScroll) = handled
onpinch(::OverlayCard, ::Pinch) = handled

"Dimmed modal backdrop hosting a centered sheet; closes on outside click and absorbs scroll/pinch."
@def mutable struct ModalBackdrop <: SemanticUI
  color::Any = RGBA(0.0, 0.0, 0.0, 0.28)
  act::Any = nothing
  body::Any = nothing
end
describe(m::ModalBackdrop) =
  Box(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.Center,
      background(m.color), m.body)
cursor(::ModalBackdrop) = :arrow
onkey(m::ModalBackdrop, ::KeyPress{Keys.mouse_left}) = (m.act === nothing || m.act(); handled)
onkey(::ModalBackdrop, ::KeyRelease{Keys.mouse_left}) = handled
onkey(::ModalBackdrop, ::KeyPress{Keys.mouse_right}) = handled
onmouse(::ModalBackdrop, ::MouseMove) = handled
onscroll(::ModalBackdrop, ::MouseScroll) = handled
onpinch(::ModalBackdrop, ::Pinch) = handled

"Exact Skia-drawn color swatch circle so the inner dot and outer selection ring share the exact same center."
@def mutable struct SwatchDot <: SemanticUI
  fill::RGBA{Float64} = RGBA(0.0, 0.0, 0.0, 1.0)
  ring::RGBA{Float64} = RGBA(0.0, 0.0, 0.0, 0.0)
  ring_width::Float64 = 0.0
  hairline::RGBA{Float64} = RGBA(0.0, 0.0, 0.0, 0.16)
  size::px = 22px
end

describe(d::SwatchDot) = Box(fixed(d.size), height(d.size))

function draw(ctx, _size, ui::ConcreteRect, d::SwatchDot)
  left, top, w, h = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  (w <= 0.0 || h <= 0.0) && return nothing
  cx = Float32(left + w * 0.5)
  cy = Float32(top + h * 0.5)
  r_outer = Float32(min(w, h) * 0.5 - 1.5)
  r_inner = Float32(max(2.0, r_outer - 3.2))

  if d.ring_width > 0.0 && d.ring.alpha > 0.0
    p = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(p, true)
      Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
      Skia.sk_paint_set_stroke_width(p, Float32(d.ring_width))
      Skia.sk_paint_set_color(p, _color_to_argb(d.ring))
      Skia.sk_canvas_draw_circle(ctx, cx, cy, r_outer, p)
    finally
      Skia.sk_paint_delete(p)
    end
  end

  pf = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(pf, true)
    Skia.sk_paint_set_style(pf, Skia.SK_PAINT_STYLE_FILL)
    Skia.sk_paint_set_color(pf, _color_to_argb(d.fill))
    Skia.sk_canvas_draw_circle(ctx, cx, cy, r_inner, pf)
  finally
    Skia.sk_paint_delete(pf)
  end

  if d.hairline.alpha > 0.0
    ph = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(ph, true)
      Skia.sk_paint_set_style(ph, Skia.SK_PAINT_STYLE_STROKE)
      Skia.sk_paint_set_stroke_width(ph, 0.9f0)
      Skia.sk_paint_set_color(ph, _color_to_argb(d.hairline))
      Skia.sk_canvas_draw_circle(ctx, cx, cy, r_inner, ph)
    finally
      Skia.sk_paint_delete(ph)
    end
  end
  nothing
end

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

describe(s::SliderBar) = Box(width(grow=grow), height(26px))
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
  pal = _palette(s)
  hov = ishovered(s) || s.dragging

  # Track (inset by 6px so the 5px radius knob stays cleanly inside bounds)
  ty = y + h - 7.5f0
  track_h = 3.5f0
  pad_x = 6.0f0
  track_w = max(4.0f0, w - 2.0f0 * pad_x)
  p = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(p, true)
    Skia.sk_paint_set_color(p, _color_to_argb(tint(pal.line, 0.95)))
    tr = Ref(Skia.sk_rect_t(x + pad_x, ty, x + pad_x + track_w, ty + track_h))
    GC.@preserve tr Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(tr), 1.75f0, 1.75f0, p)

    frac = clamp((s.val - s.lo) / max(1e-6, s.hi - s.lo), 0.0, 1.0)
    def_frac = clamp((s.default_val - s.lo) / max(1e-6, s.hi - s.lo), 0.0, 1.0)
    x0 = x + pad_x + Float32(min(frac, def_frac)) * track_w
    x1 = x + pad_x + Float32(max(frac, def_frac)) * track_w
    Skia.sk_paint_set_color(p, _color_to_argb(pal.accent))
    fr = Ref(Skia.sk_rect_t(x0, ty, max(x0 + 2.0f0, x1), ty + track_h))
    GC.@preserve fr Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(fr), 1.75f0, 1.75f0, p)

    kx = x + pad_x + Float32(frac) * track_w
    ky = ty + track_h * 0.5f0
    kr = hov ? 5.5f0 : 5.0f0
    # Subtle knob shadow
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)
    Skia.sk_paint_set_color(p, pal.dark ? 0x55000000 : 0x26000000)
    Skia.sk_canvas_draw_circle(canvas, kx, ky + 1.0f0, kr + 0.5f0, p)
    # Knob body & crisp border
    Skia.sk_paint_set_color(p, _color_to_argb(pal.dark ? colorant"rgb(245,245,248)" : colorant"rgb(255,255,255)"))
    Skia.sk_canvas_draw_circle(canvas, kx, ky, kr, p)
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(p, hov ? 1.5f0 : 1.15f0)
    Skia.sk_paint_set_color(p, _color_to_argb(hov ? pal.accent : tint(pal.ink, 0.25)))
    Skia.sk_canvas_draw_circle(canvas, kx, ky, kr, p)

    # Label & formatted value above track
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)
    sf = skia_font(SANS, px(11.0), "")
    Skia.sk_paint_set_color(p, _color_to_argb(pal.ink))
    MiniFBSkia.text(canvas, (x + 1.0f0, y + 11.0f0), sf, p, s.label)
    vstr = s.fmt === nothing ? @sprintf("%.2f", s.val) : String(s.fmt(s.val))
    vw = MiniFBSkia.measure_width(sf, vstr)
    changed = abs(s.val - s.default_val) > 1e-3
    Skia.sk_paint_set_color(p, _color_to_argb(changed ? pal.accent : pal.dim))
    MiniFBSkia.text(canvas, (x + w - 1.0f0 - vw, y + 11.0f0), sf, p, vstr)
  finally
    Skia.sk_paint_delete(p)
  end
  nothing
end

"Live RGB + Luminance histogram widget drawn in Skia."
@def mutable struct HistogramView <: SemanticUI
  hist::Any = nothing
end
describe(::HistogramView) = Box(width(grow=grow), height(56px))

function draw(canvas, _size, box::ConcreteRect, h::HistogramView)
  x = Float32(num(box.left))
  y = Float32(num(box.top))
  w = Float32(num(box.width))
  ht = Float32(num(box.height))
  pal = _palette(h)
  p = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(p, true)
    Skia.sk_paint_set_color(p, _color_to_argb(pal.well))
    br = Ref(Skia.sk_rect_t(x, y, x + w, y + ht))
    GC.@preserve br Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(br), 6.0f0, 6.0f0, p)

    # Subtle quartile reference lines
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(p, 0.75f0)
    Skia.sk_paint_set_color(p, _color_to_argb(tint(pal.line, 0.45)))
    for q in (0.25f0, 0.5f0, 0.75f0)
      gx = x + w * q
      Skia.sk_canvas_draw_line(canvas, gx, y + 2.0f0, gx, y + ht - 2.0f0, p)
    end
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)

    hs = h.hist
    if hs !== nothing
      peak = max(1, maximum(hs.luma), maximum(hs.r), maximum(hs.g), maximum(hs.b))
      scale_peak = max(1.0, min(Float64(peak), max(1.0, hs.pixels / 12.0)))
      luma_col = _color_to_argb(tint(pal.ink, pal.dark ? 0.52 : 0.45))

      for (bins, col) in ((hs.r, 0x66ef4444), (hs.g, 0x6622c55e), (hs.b, 0x663b82f6), (hs.luma, luma_col))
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
    end

    # Crisp hairline well border
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(p, 1.0f0)
    Skia.sk_paint_set_color(p, _color_to_argb(tint(pal.line, 0.75)))
    br2 = Ref(Skia.sk_rect_t(x + 0.5f0, y + 0.5f0, x + w - 0.5f0, y + ht - 0.5f0))
    GC.@preserve br2 Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(br2), 6.0f0, 6.0f0, p)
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
  preview_gpu::Bool = false
  before_key::Any = nothing
  before_img::Ptr{Skia.sk_image_t} = Ptr{Skia.sk_image_t}(C_NULL)
  before_gpu::Bool = false
  rgba_key::Any = nothing
  rgba_buf::Vector{UInt8} = UInt8[]
  rgba_size::Tuple{Int,Int} = (0, 0)
  hist_key::Any = nothing
  hist_cache::Any = nothing

  # Retained child nodes
  parts::Dict{Any,Any} = Dict{Any,Any}()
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
"What goes at the right end of the toolbar, after Save, or `nothing`. In Ladder it's the ladder of the top bar, which goes to the file's other levels."
levels_button(v) = nothing

# --- lifecycle: load, reload, save, close --------------------------------------------

base_dir(v::ImageView)::String = isempty(v.path) ? "" : dirname(abspath(v.path))

const _RETIRED_GPU_LOCK = Threads.SpinLock()
const _RETIRED_GPU_IMAGES = Ptr{Skia.sk_image_t}[]

function __init__()
  lock(_RETIRED_GPU_LOCK) do
    empty!(_RETIRED_GPU_IMAGES)
  end
  nothing
end

function _retire_gpu_image!(img::Ptr{Skia.sk_image_t})
  img == C_NULL && return nothing
  lock(_RETIRED_GPU_LOCK) do
    push!(_RETIRED_GPU_IMAGES, img)
  end
  nothing
end

function _drain_retired_gpu_images!()
  Threads.threadid() == 1 || return 0
  batch = lock(_RETIRED_GPU_LOCK) do
    isempty(_RETIRED_GPU_IMAGES) && return nothing
    imgs = copy(_RETIRED_GPU_IMAGES)
    empty!(_RETIRED_GPU_IMAGES)
    imgs
  end
  batch === nothing && return 0
  for img in batch
    img != C_NULL && Skia.sk_image_unref(img)
  end
  length(batch)
end

"GC finalizer for `ImageView`: never unref Metal window-context SkImages off the main thread."
function _finalize_cached_images!(v::ImageView)
  if v.preview_img != C_NULL
    img = v.preview_img
    is_gpu = v.preview_gpu
    v.preview_img = Ptr{Skia.sk_image_t}(C_NULL)
    v.preview_gpu = false
    is_gpu ? _retire_gpu_image!(img) : Skia.sk_image_unref(img)
  end
  if v.before_img != C_NULL
    img = v.before_img
    is_gpu = v.before_gpu
    v.before_img = Ptr{Skia.sk_image_t}(C_NULL)
    v.before_gpu = false
    is_gpu ? _retire_gpu_image!(img) : Skia.sk_image_unref(img)
  end
  v.preview_key = nothing
  v.before_key = nothing
  v.rgba_key = nothing
  empty!(v.rgba_buf)
  v.rgba_size = (0, 0)
  v.hist_key = nothing
  nothing
end

function _free_cached_images!(v::ImageView)
  if v.preview_img != C_NULL
    img = v.preview_img
    is_gpu = v.preview_gpu
    v.preview_img = Ptr{Skia.sk_image_t}(C_NULL)
    v.preview_gpu = false
    (is_gpu && Threads.threadid() != 1) ? _retire_gpu_image!(img) : Skia.sk_image_unref(img)
  end
  if v.before_img != C_NULL
    img = v.before_img
    is_gpu = v.before_gpu
    v.before_img = Ptr{Skia.sk_image_t}(C_NULL)
    v.before_gpu = false
    (is_gpu && Threads.threadid() != 1) ? _retire_gpu_image!(img) : Skia.sk_image_unref(img)
  end
  v.preview_key = nothing
  v.before_key = nothing
  v.rgba_key = nothing
  empty!(v.rgba_buf)
  v.rgba_size = (0, 0)
  v.hist_key = nothing
  _drain_retired_gpu_images!()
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
    haskey(v.parts, :layers_open) || (v.parts[:layers_open] = true)
    v.disk_mtime = isfile(p) ? Float64(mtime(p)) : 0.0
    if !isempty(v.doc.warnings)
      toast!(v, "$(length(v.doc.warnings)) syntax warning(s) in .art")
    end
  else
    # Decode directly into `v.img_cache` so `_ensure_preview!` reuses it instead of decoding twice
    img = ImageIO.load_image!(v.img_cache, p)
    if img == C_NULL
      v.problem = "Cannot read image file: $(basename(p))"
      return nothing
    end
    w = Int(Skia.sk_image_get_width(img))
    h = Int(Skia.sk_image_get_height(img))
    v.doc = Cmds.open_raster_document(p, w, h)
    v.inspector_open = false
    haskey(v.parts, :layers_open) || (v.parts[:layers_open] = false)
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
    write_beside(v.path, Vector{UInt8}(codeunits(text)))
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
  # The file stays as it was, and the picture goes in another one
  more = holds_more(v.path)
  why = fmt in ("heic", "heif") && !Sys.isapple() ? "Ladder writes $(uppercase(fmt)) files only on a Mac. Export the picture as another kind." :
        isempty(more) ? "" : "$(basename(v.path)) has $more, and Ladder would keep only the picture that shows. Export it as a file of its own."
  if !isempty(why)
    v.export_format = fmt in ("heic", "heif") ? "jpg" : fmt in ImageIO.EXPORT_FORMATS ? String(fmt) : "png"
    v.export_path = _default_export_path(v, v.export_format)
    v.export_open = true
    toast!(v, why)
    return false
  end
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
  write_beside(proj_file, Vector{UInt8}(codeunits(Docs.format_art(new_art))))

  # Switch this view onto the new project.art
  _free_cached_images!(v)
  ImageIO.clear!(v.img_cache)
  v.path = proj_file
  v.doc = Cmds.Document(new_art; path=proj_file, mode=:art)
  v.disk_mtime = Float64(mtime(proj_file))
  v.inspector_open = true
  v.parts[:layers_open] = true
  toast!(v, "Saved as .art project: $(basename(target_dir))")
  v.on_promote === nothing || v.on_promote(target_dir)
  target_dir
end

# --- render & histogram caching ------------------------------------------------------

const _FINALIZED_IMAGE_VIEWS = WeakKeyDict{ImageView,Bool}()

function _ensure_finalizer!(v::ImageView)
  haskey(_FINALIZED_IMAGE_VIEWS, v) && return nothing
  _FINALIZED_IMAGE_VIEWS[v] = true
  finalizer(_finalize_cached_images!, v)
  nothing
end

function _is_metal_window_canvas(canvas::Ptr{Skia.sk_canvas_t})::Bool
  gctx = MiniFBSkia.current_gpu_ctx[]
  (gctx != C_NULL && MiniFBSkia.is_metal_context(gctx)) || return false
  gctx == MiniFBSkia.metal_window_context() || return false
  surf = Skia.sk_canvas_get_surface(canvas)
  surf != C_NULL && any(g -> g.backend === :metal && g.context == gctx && (g.surface == surf || g.retained == surf),
                        values(MiniFBSkia.gpus))
end

_preview_is_gpu(v::ImageView)::Bool = v.preview_gpu

function _ensure_preview!(v::ImageView; before::Bool=false, gpu::Union{Nothing,Bool}=nothing)::Ptr{Skia.sk_image_t}
  _drain_retired_gpu_images!()
  doc = ensure_loaded!(v)
  doc === nothing && return Ptr{Skia.sk_image_t}(C_NULL)
  _ensure_finalizer!(v)
  apply_crop = v.tool !== :crop
  if before
    gpu_mode = if gpu !== nothing
      gpu
    elseif v.before_key !== nothing && v.before_img != C_NULL &&
           v.before_key[1] == doc.version && v.before_key[2] == apply_crop && v.before_key[3] == v.path
      v.before_key[4]
    else
      false
    end
    key = (doc.version, apply_crop, v.path, gpu_mode)
    if v.before_key == key && v.before_img != C_NULL
      return v.before_img
    end
    old = v.before_img
    old_gpu = v.before_gpu
    v.before_img = Ptr{Skia.sk_image_t}(C_NULL)
    v.before_gpu = false
    v.before_key = nothing
    if old != C_NULL
      (old_gpu && Threads.threadid() != 1) ? _retire_gpu_image!(old) : Skia.sk_image_unref(old)
    end
    img, is_gpu = Render.render_art_to_skimage_with_flag(doc.art; base_dir=base_dir(v), image_cache=v.img_cache,
                                                         apply_crop=apply_crop, skip_edits=true, keep_gpu=gpu_mode)
    v.before_img = img
    v.before_gpu = is_gpu
    v.before_key = key
    return v.before_img
  else
    gpu_mode = if gpu !== nothing
      gpu
    elseif v.preview_key !== nothing && v.preview_img != C_NULL &&
           v.preview_key[1] == doc.version && v.preview_key[2] == apply_crop && v.preview_key[3] == v.path
      v.preview_key[4]
    else
      false
    end
    key = (doc.version, apply_crop, v.path, gpu_mode)
    if v.preview_key == key && v.preview_img != C_NULL
      return v.preview_img
    end
    old = v.preview_img
    old_gpu = v.preview_gpu
    v.preview_img = Ptr{Skia.sk_image_t}(C_NULL)
    v.preview_gpu = false
    v.preview_key = nothing
    if old != C_NULL
      (old_gpu && Threads.threadid() != 1) ? _retire_gpu_image!(old) : Skia.sk_image_unref(old)
    end
    img, is_gpu = Render.render_art_to_skimage_with_flag(doc.art; base_dir=base_dir(v), image_cache=v.img_cache,
                                                         apply_crop=apply_crop, skip_edits=false, keep_gpu=gpu_mode)
    v.preview_img = img
    v.preview_gpu = is_gpu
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
  buf, w, h = Render.read_skimage_rgba(img; use_window_ctx=_preview_is_gpu(v))
  v.rgba_buf = buf
  v.rgba_size = (w, h)
  v.rgba_key = key
  (buf, w, h)
end

function _ensure_histogram!(v::ImageView)
  doc = ensure_loaded!(v)
  doc === nothing && return nothing
  # Avoid recomputing the 256px histogram on every 60fps move/resize drag frame
  if v.drag_mode in (:move_layer, :resize_layer) && v.hist_cache !== nothing
    return v.hist_cache
  end
  key = (doc.version, v.path)
  if v.hist_key == key && v.hist_cache !== nothing
    return v.hist_cache
  end
  # Downscale the already-rendered preview when available (cropped view) instead of re-compositing all layers at full res
  rgba = if v.tool !== :crop
    img = _ensure_preview!(v; before=false)
    img == C_NULL ? UInt8[] : Render.downscale_rgba(img, 256; use_window_ctx=_preview_is_gpu(v))[1]
  else
    Render.render_art_rgba(doc.art; base_dir=base_dir(v), image_cache=v.img_cache, max_side=256)[1]
  end
  v.hist_cache = Filters.compute_histogram(rgba)
  v.hist_key = key
  v.hist_cache
end

# --- floating panel geometry & animations (matching SolidCraft `cad/view.jl` & PDF `pdf/view.jl`) -

const PANEL_ANIM_TIME = 0.24
const _PANEL_ANIMS = WeakKeyDict{ImageView,Dict{Symbol,Tuple{Bool,Float64,Float64}}}()
const _LAYERS_COLLAPSED_W = WeakKeyDict{ImageView,Float64}()

@inline function _ease_in_out_cubic(from::Float64, to::Float64, started::Float64, take::Float64)::Float64
  started <= 0.0 && return to
  u = (time() - started) / take
  u >= 1.0 && return to
  u <= 0.0 && return from
  e = u < 0.5 ? 4.0 * u^3 : 1.0 - (2.0 - 2.0 * u)^3 * 0.5
  from + (to - from) * e
end

function _panel_open_frac(v::ImageView, key::Symbol, target::Bool;
                          take::Float64=PANEL_ANIM_TIME, advance::Bool=true)::Float64
  st = get!(_PANEL_ANIMS, v) do
    Dict{Symbol,Tuple{Bool,Float64,Float64}}()
  end
  now_t = time()
  entry = get(st, key, nothing)
  if entry === nothing
    val = target ? 1.0 : 0.0
    st[key] = (target, val, 0.0)
    return val
  end
  last_target, from_val, started = entry
  if target != last_target
    cur = _ease_in_out_cubic(from_val, last_target ? 1.0 : 0.0, started, take)
    if advance
      st[key] = (target, cur, now_t)
      redraw_in!(v, 0)
      return cur
    else
      return cur
    end
  end
  to_val = target ? 1.0 : 0.0
  if started > 0.0
    elapsed = now_t - started
    if elapsed < take
      advance && redraw_in!(v, 0)
      return _ease_in_out_cubic(from_val, to_val, started, take)
    elseif advance
      st[key] = (target, to_val, 0.0)
    end
  end
  to_val
end

function _layers_open(v::ImageView)::Bool
  get!(v.parts, :layers_open) do
    v.doc !== nothing && v.doc.mode === :art
  end::Bool
end

function _set_layers_open!(v::ImageView, open::Bool)
  v.parts[:layers_open] = open
  redraw_in!(v, 0)
  open
end

_panel_gap(v::ImageView) = button_line(v) === nothing && edge_rounds(v) === nothing ? 8px : 5px
_corner_round(v::ImageView, i::Int) = (r = edge_rounds(v); r === nothing ? 9px : max(r[i] - _panel_gap(v), 0px))
_panel_round(v::ImageView) = edge_rounds(v) === nothing ? 9px : maximum(i -> _corner_round(v, i), 1:4)
_tab_room(v::ImageView) = _panel_gap(v) == 5px ? 3px : 8px
_tab_round(v::ImageView) = _panel_gap(v) == 5px ? max(_corner_round(v, 1) - _tab_room(v), 2px) : 6px
_ribbon_inset(v::ImageView) = _panel_gap(v) + 1px + _tab_room(v)

function _topbar_over(v::ImageView)
  bl = button_line(v)
  side = _tab_room(v)
  bl === nothing ? (side == 3px ? 3px : 5px) : max(bl - _panel_gap(v) - 1px - 13px, 3px)
end

_panel_look(v::ImageView, pal, r=_panel_round(v)) = (
  background(pal.panel),
  r isa Tuple ? radius(r...) : radius(r),
  border(1px, :solid, pal.line),
  shadow(0, 3, 14, RGBA(0, 0, 0, pal.dark ? 0.35 : 0.12)),
)

_has_tool_options(v::ImageView)::Bool = v.tool in (:crop, :shape, :pen, :text, :badge, :redact)

"Unobstructed viewport insets `(top, bottom, left, right)` in CSS px around floating panels."
function _viewport_insets(v::ImageView)::NTuple{4,Float64}
  v.preview_only && return (0.0, 0.0, 0.0, 0.0)
  gap = Float64(num(_panel_gap(v)))
  over = Float64(num(_topbar_over(v)))
  topbar_h = 26.0 + 2.0 * over + 2.0
  # Keep top inset constant across tool changes so opening Crop/Shape/Pen toolbars never shifts the artwork
  top_in = gap + topbar_h + gap
  bot_in = gap + Float64(num(BOTTOM_PILL_H)) + gap
  lp = _panel_open_frac(v, :layers, _layers_open(v); advance=false)
  rail_w = Float64(num(RAIL_W))
  layers_w = Float64(num(LAYERS_W))
  left_w = rail_w + (layers_w - rail_w) * lp
  left_in = gap + left_w + gap
  ip = _panel_open_frac(v, :inspector, v.inspector_open; advance=false)
  right_in = gap + ip * (Float64(num(INSPECTOR_W)) + gap)
  (top_in, bot_in, left_in, right_in)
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
  top_in, bot_in, left_in, right_in = _viewport_insets(v)
  pad = v.preview_only ? 8.0 : CANVAS_PAD
  avail_w = max(40.0, bw - left_in - right_in - 2 * pad)
  avail_h = max(40.0, bh - top_in - bot_in - 2 * pad)
  fit_z = min(avail_w / max(1.0, sw), avail_h / max(1.0, sh))
  (v.fits || v.zoom <= 0.0) ? clamp(fit_z, MIN_ZOOM, MAX_ZOOM) : clamp(v.zoom, MIN_ZOOM, MAX_ZOOM)
end

"Screen rectangle `(x, y, w, h)` of the rendered image inside the window."
function _image_screen_rect(v::ImageView)::NTuple{4,Float64}
  sx, sy, bw, bh = v.stage_box
  top_in, bot_in, left_in, right_in = _viewport_insets(v)
  inner_w = max(40.0, bw - left_in - right_in)
  inner_h = max(40.0, bh - top_in - bot_in)
  sw, sh = _subject_dims(v)
  z = _effective_zoom(v)
  dw = sw * z
  dh = sh * z
  ix = sx + left_in + (inner_w - dw) * 0.5 + (v.fits ? 0.0 : v.pan[1])
  iy = sy + top_in + (inner_h - dh) * 0.5 + (v.fits ? 0.0 : v.pan[2])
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
    top_in, bot_in, left_in, right_in = _viewport_insets(v)
    cx = sx + left_in + max(40.0, bw - left_in - right_in) * 0.5
    cy = sy + top_in + max(40.0, bh - top_in - bot_in) * 0.5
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

# --- multi-selection, hit-testing, and marquee geometry ------------------------------

"Valid selected layer IDs in document order (always synced with `v.selected_id`)."
function _selected_ids(v::ImageView)::Vector{String}
  doc = v.doc
  doc === nothing && return String[]
  raw = get(v.parts, :selected_ids, nothing)
  ids = Set{String}()
  if raw isa AbstractVector
    for s in raw
      id = String(s)
      !isempty(id) && Docs.layer_by_id(doc.art, id) !== nothing && push!(ids, id)
    end
  end
  if !isempty(v.selected_id) && Docs.layer_by_id(doc.art, v.selected_id) !== nothing
    push!(ids, v.selected_id)
  end
  out = String[l.id for l in doc.art.layers if l.id in ids]
  v.parts[:selected_ids] = out
  if !isempty(v.selected_id) && !(v.selected_id in ids)
    v.selected_id = isempty(out) ? "" : out[end]
  end
  out
end

_is_selected(v::ImageView, id::AbstractString)::Bool = !isempty(id) && (id == v.selected_id || id in _selected_ids(v))

function _set_selection!(v::ImageView, ids::AbstractVector{<:AbstractString}; primary::Union{Nothing,AbstractString}=nothing)
  doc = v.doc
  seen = Set{String}()
  clean = String[]
  for s in ids
    id = String(s)
    isempty(id) && continue
    id in seen && continue
    doc !== nothing && Docs.layer_by_id(doc.art, id) === nothing && continue
    push!(seen, id)
    push!(clean, id)
  end
  v.parts[:selected_ids] = clean
  v.selected_id = isempty(clean) ? "" : (primary !== nothing && String(primary) in seen ? String(primary) : clean[end])
  clean
end

function _clear_selection!(v::ImageView)
  v.parts[:selected_ids] = String[]
  v.selected_id = ""
  v
end

function _select_single!(v::ImageView, id::AbstractString)
  isempty(id) ? _clear_selection!(v) : _set_selection!(v, [String(id)]; primary=String(id))
end

function _toggle_selection!(v::ImageView, id::AbstractString)
  isempty(id) && return _selected_ids(v)
  sid = String(id)
  cur = copy(_selected_ids(v))
  if sid in cur
    filter!(!=(sid), cur)
    _set_selection!(v, cur)
  else
    push!(cur, sid)
    _set_selection!(v, cur; primary=sid)
  end
end

function _select_all!(v::ImageView)
  doc = v.doc
  doc === nothing && return String[]
  ids = String[l.id for l in doc.art.layers if l.on && !l.lock && l.kind !== :adjust && l.kind !== :fill]
  _set_selection!(v, ids)
end

"True when two axis-aligned boxes `(x0, y0, x1, y1)` overlap."
@inline function _boxes_overlap(a::NTuple{4,Float64}, b::NTuple{4,Float64})::Bool
  a[1] <= b[3] && a[3] >= b[1] && a[2] <= b[4] && a[4] >= b[2]
end

"True when segment `(a, b)` intersects axis-aligned rectangle `box = (l, t, r, bot)` (Liang-Barsky)."
function _seg_in_box(a::NTuple{2,Float64}, b::NTuple{2,Float64}, box::NTuple{4,Float64})::Bool
  l, t, r, bot = box
  dx, dy = b[1] - a[1], b[2] - a[2]
  t0, t1 = 0.0, 1.0
  for (p, q) in ((-dx, a[1] - l), (dx, r - a[1]), (-dy, a[2] - t), (dy, bot - a[2]))
    if p == 0.0
      q < 0.0 && return false
    else
      u = q / p
      if p < 0.0
        u > t1 && return false
        u > t0 && (t0 = u)
      else
        u < t0 && return false
        u < t1 && (t1 = u)
      end
    end
  end
  t0 <= t1
end

"Euclidean distance from point `(px, py)` to line segment `(ax, ay)-(bx, by)`."
function _point_seg_dist(px::Float64, py::Float64, ax::Float64, ay::Float64, bx::Float64, by::Float64)::Float64
  dx, dy = bx - ax, by - ay
  len2 = dx * dx + dy * dy
  len2 <= 1e-12 && return hypot(px - ax, py - ay)
  t = clamp(((px - ax) * dx + (py - ay) * dy) / len2, 0.0, 1.0)
  hypot(px - (ax + t * dx), py - (ay + t * dy))
end

"True when `l` is a large base photo/image underneath annotations (so left-drag inside it marquee-selects annotations instead of dragging the backdrop)."
function _is_backdrop_image(art::Docs.Art, l::Docs.Layer)::Bool
  l.kind === :image || return false
  _, _, w, h = Docs.layer_bounds(art, l)
  canvas_area = max(1.0, Float64(art.width) * Float64(art.height))
  (w * h) / canvas_area >= 0.45 || return false
  idx = Docs.layer_index(art, l.id)
  idx === nothing && return false
  any(i -> art.layers[i].on && art.layers[i].kind !== :adjust && art.layers[i].kind !== :fill, (idx + 1):length(art.layers))
end

"True when selectable layer `l` intersects marquee rectangle `box = (x0, y0, x1, y1)` in canvas coordinates."
function _layer_in_marquee(art::Docs.Art, l::Docs.Layer, box::NTuple{4,Float64})::Bool
  (!l.on || l.lock || l.kind === :adjust || l.kind === :fill) && return false
  x, y, w, h = Docs.layer_bounds(art, l)
  lbox = (x, y, x + w, y + h)
  _boxes_overlap(lbox, box) || return false
  if l.kind === :shape && l.shape_kind in ("line", "arrow")
    return _seg_in_box(l.p1, l.p2, box)
  elseif l.kind === :stroke
    pts = l.points
    isempty(pts) && return false
    length(pts) == 1 && return (box[1] <= pts[1][1] <= box[3] && box[2] <= pts[1][2] <= box[4])
    for i in 1:(length(pts) - 1)
      _seg_in_box(pts[i], pts[i + 1], box) && return true
    end
    return false
  elseif l.kind === :image
    # Marquee drawn strictly inside an enclosing image selects annotations over it, not the image itself
    bx0, by0, bx1, by1 = box
    (bx0 > x && by0 > y && bx1 < x + w && by1 < y + h) && return false
    return true
  end
  true
end

function _hit_test_layer(v::ImageView, cx::Float64, cy::Float64)::String
  doc = v.doc
  doc === nothing && return ""
  z = max(0.25, min(1.0, _effective_zoom(v)))
  for l in Iterators.reverse(doc.art.layers)
    (!l.on || l.kind === :adjust || l.kind === :fill) && continue
    if l.kind === :shape && l.shape_kind in ("line", "arrow")
      tol = max(10.0, l.stroke_width * 0.5 + 8.0) / z
      _point_seg_dist(cx, cy, l.p1[1], l.p1[2], l.p2[1], l.p2[2]) <= tol && return l.id
    elseif l.kind === :stroke
      pts = l.points
      isempty(pts) && continue
      tol = max(10.0, l.stroke_width * 0.5 + 6.0) / z
      if length(pts) == 1
        hypot(cx - pts[1][1], cy - pts[1][2]) <= tol && return l.id
      else
        for i in 1:(length(pts) - 1)
          _point_seg_dist(cx, cy, pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2]) <= tol && return l.id
        end
      end
    elseif l.kind === :badge
      r = max(12.0, l.badge_size) * 0.5 + 4.0 / z
      hypot(cx - l.pos[1], cy - l.pos[2]) <= r && return l.id
    else
      x, y, w, h = Docs.layer_bounds(doc.art, l)
      pad = l.kind === :shape ? (6.0 / z) : 0.0
      if cx >= x - pad && cx <= x + w + pad && cy >= y - pad && cy <= y + h + pad
        return l.id
      end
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
  toast!(v, isempty(boxes) ? Vision.nothing_found() : "Detected $(length(boxes)) text region(s) — click any box to redact")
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
  v.drag_mode === :marquee && return :crosshair
  v.drag_mode === :move_layer && return :hand
  v.tool === :select && return :arrow
  v.tool === :text && return :ibeam
  :crosshair
end

"Draw a translucent accent marquee selection rectangle matching SketchView / CanvasView."
function _draw_marquee!(canvas::Ptr{Skia.sk_canvas_t}, pal, x0::Float64, y0::Float64, x1::Float64, y1::Float64)
  l, r = minmax(x0, x1)
  t, b = minmax(y0, y1)
  (r - l > 1.0 || b - t > 1.0) || return nothing
  p = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(p, true)
    rr = Ref(Skia.sk_rect_t(Float32(l), Float32(t), Float32(max(r, l + 1.0)), Float32(max(b, t + 1.0))))
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)
    Skia.sk_paint_set_color(p, _color_to_argb(tint(pal.accent, 0.12)))
    GC.@preserve rr Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(rr), 2.0f0, 2.0f0, p)
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(p, 1.25f0)
    Skia.sk_paint_set_color(p, _color_to_argb(tint(pal.accent, 0.80)))
    GC.@preserve rr Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(rr), 2.0f0, 2.0f0, p)
  finally
    Skia.sk_paint_delete(p)
  end
  nothing
end

function _draw_crop_overlay!(canvas::Ptr{Skia.sk_canvas_t}, v::ImageView, accent_argb::UInt32)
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
      Skia.sk_paint_set_color(p, accent_argb)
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

  pal = _palette(s)
  accent_argb = _color_to_argb(pal.accent)
  Skia.sk_canvas_save(canvas)
  try
    clip_r = Ref(Skia.sk_rect_t(Float32(bx), Float32(by), Float32(bx + bw), Float32(by + bh)))
    GC.@preserve clip_r Skia.sk_canvas_clip_rect_with_operation(canvas, pointer_from_objref(clip_r), Skia.SK_CLIP_OP_INTERSECT, false)

    # Stage desk backdrop matching Ladder's Paper / Sepia / Night canvas tone
    bg_p = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_color(bg_p, _color_to_argb(pal.canvas))
      GC.@preserve clip_r Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(clip_r), bg_p)
    finally
      Skia.sk_paint_delete(bg_p)
    end

    doc = ensure_loaded!(v)
    if doc === nothing
      return nothing
    end

    ix, iy, dw, dh = _image_screen_rect(v)

    # Subtle elevation shadow behind artwork frame (matches PDF page shadow polish)
    sh_p = Skia.sk_paint_new()
    blur = Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, 6.0f0, true)
    try
      Skia.sk_paint_set_antialias(sh_p, true)
      Skia.sk_paint_set_color(sh_p, pal.dark ? 0x55000000 : 0x22000000)
      blur != C_NULL && Skia.sk_paint_set_maskfilter(sh_p, blur)
      sr = Ref(Skia.sk_rect_t(Float32(ix), Float32(iy + 2.0), Float32(ix + dw), Float32(iy + dh + 2.0)))
      GC.@preserve sr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(sr), sh_p)
    finally
      blur != C_NULL && Skia.sk_maskfilter_unref(blur)
      Skia.sk_paint_delete(sh_p)
    end

    Render.draw_checkerboard!(canvas, (ix, iy, dw, dh); cell=10.0)

    # Draw composite (and optional Before / Split compare)
    _drain_retired_gpu_images!()
    gpu_mode = _is_metal_window_canvas(canvas)
    main_img = _ensure_preview!(v; before=v.peek_before, gpu=gpu_mode)
    if main_img != C_NULL
      paint = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_antialias(paint, true)
        Render._draw_img_rect!(canvas, main_img, Render._skrect(ix, iy, dw, dh), paint)
      finally
        Skia.sk_paint_delete(paint)
      end
    end

    # Crisp 1px hairline border around the artwork frame
    bp = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(bp, true)
      Skia.sk_paint_set_style(bp, Skia.SK_PAINT_STYLE_STROKE)
      Skia.sk_paint_set_stroke_width(bp, 1.0f0)
      Skia.sk_paint_set_color(bp, pal.dark ? 0x28ffffff : 0x1c000000)
      br = Ref(Skia.sk_rect_t(Float32(ix - 0.5), Float32(iy - 0.5), Float32(ix + dw + 0.5), Float32(iy + dh + 0.5)))
      GC.@preserve br Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(br), bp)
    finally
      Skia.sk_paint_delete(bp)
    end

    if v.compare_split && !v.peek_before
      before_img = _ensure_preview!(v; before=true, gpu=gpu_mode)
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
      _draw_crop_overlay!(canvas, v, accent_argb)
    end

    # Selected layer bounding box(es) & 8 resize handles (for single selection)
    if v.tool === :select
      sel_ids = _selected_ids(v)
      if !isempty(sel_ids)
        show_handles = length(sel_ids) == 1 && v.drag_mode !== :move_layer && v.drag_mode !== :marquee
        p = Skia.sk_paint_new()
        try
          Skia.sk_paint_set_antialias(p, true)
          for sid in sel_ids
            sel = Docs.layer_by_id(doc.art, sid)
            (sel !== nothing && sel.on && sel.kind !== :adjust && sel.kind !== :fill) || continue
            lx, ly, lw, lh = Docs.layer_bounds(doc.art, sel)
            sx0, sy0 = _canvas_to_screen(v, lx, ly)
            sx1, sy1 = _canvas_to_screen(v, lx + lw, ly + lh)
            Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
            Skia.sk_paint_set_stroke_width(p, 1.5f0)
            Skia.sk_paint_set_color(p, accent_argb)
            rr = Ref(Skia.sk_rect_t(Float32(sx0), Float32(sy0), Float32(sx1), Float32(sy1)))
            GC.@preserve rr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(rr), p)
            if show_handles && !sel.lock
              for (_, hx, hy) in _handle_positions(lx, ly, lw, lh)
                hsx, hsy = _canvas_to_screen(v, hx, hy)
                Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)
                Skia.sk_paint_set_color(p, 0xffffffff)
                Skia.sk_canvas_draw_circle(canvas, Float32(hsx), Float32(hsy), Float32(HANDLE_R), p)
                Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
                Skia.sk_paint_set_stroke_width(p, 1.5f0)
                Skia.sk_paint_set_color(p, accent_argb)
                Skia.sk_canvas_draw_circle(canvas, Float32(hsx), Float32(hsy), Float32(HANDLE_R), p)
              end
            end
          end
        finally
          Skia.sk_paint_delete(p)
        end
      end
    end

    # Active marquee selection box (drawn on top of selection outlines)
    mq = get(v.parts, :marquee, nothing)
    if v.drag_mode === :marquee && mq !== nothing
      p0, p1, _ = mq
      mx0, my0 = _canvas_to_screen(v, p0[1], p0[2])
      mx1, my1 = _canvas_to_screen(v, p1[1], p1[2])
      _draw_marquee!(canvas, pal, mx0, my0, mx1, my1)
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

"Translate unlocked layers in `doc.art` live from pre-drag snapshot `orig` (no undo entry yet)."
function _apply_live_move!(doc::Cmds.Document, orig::Docs.Art, ids::Vector{String}, dx::Float64, dy::Float64)::Bool
  changed = false
  for id in ids
    ol = Docs.layer_by_id(orig, id)
    l = Docs.layer_by_id(doc.art, id)
    (ol === nothing || l === nothing || l.lock) && continue
    if l.kind === :shape && l.shape_kind in ("line", "arrow")
      l.p1 = (ol.p1[1] + dx, ol.p1[2] + dy)
      l.p2 = (ol.p2[1] + dx, ol.p2[2] + dy)
    elseif l.kind === :stroke
      l.points = [(p[1] + dx, p[2] + dy) for p in ol.points]
    elseif l.kind === :effect && ol.mask.kind in (:rect, :oval)
      rx, ry, rw, rh = ol.mask.rect
      l.mask = Docs.Mask(kind=ol.mask.kind, rect=(rx + dx, ry + dy, rw, rh),
                         radius=ol.mask.radius, invert=ol.mask.invert)
    elseif l.kind === :effect && ol.mask.kind === :path
      l.mask = Docs.Mask(kind=:path, points=[(p[1] + dx, p[2] + dy) for p in ol.mask.points],
                         invert=ol.mask.invert)
    else
      l.pos = (ol.pos[1] + dx, ol.pos[2] + dy)
    end
    changed = true
  end
  changed && (doc.version += 1)
  changed
end

"Resize a single unlocked layer in `doc.art` live from pre-drag snapshot `orig` (no undo entry yet)."
function _apply_live_resize!(doc::Cmds.Document, orig::Docs.Art, id::String,
                             orig_bounds::NTuple{4,Float64}, h::Symbol, dx::Float64, dy::Float64)::Bool
  ol = Docs.layer_by_id(orig, id)
  l = Docs.layer_by_id(doc.art, id)
  (ol === nothing || l === nothing || l.lock) && return false
  ox, oy, ow, oh = orig_bounds
  x0, y0, x1, y1 = ox, oy, ox + ow, oy + oh
  h in (:nw, :w, :sw) && (x0 = min(ox + dx, x1 - 8.0))
  h in (:ne, :e, :se) && (x1 = max(ox + ow + dx, x0 + 8.0))
  h in (:nw, :n, :ne) && (y0 = min(oy + dy, y1 - 8.0))
  h in (:sw, :s, :se) && (y1 = max(oy + oh + dy, y0 + 8.0))
  nw, nh = x1 - x0, y1 - y0
  if l.kind === :effect && ol.mask.kind in (:rect, :oval)
    l.mask = Docs.Mask(kind=ol.mask.kind, rect=(x0, y0, nw, nh),
                       radius=ol.mask.radius, invert=ol.mask.invert)
  elseif l.kind === :badge
    l.badge_size = clamp(max(nw, nh), 12.0, 240.0)
    l.pos = ((x0 + x1) * 0.5, (y0 + y1) * 0.5)
  elseif l.kind in (:image, :shape, :text) && !(l.kind === :shape && l.shape_kind in ("line", "arrow"))
    l.pos = (x0, y0)
    l.size = (nw, nh)
  else
    return false
  end
  doc.version += 1
  true
end

function _clear_live_drag!(v::ImageView)
  v.parts[:drag_before_art] = nothing
  v.parts[:drag_move_ids] = nothing
  v.parts[:drag_moved] = false
  nothing
end

function _cancel_live_drag!(v::ImageView)
  before = get(v.parts, :drag_before_art, nothing)
  if before isa Docs.Art && v.doc !== nothing
    v.doc.art = before
    v.doc.version += 1
  end
  _clear_live_drag!(v)
  v.drag_mode = :none
  nothing
end

function onkey(s::CanvasStage, e::KeyPress{Keys.mouse_middle})
  v = s.owner
  focus(v)
  doc = ensure_loaded!(v)
  doc === nothing && return handled
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])
  v.parts[:marquee] = nothing
  v.parts[:marquee_click_hit] = ""
  v.parts[:pan_btn] = :middle
  v.drag_mode = :pan
  v.drag_start = (mx, my)
  v.drag_orig_pan = v.fits ? (0.0, 0.0) : v.pan
  handled
end

function onkey(s::CanvasStage, ::KeyRelease{Keys.mouse_middle})
  v = s.owner
  if v.drag_mode === :pan && get(v.parts, :pan_btn, :left) === :middle
    v.drag_mode = :none
    v.parts[:pan_btn] = :none
    return handled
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
  v.parts[:marquee] = nothing
  v.parts[:marquee_click_hit] = ""

  # Split-wipe divider drag
  if v.compare_split
    ix, _, dw, _ = _image_screen_rect(v)
    split_x = ix + dw * clamp(v.split_pos, 0.05, 0.95)
    if abs(mx - split_x) <= 12.0
      v.drag_mode = :split_bar
      return handled
    end
  end

  # Space + left-drag remains a trackpad-friendly pan fallback alongside middle-mouse pan
  if Keys.space in e.window.keys
    v.parts[:pan_btn] = :left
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
    sh = Keys.shft in e.window.keys
    cur_ids = _selected_ids(v)
    # First check resize handles when exactly 1 unlocked layer is selected
    if !sh && length(cur_ids) == 1
      sel = Docs.layer_by_id(doc.art, cur_ids[1])
      if sel !== nothing && !sel.lock
        b = Docs.layer_bounds(doc.art, sel)
        h = _hit_test_handles(v, b, mx, my)
        if h !== :none
          v.drag_mode = :resize_layer
          v.drag_handle = h
          v.drag_orig_bounds = b
          v.parts[:drag_before_art] = Docs.clone_art(doc.art)
          v.parts[:drag_move_ids] = [cur_ids[1]]
          v.parts[:drag_moved] = false
          return handled
        end
      end
    end

    hit = _hit_test_layer(v, cx, cy)
    v.editing_text_id = ""
    hit_layer = isempty(hit) ? nothing : Docs.layer_by_id(doc.art, hit)
    is_backdrop = hit_layer !== nothing && _is_backdrop_image(doc.art, hit_layer)

    if sh
      if !isempty(hit) && !is_backdrop
        _toggle_selection!(v, hit)
        v.drag_mode = :none
      else
        # Shift+left-drag on empty space or enclosing backdrop starts additive marquee
        # (and toggles the backdrop layer if released without dragging)
        v.parts[:marquee] = ((cx, cy), (cx, cy), copy(cur_ids))
        v.parts[:marquee_click_hit] = hit
        v.parts[:marquee_shift] = true
        v.drag_mode = :marquee
      end
    elseif isempty(hit) || (is_backdrop && !_is_selected(v, hit))
      # Left-drag on empty space or unselected base image starts marquee selection
      # (a click without dragging on the base image selects it on release)
      _clear_selection!(v)
      v.parts[:marquee] = ((cx, cy), (cx, cy), String[])
      v.parts[:marquee_click_hit] = hit
      v.parts[:marquee_shift] = false
      v.drag_mode = :marquee
    else
      if !_is_selected(v, hit)
        _select_single!(v, hit)
      else
        v.selected_id = hit
      end
      move_ids = _selected_ids(v)
      movable = String[id for id in move_ids if (l = Docs.layer_by_id(doc.art, id); l !== nothing && !l.lock)]
      if !isempty(movable)
        v.drag_mode = :move_layer
        v.drag_orig_bounds = Docs.layer_bounds(doc.art, hit_layer)
        v.parts[:drag_before_art] = Docs.clone_art(doc.art)
        v.parts[:drag_move_ids] = movable
        v.parts[:drag_moved] = false
      end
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
        _select_single!(v, id)
        toast!(v, "Redacted text region")
        return handled
      end
    end
    v.drag_mode = :draw_redact
    return handled
  elseif v.tool === :badge
    n = Cmds.next_badge_number(doc.art)
    id = Cmds.add_badge!(doc, n, cx, cy; bg=v.active_color, color="#ffffff", size=30.0)
    _select_single!(v, id)
    return handled
  elseif v.tool === :text
    id = Cmds.add_text!(doc, "Label", cx, cy; color="#ffffff", bg=v.active_color, size=26.0)
    _select_single!(v, id)
    v.editing_text_id = id
    return handled
  elseif v.tool === :eyedropper
    img = _ensure_preview!(v; before=false)
    if img != C_NULL
      rw = Int(Skia.sk_image_get_width(img))
      rh = Int(Skia.sk_image_get_height(img))
      if rw > 0 && rh > 0
        sx_px = clamp(round(Int, cx - (doc.art.crop === nothing ? 0.0 : doc.art.crop[1])), 0, rw - 1)
        sy_px = clamp(round(Int, cy - (doc.art.crop === nothing ? 0.0 : doc.art.crop[2])), 0, rh - 1)
        px4 = Render.read_skimage_pixel(img, sx_px, sy_px; use_window_ctx=_preview_is_gpu(v))
        if px4 !== nothing
          r, g, b, _ = px4
          hex = Filters.rgba_to_hex(px4)
          v.active_color = hex
          toast!(v, "Picked $(hex)  (R:$(Int(r)) G:$(Int(g)) B:$(Int(b)))")
        end
      end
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
      img = _ensure_preview!(v; before=false)
      if img != C_NULL
        px4 = Render.read_skimage_pixel(img, v.hover_xy[1], v.hover_xy[2]; use_window_ctx=_preview_is_gpu(v))
        if px4 !== nothing
          v.hover_hex = Filters.rgba_to_hex(px4)
        end
      end
    end
  else
    v.hover_xy = nothing
  end

  v.drag_mode === :none && return nothing
  pan_btn = get(v.parts, :pan_btn, :left)
  req_key = (v.drag_mode === :pan && pan_btn === :middle) ? Keys.mouse_middle : Keys.mouse_left
  if !(req_key in e.window.keys)
    if v.drag_mode in (:move_layer, :resize_layer)
      _cancel_live_drag!(v)
    else
      v.drag_mode = :none
      v.parts[:marquee] = nothing
      v.parts[:marquee_click_hit] = ""
    end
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
  elseif v.drag_mode === :marquee
    mq = get(v.parts, :marquee, nothing)
    if mq !== nothing
      p0, _, base = mq
      p1 = (cx, cy)
      v.parts[:marquee] = (p0, p1, base)
      if hypot(mx - v.drag_start[1], my - v.drag_start[2]) > 3.0
        box = (min(p0[1], p1[1]), min(p0[2], p1[2]), max(p0[1], p1[1]), max(p0[2], p1[2]))
        hits = String[base...]
        for l in doc.art.layers
          _layer_in_marquee(doc.art, l, box) && !(l.id in hits) && push!(hits, l.id)
        end
        _set_selection!(v, hits)
      end
    end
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
  elseif v.drag_mode === :move_layer
    v.draft_end = (cx, cy)
    before_art = get(v.parts, :drag_before_art, nothing)
    movable = get(v.parts, :drag_move_ids, nothing)
    if before_art isa Docs.Art && movable isa Vector{String} && !isempty(movable)
      dx = cx - v.drag_canvas_start[1]
      dy = cy - v.drag_canvas_start[2]
      if _apply_live_move!(doc, before_art, movable, dx, dy)
        v.parts[:drag_moved] = hypot(dx, dy) > 0.5
      end
    end
    return handled
  elseif v.drag_mode === :resize_layer && !isempty(v.selected_id)
    v.draft_end = (cx, cy)
    before_art = get(v.parts, :drag_before_art, nothing)
    if before_art isa Docs.Art
      dx = cx - v.drag_canvas_start[1]
      dy = cy - v.drag_canvas_start[2]
      if _apply_live_resize!(doc, before_art, v.selected_id, v.drag_orig_bounds, v.drag_handle, dx, dy)
        v.parts[:drag_moved] = hypot(dx, dy) > 0.5
      end
    end
    return handled
  end
  handled
end

function onkey(s::CanvasStage, e::KeyRelease{Keys.mouse_left})
  v = s.owner
  mode = v.drag_mode
  # Ignore left release if currently panning with middle mouse button
  if mode === :pan && get(v.parts, :pan_btn, :left) === :middle
    return nothing
  end
  v.drag_mode = :none
  click_hit = String(get(v.parts, :marquee_click_hit, ""))
  was_shift = Bool(get(v.parts, :marquee_shift, false))
  before_art = get(v.parts, :drag_before_art, nothing)
  movable = get(v.parts, :drag_move_ids, nothing)
  v.parts[:marquee] = nothing
  v.parts[:marquee_click_hit] = ""
  v.parts[:marquee_shift] = false
  _clear_live_drag!(v)
  doc = v.doc
  doc === nothing && return handled
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])
  cx, cy = _screen_to_canvas(v, mx, my)

  if mode === :marquee
    if hypot(mx - v.drag_start[1], my - v.drag_start[2]) <= 3.0 && !isempty(click_hit)
      was_shift ? _toggle_selection!(v, click_hit) : _select_single!(v, click_hit)
    end
  elseif mode === :move_layer
    dx = cx - v.drag_canvas_start[1]
    dy = cy - v.drag_canvas_start[2]
    ids = movable isa Vector{String} ? movable : String[id for id in _selected_ids(v) if (l = Docs.layer_by_id(doc.art, id); l !== nothing && !l.lock)]
    if before_art isa Docs.Art
      if !isempty(ids) && hypot(dx, dy) > 0.5
        _apply_live_move!(doc, before_art, ids, dx, dy)
        lbl = length(ids) == 1 ? "Move layer" : "Move $(length(ids)) layers"
        Cmds._record_entry!(doc, lbl, before_art, Docs.clone_art(doc.art))
      else
        doc.art = before_art
        doc.version += 1
      end
    elseif !isempty(ids) && hypot(dx, dy) > 0.5
      if length(ids) == 1
        try Cmds.move_layer!(doc, ids[1], dx, dy) catch end
      else
        try
          Cmds.batch!(doc, "Move $(length(ids)) layers") do
            for id in ids
              Cmds.move_layer!(doc, id, dx, dy)
            end
          end
        catch end
      end
    end
  elseif mode === :resize_layer && !isempty(v.selected_id)
    dx = cx - v.drag_canvas_start[1]
    dy = cy - v.drag_canvas_start[2]
    if before_art isa Docs.Art
      if hypot(dx, dy) > 0.5 && _apply_live_resize!(doc, before_art, v.selected_id, v.drag_orig_bounds, v.drag_handle, dx, dy)
        Cmds._record_entry!(doc, "Resize layer", before_art, Docs.clone_art(doc.art))
      else
        doc.art = before_art
        doc.version += 1
      end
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
      _select_single!(v, id)
    end
  elseif mode === :draw_redact
    x0, y0 = v.drag_canvas_start
    x1, y1 = cx, cy
    if abs(x1 - x0) >= 6.0 && abs(y1 - y0) >= 6.0
      id = Cmds.add_effect!(doc, min(x0, x1), min(y0, y1), abs(x1 - x0), abs(y1 - y0);
                            mode=v.redact_mode, amount=v.redact_amount, color="#111827")
      _select_single!(v, id)
    end
  elseif mode === :draw_stroke
    if length(v.draft_points) >= 2
      id = Cmds.add_stroke!(doc, v.draft_points; kind=v.stroke_kind, color=v.active_color,
                            width=(v.stroke_kind == "highlighter" ? max(14.0, v.stroke_width * 3.0) : v.stroke_width))
      _select_single!(v, id)
    end
    empty!(v.draft_points)
  end
  handled
end

function onscroll(s::CanvasStage, ev::MouseScroll)
  v = s.owner
  w = ev.window
  cmd = w !== nothing && (Keys.cmd in w.keys || Keys.ctrl in w.keys)
  # Inside an inline page preview block, let plain scrolling scroll the page unless ⌘ is held
  v.preview_only && !v.fill && !cmd && return nothing
  dx, dy = num(ev.delta[1]), num(ev.delta[2])
  if cmd || ev.wheel
    dy == 0.0 && return handled
    factor = exp(dy / (ev.wheel ? 6.0 : 10.0))
    anchor = w === nothing ? nothing : (num(w.mouse[1]), num(w.mouse[2]))
    set_zoom!(v, _effective_zoom(v) * factor; anchor=anchor)
  else
    if v.fits
      v.zoom = _effective_zoom(v)
      v.fits = false
    end
    v.pan = (v.pan[1] + dx * 30.0, v.pan[2] + dy * 30.0)
  end
  handled
end

onscroll(v::ImageView, ::MouseScroll) = (!v.preview_only || v.fill) ? handled : nothing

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

_has_cmd(w) = (Sys.isapple() ? Keys.cmd : Keys.ctrl) in w.keys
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

onkey(v::ImageView, e::KeyPress{K}) where {K} = image_key!(v, e.window, K)

function image_key!(v::ImageView, w, K::Keys)
  doc = ensure_loaded!(v)
  doc === nothing && return nothing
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
    elseif K == Keys.y && !Sys.isapple() && !sh
      Cmds.redo!(doc)
      return handled
    elseif K == Keys.s
      save!(v)
      return handled
    elseif K == Keys.e && sh
      v.export_open = !v.export_open
      return handled
    elseif K == Keys.a
      _select_all!(v)
      return handled
    elseif K == Keys.c
      copy_to_clipboard!(v)
      return handled
    elseif K == Keys.v
      paste_from_clipboard!(v)
      return handled
    elseif K == Keys.d
      sel_ids = _selected_ids(v)
      if length(sel_ids) == 1
        try _select_single!(v, Cmds.duplicate_layer!(doc, sel_ids[1])) catch end
      elseif length(sel_ids) > 1
        new_ids = String[]
        try
          Cmds.batch!(doc, "Duplicate $(length(sel_ids)) layers") do
            for id in sel_ids
              push!(new_ids, Cmds.duplicate_layer!(doc, id))
            end
          end
          _set_selection!(v, new_ids)
        catch end
      end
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
    if v.drag_mode in (:move_layer, :resize_layer)
      _cancel_live_drag!(v)
      return handled
    end
    v.parts[:marquee] = nothing
    v.parts[:marquee_click_hit] = ""
    if v.export_open
      v.export_open = false
    elseif v.save_prompt
      v.save_prompt = false
    elseif v.tool === :crop
      v.crop_draft = nothing
      v.tool = :select
    else
      _clear_selection!(v)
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
  elseif (K == Keys.backspace || K == Keys.delete) && !isempty(_selected_ids(v))
    sel_ids = _selected_ids(v)
    try
      if length(sel_ids) == 1
        Cmds.delete_layer!(doc, sel_ids[1])
      else
        Cmds.batch!(doc, "Delete $(length(sel_ids)) layers") do
          for id in sel_ids
            l = Docs.layer_by_id(doc.art, id)
            (l !== nothing && !l.lock) && Cmds.delete_layer!(doc, id)
          end
        end
      end
      _clear_selection!(v)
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

function onkey(v::ImageView, e::KeyRelease{Keys.mouse_left})
  v.stage !== nothing && v.drag_mode !== :none ? onkey(v.stage, e) : nothing
end

function onkey(v::ImageView, e::KeyRelease{Keys.mouse_middle})
  v.stage !== nothing && v.drag_mode === :pan ? onkey(v.stage, e) : nothing
end

function onmouse(v::ImageView, e::MouseMove)
  v.stage !== nothing && v.drag_mode !== :none ? onmouse(v.stage, e) : nothing
end

# --- UI layout builders (SolidCraft / PDF / Canvas floating-card styling) ------------

function _press!(look::Function, v::ImageView, key;
                 act=nothing, other=nothing, tip::String="", tip_side::Symbol=:bottom, disabled::Bool=false)
  p = _part!(Press, v, key)
  p.look = look
  p.act = act
  p.other = other
  p.tip = tip
  p.tip_side = tip_side
  p.disabled = disabled
  p
end

function _card!(v::ImageView, key, body)
  c = _part!(OverlayCard, v, key)
  c.look = body
  c
end

function _slider!(v::ImageView, key; label::String, val::Float64, lo::Float64, hi::Float64,
                  default_val::Float64, fmt=nothing, onchange=nothing)
  s = _part!(SliderBar, v, key)
  s.label = label
  s.dragging || (s.val = val)
  s.lo = lo
  s.hi = hi
  s.default_val = default_val
  s.fmt = fmt
  s.onchange = onchange
  s
end

function _vsep(pal)
  Box(width(7px), height(16px), Alignment.Center, justify=Alignment.Center,
      Box(width(1px), height(16px), background(tint(pal.line, 0.8))))
end

function _hsep(pal)
  Box(width(grow=grow), height(1px), background(tint(pal.line, 0.7)))
end

function _section_heading(title::AbstractString, pal)
  Box(width(grow=grow), padding(2px, 0px, 1px, 0px), Alignment.Start,
      label(uppercase(String(title)), 10px, color=pal.faint, weight="Semibold"))
end

function _icon_btn!(v::ImageView, pal, key, icon::String, tip::String;
                    act=nothing, active::Bool=false, disabled::Bool=false,
                    size=14px, box_w=26px, box_h=26px, tip_side::Symbol=:bottom)
  _press!(v, key; act=act, tip=tip, tip_side=tip_side, disabled=disabled) do hovered
    bg = active ? pal.select : (hovered ? pal.hover : clear)
    fg = disabled ? pal.faint : (active ? pal.accent : (hovered ? pal.ink : pal.dim))
    Box(width(box_w), height(box_h), radius(6px), Alignment.Center, justify=Alignment.Center,
        background(bg),
        Icon(icon, size=size, color=fg))
  end
end

function _pill_btn!(v::ImageView, pal, key, title::AbstractString;
                    act=nothing, icon::String="", tip::String="",
                    active::Bool=false, accent::Bool=false, outlined::Bool=false,
                    disabled::Bool=false, wide::Bool=false, height_px=26px,
                    font_size=12px, pad_x=8px, r=6px)
  _press!(v, key; act=act, tip=tip, disabled=disabled) do hovered
    bg = if accent
      hovered ? _mix(pal.accent, pal.ink, 0.14) : pal.accent
    elseif active
      pal.select
    elseif hovered
      pal.hover
    else
      clear
    end
    fg = if disabled
      pal.faint
    elseif accent
      pal.on_accent
    elseif active
      pal.accent
    elseif hovered
      pal.ink
    else
      pal.dim
    end
    bd = (outlined && !accent) ?
      (border(1px, :solid, active ? tint(pal.accent, 0.45) : tint(pal.line, 0.85)),) : ()
    lbl = label(String(title), font_size, color=fg, weight=(active || accent ? "Semibold" : "Medium"))
    Row((wide ? (width(grow=grow),) : ())..., height(height_px), padding(pad_x, 0px),
        child_gap=5px, radius(r), align=Alignment.Center, justify=Alignment.Center,
        background(bg), bd...,
        (isempty(icon) ? () : (Icon(icon, size=12px, color=fg),))...,
        Box(lbl))
  end
end

function _swatch_dot_btn!(v::ImageView, pal, key, hex::String, selected::Bool, act::Function;
                          tip::String=hex, tip_side::Symbol=:bottom, size_px=22px)
  hair = pal.dark ? RGBA(1.0, 1.0, 1.0, 0.24) : RGBA(0.0, 0.0, 0.0, 0.16)
  acc = convert(RGBA{Float64}, pal.accent)
  dim_ring = convert(RGBA{Float64}, pal.dim)
  fill_rgba = _hex_to_rgba(hex)
  _press!(v, key; tip=tip, tip_side=tip_side, act=_ -> act()) do hov
    Box(fixed(size_px), height(size_px),
        SwatchDot(
          fill = fill_rgba,
          ring = selected ? acc : (hov ? dim_ring : RGBA(0.0, 0.0, 0.0, 0.0)),
          ring_width = selected ? 1.8 : (hov ? 1.2 : 0.0),
          hairline = hair,
          size = size_px,
        ))
  end
end

"Transparent top-center drag grip holding the file name/path breadcrumb over the canvas (matching PDF)."
function _build_center_grip(v::ImageView, pal)
  over = _topbar_over(v)
  topbar_h = 26px + 2 * over + 2px
  grip = _part!(Grip, v, :topbar_grip)
  gr = rect(grip)
  room = gr === nothing ? 280px : max(40px, gr.width - 12px)
  grip.inside = file_part(v, room, pal.canvas)
  Box(width(grow=grow), height(topbar_h), Alignment.Center, grip)
end

"Right-aligned compact floating toolbar card (matching PDF's split top menu)."
function _build_topbar(v::ImageView, pal)
  doc = v.doc
  over = _topbar_over(v)
  side = _tab_room(v)
  tab_r = _tab_round(v)

  has_undo = doc !== nothing && Cmds.can_undo(doc)
  has_redo = doc !== nothing && Cmds.can_redo(doc)
  is_dirty = edited(v)

  r_right = (_panel_round(v), _corner_round(v, 2), _panel_round(v), _panel_round(v))
  _card!(v, :topbar_card,
    Row(_panel_look(v, pal, r_right)...,
        padding(over, side, over, side), child_gap=2px, align=Alignment.Center,
        _pill_btn!(v, pal, :tb_compare, "Compare"; icon="layout-split",
                   active=v.compare_split, tip="Toggle Before/After split (or hold \\)",
                   height_px=26px, r=tab_r, act=_ -> (v.compare_split = !v.compare_split)),
        _pill_btn!(v, pal, :tb_export, "Export";
                   active=v.export_open, tip="Export image  ⌘⇧E",
                   height_px=26px, r=tab_r, act=_ -> (v.export_open = !v.export_open)),
        _vsep(pal),
        _icon_btn!(v, pal, :tb_inspect, "sliders", "Toggle Inspector  Tab";
                   active=v.inspector_open, box_w=26px, box_h=26px, size=14px,
                   act=_ -> (v.inspector_open = !v.inspector_open; redraw_in!(v, 0))),
        _vsep(pal),
        _icon_btn!(v, pal, :tb_undo, "arrow-counterclockwise", "Undo  ⌘Z";
                   disabled=!has_undo, box_w=26px, box_h=26px, size=14px,
                   act=_ -> (doc === nothing || Cmds.undo!(doc))),
        _icon_btn!(v, pal, :tb_redo, "arrow-clockwise", "Redo  ⇧⌘Z";
                   disabled=!has_redo, box_w=26px, box_h=26px, size=14px,
                   act=_ -> (doc === nothing || Cmds.redo!(doc))),
        _icon_btn!(v, pal, :tb_save, "save", is_dirty ? "Save changes  ⌘S" : "Save  ⌘S";
                   active=is_dirty, disabled=!is_dirty, box_w=26px, box_h=26px, size=14px,
                   act=_ -> save!(v)),
        # It's last, as in Ladder's top bar, so its slider opens out to the left and the ladder stays under the mouse
        ((l = levels_button(v)) === nothing ? () : (_vsep(pal), l))...))
end

"Collapsible top-left floating Layers panel mirroring the PDF editor's Pages picker."
function _build_layers_panel(v::ImageView, pal)
  doc = v.doc
  n_layers = doc === nothing ? 0 : length(doc.art.layers)
  count_txt = "$(n_layers)"

  over = _topbar_over(v)
  side = _tab_room(v)
  tab_r = _tab_round(v)
  corner = max(corner_room(v) - _panel_gap(v) - 1px, 0px)
  r_left = (_corner_round(v, 1), _panel_round(v), _panel_round(v), _panel_round(v))

  open_target = _layers_open(v)
  p = _panel_open_frac(v, :layers, open_target)

  # Collapsed: compact top-left pill hugging window controls + "Layers N"
  if p <= 1e-3 || doc === nothing
    if (lc = get(v.parts, :layers_card, nothing)) !== nothing
      lr = rect(lc)
      lr !== nothing && num(lr.width) > 40.0 && (_LAYERS_COLLAPSED_W[v] = Float64(num(lr.width)))
    end
    compact_btn = _press!(v, :layers_panel_title;
                          tip="Expand Layers",
                          act=_ -> _set_layers_open!(v, true)) do hovered
      Row(height(26px), padding(8px, 0px), child_gap=6px, radius(tab_r), align=Alignment.Center,
          background(hovered ? pal.hover : clear),
        Icon("chevron-right", size=10px, color=(hovered ? pal.ink : pal.dim)),
        Box(label("Layers", 12.5px, color=pal.ink, weight="Semibold")),
        Box(label(count_txt, 11.5px, color=pal.dim)))
    end
    return _card!(v, :layers_card,
      Row(_panel_look(v, pal, r_left)...,
          padding(over, side, over, corner > 0px ? 0px : side), child_gap=2px, align=Alignment.Center,
        (corner > 0px ? (Box(fixed(corner), height(26px)), _vsep(pal)) : ())...,
        compact_btn))
  end

  sb_w = max(LAYERS_W, corner > 0px ? corner + 132px : LAYERS_W)
  sb_w_f = Float64(num(sb_w))
  default_cw = Float64(num(corner)) + (corner > 0px ? 118.0 : 98.0)
  collapsed_w_f = clamp(get(_LAYERS_COLLAPSED_W, v, default_cw), 72.0, sb_w_f)
  cur_w_f = p >= 0.999 ? sb_w_f : (collapsed_w_f + (sb_w_f - collapsed_w_f) * p)

  title_btn = _press!(v, :layers_panel_title;
                      tip=(open_target ? "Collapse Layers" : "Expand Layers"),
                      act=_ -> _set_layers_open!(v, !open_target)) do hovered
    Row(width(grow=grow), height(26px), padding(8px, 0px), child_gap=6px, radius(tab_r), align=Alignment.Center,
        background(hovered ? pal.hover : clear),
      Icon(open_target ? "chevron-down" : "chevron-right", size=10px, color=(hovered ? pal.ink : pal.dim)),
      Box(label("Layers", 12.5px, color=pal.ink, weight="Semibold")),
      Box(width(grow=grow)),
      Box(label(count_txt, 11.5px, color=pal.dim)))
  end
  header = Row(width(grow=grow),
               padding(over, side, over, corner > 0px ? 0px : side), child_gap=2px, align=Alignment.Center,
               border(1px, :solid, tint(pal.line, 0.7 * p))[:bottom],
    (corner > 0px ? (Box(fixed(corner), height(26px)), _vsep(pal)) : ())...,
    title_btn)

  # Layer list (top-most layer shown first)
  sel_ids = _selected_ids(v)
  sel_set = Set(sel_ids)
  layer_rows = Any[]
  for idx in length(doc.art.layers):-1:1
    l = doc.art.layers[idx]
    sel = l.id in sel_set
    lid = l.id
    push!(layer_rows, _press!(v, (:layer_row, lid); act=e -> begin
      (e !== nothing && hasproperty(e, :window) && Keys.shft in e.window.keys) ?
        _toggle_selection!(v, lid) : _select_single!(v, lid)
    end) do hov
      rbg = sel ? pal.select : (hov ? pal.hover : clear)
      Row(width(grow=grow), height(28px), padding(6px, 0px), radius(6px), background(rbg),
          align=Alignment.Center, child_gap=6px,
          _icon_btn!(v, pal, (:layer_vis, lid), l.on ? "eye" : "eye-slash",
                     l.on ? "Hide layer" : "Show layer";
                     box_w=20px, box_h=20px, size=11.5px,
                     act=_ -> Cmds.set_layer!(doc, lid; on=!l.on)),
          Box(width(grow=grow), Alignment.Start, clip_x=true,
              label(lid, 12px, color=l.on ? pal.ink : pal.dim, weight=sel ? "Semibold" : "")),
          Box(label(String(l.kind), 10.5px, color=pal.faint)),
          _icon_btn!(v, pal, (:layer_lock, lid), "lock",
                     l.lock ? "Unlock layer" : "Lock layer";
                     active=l.lock, box_w=20px, box_h=20px, size=10.5px,
                     act=_ -> Cmds.set_layer!(doc, lid; lock=!l.lock)))
    end)
  end

  sel_layer = length(sel_ids) == 1 ? Docs.layer_by_id(doc.art, sel_ids[1]) : nothing
  unit_pct(x) = @sprintf("%d%%", round(Int, x * 100))
  sel_controls = if length(sel_ids) > 1
    ids_snap = copy(sel_ids)
    Row(width(grow=grow), height(36px), padding(8px, 0px), child_gap=4px, align=Alignment.Center,
        border(1px, :solid, tint(pal.line, 0.55))[:top],
        Box(label("$(length(ids_snap)) selected", 11.5px, color=pal.dim, weight="Medium")),
        Box(width(grow=grow)),
        _icon_btn!(v, pal, :layer_dup, "copy", "Duplicate selected  ⌘D";
                   box_w=24px, box_h=24px, size=11px,
                   act=_ -> begin
                     new_ids = String[]
                     try
                       Cmds.batch!(doc, "Duplicate $(length(ids_snap)) layers") do
                         for id in ids_snap
                           push!(new_ids, Cmds.duplicate_layer!(doc, id))
                         end
                       end
                       _set_selection!(v, new_ids)
                     catch end
                   end),
        _icon_btn!(v, pal, :layer_del, "trash", "Delete selected  ⌫";
                   box_w=24px, box_h=24px, size=11px,
                   act=_ -> begin
                     try
                       Cmds.batch!(doc, "Delete $(length(ids_snap)) layers") do
                         for id in ids_snap
                           l = Docs.layer_by_id(doc.art, id)
                           (l !== nothing && !l.lock) && Cmds.delete_layer!(doc, id)
                         end
                       end
                       _clear_selection!(v)
                     catch end
                   end))
  elseif sel_layer !== nothing
    idx = Docs.layer_index(doc.art, sel_layer.id)
    bidx = something(findfirst(==(sel_layer.blend), Docs.BLEND_MODES), 1)
    next_blend = Docs.BLEND_MODES[mod1(bidx + 1, length(Docs.BLEND_MODES))]
    slid = sel_layer.id
    Column(width(grow=grow), padding(8px, 8px), child_gap=6px, Alignment.Start,
           border(1px, :solid, tint(pal.line, 0.55))[:top],
           _slider!(v, :layer_opacity; label="Opacity", val=sel_layer.opacity, lo=0.0, hi=1.0,
                    default_val=1.0, fmt=unit_pct,
                    onchange=val -> try Cmds.set_layer!(doc, slid; opacity=val) catch end),
           Row(width(grow=grow), child_gap=2px, align=Alignment.Center,
               _pill_btn!(v, pal, :layer_blend, "Blend: $(sel_layer.blend)"; outlined=true, wide=true,
                          height_px=24px, font_size=11px, pad_x=6px, r=5px,
                          tip="Cycle blend mode",
                          act=_ -> try Cmds.set_layer!(doc, slid; blend=next_blend) catch end),
               _icon_btn!(v, pal, :layer_up, "chevron-up", "Bring forward  ⌘]";
                          disabled=(idx === nothing || idx >= length(doc.art.layers)),
                          box_w=22px, box_h=22px, size=10.5px,
                          act=_ -> (idx !== nothing && idx < length(doc.art.layers) && Cmds.reorder_layer!(doc, slid, idx + 1))),
               _icon_btn!(v, pal, :layer_down, "chevron-down", "Send backward  ⌘[";
                          disabled=(idx === nothing || idx <= 1),
                          box_w=22px, box_h=22px, size=10.5px,
                          act=_ -> (idx !== nothing && idx > 1 && Cmds.reorder_layer!(doc, slid, idx - 1))),
               _icon_btn!(v, pal, :layer_dup, "copy", "Duplicate layer  ⌘D";
                          box_w=22px, box_h=22px, size=10.5px,
                          act=_ -> try _select_single!(v, Cmds.duplicate_layer!(doc, slid)) catch end),
               _icon_btn!(v, pal, :layer_del, "trash", "Delete layer  ⌫";
                          box_w=22px, box_h=22px, size=10.5px,
                          act=_ -> try Cmds.delete_layer!(doc, slid); _clear_selection!(v) catch end)))
  else
    nothing
  end

  footer = Row(width(grow=grow), height(34px), padding(8px, 0px), child_gap=4px, align=Alignment.Center,
               border(1px, :solid, tint(pal.line, 0.65))[:top],
               _pill_btn!(v, pal, :add_text, "Text"; icon="plus", outlined=true, wide=true,
                          height_px=24px, font_size=11.5px, pad_x=6px, r=5px,
                          tip="Add a text layer",
                          act=_ -> _select_single!(v, Cmds.add_text!(doc, "Label", doc.art.width * 0.1, doc.art.height * 0.1; bg=v.active_color))),
               _pill_btn!(v, pal, :add_bg, "BG"; icon="plus", outlined=true, wide=true,
                          height_px=24px, font_size=11.5px, pad_x=6px, r=5px,
                          tip="Add a gradient backdrop layer",
                          act=_ -> _select_single!(v, Cmds.add_fill!(doc, "linear 135deg #1e293b #334155"; index=1))))

  # Hug the layer rows while leaving comfortable room below for the vertical tool rail
  vh = v.stage_box[4] > 0.0 ? v.stage_box[4] : 760.0
  sel_h = sel_controls === nothing ? 0.0 : (length(sel_ids) > 1 ? 36.0 : 74.0)
  max_list_h = max(84.0, vh - 420.0 - sel_h)
  est_list_h = max(44.0, n_layers * 30.0 + 12.0)
  list_h = min(est_list_h, max_list_h)

  layers_scroll = get!(v.parts, :layers_scroll) do
    Scroll(width(grow=grow), height(grow=grow))
  end
  list_body = isempty(layer_rows) ?
    Box(width(grow=grow), height(px(list_h)), Alignment.Center, justify=Alignment.Center,
        label("No layers", 11.5px, color=pal.faint)) :
    Box(width(grow=grow), height(px(list_h)), Alignment.Start,
        reuse!(layers_scroll, Column(width(grow=grow), padding(6px, 6px), child_gap=2px, Alignment.Start, layer_rows...)))

  drawer_parts = Any[list_body]
  sel_controls === nothing || push!(drawer_parts, sel_controls)
  push!(drawer_parts, footer)
  full_drawer = Column(fixed(sb_w), Alignment.Start, drawer_parts...)

  total_drawer_h = list_h + sel_h + 34.0
  drawer_slot = if p >= 0.999
    full_drawer
  else
    Box(width(grow=grow), height(px(total_drawer_h * p)), Alignment.Start, clip=true, full_drawer)
  end

  _card!(v, :layers_card,
    Column(fixed(px(cur_w_f)), _panel_look(v, pal, r_left)..., clip=true, Alignment.Start,
      header,
      drawer_slot))
end

function _build_tool_rail(v::ImageView, pal)
  items = Any[]
  for (gi, grp) in enumerate(TOOL_GROUPS)
    if gi > 1
      push!(items, Box(width(22px), height(1px), background(tint(pal.line, 0.75))))
    end
    for (sym, icon_name, tip) in grp
      push!(items, _icon_btn!(v, pal, (:tool, sym), icon_name, tip;
                              active=(v.tool === sym), tip_side=:right,
                              box_w=30px, box_h=30px, size=14.5px,
                              act=_ -> select_tool!(v, sym)))
    end
  end

  # Active drawing / annotation colour indicator at the bottom of the floating tool pill
  push!(items, Box(width(22px), height(1px), background(tint(pal.line, 0.75))))
  push!(items, _swatch_dot_btn!(v, pal, :rail_color, v.active_color, false, () -> begin
    idx = something(findfirst(c -> lowercase(c) == lowercase(v.active_color), SWATCH_COLORS), 0)
    v.active_color = SWATCH_COLORS[mod1(idx + 1, length(SWATCH_COLORS))]
  end; tip="Active colour: $(v.active_color) (click to cycle)", tip_side=:right, size_px=24px))

  _card!(v, :tool_rail_card,
    Column(fixed(RAIL_W), _panel_look(v, pal, _panel_round(v))...,
           padding(0px, 6px), Alignment.Center, child_gap=4px, items...))
end

function _build_tool_options(v::ImageView, pal)
  doc = v.doc
  items = Any[]
  if v.tool === :crop
    push!(items, Box(padding(4px, 0px), label("Crop", 11.5px, color=pal.dim, weight="Semibold")))
    for (lbl, ar) in ASPECT_PRESETS
      push!(items, _pill_btn!(v, pal, (:crop_ar, lbl), lbl;
                              active=(abs(v.crop_aspect - ar) < 1e-4),
                              height_px=24px, font_size=11.5px, pad_x=7px,
                              act=_ -> begin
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
    push!(items, _vsep(pal))
    push!(items, _pill_btn!(v, pal, :crop_rot, "Rotate 90°"; icon="arrow-clockwise",
                            height_px=24px, font_size=11.5px, pad_x=7px,
                            act=_ -> (doc === nothing || Cmds.rotate_canvas!(doc, 90; relative=true))))
    push!(items, _pill_btn!(v, pal, :crop_fliph, "Flip H";
                            height_px=24px, font_size=11.5px, pad_x=7px,
                            act=_ -> (doc === nothing || Cmds.flip_canvas!(doc, :h))))
    push!(items, _pill_btn!(v, pal, :crop_flipv, "Flip V";
                            height_px=24px, font_size=11.5px, pad_x=7px,
                            act=_ -> (doc === nothing || Cmds.flip_canvas!(doc, :v))))
    push!(items, _vsep(pal))
    push!(items, _pill_btn!(v, pal, :crop_apply, "Apply"; accent=true,
                            height_px=24px, font_size=11.5px, pad_x=9px,
                            act=_ -> _apply_crop_draft!(v)))
    push!(items, _pill_btn!(v, pal, :crop_cancel, "Cancel";
                            height_px=24px, font_size=11.5px, pad_x=7px,
                            act=_ -> (v.crop_draft = nothing; v.tool = :select)))
  elseif v.tool === :shape
    for sk in Docs.SHAPE_KINDS
      push!(items, _pill_btn!(v, pal, (:shape_k, sk), uppercasefirst(sk);
                              active=(v.shape_kind == sk), height_px=24px, font_size=11.5px, pad_x=7px,
                              act=_ -> (v.shape_kind = sk)))
    end
  elseif v.tool === :pen
    for sk in Docs.STROKE_KINDS
      push!(items, _pill_btn!(v, pal, (:stroke_k, sk), uppercasefirst(sk);
                              active=(v.stroke_kind == sk), height_px=24px, font_size=11.5px, pad_x=7px,
                              act=_ -> (v.stroke_kind = sk)))
    end
  elseif v.tool === :redact
    for mk in Docs.EFFECT_KINDS
      push!(items, _pill_btn!(v, pal, (:redact_m, mk), uppercasefirst(mk);
                              active=(v.redact_mode == mk), height_px=24px, font_size=11.5px, pad_x=7px,
                              act=_ -> (v.redact_mode = mk)))
    end
    push!(items, _vsep(pal))
    push!(items, _pill_btn!(v, pal, :redact_ocr, "Detect Text (OCR)";
                            active=!isempty(v.ocr_boxes), outlined=true,
                            height_px=24px, font_size=11.5px, pad_x=8px,
                            act=_ -> run_detect_text!(v)))
  end

  if v.tool in (:shape, :pen, :text, :badge)
    isempty(items) || push!(items, _vsep(pal))
    for hex in SWATCH_COLORS
      sel = lowercase(v.active_color) == lowercase(hex)
      push!(items, _swatch_dot_btn!(v, pal, (:opt_swatch, hex), hex, sel, () -> (v.active_color = hex);
                                    tip=hex, size_px=21px))
    end
    push!(items, _vsep(pal))
    push!(items, _icon_btn!(v, pal, :sw_dec, "dash", "Thinner stroke  [";
                            box_w=24px, box_h=24px, size=12px,
                            disabled=(v.stroke_width <= 1.0),
                            act=_ -> (v.stroke_width = max(1.0, v.stroke_width - 1.0))))
    push!(items, Box(fixed(30px), height(24px), Alignment.Center, justify=Alignment.Center,
                     label("$(round(Int, v.stroke_width))px", 11.5px, color=pal.dim)))
    push!(items, _icon_btn!(v, pal, :sw_inc, "plus", "Thicker stroke  ]";
                            box_w=24px, box_h=24px, size=12px,
                            disabled=(v.stroke_width >= 48.0),
                            act=_ -> (v.stroke_width = min(48.0, v.stroke_width + 1.0))))
  end

  isempty(items) && return nothing
  _card!(v, :tool_opts_card,
    Row(height(TOOL_BAR_H), padding(8px, 0px), child_gap=3px,
        _panel_look(v, pal, _panel_round(v))..., Alignment.Center, items...))
end

function _build_inspector(v::ImageView, pal)
  ip = _panel_open_frac(v, :inspector, v.inspector_open)
  ip <= 1e-3 && return nothing
  doc = v.doc
  header = Row(width(grow=grow), height(36px), padding(0px, 12px, 0px, 12px), align=Alignment.Center,
               border(1px, :solid, tint(pal.line, 0.7))[:bottom],
               Box(label("Inspector", 13px, color=pal.ink, weight="Semibold")),
               Box(width(grow=grow)),
               _icon_btn!(v, pal, :insp_close, "x", "Close Inspector  Tab";
                          box_w=22px, box_h=22px, size=11px,
                          act=_ -> (v.inspector_open = false; redraw_in!(v, 0))))

  if doc === nothing
    card = _card!(v, :inspector_card,
      Column(fixed(INSPECTOR_W), _panel_look(v, pal, _panel_round(v))...,
             clip=true, Alignment.Start, header))
    return ip >= 0.999 ? card : Box(fixed(px(Float64(num(INSPECTOR_W)) * ip)), Alignment.Start, clip=true, card)
  end

  adj = _active_adjustments(v)
  v.hist_widget === nothing && (v.hist_widget = HistogramView())
  v.hist_widget.hist = _ensure_histogram!(v)

  set_adj(k, val) = Cmds.set_adjustments!(doc; NamedTuple{(k,)}((val,))...)
  pct(x) = @sprintf("%+d%%", round(Int, (x - 1.0) * 100))
  signed_f(x) = @sprintf("%+.2f", x)
  unit_pct(x) = @sprintf("%d%%", round(Int, x * 100))

  preset_btn(pr) = _pill_btn!(v, pal, (:preset, pr), uppercasefirst(pr);
                              active=(adj.preset == pr), outlined=true, wide=true,
                              height_px=24px, font_size=11px, pad_x=4px, r=5px,
                              act=_ -> Cmds.apply_preset!(doc, pr))
  preset_row1 = Row(width(grow=grow), child_gap=4px, [preset_btn(pr) for pr in PRESET_LIST[1:4]]...)
  preset_row2 = Row(width(grow=grow), child_gap=4px, [preset_btn(pr) for pr in PRESET_LIST[5:8]]...)

  smart_row = Row(width(grow=grow), child_gap=4px,
                  _pill_btn!(v, pal, :smart_rmbg, "Remove BG"; outlined=true, wide=true,
                             height_px=26px, font_size=11px, pad_x=4px,
                             tip="macOS Vision foreground isolation",
                             act=_ -> run_remove_background!(v)),
                  _pill_btn!(v, pal, :smart_beautify, "Beautify"; outlined=true, wide=true,
                             height_px=26px, font_size=11px, pad_x=4px,
                             tip="Add gradient frame & drop shadow",
                             act=_ -> Cmds.beautify_screenshot!(doc)),
                  _pill_btn!(v, pal, :smart_ocr, "OCR"; outlined=true, wide=true,
                             active=!isempty(v.ocr_boxes),
                             height_px=26px, font_size=11px, pad_x=4px,
                             tip="Detect text for redaction",
                             act=_ -> (select_tool!(v, :redact); run_detect_text!(v))))

  # Fit the floating Inspector card to its content height, capping smoothly inside the viewport
  vh = v.stage_box[4] > 0.0 ? v.stage_box[4] : 760.0
  max_body_h = max(140.0, vh - 110.0)

  v.scroll_panel === nothing && (v.scroll_panel = Scroll(width(grow=grow), height(max=px(max_body_h))))
  card = _card!(v, :inspector_card,
    Column(fixed(INSPECTOR_W), _panel_look(v, pal, _panel_round(v))...,
           clip=true, Alignment.Start,
           header,
           Scroll(width(grow=grow), height(max=px(max_body_h)),
                  Column(width(grow=grow), padding(12px, 10px), child_gap=7px, Alignment.Start,
                    _section_heading("Adjustments", pal),
                    v.hist_widget,
                    Column(width(grow=grow), child_gap=4px, preset_row1, preset_row2),
                    _slider!(v, :adj_exposure;   label="Exposure",   val=adj.exposure,   lo=-2.0, hi=2.0, default_val=0.0, fmt=signed_f, onchange=x -> set_adj(:exposure, x)),
                    _slider!(v, :adj_contrast;   label="Contrast",   val=adj.contrast,   lo=0.2,  hi=2.0, default_val=1.0, fmt=pct,      onchange=x -> set_adj(:contrast, x)),
                    _slider!(v, :adj_highlights; label="Highlights", val=adj.highlights, lo=-1.0, hi=1.0, default_val=0.0, fmt=signed_f, onchange=x -> set_adj(:highlights, x)),
                    _slider!(v, :adj_shadows;    label="Shadows",    val=adj.shadows,    lo=-1.0, hi=1.0, default_val=0.0, fmt=signed_f, onchange=x -> set_adj(:shadows, x)),
                    _slider!(v, :adj_saturation; label="Saturation", val=adj.saturation, lo=0.0,  hi=2.0, default_val=1.0, fmt=pct,      onchange=x -> set_adj(:saturation, x)),
                    _slider!(v, :adj_warmth;     label="Warmth",     val=adj.warmth,     lo=-1.0, hi=1.0, default_val=0.0, fmt=signed_f, onchange=x -> set_adj(:warmth, x)),
                    _slider!(v, :adj_sharpen;    label="Sharpen",    val=adj.sharpen,    lo=0.0,  hi=1.5, default_val=0.0, fmt=unit_pct, onchange=x -> set_adj(:sharpen, x)),
                    _slider!(v, :adj_vignette;   label="Vignette",   val=adj.vignette,   lo=0.0,  hi=1.0, default_val=0.0, fmt=unit_pct, onchange=x -> set_adj(:vignette, x)),
                    _hsep(pal),
                    _section_heading("Smart Tools", pal),
                    smart_row))))
  ip >= 0.999 ? card : Box(fixed(px(Float64(num(INSPECTOR_W)) * ip)), Alignment.Start, clip=true, card)
end

function _build_toast(v::ImageView, pal)
  isempty(v.status_msg) && return nothing
  if v.status_until > 0.0 && time() >= v.status_until
    v.status_msg = ""
    v.status_until = 0.0
    return nothing
  end
  Box(padding(12px, 6px), _panel_look(v, pal, 999px)...,
      label(v.status_msg, 12px, color=pal.ink))
end

function _build_bottom_pill(v::ImageView, pal)
  doc = v.doc
  if doc === nothing
    isempty(v.problem) && return nothing
    return _card!(v, :bottom_pill_card,
      Row(height(BOTTOM_PILL_H), padding(10px, 0px), _panel_look(v, pal, _panel_round(v))...,
          Alignment.Center, label(v.problem, 12px, color=pal.dim)))
  end

  ow, oh = Docs.output_size(doc.art)
  z = _effective_zoom(v)
  zpct = round(Int, z * 100)
  pos_str = v.hover_xy === nothing ? "" : "  ·  ($(v.hover_xy[1]), $(v.hover_xy[2]))"
  hex_str = isempty(v.hover_hex) ? "" : " $(v.hover_hex)"
  info_str = "$(ow) × $(oh) px  ·  $(doc.mode === :art ? ".art" : "raster")$(pos_str)$(hex_str)"

  _card!(v, :bottom_pill_card,
    Row(height(BOTTOM_PILL_H), padding(8px, 0px), child_gap=2px,
        _panel_look(v, pal, _panel_round(v))..., Alignment.Center,
        Box(padding(4px, 0px), label(info_str, 11.5px, color=pal.dim)),
        _vsep(pal),
        _icon_btn!(v, pal, :pill_zout, "dash", "Zoom Out  ⌘-";
                   disabled=(z <= MIN_ZOOM + 1e-3), box_w=24px, box_h=24px, size=12px,
                   tip_side=:top, act=_ -> set_zoom!(v, _effective_zoom(v) / 1.25)),
        _press!(v, :pill_pct; tip="Actual size (100%)  ⌘1", tip_side=:top,
                act=_ -> set_zoom!(v, 1.0)) do hovered
          is_actual = !v.fits && abs(z - 1.0) < 0.02
          Box(height(24px), padding(5px, 0px), radius(5px), Alignment.Center,
              background(is_actual ? pal.select : (hovered ? pal.hover : clear)),
              label("$(zpct)%", 12px, color=is_actual ? pal.accent : pal.ink,
                    weight=is_actual ? "Semibold" : ""))
        end,
        _icon_btn!(v, pal, :pill_zin, "plus", "Zoom In  ⌘+";
                   disabled=(z >= MAX_ZOOM - 1e-3), box_w=24px, box_h=24px, size=12px,
                   tip_side=:top, act=_ -> set_zoom!(v, _effective_zoom(v) * 1.25)),
        _press!(v, :pill_fit; tip="Fit to window  ⌘0", tip_side=:top,
                act=_ -> fit_view!(v)) do hovered
          Box(height(24px), padding(6px, 0px), radius(5px), Alignment.Center,
              background(v.fits ? pal.select : (hovered ? pal.hover : clear)),
              label("Fit", 11.5px, color=v.fits ? pal.accent : pal.dim,
                    weight=v.fits ? "Semibold" : "Medium"))
        end))
end

function _build_export_sheet(v::ImageView, pal)
  v.export_open || return nothing
  doc = v.doc

  card = _card!(v, :export_card,
    Column(fixed(360px), padding(18px), child_gap=12px, _panel_look(v, pal, 10px)..., Alignment.Start,
           Row(width(grow=grow), Alignment.Center,
               label("Export Image", 14px, color=pal.ink, weight="Semibold"),
               Box(width(grow=grow)),
               _icon_btn!(v, pal, :exp_x, "x", "Close  Esc";
                          box_w=22px, box_h=22px, size=11px,
                          act=_ -> (v.export_open = false))),
           Row(width(grow=grow), child_gap=4px,
               [_pill_btn!(v, pal, (:exp_fmt, fmt), uppercase(fmt);
                           active=(v.export_format == fmt), outlined=true, wide=true,
                           height_px=26px, font_size=11.5px, pad_x=4px,
                           act=_ -> begin
                             v.export_format = fmt
                             v.export_path = _default_export_path(v, fmt)
                           end) for fmt in ImageIO.EXPORT_FORMATS]...),
           v.export_format in ("jpg", "webp", "heic") ?
             _slider!(v, :exp_quality; label="Quality", val=Float64(v.export_quality), lo=10.0, hi=100.0,
                      default_val=90.0, fmt=x -> "$(round(Int, x))%",
                      onchange=x -> (v.export_quality = round(Int, x))) :
             Box(height(0px)),
           Box(width(grow=grow), padding(8px, 6px), radius(6px),
               background(pal.well), border(1px, :solid, tint(pal.line, 0.75)),
               label(basename(v.export_path), 11.5px, color=pal.dim)),
           Row(width(grow=grow), child_gap=6px, Alignment.Center,
               _pill_btn!(v, pal, :exp_copy, "Copy PNG"; icon="copy", outlined=true,
                          act=_ -> (copy_to_clipboard!(v); v.export_open = false)),
               Box(width(grow=grow)),
               _pill_btn!(v, pal, :exp_cancel, "Cancel";
                          act=_ -> (v.export_open = false)),
               _pill_btn!(v, pal, :exp_go, "Export"; accent=true, pad_x=12px,
                          act=_ -> begin
                            if doc !== nothing
                              out = Render.export_art(doc.art, v.export_path; format=v.export_format,
                                                      quality=v.export_quality, base_dir=base_dir(v), image_cache=v.img_cache)
                              v.export_open = false
                              toast!(v, "Exported $(basename(out))")
                            end
                          end))))

  bd = _part!(ModalBackdrop, v, :export_backdrop)
  bd.color = RGBA(0.0, 0.0, 0.0, pal.dark ? 0.45 : 0.25)
  bd.act = () -> (v.export_open = false)
  bd.body = card
  bd
end

function _build_save_prompt(v::ImageView, pal)
  v.save_prompt || return nothing

  card = _card!(v, :save_prompt_card,
    Column(fixed(390px), padding(18px), child_gap=10px, _panel_look(v, pal, 10px)..., Alignment.Start,
           label("Save Layered Edits?", 14px, color=pal.ink, weight="Semibold"),
           Text("This image has multiple layers or non-destructive masks. Save as a .art project folder to keep layers editable, or flatten into $(basename(v.path)).",
                size=12px, family=SANS, color=pal.dim),
           Row(width(grow=grow), padding(6px, 0px, 0px, 0px), child_gap=6px, Alignment.Center,
               _pill_btn!(v, pal, :sp_cancel, "Cancel";
                          act=_ -> (v.save_prompt = false)),
               Box(width(grow=grow)),
               _pill_btn!(v, pal, :sp_flat, "Save Flattened"; outlined=true,
                          act=_ -> save_flattened!(v)),
               _pill_btn!(v, pal, :sp_proj, "Save as .art Project"; accent=true, pad_x=10px,
                          act=_ -> promote_to_project!(v)))))

  bd = _part!(ModalBackdrop, v, :save_backdrop)
  bd.color = RGBA(0.0, 0.0, 0.0, pal.dark ? 0.45 : 0.25)
  bd.act = () -> (v.save_prompt = false)
  bd.body = card
  bd
end

function describe(v::ImageView)
  ensure_loaded!(v)
  if v.preview_only && v.doc !== nothing && isfile(v.path)
    mt = Float64(mtime(v.path))
    mt != v.disk_mtime && reload!(v)
  end
  v.stage === nothing && (v.stage = CanvasStage(owner=v))
  pal = _palette(v)

  if v.preview_only
    return v.fill ?
      Box(width(grow=grow), height(grow=grow), background(pal.canvas), clip=true, v.stage) :
      Box(width(grow=grow), height(v.height), radius(8px), background(pal.canvas),
          border(1px, :solid, pal.line), clip=true, v.stage)
  end

  gap = _panel_gap(v)
  layers_card = _build_layers_panel(v, pal)
  rail_card = _build_tool_rail(v, pal)
  center_grip = _build_center_grip(v, pal)
  opts = _build_tool_options(v, pal)
  toast = _build_toast(v, pal)
  pill = _build_bottom_pill(v, pal)
  topbar = _build_topbar(v, pal)
  insp = _build_inspector(v, pal)

  left_items = Any[]
  layers_card === nothing || push!(left_items, layers_card)
  push!(left_items, rail_card)

  center_items = Any[center_grip]

  right_items = Any[topbar]
  insp === nothing || push!(right_items, insp)

  chrome_rows = Any[
    Row(width(grow=grow), height(grow=grow), child_gap=gap, Alignment.Start,
      Column(height(grow=grow), child_gap=gap, Alignment.Start, left_items...),
      Column(width(grow=grow), height(grow=grow), child_gap=gap, Alignment.Center, center_items...),
      Column(height(grow=grow), child_gap=gap, Alignment.End, right_items...)),
  ]
  pill === nothing || push!(chrome_rows, Row(width(grow=grow), justify=Alignment.Center, pill))

  chrome = Column(width(grow=grow), height(grow=grow), padding(gap), child_gap=gap, Alignment.Start,
    chrome_rows...)

  layers = Any[v.stage, chrome]
  if opts !== nothing || toast !== nothing
    over = _topbar_over(v)
    topbar_h = 26px + 2 * over + 2px
    float_items = Any[]
    opts === nothing || push!(float_items, opts)
    toast === nothing || push!(float_items, toast)
    push!(layers, Column(width(grow=grow), height(grow=grow),
                         padding(topbar_h + 2 * gap, gap, 0px, gap), child_gap=gap,
                         Alignment.Center, float_items...))
  end
  exp = _build_export_sheet(v, pal)
  exp === nothing || push!(layers, exp)
  sp = _build_save_prompt(v, pal)
  sp === nothing || push!(layers, sp)

  er = edge_rounds(v)
  round_attrs = er === nothing ? () : (radius(er...),)
  Stack(width(grow=grow), height(grow=grow), Alignment.Start, background(pal.canvas),
        round_attrs..., clip=true, layers...)
end
