# Core interactive PDF editor view (`PDFEditorView <: SemanticUI`) for Ladder.
#
# Provides:
#   - One-way host integration hooks (`file_part`, `corner_room`, `button_line`,
#     `edge_rounds`, `new_inline_editor`, `open_profile_file!`, `notify_user!`)
#   - Document lifecycle (`load!`, `reload!`, `edited`, `save!`, `close!`, `poll_background!`)
#   - Continuous vertical scroll, single-page, and two-page spread viewport layout,
#     anchored zoom (`0.25x`–`6.0x`), trackpad pinch/wheel, and space/middle-drag pan
#   - Quiet-by-default Ladder-native chrome (top bar, collapsible slim tool strip,
#     fillable form banner, locked PDF unlock card, floating find bar, bottom status pill)
#   - Inline form filling (text, checkbox, radio, choice dropdown, signature, Tab/⇧Tab
#     reading-order navigation, autofill from `pdf-profile.md`, flat-form field detection)
#   - Full-document search (`⌘F`, `⌘G`/`⌘⇧G`), text selection drag & copy (`⌘C`),
#     and standard keyboard shortcuts
#
# Structured cleanly with dedicated extension hooks so Task 8 adds the sidebars,
# inspector, full annotation drawing/resizing, signature pad, and Phase 2 sheets
# without rewriting this core layer.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress KeyRelease MouseMove Typed onkey onmouse ontype onscroll onfiledrop
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode Theme describe reuse! window_of focus theme handled draw hittest rect popup! close_popup! show_menu! show_tooltip! hide_tooltip! ishovered cursor redraw_in! MouseScroll Pinch with_clip with_round_clip drag_window! onpinch TextInput Icon clipboard! click_starts! click_ends!
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool
@use Colors: Colorant, RGBA, RGB, @colorant_str, red, green, blue
@use Skia
@use Dates: Dates
@use InteractiveUtils: clipboard
@use "../look" SANS SERIF MONO TOPBAR_H colours dark_page tint lifted label elide fixed grow clear num key_tip
@use "../files/pictures" => Pictures
@use "../blocks/sketch" => Sketches
@use "../blocks/signature" => Signatures
@use "./document" => PDFDoc
@use "./commands" => PDFCmd
@use "./bridge" => PDFBridge
@use "./forms" => PDFForms
@use "./render" => PDFRender
@use "./content_edit" => ContentEdit

export PDFEditorView, PDFCanvas, PDFInlineInput, Card, ModalBackdrop, SignaturePad, SavedSigPreview, PageThumbCard,
       file_part, corner_room, button_line, edge_rounds,
       new_inline_editor, inline_text, inline_set_text!, inline_focus!, inline_is_focused,
       open_profile_file!, notify_user!,
       describe_sidebar, describe_inspector,
       open_signature_picker!, close_signature_picker!,
       open_export_menu!, close_export_menu!,
       on_canvas_tool_press!, on_canvas_tool_drag!, on_canvas_tool_release!,
       choose_open_file, choose_save_file, choose_open_directory,
       doc_of, page_count, load!, reload!, edited, save!, save_as!, close!, poll_background!,
       undo!, redo!,
       compute_page_layouts!, canvas_local, screen_to_page_pdf, page_pdf_to_screen, page_pdf_rect_to_screen,
       scroll_to_page!, scroll_to_rect!,
       set_zoom!, zoom_in!, zoom_out!, zoom_fit_width!, zoom_fit_page!, zoom_actual!,
       set_view_mode!, step_page!, set_mode!, set_tool!,
       hit_form_field, hit_annot, activate_field!, activate_annot_text!, activate_text_edit!,
       commit_inline_edit!, cancel_inline_edit!, sync_inline_bounds!, commit_annot_note!,
       tab_field!, toggle_active_field!, open_choice_menu!,
       fill_from_profile!, detect_flat_fields!, clear_form!, flatten_copy!, page_spans!,
       reorder_page!, move_page!, insert_pdf_file!, extract_selected_pages!,
       rotate_selected_pages!, delete_selected_pages!,
       duplicate_selected_annot!, delete_selected_annot!, insert_image!,
       place_signature!, save_drawn_signature!, save_typed_signature!,
       apply_redactions_now!, export_pages_png!, run_ocr_async!, compress_copy!,
       set_password!, remove_password!, handle_file_drop!,
       open_find!, close_find!, run_find!, next_find_hit!,
       clear_selection!, copy_selection!, unlock!

# ---------------------------------------------------------------------------
# Constants & Theme Palette Helpers
# ---------------------------------------------------------------------------

const MIN_ZOOM = 0.25
const MAX_ZOOM = 6.0
const ZOOM_FACTOR = 1.2
const PAGE_GAP_Y = 16.0
const SPREAD_GAP_X = 14.0
const CANVAS_PAD = 24.0
const SIDEBAR_W = 220px
const INSPECTOR_W = 240px
const TOOL_STRIP_H = 36px
const FORM_BANNER_H = 32px
const BOTTOM_PILL_H = 32px
const FIND_BAR_W = 310px
const SELECT_THROTTLE_S = 0.08
const DOUBLE_CLICK_S = 0.38

const SWATCH_COLORS = (
  ("#ffeb3b", "Yellow"),
  ("#81c784", "Green"),
  ("#64b5f6", "Blue"),
  ("#f48fb1", "Pink"),
  ("#e53935", "Red"),
  ("#1a237e", "Ink"),
  ("#111111", "Black"),
)

const SIG_COLORS = (
  ("#1a237e", "Blue Ink"),
  ("#111111", "Black"),
  ("#b71c1c", "Red"),
)

const STAMP_LABELS = ("APPROVED", "DRAFT", "CONFIDENTIAL", "FINAL", "VOID", "REVIEWED", "DATE")
const FONT_FAMILIES = ("Helvetica", "Times", "Courier")
const STROKE_WIDTHS = (1.0, 2.0, 4.0, 6.0)
const OPACITY_STEPS = (0.25, 0.50, 0.75, 1.0)
const IMAGE_EXTS = Set{String}([".png", ".jpg", ".jpeg", ".webp", ".tiff", ".tif", ".heic", ".bmp", ".gif"])

const PageLayout = NamedTuple{(:page, :x, :y, :w, :h),Tuple{Int,Float64,Float64,Float64,Float64}}

"Compute canvas backing scale factor (Retina DPR) from Skia's current canvas matrix."
function _canvas_density(ctx)::Float64
  m = Ref(Skia.sk_matrix_t(1f0, 0f0, 0f0, 0f0, 1f0, 0f0, 0f0, 0f0, 1f0))
  Skia.sk_canvas_get_total_matrix(ctx, m)
  d = sqrt(abs(Float64(m[].scaleX) * Float64(m[].scaleY) - Float64(m[].skewX) * Float64(m[].skewY)))
  clamp(d > 0.0 ? d : 1.0, 1.0, 3.0)
end

"Blend color `a` toward `b` by fraction `t ∈ [0, 1]`."
function _mix(a::Colorant, b::Colorant, t::Real)::RGBA{Float64}
  ca = convert(RGBA{Float64}, a)
  cb = convert(RGBA{Float64}, b)
  f = clamp(Float64(t), 0.0, 1.0)
  RGBA(ca.r + (cb.r - ca.r) * f,
       ca.g + (cb.g - ca.g) * f,
       ca.b + (cb.b - ca.b) * f,
       ca.alpha + (cb.alpha - ca.alpha) * f)
end

function _is_dark_color(c::Colorant)::Bool
  k = convert(RGBA{Float64}, c)
  (0.299 * k.r + 0.587 * k.g + 0.114 * k.b) < 0.5
end

function _color_to_argb(c::Colorant)::UInt32
  k = convert(RGBA{Float64}, c)
  a = round(UInt8, clamp(k.alpha, 0.0, 1.0) * 255.0)
  r = round(UInt8, clamp(k.r, 0.0, 1.0) * 255.0)
  g = round(UInt8, clamp(k.g, 0.0, 1.0) * 255.0)
  b = round(UInt8, clamp(k.b, 0.0, 1.0) * 255.0)
  (UInt32(a) << 24) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(b)
end

function _hex_to_rgba(hex::AbstractString; alpha::Real=1.0)::RGBA{Float64}
  argb = PDFRender.parse_hex_color(hex, alpha)
  a = Float64((argb >> 24) & 0xff) / 255.0
  r = Float64((argb >> 16) & 0xff) / 255.0
  g = Float64((argb >> 8) & 0xff) / 255.0
  b = Float64(argb & 0xff) / 255.0
  RGBA{Float64}(r, g, b, a)
end

# ---------------------------------------------------------------------------
# Native macOS File Dialogs (Isolated so Headless Tests Never Block)
# ---------------------------------------------------------------------------

function _has_live_window(w)::Bool
  Sys.isapple() && w !== nothing && hasproperty(w, :glfw) && !isempty(getproperty(w, :glfw))
end

"Open a macOS `NSOpenPanel` for selecting a file; returns `nothing` in headless tests or on cancel."
function choose_open_file(w; dir::AbstractString="", types::AbstractVector{<:AbstractString}=String[])::Union{Nothing,String}
  _has_live_window(w) || return nothing
  path = try
    with_pool() do
      panel = msg(cls("NSOpenPanel"), "openPanel")
      if !isempty(dir) && isdir(dir)
        msg(panel, "setDirectoryURL:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(String(dir)))))
      end
      if !isempty(types)
        arr = msg(cls("NSMutableArray"), "array")
        for ext in types
          clean = lstrip(lowercase(String(ext)), '.')
          isempty(clean) || msg(arr, "addObject:", nsstring(clean))
        end
        msg(panel, "setAllowedFileTypes:", arr)
      end
      ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), panel, sel("runModal")) == 1 || return nothing
      jstring(msg(msg(panel, "URL"), "path"))
    end
  catch
    nothing
  end
  if hasproperty(w, :keys) && (Keys.mouse_left in w.keys)
    w.keys ⊻= Keys.mouse_left
  end
  path
end

"Open a macOS `NSSavePanel` with `default_name`; returns `nothing` in headless tests or on cancel."
function choose_save_file(w, default_name::AbstractString; dir::AbstractString="")::Union{Nothing,String}
  _has_live_window(w) || return nothing
  path = try
    with_pool() do
      panel = msg(cls("NSSavePanel"), "savePanel")
      isempty(default_name) || msg(panel, "setNameFieldStringValue:", nsstring(String(default_name)))
      if !isempty(dir) && isdir(dir)
        msg(panel, "setDirectoryURL:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(String(dir)))))
      end
      ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), panel, sel("runModal")) == 1 || return nothing
      jstring(msg(msg(panel, "URL"), "path"))
    end
  catch
    nothing
  end
  if hasproperty(w, :keys)
    w.keys = Keys(0)
  end
  path
end

"Open a macOS `NSOpenPanel` configured to choose a directory; returns `nothing` in headless tests or on cancel."
function choose_open_directory(w; dir::AbstractString="")::Union{Nothing,String}
  _has_live_window(w) || return nothing
  path = try
    with_pool() do
      panel = msg(cls("NSOpenPanel"), "openPanel")
      ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Bool), panel, sel("setCanChooseFiles:"), false)
      ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Bool), panel, sel("setCanChooseDirectories:"), true)
      ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Bool), panel, sel("setCanCreateDirectories:"), true)
      if !isempty(dir) && isdir(dir)
        msg(panel, "setDirectoryURL:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(String(dir)))))
      end
      ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), panel, sel("runModal")) == 1 || return nothing
      jstring(msg(msg(panel, "URL"), "path"))
    end
  catch
    nothing
  end
  if hasproperty(w, :keys) && (Keys.mouse_left in w.keys)
    w.keys ⊻= Keys.mouse_left
  end
  path
end

"""
Resolve Ladder-native colours for `v` across Light, Sepia, Paper, and Dark themes.
Uses `colours` from `look.jl` (kept synced per-frame in Ladder) while staying
consistent with `theme(v)` when running standalone.
"""
function _palette(v)
  t = theme(v)
  is_dark = _is_dark_color(t.surface) || dark_page()
  bg = colours.bg
  bar = colours.panel
  # Subtle workspace desk tone slightly recessed from topbar so white PDF pages pop cleanly
  canvas = is_dark ? _mix(colours.bg, colorant"rgb(18,18,20)", 0.35) :
                     _mix(colours.bg, colours.line, 0.22)
  float_bg = colours.float
  pill_bg = is_dark ? tint(colours.float, 0.92) : tint(colours.float, 0.94)
  banner_bg = is_dark ? _mix(colours.panel, colours.accent, 0.14) :
                        _mix(colours.bg, colours.accent, 0.09)
  banner_line = is_dark ? _mix(colours.line, colours.accent, 0.25) :
                          _mix(colours.line, colours.accent, 0.22)
  err_bg = is_dark ? colorant"rgb(84,38,38)" : colorant"rgb(253,234,232)"
  err_line = is_dark ? colorant"rgb(138,62,62)" : colorant"rgb(236,166,158)"
  err_ink = is_dark ? colorant"rgb(252,196,190)" : colorant"rgb(156,36,28)"
  (
    dark = is_dark,
    bg = bg,
    bar = bar,
    strip = _mix(bar, bg, 0.45),
    canvas = canvas,
    float = float_bg,
    pill = pill_bg,
    ink = colours.ink,
    dim = colours.dim,
    faint = colours.faint,
    line = colours.line,
    hover = colours.hover,
    active = colours.active,
    accent = colours.accent,
    on_accent = colorant"rgb(255,255,255)",
    select = colours.select,
    banner_bg = banner_bg,
    banner_line = banner_line,
    err_bg = err_bg,
    err_line = err_line,
    err_ink = err_ink,
    theme = t,
  )
end

function _pdf_tip(words::AbstractString)
  Box(padding(10px, 6px), Text(key_tip(String(words)), size=12px, family=SANS, color=colorant"rgb(240,240,240)", wrap=WrapMode.none))
end

"Modifier tuple `(primary, shift, opt, secondary)` from window `w`."
@inline _mods(w) = Sys.isapple() ?
  (Keys.cmd in w.keys, Keys.shft in w.keys, Keys.opt in w.keys, Keys.ctrl in w.keys) :
  (Keys.ctrl in w.keys, Keys.shft in w.keys, Keys.opt in w.keys, Keys.cmd in w.keys)
@inline _unmod(w)::Bool = !(Keys.cmd in w.keys || Keys.shft in w.keys || Keys.opt in w.keys || Keys.ctrl in w.keys)

function _own!(parent, child)
  setfield!(child, :parent, parent)
  child
end

function _part!(make, owner, key)
  get!(owner.parts, key) do
    _own!(owner, make())
  end
end

# ---------------------------------------------------------------------------
# Lightweight Reusable UI Controls (`Press`, `Grip`, `PDFInlineInput`, `PDFCanvas`)
# ---------------------------------------------------------------------------

"Interactive clickable control with hover state, tooltip, and double-click support."
@def mutable struct Press <: SemanticUI
  look::Any = nothing
  act::Any = nothing
  twice::Any = nothing
  other::Any = nothing
  tip::String = ""
  disabled::Bool = false
  clicked::Float64 = 0.0
  quiet::Bool = false
end

describe(p::Press) = (ishovered(p) || (p.quiet = false); p.look(ishovered(p) && !p.disabled))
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
  if p.other !== nothing
    hide_tooltip!(e.window)
    p.other(e)
  end
  handled
end
onkey(p::Press, e::KeyRelease{Keys.mouse_left}) = begin
  click_ends!(p, e) do
    p.disabled && return
    now = time()
    is_twice = p.twice !== nothing && (now - p.clicked) < DOUBLE_CLICK_S
    p.clicked = is_twice ? 0.0 : now
    is_twice ? p.twice(e) : (p.act === nothing || p.act(e))
  end
  handled
end

onmouse(p::Press, e::MouseMove) = begin
  if !p.quiet && !p.disabled && !isempty(p.tip) && rect(p) !== nothing
    show_tooltip!(e.window, _pdf_tip(p.tip), p, placement=:bottom, gap=6px)
  end
  handled
end

"Draggable topbar spacer region that moves the native window."
@def mutable struct Grip <: SemanticUI
  inside::Any = nothing
end

describe(g::Grip) = Box(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.Start, clip_x=true, g.inside)
onkey(g::Grip, ::KeyPress{Keys.mouse_left}) = (w = window_of(g); w === nothing || drag_window!(w); handled)
onkey(::Grip, ::KeyRelease{Keys.mouse_left}) = handled

"Floating card/modal surface that absorbs pointer, scroll, and pinch events."
@def mutable struct Card <: SemanticUI
  body::Any = nothing
end

describe(c::Card) = c.body isa Function ? c.body() : c.body
onkey(::Card, ::KeyPress{Keys.mouse_left}) = handled
onkey(::Card, ::KeyPress{Keys.mouse_right}) = handled
onkey(::Card, ::KeyRelease{Keys.mouse_left}) = handled
onmouse(::Card, ::MouseMove) = handled
onscroll(::Card, ::MouseScroll) = handled
onpinch(::Card, ::Pinch) = handled

"Dimmed modal backdrop hosting a centered modal `Card`; closes on outside click and absorbs scroll/pinch."
@def mutable struct ModalBackdrop <: SemanticUI
  color::Any = RGBA(0.0, 0.0, 0.0, 0.25)
  act::Any = nothing
  inside::Any = nothing
end

describe(b::ModalBackdrop) = Column(
  width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.Center,
  background(b.color),
  b.inside
)
onkey(b::ModalBackdrop, e::KeyPress{Keys.mouse_left}) = (b.act === nothing || b.act(e); handled)
onkey(::ModalBackdrop, ::KeyPress{Keys.mouse_right}) = handled
onkey(::ModalBackdrop, ::KeyRelease{Keys.mouse_left}) = handled
onmouse(::ModalBackdrop, ::MouseMove) = handled
onscroll(::ModalBackdrop, ::MouseScroll) = handled
onpinch(::ModalBackdrop, ::Pinch) = handled

function _card!(v, key, body)
  c = _part!(Card, v, key)
  c.body = body
  c
end

function _backdrop!(v, key, color, act, inside=nothing)
  b = _part!(ModalBackdrop, v, key)
  b.color = color
  b.act = act
  b.inside = inside
  b
end

"""
Standalone inline text editor wrapping `UI.TextInput` for form fields and FreeText
annotations. Intercepts Return (single-line commit), Tab / ⇧Tab, and Esc, and
notifies `on_change` whenever the text mutates.
"""
@def mutable struct PDFInlineInput <: SemanticUI
  input::Any = nothing
  multiline::Bool = false
  font_size::Float64 = 12.0
  align::Symbol = :left
  last_text::String = ""
  on_change::Any = nothing
  on_commit::Any = nothing
  on_tab::Any = nothing
  on_escape::Any = nothing
end

function _pdf_span_font_family(font_name::AbstractString)::String
  raw = strip(String(font_name))
  isempty(raw) && return "Helvetica"
  # Strip PDF subset prefix like "AAAAAB+Helvetica"
  parts = split(raw, '+')
  clean = strip(parts[end])
  low = lowercase(clean)
  if occursin("helvetica", low)
    return "Helvetica"
  elseif occursin("arial", low)
    return "Arial"
  elseif occursin("times", low)
    return "Times"
  elseif occursin("georgia", low)
    return "Georgia"
  elseif occursin("courier", low)
    return "Courier"
  elseif occursin("menlo", low)
    return "Menlo"
  elseif occursin("mono", low) || occursin("consol", low)
    return MONO
  elseif occursin("serif", low) || occursin("garamond", low)
    return SERIF
  end
  SANS
end

function PDFInlineInput(text::AbstractString, multiline::Bool, font_size::Float64, align::Symbol;
                        font_family::String=SANS, color::Colorant=colorant"rgb(20,20,24)",
                        on_change=nothing, on_commit=nothing, on_tab=nothing, on_escape=nothing)
  s = String(text)
  f = PDFInlineInput(
    multiline=multiline,
    font_size=max(4.0, font_size),
    align=align,
    last_text=s,
    on_change=on_change,
    on_commit=on_commit,
    on_tab=on_tab,
    on_escape=on_escape,
  )
  ti = TextInput(
    text=s,
    cursor=length(s),
    anchor=0,
    font_family=font_family,
    font_size=px(clamp(font_size, 4.0, 96.0)),
    color=color,
    look=(_, inner) -> Row(
      width(grow=grow), height(grow=grow),
      padding(2px, 0px),
      align=Alignment.Center,
      justify=(align == :center ? Alignment.Center : align == :right ? Alignment.End : Alignment.Start),
      clip=true,
      inner
    )
  )
  f.input = _own!(f, ti)
  f
end

describe(f::PDFInlineInput) = begin
  if f.input !== nothing && f.input.text != f.last_text
    f.last_text = f.input.text
    f.on_change === nothing || f.on_change(f.last_text)
  end
  Box(width(grow=grow), height(grow=grow),
      background(RGBA(1.0, 1.0, 1.0, 1.0)),
      border(1px, :solid, colorant"rgb(26,115,232)"),
      radius(2px),
      f.input)
end

cursor(::PDFInlineInput) = :ibeam
focus(f::PDFInlineInput) = (f.input === nothing ? nothing : focus(f.input))

onkey(f::PDFInlineInput, e::KeyPress{Keys.mouse_left}) = (focus(f); handled)
onkey(::PDFInlineInput, ::KeyRelease{Keys.mouse_left}) = handled

onkey(f::PDFInlineInput, e::KeyPress{Keys.enter}) = begin
  mods = _mods(e.window)
  if !f.multiline || mods == (true, false, false, false)
    f.on_commit === nothing || f.on_commit(inline_text(f))
    return handled
  end
  nothing
end

onkey(f::PDFInlineInput, e::KeyPress{Keys.tab}) = begin
  mods = _mods(e.window)
  if mods == (false, false, false, false) || mods == (false, true, false, false)
    delta = mods[2] ? -1 : 1
    f.on_tab === nothing || f.on_tab(delta)
    return handled
  end
  nothing
end

onkey(f::PDFInlineInput, e::KeyPress{Keys.escape}) = begin
  if _unmod(e.window)
    f.on_escape === nothing || f.on_escape()
    return handled
  end
  nothing
end

# Inline editor protocol (extensible by `pdf/pdf_view.jl` for `small_editor`)
inline_text(ed::PDFInlineInput)::String = ed.input === nothing ? "" : ed.input.text
inline_text(ed::TextInput)::String = ed.text
inline_text(ed)::String = hasproperty(ed, :text) ? String(getproperty(ed, :text)) : ""

inline_set_text!(ed::PDFInlineInput, s::AbstractString) = begin
  if ed.input !== nothing
    ed.input.text = String(s)
    ed.input.cursor = ed.input.anchor = length(ed.input.text)
    ed.last_text = ed.input.text
  end
  ed
end
inline_set_text!(ed::TextInput, s::AbstractString) = (ed.text = String(s); ed.cursor = ed.anchor = length(ed.text); ed)

inline_focus!(ed::PDFInlineInput) = focus(ed)
inline_focus!(ed) = focus(ed)

function inline_is_focused(ed::PDFInlineInput, w)::Bool
  w === nothing && return false
  w.focus === ed || (ed.input !== nothing && w.focus === ed.input)
end
function inline_is_focused(ed, w)::Bool
  w === nothing && return false
  w.focus === ed
end

"Interactive Skia canvas rendering visible PDF pages and overlays."
@def mutable struct PDFCanvas <: SemanticUI
  of::Any = nothing
end

describe(::PDFCanvas) = Box(width(grow=grow), height(grow=grow))

function _draw_smooth_skia_stroke(ctx, pts::AbstractVector{NTuple{2,Float64}}, color_argb::UInt32, width_px::Float64)
  isempty(pts) && return
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_color(paint, color_argb)
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_STROKE)
  Skia.sk_paint_set_stroke_width(paint, Float32(max(1.0, width_px)))
  Skia.sk_paint_set_stroke_cap(paint, Skia.SK_STROKE_CAP_ROUND)
  Skia.sk_paint_set_stroke_join(paint, Skia.SK_STROKE_JOIN_ROUND)
  if length(pts) == 1
    Skia.sk_canvas_draw_point(ctx, Float32(pts[1][1]), Float32(pts[1][2]), paint)
  else
    path = Skia.sk_path_new()
    Skia.sk_path_move_to(path, Float32(pts[1][1]), Float32(pts[1][2]))
    for i in 2:(length(pts) - 1)
      mx = (pts[i][1] + pts[i + 1][1]) * 0.5
      my = (pts[i][2] + pts[i + 1][2]) * 0.5
      Skia.sk_path_quad_to(path, Float32(pts[i][1]), Float32(pts[i][2]), Float32(mx), Float32(my))
    end
    Skia.sk_path_line_to(path, Float32(pts[end][1]), Float32(pts[end][2]))
    Skia.sk_canvas_draw_path(ctx, path, paint)
    Skia.sk_path_delete(path)
  end
  Skia.sk_paint_delete(paint)
  nothing
end

"Interactive Skia drawing pad (420×130 coordinate space matching `blocks/signature.jl`)."
@def mutable struct SignaturePad <: SemanticUI
  of::Any = nothing
end

describe(pad::SignaturePad) = begin
  pal = _palette(pad.of)
  Box(fixed(px(Signatures.WIDE)), height(px(Signatures.TALL)), radius(8px),
      background(colorant"rgb(255,255,255)"), border(1px, :solid, pal.line),
      name="Signature Pad")
end

cursor(::SignaturePad) = :crosshair

function _sig_pad_local(v, pos)::NTuple{2,Float64}
  bx, by, bw, bh = v.sig_pad_rect
  sx = bw > 0.0 ? bw / Signatures.WIDE : 1.0
  sy = bh > 0.0 ? bh / Signatures.TALL : 1.0
  ((num(pos[1]) - bx) / sx, (num(pos[2]) - by) / sy)
end

draw(ctx, size, ui::ConcreteRect, pad::SignaturePad) = begin
  v = pad.of::PDFEditorView
  left, top, w, h = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  v.sig_pad_rect = (left, top, w, h)
  (w <= 0.0 || h <= 0.0) && return nothing
  sx = w / Signatures.WIDE
  sy = h / Signatures.TALL
  at(p) = (left + p[1] * sx, top + p[2] * sy)

  with_round_clip(ctx, ui.left, ui.top, ui.width, ui.height, 8px) do
    # Signature baseline and paper-form ✕ mark
    guide = Skia.sk_paint_new()
    Skia.sk_paint_set_antialias(guide, true)
    Skia.sk_paint_set_color(guide, 0xFFD0D5DD)
    Skia.sk_paint_set_style(guide, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(guide, 1f0)
    p1 = at((Signatures.EDGE, Signatures.LINE))
    p2 = at((Signatures.WIDE - Signatures.EDGE, Signatures.LINE))
    Skia.sk_canvas_draw_line(ctx, Float32(p1[1]), Float32(p1[2]), Float32(p2[1]), Float32(p2[2]), guide)
    Skia.sk_paint_set_color(guide, 0xFF98A2B3)
    Skia.sk_paint_set_stroke_width(guide, Float32(max(1.0, 1.4 * sx)))
    for (a, b) in Signatures.CROSS
      ca, cb = at(a), at(b)
      Skia.sk_canvas_draw_line(ctx, Float32(ca[1]), Float32(ca[2]), Float32(cb[1]), Float32(cb[2]), guide)
    end
    Skia.sk_paint_delete(guide)

    ink_argb = PDFRender.parse_hex_color(v.sig_draw_color, 1.0)
    sw = max(1.4, Signatures.INK * sx)
    for stroke in v.sig_draw_strokes
      _draw_smooth_skia_stroke(ctx, NTuple{2,Float64}[at(pt) for pt in stroke], ink_argb, sw)
    end
    if v.sig_draw_draft !== nothing && !isempty(v.sig_draw_draft)
      _draw_smooth_skia_stroke(ctx, NTuple{2,Float64}[at(pt) for pt in v.sig_draw_draft], ink_argb, sw)
    end
  end
  nothing
end

onkey(pad::SignaturePad, e::KeyPress{Keys.mouse_left}) = begin
  v = pad.of::PDFEditorView
  pt = _sig_pad_local(v, e.window.mouse)
  v.sig_draw_draft = NTuple{2,Float64}[pt]
  redraw_in!(v, 0)
  handled
end

onmouse(pad::SignaturePad, e::MouseMove) = begin
  v = pad.of::PDFEditorView
  v.sig_draw_draft === nothing && return nothing
  if !(Keys.mouse_left in e.window.keys)
    _finish_sig_pad_stroke!(v)
    return handled
  end
  pt = _sig_pad_local(v, e.position)
  if hypot(pt[1] - v.sig_draw_draft[end][1], pt[2] - v.sig_draw_draft[end][2]) >= 1.0
    push!(v.sig_draw_draft, pt)
    redraw_in!(v, 0)
  end
  handled
end

onkey(pad::SignaturePad, ::KeyRelease{Keys.mouse_left}) = begin
  v = pad.of::PDFEditorView
  _finish_sig_pad_stroke!(v)
  handled
end

function _finish_sig_pad_stroke!(v)
  pts = v.sig_draw_draft
  v.sig_draw_draft = nothing
  (pts === nothing || isempty(pts)) && return
  clean = length(pts) == 1 ? NTuple{2,Float64}[pts[1], pts[1]] : Sketches.simplify(pts, Signatures.SLACK)
  push!(v.sig_draw_strokes, clean)
  redraw_in!(v, 0)
  nothing
end

"Compact Skia preview widget for a saved drawn signature inside the Signature Picker."
@def mutable struct SavedSigPreview <: SemanticUI
  strokes::Vector{Vector{NTuple{2,Float64}}} = Vector{NTuple{2,Float64}}[]
  color::String = "#1a237e"
end

describe(::SavedSigPreview) = Box(fixed(180px), height(48px), radius(6px),
                                  background(colorant"rgb(255,255,255)"),
                                  border(1px, :solid, colorant"rgba(0,0,0,0.08)"))

draw(ctx, size, ui::ConcreteRect, p::SavedSigPreview) = begin
  left, top, w, h = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  (w <= 0.0 || h <= 0.0 || isempty(p.strokes)) && return nothing
  xmin = Inf; ymin = Inf; xmax = -Inf; ymax = -Inf
  for stroke in p.strokes
    for pt in stroke
      pt[1] < xmin && (xmin = pt[1])
      pt[2] < ymin && (ymin = pt[2])
      pt[1] > xmax && (xmax = pt[1])
      pt[2] > ymax && (ymax = pt[2])
    end
  end
  isfinite(xmin) || return nothing
  bw = max(xmax - xmin, 6.0)
  bh = max(ymax - ymin, 6.0)
  sc = min((w - 16.0) / bw, (h - 10.0) / bh)
  ox = left + (w - bw * sc) * 0.5
  oy = top + (h - bh * sc) * 0.5
  argb = PDFRender.parse_hex_color(p.color, 1.0)
  sw = clamp(Signatures.INK * min(sc, 0.7) * 1.1, 1.2, 2.4)
  with_round_clip(ctx, ui.left, ui.top, ui.width, ui.height, 6px) do
    for stroke in p.strokes
      pts = NTuple{2,Float64}[(ox + (pt[1] - xmin) * sc, oy + (pt[2] - ymin) * sc) for pt in stroke]
      _draw_smooth_skia_stroke(ctx, pts, argb, sw)
    end
  end
  nothing
end

"Exact Skia-drawn color swatch circle so the inner dot and outer selection ring share the exact same center."
@def mutable struct SwatchDot <: SemanticUI
  fill::RGBA{Float64} = RGBA(0.0, 0.0, 0.0, 1.0)
  ring::RGBA{Float64} = RGBA(0.0, 0.0, 0.0, 0.0)
  ring_width::Float64 = 0.0
  hairline::RGBA{Float64} = RGBA(0.0, 0.0, 0.0, 0.16)
  is_none::Bool = false
  size::px = 22px
end

describe(d::SwatchDot) = Box(fixed(d.size), height(d.size))

draw(ctx, size, ui::ConcreteRect, d::SwatchDot) = begin
  left, top, w, h = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  (w <= 0.0 || h <= 0.0) && return nothing
  cx = Float32(left + w * 0.5)
  cy = Float32(top + h * 0.5)
  r_outer = Float32(min(w, h) * 0.5 - 1.5)
  r_inner = Float32(max(2.0, r_outer - 3.2))

  # Outer selection / hover ring
  if d.ring_width > 0.0 && d.ring.alpha > 0.0
    p = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(p, true)
      Skia.sk_paint_set_style(p, Skia.sk_paint_style_t(1))
      Skia.sk_paint_set_stroke_width(p, Float32(d.ring_width))
      Skia.sk_paint_set_color(p, _color_to_argb(d.ring))
      Skia.sk_canvas_draw_circle(ctx, cx, cy, r_outer, p)
    finally
      Skia.sk_paint_delete(p)
    end
  end

  # Inner color fill circle
  pf = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(pf, true)
    Skia.sk_paint_set_style(pf, Skia.sk_paint_style_t(0))
    Skia.sk_paint_set_color(pf, _color_to_argb(d.fill))
    Skia.sk_canvas_draw_circle(ctx, cx, cy, r_inner, pf)
  finally
    Skia.sk_paint_delete(pf)
  end

  # Subtle hairline outline around inner dot
  if d.hairline.alpha > 0.0
    ph = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(ph, true)
      Skia.sk_paint_set_style(ph, Skia.sk_paint_style_t(1))
      Skia.sk_paint_set_stroke_width(ph, 0.9f0)
      Skia.sk_paint_set_color(ph, _color_to_argb(d.hairline))
      Skia.sk_canvas_draw_circle(ctx, cx, cy, r_inner, ph)
    finally
      Skia.sk_paint_delete(ph)
    end
  end

  # Centered diagonal red slash for "No fill"
  if d.is_none
    ps = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(ps, true)
      Skia.sk_paint_set_style(ps, Skia.sk_paint_style_t(1))
      Skia.sk_paint_set_stroke_width(ps, 1.4f0)
      Skia.sk_paint_set_stroke_cap(ps, Skia.SK_STROKE_CAP_ROUND)
      Skia.sk_paint_set_color(ps, _color_to_argb(colorant"rgb(211,47,47)"))
      delta = Float32(r_inner * 0.62)
      Skia.sk_canvas_draw_line(ctx, cx - delta, cy + delta, cx + delta, cy - delta, ps)
    finally
      Skia.sk_paint_delete(ps)
    end
  end
  nothing
end

# Two-tone 24x24 vector SVG symbols inspired by SolidCraft (`cad/ink.jl`): (accent_fill_svg, stroke_svg)
_glyph_ring(x, y, r) = "M$(x - r) $y a$r $r 0 1 0 $(2r) 0 a$r $r 0 1 0 $(-2r) 0 Z"
_glyph_oval(x, y, rx, ry) = "M$(x - rx) $y a$rx $ry 0 1 0 $(2rx) 0 a$rx $ry 0 1 0 $(-2rx) 0 Z"

const PDF_GLYPHS = Dict{String,NTuple{2,String}}(
  "select"    => ("M6 4 L18 12.5 L12.5 13.5 L9.5 19 Z", "M6 4 L18 12.5 L12.5 13.5 L9.5 19 Z"),
  "highlight" => ("M4 16.5 H20 V20 H4 Z", "M13.5 4.5 L18.5 9.5 L11 17 H6 V12 Z M4 20 H20"),
  "underline" => ("M5 19 H19 V20.8 H5 Z", "M7.5 5 V12 A4.5 4.5 0 0 0 16.5 12 V5 M5 19.5 H19"),
  "strikeout" => ("", "M4 12 H20 M16 7.2 C15.2 5.4 13.8 4.8 11.8 4.8 C9.4 4.8 8 6.0 8 7.6 C8 8.8 8.7 9.6 10.2 10.2 M14.8 14.2 C15.6 14.8 16 15.6 16 16.6 C16 18.4 14.3 19.4 11.8 19.4 C9.6 19.4 8.2 18.5 7.5 17"),
  "freetext"  => ("", "M6 6 H18 M12 6 V19 M9.5 19 H14.5"),
  "note"      => ("M15 15 H20 L15 20 Z", "M5 4 H19 V15 L14 20 H5 Z M14 20 V15 H19 M8.5 9 H15.5 M8.5 12.5 H13"),
  "line"      => (_glyph_ring(5, 19, 1.8) * _glyph_ring(19, 5, 1.8), "M5 19 L19 5"),
  "arrow"     => ("M18.5 5.5 L12.5 6.2 L17.8 11.5 Z", "M5 19 L18.5 5.5 M11.5 5.5 H18.5 V12.5"),
  "rect"      => ("", "M4 6 H20 V18 H4 Z"),
  "oval"      => ("", _glyph_oval(12, 12, 8.5, 6.0)),
  "ink"       => ("", "M3.5 16.5 C7.5 4 13.5 22 20.5 7.5"),
  "eraser"    => ("M13.5 5.5 L19.5 11.5 L14 17 L8 11 Z", "M13.5 5.5 L19.5 11.5 L11.5 19.5 H7.5 L4.5 16.5 Z M8 11 L14 17 M11.5 19.5 H20"),
  "fill_text" => ("", "M5 6 H19 M12 6 V19 M9 19 H15 M17 14 V19"),
  "fill_check"=> ("", "M5 12.5 L9.8 17.5 L19 7"),
  "fill_cross"=> ("", "M6 6 L18 18 M18 6 L6 18"),
  "fill_dot"  => (_glyph_ring(12, 12, 4.2), _glyph_ring(12, 12, 4.2)),
  "fill_date" => ("M4 5 H20 V9 H4 Z", "M4 5 H20 V19 H4 Z M4 9 H20 M8 3 V6 M16 3 V6"),
  "signature" => ("", "M4 18.5 H20 M5 14.5 C7 7 9.5 7 9.5 12.5 C9.5 15 11.5 15 13 11.5 C14 9 15.5 13.5 18.5 12.5"),
  "stamp"     => ("M5 15 H19 V19 H5 Z", "M5 15 H19 V19 H5 Z M10 15 V11 C8.5 10 8.5 6 12 6 C15.5 6 15.5 10 14 11 V15"),
  "image"     => ("M5 17 L9.5 11.5 L13 15 L15.5 12.5 L19 17 Z", "M4 5 H20 V19 H4 Z M5 17 L9.5 11.5 L13 15 L15.5 12.5 L19 17"),
  "edit_text" => ("M4 5 H14 V9 H4 Z", "M4 5 H20 M4 10 H16 M4 15 H13 M17 11 V19 M15.5 11 H18.5 M15.5 19 H18.5"),
  "redact"    => ("M4 7 H20 V17 H4 Z", "M4 7 H20 V17 H4 Z M7 17 L13 7 M12 17 L18 7"),
)

"Crisp 24x24 two-tone vector glyph rendered directly with Skia (SolidCraft style)."
@def mutable struct PDFGlyph <: SemanticUI
  name::String = ""
  size::px = 18px
  color::RGBA{Float64} = RGBA(0.2, 0.2, 0.2, 1.0)
  accent::RGBA{Float64} = RGBA(0.2, 0.45, 0.9, 1.0)
end

describe(g::PDFGlyph) = Box(fixed(g.size), height(g.size))

const PDF_GLYPH_PATHS = Dict{String,Tuple{Ptr{Skia.sk_path_t},Ptr{Skia.sk_path_t}}}()
const PDF_GLYPH_PAINT = Ref{Ptr{Skia.sk_paint_t}}(C_NULL)

__init__() = begin
  empty!(PDF_GLYPH_PATHS)
  PDF_GLYPH_PAINT[] = C_NULL
end

function _pdf_glyph_paths(name::String, fill_d::String, stroke_d::String)
  hit = get(PDF_GLYPH_PATHS, name, nothing)
  hit !== nothing && return hit
  fp = if !isempty(fill_d)
    p = Skia.sk_path_new()
    Skia.sk_path_parse_svg_string(p, fill_d)
    p
  else
    Ptr{Skia.sk_path_t}(C_NULL)
  end
  sp = if !isempty(stroke_d)
    p = Skia.sk_path_new()
    Skia.sk_path_parse_svg_string(p, stroke_d)
    p
  else
    Ptr{Skia.sk_path_t}(C_NULL)
  end
  pair = (fp, sp)
  PDF_GLYPH_PATHS[name] = pair
  pair
end

draw(ctx, size, ui::ConcreteRect, g::PDFGlyph) = begin
  spec = get(PDF_GLYPHS, g.name, nothing)
  spec === nothing && return nothing
  left, top, w, h = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  s = min(w, h)
  s <= 0.0 && return nothing
  ox = left + (w - s) * 0.5
  oy = top + (h - s) * 0.5
  fill_d, stroke_d = spec
  fill_path, stroke_path = _pdf_glyph_paths(g.name, fill_d, stroke_d)
  on_main = Threads.threadid() == 1
  p = if on_main
    PDF_GLYPH_PAINT[] == C_NULL && (PDF_GLYPH_PAINT[] = Skia.sk_paint_new())
    PDF_GLYPH_PAINT[]
  else
    Skia.sk_paint_new()
  end
  Skia.sk_canvas_save(ctx)
  try
    Skia.sk_canvas_translate(ctx, Float32(ox), Float32(oy))
    Skia.sk_canvas_scale(ctx, Float32(s / 24.0), Float32(s / 24.0))
    Skia.sk_paint_set_antialias(p, true)
    if fill_path != C_NULL
      Skia.sk_paint_set_style(p, Skia.sk_paint_style_t(0))
      fill_col = RGBA(g.accent.r, g.accent.g, g.accent.b, g.accent.alpha * 0.28)
      Skia.sk_paint_set_color(p, _color_to_argb(fill_col))
      Skia.sk_canvas_draw_path(ctx, fill_path, p)
    end
    if stroke_path != C_NULL
      Skia.sk_paint_set_style(p, Skia.sk_paint_style_t(1))
      lw = Float32(1.55 * min(1.0, 24.0 / max(s, 14.0) + 0.22))
      Skia.sk_paint_set_stroke_width(p, lw)
      Skia.sk_paint_set_stroke_cap(p, Skia.SK_STROKE_CAP_ROUND)
      Skia.sk_paint_set_stroke_join(p, Skia.sk_stroke_join_t(1))
      Skia.sk_paint_set_color(p, _color_to_argb(g.color))
      Skia.sk_canvas_draw_path(ctx, stroke_path, p)
    end
  finally
    Skia.sk_canvas_restore(ctx)
    on_main || Skia.sk_paint_delete(p)
  end
  nothing
end

"Interactive page thumbnail card supporting click, ⌘/⇧ multi-select, and drag-and-drop reorder."
@def mutable struct PageThumbCard <: SemanticUI
  of::Any = nothing
  page::Int = 1
  content::Any = nothing
end

describe(card::PageThumbCard) = card.content
cursor(::PageThumbCard) = :hand

onkey(card::PageThumbCard, e::KeyPress{Keys.mouse_left}) = begin
  v = card.of::PDFEditorView
  w = e.window
  pg = card.page
  cmd, shft, _, _ = _mods(w)
  if cmd
    if pg in v.selected_pages
      delete!(v.selected_pages, pg)
    else
      push!(v.selected_pages, pg)
    end
    v.page_anchor = pg
    redraw_in!(v, 0)
  elseif shft
    anchor = v.page_anchor > 0 ? v.page_anchor : v.current_page
    lo, hi = minmax(anchor, pg)
    empty!(v.selected_pages)
    for k in lo:hi
      push!(v.selected_pages, k)
    end
    redraw_in!(v, 0)
  else
    empty!(v.selected_pages)
    push!(v.selected_pages, pg)
    v.page_anchor = pg
    scroll_to_page!(v, pg)
    v.page_drag = (from=pg, start_y=num(w.mouse[2]), target=pg, moved=false)
  end
  handled
end

onmouse(card::PageThumbCard, e::MouseMove) = begin
  v = card.of::PDFEditorView
  pd = v.page_drag
  pd === nothing && return nothing
  if !(Keys.mouse_left in e.window.keys)
    _commit_page_drag!(v)
    return handled
  end
  my = num(e.position[2])
  if !pd.moved && abs(my - pd.start_y) < 10.0
    return handled
  end
  n = page_count(v)
  # Determine target page slot from card rects
  target = pd.from
  for k in 1:n
    c = get(v.parts, (:pg_card, k), nothing)
    r = c === nothing ? nothing : rect(c)
    r === nothing && continue
    mid_y = num(r.top) + num(r.height) * 0.5
    if my >= mid_y
      target = k
    end
  end
  if my < (let c1 = get(v.parts, (:pg_card, 1), nothing); r1 = c1 === nothing ? nothing : rect(c1); r1 === nothing ? my : num(r1.top) + num(r1.height) * 0.5 end)
    target = 1
  end
  v.page_drag = (from=pd.from, start_y=pd.start_y, target=clamp(target, 1, max(1, n)), moved=true)
  redraw_in!(v, 0)
  handled
end

onkey(card::PageThumbCard, ::KeyRelease{Keys.mouse_left}) = begin
  v = card.of::PDFEditorView
  _commit_page_drag!(v)
  handled
end

function _commit_page_drag!(v)
  pd = v.page_drag
  v.page_drag = nothing
  pd === nothing && return
  if pd.moved && pd.from != pd.target
    reorder_page!(v, pd.from, pd.target)
  end
  redraw_in!(v, 0)
  nothing
end

# ---------------------------------------------------------------------------
# `PDFEditorView` State
# ---------------------------------------------------------------------------

"""
Interactive PDF reader, form filler, annotator, and page editor (`SemanticUI`).

Open a document via `PDFEditorView(path="doc.pdf")` (auto-loads on first frame)
or call `load!(v)` explicitly. All mutations flow through `v.state::PDFCmd.EditState`.
"""
@def mutable struct PDFEditorView <: SemanticUI
  # Document & cache
  path::String = ""
  password::String = ""
  state::Union{Nothing,PDFCmd.EditState} = nothing
  disk_mtime::Float64 = 0.0
  cache::PDFRender.TileCache = PDFRender.TileCache()
  dirty_field_ids::Set{String} = Set{String}()

  # Viewport & layout
  view_mode::Symbol = :scroll          # :scroll, :single, :spread
  zoom::Float64 = 1.0                  # 0.25 .. 6.0
  fit_mode::Symbol = :width            # :width, :page, :custom
  scroll_x::Float64 = 0.0
  scroll_y::Float64 = 0.0
  current_page::Int = 1
  page_layouts::Vector{PageLayout} = PageLayout[]
  layout_key::Any = nothing
  canvas_rect::NTuple{4,Float64} = (0.0, 0.0, 800.0, 600.0)
  content_size::NTuple{2,Float64} = (0.0, 0.0)
  effective_scale::Float64 = 1.0
  pan_grab::Any = nothing
  last_moved::Float64 = 0.0

  # Chrome & panels (quiet by default)
  toolbar_open::Bool = false
  mode::Symbol = :view                 # :view, :fill, :annotate, :sign, :pages, :edit
  tool::Symbol = :select
  sidebar_open::Bool = false
  sidebar_tab::Symbol = :pages         # :pages, :toc, :notes
  inspector_open::Bool = false
  show_form_tint::Bool = true
  form_bar_dismissed::Bool = false

  # Form filling, annotation editing & text selection
  active_field_id::String = ""
  active_annot_id::String = ""
  selected_annot_id::String = ""
  selected_redaction_id::String = ""
  selected_text_edit_id::String = ""
  active_text_edit_span::Union{Nothing,PDFDoc.TextSpan} = nothing
  active_text_edit_id::String = ""
  inline_editor::Any = nothing
  inline_bounds::Tuple{Float64,Float64,Float64,Float64} = (0.0, 0.0, 0.0, 0.0)
  inline_page::Int = 0
  inline_pdf_rect::PDFDoc.Rect = PDFDoc.Rect()
  selection_page::Int = 0
  selection_text::String = ""
  selection_quads::Vector{PDFDoc.Rect} = PDFDoc.Rect[]
  selecting::Bool = false
  select_anchor::NTuple{2,Float64} = (0.0, 0.0)
  last_select_query::Float64 = 0.0
  last_click_time::Float64 = 0.0
  last_click_pos::NTuple{2,Float64} = (0.0, 0.0)

  # Find bar
  find_open::Bool = false
  find_query::String = ""
  find_input::Any = nothing
  search_hits::Vector{PDFDoc.SearchHit} = PDFDoc.SearchHit[]
  active_hit_idx::Int = 0

  # Locked PDF prompt
  unlock_input::Any = nothing
  unlock_error::String = ""

  # Shared tool properties (inspector & drawing tools)
  prop_color::String = "#ffeb3b"
  prop_fill_color::String = ""
  prop_text_color::String = "#111111"
  prop_font_name::String = "Helvetica"
  prop_font_size::Float64 = 12.0
  prop_stroke_width::Float64 = 2.0
  prop_opacity::Float64 = 1.0
  prop_stamp_label::String = "APPROVED"

  # Sidebar, Inspector, Signature Pad & Export Sheet state
  folded_outline::Set{String} = Set{String}()
  notes_filter::Symbol = :all          # :all, :notes, :fields
  page_anchor::Int = 0
  page_drag::Any = nothing
  annot_note_input::Any = nothing
  annot_note_id::String = ""
  annot_note_synced_text::String = ""

  sig_picker_open::Bool = false
  sig_picker_tab::Symbol = :saved      # :saved, :draw, :type
  sig_picker_target_field::Union{Nothing,PDFDoc.FormField} = nothing
  sig_picker_target_page::Int = 0
  sig_picker_target_pt::Union{Nothing,NTuple{2,Float64}} = nothing
  sig_draw_strokes::Vector{Vector{NTuple{2,Float64}}} = Vector{NTuple{2,Float64}}[]
  sig_draw_draft::Union{Nothing,Vector{NTuple{2,Float64}}} = nothing
  sig_draw_color::String = "#1a237e"
  sig_save_to_profile::Bool = true
  sig_label_input::Any = nothing
  sig_type_input::Any = nothing
  sig_pad_rect::NTuple{4,Float64} = (0.0, 0.0, 420.0, 130.0)

  export_sheet_open::Bool = false
  export_pw_input::Any = nothing

  # Background jobs, status, autofill profile & draft slots
  status_message::String = ""
  status_until::Float64 = 0.0
  error_message::String = ""
  bg_job::Any = nothing
  profile::Union{Nothing,PDFForms.PDFProfile} = nothing
  page_spans_cache::Dict{Int,Vector{PDFDoc.TextSpan}} = Dict{Int,Vector{PDFDoc.TextSpan}}()
  selected_pages::Set{Int} = Set{Int}()
  draft_page::Int = 0
  draft_stroke::Union{Nothing,Vector{NTuple{2,Float64}}} = nothing
  draft_rect::Union{Nothing,PDFDoc.Rect} = nothing
  draft_line::Union{Nothing,NTuple{4,Float64}} = nothing
  drag_state::Any = nothing
  parts::Dict{Any,Any} = Dict{Any,Any}()
end

PDFEditorView(path::AbstractString; kwargs...) = PDFEditorView(; path=String(path), kwargs...)

# ---------------------------------------------------------------------------
# Host Integration Hooks (Extensible by `pdf/pdf_view.jl` — No Global Refs)
# ---------------------------------------------------------------------------

"""
Render the document name or Ladder path breadcrumb inside the top bar within
width `room` on background color `ground`.
"""
function file_part(v, room, ground)
  pal = _palette(v)
  raw = isempty(v.path) ? "Untitled PDF" : basename(v.path)
  name = edited(v) ? raw * " — edited" : raw
  shown = elide(name, 13px, room)
  label(shown, 13px, color=pal.ink, weight="Medium")
end

"Left-side topbar inset reserved for macOS traffic lights when `crumb_in_page`."
corner_room(v) = 0px

"Vertical center line of window traffic lights when flush with the window top, or `nothing`."
button_line(v) = nothing

"Corner radii `(tl, tr, br, bl)` of the enclosing window or Agent Mode card, or `nothing`."
edge_rounds(v) = nothing

"What goes at the right end of the top bar, after Save, or `nothing`. In Ladder it's the ladder of its top bar, which goes to the file's other levels."
levels_button(v) = nothing

"""
Construct an inline text editor for active form fields and FreeText annotations.
Default uses `PDFInlineInput` (`UI.TextInput`); `pdf/pdf_view.jl` may specialize
this to Ladder's `small_editor`.
"""
function new_inline_editor(v, text::AbstractString, multiline::Bool,
                           font_size::Float64, align::Symbol;
                           on_change=nothing, on_commit=nothing,
                           on_tab=nothing, on_escape=nothing)
  sp = (v isa PDFEditorView) ? v.active_text_edit_span : nothing
  fam = sp === nothing ? SANS : _pdf_span_font_family(sp.font_name)
  col = (sp === nothing || isempty(strip(sp.color))) ? colorant"rgb(20,20,24)" : _hex_to_rgba(sp.color)
  PDFInlineInput(text, multiline, font_size, align;
                 font_family=fam, color=col,
                 on_change=on_change, on_commit=on_commit,
                 on_tab=on_tab, on_escape=on_escape)
end

"Open `pdf-profile.md` at `path` in the host editor. Default shows its path in the status banner."
function open_profile_file!(v, path::AbstractString)
  notify_user!(v, "Profile file: $(path)")
  nothing
end

# Per-view optional toast action (stored externally so hot-reload stays instant)
const _STATUS_TOAST_ACTIONS = WeakKeyDict{Any,Tuple{String,Any}}()

function _set_status_toast!(v, msg::AbstractString;
                            duration::Float64=3.0,
                            action_label::AbstractString="",
                            action=nothing)
  v.status_message = String(msg)
  dur = action === nothing ? max(0.5, duration) : max(6.0, duration)
  v.status_until = time() + dur
  if action !== nothing && !isempty(strip(action_label))
    _STATUS_TOAST_ACTIONS[v] = (String(action_label), action)
  else
    delete!(_STATUS_TOAST_ACTIONS, v)
  end
  redraw_in!(v, dur + 0.05)
  redraw_in!(v, 0)
  nothing
end

"Show a transient toast notification on `v`, with an optional clickable action link."
function notify_user!(v, msg::AbstractString;
                      duration::Float64=3.0,
                      action_label::AbstractString="",
                      action=nothing)
  _set_status_toast!(v, msg; duration=duration, action_label=action_label, action=action)
end

# ---------------------------------------------------------------------------
# Annotation Geometry, Page Organizer, Signature & Phase 2 Actions (Task 8)
# ---------------------------------------------------------------------------

function _selected_annot(v::PDFEditorView)::Union{Nothing,PDFDoc.Annot}
  doc = doc_of(v)
  (doc === nothing || isempty(v.selected_annot_id)) && return nothing
  idx = findfirst(a -> a.id == v.selected_annot_id, doc.annotations)
  idx === nothing ? nothing : doc.annotations[idx]
end

"Select an annotation by ID, clearing other object selections and opening the Inspector."
function _select_annot!(v::PDFEditorView, id::AbstractString; open_inspector::Bool=true)
  v.selected_annot_id = String(id)
  v.selected_redaction_id = ""
  v.selected_text_edit_id = ""
  !isempty(v.selected_annot_id) && open_inspector && (v.inspector_open = true)
  nothing
end

"Select a pending redaction by ID, clearing other object selections and opening the Inspector."
function _select_redaction!(v::PDFEditorView, id::AbstractString; open_inspector::Bool=true)
  v.selected_annot_id = ""
  v.selected_redaction_id = String(id)
  v.selected_text_edit_id = ""
  !isempty(v.selected_redaction_id) && open_inspector && (v.inspector_open = true)
  nothing
end

"Select a pending text edit by ID, clearing other object selections and opening the Inspector."
function _select_text_edit!(v::PDFEditorView, id::AbstractString; open_inspector::Bool=true)
  v.selected_annot_id = ""
  v.selected_redaction_id = ""
  v.selected_text_edit_id = String(id)
  !isempty(v.selected_text_edit_id) && open_inspector && (v.inspector_open = true)
  nothing
end

function _annot_pdf_bounds(a::PDFDoc.Annot)::Union{Nothing,PDFDoc.Rect}
  if !isempty(a.rect)
    return PDFDoc.normalize_rect(a.rect)
  elseif !isempty(a.quads)
    r = PDFDoc.union_rect(a.quads)
    return isempty(r) ? nothing : r
  elseif a.kind == :line || a.kind == :arrow
    lp = a.line_points
    (lp[1] == 0.0 && lp[2] == 0.0 && lp[3] == 0.0 && lp[4] == 0.0) && return nothing
    return PDFDoc.normalize_rect(lp[1], lp[2], lp[3], lp[4])
  elseif !isempty(a.strokes)
    minx, miny = Inf, Inf
    maxx, maxy = -Inf, -Inf
    any_pt = false
    for st in a.strokes, (px, py) in st
      any_pt = true
      px < minx && (minx = px); px > maxx && (maxx = px)
      py < miny && (miny = py); py > maxy && (maxy = py)
    end
    any_pt || return nothing
    return PDFDoc.normalize_rect(minx, miny, maxx, maxy)
  end
  nothing
end

function _annot_screen_bounds(v::PDFEditorView, a::PDFDoc.Annot)::Union{Nothing,NTuple{4,Float64}}
  b = _annot_pdf_bounds(a)
  b === nothing && return nothing
  sr = page_pdf_rect_to_screen(v, a.page, b)
  sr === nothing && return nothing
  rx, ry, rw, rh = sr
  if a.kind == :line || a.kind == :arrow || rw == 0.0 || rh == 0.0
    pad = max(4.0, a.stroke_width * v.effective_scale)
    if rw < pad
      rx -= (pad - rw) * 0.5
      rw = pad
    end
    if rh < pad
      ry -= (pad - rh) * 0.5
      rh = pad
    end
  end
  (rx, ry, rw, rh)
end

function _annot_kind_title(kind::Symbol)::String
  kind == :highlight ? "Highlight" :
  kind == :underline ? "Underline" :
  kind == :strikeout ? "Strikethrough" :
  kind == :freetext  ? "Text Box" :
  kind == :note      ? "Sticky Note" :
  kind == :ink       ? "Freehand Ink" :
  kind == :line      ? "Line" :
  kind == :arrow     ? "Arrow" :
  kind == :rect      ? "Rectangle" :
  kind == :oval      ? "Oval" :
  kind == :stamp     ? "Stamp" :
  kind == :image     ? "Image" :
  kind == :signature ? "Signature" :
  kind == :check     ? "Checkmark" :
  kind == :cross     ? "Cross Mark" :
  kind == :dot       ? "Dot Mark" :
  kind == :redact    ? "Redaction" : string(kind)
end

function _annot_kind_icon(kind::Symbol)::String
  kind in (:highlight, :underline, :strikeout) ? "pencil" :
  kind == :freetext ? "type" :
  kind == :note ? "sticky" :
  kind in (:ink, :signature) ? "pen" :
  kind == :rect ? "square" :
  kind == :oval ? "circle" :
  kind == :image ? "image" :
  kind in (:line, :arrow) ? "arrow-right" :
  kind == :check ? "check" : "file-earmark-text"
end

function _target_pages(v::PDFEditorView)::Vector{Int}
  n = page_count(v)
  n == 0 && return Int[]
  sel = sort!(Int[p for p in v.selected_pages if 1 <= p <= n])
  isempty(sel) ? Int[clamp(v.current_page, 1, n)] : sel
end

"Move 1-based page `from_page` to position `to_page` via `PDFCmd.reorder_pages!`."
function reorder_page!(v::PDFEditorView, from_page::Integer, to_page::Integer)::Bool
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return false
  n = length(doc.pages)
  f = clamp(Int(from_page), 1, n)
  t = clamp(Int(to_page), 1, n)
  f == t && return false
  commit_inline_edit!(v)
  order = collect(1:n)
  val = splice!(order, f)
  insert!(order, t, val)
  PDFCmd.reorder_pages!(v.state, order)
  empty!(v.page_spans_cache)
  v.selected_pages = Set{Int}([t])
  v.page_anchor = t
  scroll_to_page!(v, t)
  true
end

"Shift page `page` by `delta` (`-1` up, `+1` down) in the document."
function move_page!(v::PDFEditorView, page::Integer, delta::Integer)::Bool
  reorder_page!(v, page, Int(page) + Int(delta))
end

"Inspect `pdf_path` and insert all of its pages cleanly after `after_page` via `PDFCmd.insert_pdf_pages!`."
function insert_pdf_file!(v::PDFEditorView, pdf_path::AbstractString; after_page::Int=v.current_page)::Int
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return 0
  ap = abspath(String(pdf_path))
  isfile(ap) || (notify_user!(v, "File not found: $(basename(ap))"); return 0)
  commit_inline_edit!(v)
  other = try
    PDFBridge.inspect(ap)
  catch err
    notify_user!(v, "Could not read PDF: $(sprint(showerror, err))"; duration=4.0)
    return 0
  end
  if other.locked
    notify_user!(v, "Cannot insert password-locked PDF: $(basename(ap))"; duration=4.0)
    return 0
  end
  isempty(other.pages) && return 0
  new_pages = PDFDoc.PageInfo[]
  for p in other.pages
    pc = deepcopy(p)
    pc.source_path = ap
    pc.source_index = p.index
    pc.blank = false
    push!(new_pages, pc)
  end
  pos = clamp(after_page, 0, length(doc.pages)) + 1
  PDFCmd.insert_pdf_pages!(v.state, pos, new_pages; new_texts=other.page_texts)
  empty!(v.page_spans_cache)
  scroll_to_page!(v, pos)
  n_ins = length(new_pages)
  notify_user!(v, "Inserted $(n_ins) $(n_ins == 1 ? "page" : "pages") from $(basename(ap))")
  n_ins
end

"Rotate selected pages (or `v.current_page`) by `delta_deg` degrees clockwise."
function rotate_selected_pages!(v::PDFEditorView, delta_deg::Int=90)::Int
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return 0
  commit_inline_edit!(v)
  pages = _target_pages(v)
  isempty(pages) && return 0
  PDFCmd.batch!(v.state, "Rotate Pages") do
    for pg in pages
      PDFCmd.rotate_page!(v.state, pg, delta_deg)
    end
  end
  compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
  redraw_in!(v, 0)
  length(pages)
end

"Delete selected pages (or `v.current_page`), refusing to delete the last remaining page."
function delete_selected_pages!(v::PDFEditorView)::Int
  doc = doc_of(v)
  (doc === nothing || doc.locked || length(doc.pages) <= 1) && return 0
  commit_inline_edit!(v)
  pages = _target_pages(v)
  if isempty(pages) || length(pages) >= length(doc.pages)
    notify_user!(v, "Cannot delete all pages from document")
    return 0
  end
  n_del = PDFCmd.delete_pages!(v.state, pages)
  empty!(v.selected_pages)
  empty!(v.page_spans_cache)
  scroll_to_page!(v, clamp(pages[1], 1, page_count(v)))
  notify_user!(v, "Deleted $(n_del) $(n_del == 1 ? "page" : "pages")")
  n_del
end

"Extract selected pages (or `pages`) into a new standalone PDF at `out_path`."
function extract_selected_pages!(v::PDFEditorView, out_path::AbstractString;
                                 pages::Union{Nothing,AbstractVector{<:Integer}}=nothing)::Union{Nothing,String}
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return nothing
  commit_inline_edit!(v)
  n = length(doc.pages)
  target = pages === nothing ? _target_pages(v) : sort!(Int[Int(p) for p in pages if 1 <= p <= n])
  isempty(target) && return nothing
  out_abs = abspath(String(out_path))
  try
    if edited(v)
      mktempdir() do tmpdir
        staged = joinpath(tmpdir, "staged.pdf")
        PDFBridge.save_pdf(v.path, staged, doc; password=v.password)
        PDFBridge.extract_pages(staged, out_abs, target; password=v.password)
      end
    else
      PDFBridge.extract_pages(v.path, out_abs, target; password=v.password)
    end
    notify_user!(v, "Extracted $(length(target)) $(length(target) == 1 ? "page" : "pages") to $(basename(out_abs))")
    out_abs
  catch err
    notify_user!(v, "Extract failed: $(sprint(showerror, err))"; duration=5.0)
    nothing
  end
end

"Duplicate the currently selected annotation slightly offset on the same page."
function duplicate_selected_annot!(v::PDFEditorView)::Union{Nothing,PDFDoc.Annot}
  v.state === nothing && return nothing
  a = _selected_annot(v)
  a === nothing && return nothing
  cp = deepcopy(a)
  cp.id = ""
  dx, dy = 14.0, -14.0
  cp.rect = PDFDoc.Rect(cp.rect.x + dx, cp.rect.y + dy, cp.rect.w, cp.rect.h)
  if !isempty(cp.quads)
    cp.quads = [PDFDoc.Rect(q.x + dx, q.y + dy, q.w, q.h) for q in cp.quads]
  end
  if !isempty(cp.strokes)
    cp.strokes = [[(pt[1] + dx, pt[2] + dy) for pt in st] for st in cp.strokes]
  end
  if cp.kind in (:line, :arrow) || cp.line_points != (0.0, 0.0, 0.0, 0.0)
    x1, y1, x2, y2 = cp.line_points
    cp.line_points = (x1 + dx, y1 + dy, x2 + dx, y2 + dy)
  end
  added = PDFCmd.add_annot!(v.state, cp)
  _select_annot!(v, added.id)
  redraw_in!(v, 0)
  added
end

"Delete the currently selected annotation, pending redaction, or pending text edit."
function delete_selected_annot!(v::PDFEditorView)::Bool
  v.state === nothing && return false
  if !isempty(v.selected_annot_id)
    ok = PDFCmd.delete_annot!(v.state, v.selected_annot_id)
    v.selected_annot_id = ""
    v.annot_note_id = ""
    redraw_in!(v, 0)
    return ok
  elseif !isempty(v.selected_redaction_id)
    ok = PDFCmd.delete_redaction!(v.state, v.selected_redaction_id)
    v.selected_redaction_id = ""
    redraw_in!(v, 0)
    return ok
  elseif !isempty(v.selected_text_edit_id)
    ok = PDFCmd.delete_text_edit!(v.state, v.selected_text_edit_id)
    v.selected_text_edit_id = ""
    redraw_in!(v, 0)
    return ok
  end
  false
end

function _measure_image_size(path::AbstractString)::Tuple{Float64,Float64}
  ap = abspath(String(path))
  isfile(ap) || return (180.0, 120.0)
  try
    bytes = read(ap)
    if !isempty(bytes)
      sz = GC.@preserve bytes begin
        data = Skia.sk_data_new_with_copy(pointer(bytes), UInt64(length(bytes)))
        if data == C_NULL
          nothing
        else
          img = Skia.sk_image_new_from_encoded(data)
          Skia.sk_data_unref(data)
          if img == C_NULL
            nothing
          else
            w = Float64(Skia.sk_image_get_width(img))
            h = Float64(Skia.sk_image_get_height(img))
            Skia.sk_image_unref(img)
            (w > 0.0 && h > 0.0) ? (w, h) : nothing
          end
        end
      end
      sz !== nothing && return sz
    end
  catch
  end
  try
    key = Pictures.picture(ap)
    if key !== nothing
      nat = Pictures.natural(key)
      nat !== nothing && nat[1] > 0 && nat[2] > 0 && return nat
    end
  catch
  end
  (180.0, 120.0)
end

"""
Build a `vw × vh` view-space box anchored at `pdf_pt` (or page center when `nothing`),
clamped inside `display_size(pinfo)`, and convert back into unrotated PDF coordinates.
Handles 0°/90°/180°/270° rotated pages and crop boxes accurately.
"""
function _view_box_to_pdf_rect(pinfo::PDFDoc.PageInfo,
                               pdf_pt::Union{Nothing,NTuple{2,Float64}},
                               vw::Real, vh::Real;
                               center::Bool=true,
                               pad::Float64=8.0)::PDFDoc.Rect
  dw, dh = PDFDoc.display_size(pinfo)
  fw = min(Float64(vw), max(8.0, dw - 2.0 * pad))
  fh = min(Float64(vh), max(8.0, dh - 2.0 * pad))
  vx, vy = pdf_pt === nothing ? (dw * 0.5, dh * 0.5) : PDFDoc.pdf_to_view(pinfo, pdf_pt[1], pdf_pt[2])
  rx = center ? (vx - fw * 0.5) : vx
  ry = vy - fh * 0.5
  rx = clamp(rx, pad, max(pad, dw - fw - pad))
  ry = clamp(ry, pad, max(pad, dh - fh - pad))
  PDFDoc.view_rect_to_pdf(pinfo, PDFDoc.Rect(rx, ry, fw, fh))
end

"Insert an `:image` annotation from `img_path` onto `page`, preserving aspect ratio."
function insert_image!(v::PDFEditorView, img_path::AbstractString;
                       page::Int=v.current_page,
                       pt::Union{Nothing,NTuple{2,Float64}}=nothing,
                       max_side::Float64=220.0)::Union{Nothing,PDFDoc.Annot}
  doc = doc_of(v)
  (doc === nothing || doc.locked || isempty(doc.pages)) && return nothing
  ap = abspath(String(img_path))
  isfile(ap) || (notify_user!(v, "Image not found: $(basename(ap))"); return nothing)
  pg = clamp(page, 1, length(doc.pages))
  pinfo = doc.pages[pg]
  iw, ih = _measure_image_size(ap)
  sc = min(max_side / max(1.0, iw), max_side / max(1.0, ih), 1.0)
  w = max(24.0, iw * sc)
  h = max(24.0, ih * sc)
  r = _view_box_to_pdf_rect(pinfo, pt, w, h; center=true)
  a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
    kind=:image,
    page=pg,
    rect=r,
    image_path=ap,
    opacity=v.prop_opacity,
  ))
  _select_annot!(v, a.id)
  notify_user!(v, "Inserted image $(basename(ap))")
  redraw_in!(v, 0)
  a
end

function _markup_color_for(v::PDFEditorView, kind::Symbol)::String
  c = lowercase(strip(v.prop_color))
  if kind == :underline && (isempty(c) || c == "#ffeb3b")
    return "#1565c0"
  elseif kind == :strikeout && (isempty(c) || c == "#ffeb3b")
    return "#e53935"
  end
  isempty(c) ? "#ffeb3b" : v.prop_color
end

function _create_markup_from_selection!(v::PDFEditorView, kind::Symbol)::Union{Nothing,PDFDoc.Annot}
  v.state === nothing && return nothing
  (v.selection_page <= 0 || isempty(v.selection_quads)) && return nothing
  bounds = PDFDoc.union_rect(v.selection_quads)
  isempty(bounds) && return nothing
  a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
    kind=kind,
    page=v.selection_page,
    rect=bounds,
    quads=copy(v.selection_quads),
    text=v.selection_text,
    color=_markup_color_for(v, kind),
    opacity=(kind == :highlight ? min(v.prop_opacity, 0.45) : v.prop_opacity),
  ))
  clear_selection!(v)
  _select_annot!(v, a.id)
  redraw_in!(v, 0)
  a
end

function _erase_at!(v::PDFEditorView, page::Int, px_pdf::Float64, py_pdf::Float64; tol::Float64=8.0)::Bool
  doc = doc_of(v)
  doc === nothing && return false
  pt = (px_pdf, py_pdf)
  for i in length(doc.annotations):-1:1
    a = doc.annotations[i]
    a.page == page || continue
    a.kind in (:ink, :signature) || continue
    reach = tol + max(1.0, a.stroke_width) * 0.5
    hit = false
    for st in a.strokes
      if length(st) == 1
        hypot(pt[1] - st[1][1], pt[2] - st[1][2]) <= reach && (hit = true; break)
      else
        for k in 1:(length(st) - 1)
          if Sketches.apart(pt, st[k], st[k + 1]) <= reach
            hit = true
            break
          end
        end
      end
      hit && break
    end
    if hit
      aid = a.id
      PDFCmd.delete_annot!(v.state, aid)
      v.selected_annot_id == aid && (v.selected_annot_id = "")
      redraw_in!(v, 0)
      return true
    end
  end
  false
end

function _nudge_selected_annot!(v::PDFEditorView, vx_step::Float64, vy_step::Float64)::Bool
  doc = doc_of(v)
  a = _selected_annot(v)
  (doc === nothing || a === nothing || !(1 <= a.page <= length(doc.pages))) && return false
  pinfo = doc.pages[a.page]
  p0 = PDFDoc.view_to_pdf(pinfo, 0.0, 0.0)
  p1 = PDFDoc.view_to_pdf(pinfo, vx_step, vy_step)
  PDFCmd.move_annot!(v.state, a.id, p1[1] - p0[1], p1[2] - p0[2])
  redraw_in!(v, 0)
  true
end

# ---------------------------------------------------------------------------
# Left Sidebar (`describe_sidebar`, 220px, 3 tabs: Pages | TOC | Notes)
# ---------------------------------------------------------------------------

function _append_outline_items!(items::Vector{Any}, v::PDFEditorView, pal,
                                nodes::Vector{PDFDoc.OutlineNode}, depth::Int, prefix::String)
  for (i, node) in enumerate(nodes)
    key = isempty(prefix) ? string(i) : "$(prefix).$(i)"
    has_kids = !isempty(node.children)
    folded = key in v.folded_outline
    pg = node.page
    indent = px(6 + min(depth, 5) * 12)
    text_room = max(56px, px(152 - min(depth, 5) * 12))

    chev = if has_kids
      _press!(v, (:toc_fold, key); act=_ -> begin
        if key in v.folded_outline
          delete!(v.folded_outline, key)
        else
          push!(v.folded_outline, key)
        end
        redraw_in!(v, 0)
      end) do hov
        Box(width(16px), height(18px), radius(4px), Alignment.Center, justify=Alignment.Center,
            background(hov ? pal.hover : clear),
          Icon(folded ? "chevron-right" : "chevron-down", size=10px, color=pal.dim))
      end
    else
      Box(width(16px), height(18px))
    end

    row_btn = _press!(v, (:toc_item, key); act=_ -> scroll_to_page!(v, pg)) do hovered
      Row(width(grow=grow), padding(4px, 5px), radius(6px), Alignment.Center,
          background(hovered ? pal.hover : clear),
        Box(width(grow=grow), clip_x=true, label(elide(node.title, 12px, text_room), 12px, color=pal.ink)),
        Box(padding(4px, 0px, 0px, 0px), label(string(pg), 11px, color=pal.dim)))
    end

    push!(items, Row(width(grow=grow), padding(0px, 4px, 0px, indent), child_gap=2px, Alignment.Center,
                     chev, row_btn))
    if has_kids && !folded
      _append_outline_items!(items, v, pal, node.children, depth + 1, key)
    end
  end
  nothing
end

function _describe_sidebar_pages(v::PDFEditorView, pal, doc)
  n = page_count(v)
  items = Any[]
  pd = v.page_drag
  sb_scroll = _part!(() -> Scroll(width(grow=grow), height(grow=grow)), v, :sb_pages_scroll)
  thumb_w = 148.0
  # Virtualize page cards by scroll offset so large PDFs (>64 pages) don't thrash the thumbnail LRU every frame
  offset = num(sb_scroll.offset)
  vp = num(sb_scroll.viewport)
  vp > 0 || (vp = 800.0)
  vis_lo = offset - 320.0
  vis_hi = offset + vp + 320.0
  card_extra = 38.0   # vertical padding (16) + child_gap (4) + page pill row (~18)
  gap = 6.0
  y = 6.0             # top padding of outer Column
  lo = n + 1
  hi = 0
  above_h = 0.0
  below_h = 0.0
  for pg in 1:n
    pinfo = doc.pages[pg]
    dw, dh = PDFDoc.display_size(pinfo)
    ch = clamp(thumb_w * (dh / max(1.0, dw)), 56.0, 208.0) + card_extra
    if y + ch >= vis_lo && y <= vis_hi
      lo > pg && (lo = pg; above_h = max(0.0, y - 6.0))
      hi = pg
    elseif hi > 0
      below_h += ch + gap
    end
    y += ch + gap
  end
  if n > 0 && lo > hi
    lo = hi = clamp(v.current_page, 1, n)
    above_h = below_h = 0.0
  end
  above_h > 0 && push!(items, Box(width(grow=grow), height(px(max(0.0, above_h - gap)))))
  for pg in lo:hi
    pinfo = doc.pages[pg]
    dw, dh = PDFDoc.display_size(pinfo)
    thumb_h = clamp(thumb_w * (dh / max(1.0, dw)), 56.0, 208.0)

    is_sel = (pg in v.selected_pages) || (isempty(v.selected_pages) && pg == v.current_page)
    is_cur = (pg == v.current_page)

    thumb_key = pinfo.blank ? nothing : PDFRender.thumbnail_key(v.cache, doc, pg; wide=220)
    thumb_box = if thumb_key !== nothing
      Box(fixed(px(thumb_w)), height(px(thumb_h)), radius(4px), clip=true,
          border(is_sel ? 2px : 1px, :solid, is_sel ? pal.accent : pal.line),
          background(colorant"rgb(255,255,255)"),
        Image(thumb_key, fixed(px(thumb_w)), height(px(thumb_h))))
    else
      Box(fixed(px(thumb_w)), height(px(thumb_h)), radius(4px), Alignment.Center, justify=Alignment.Center,
          background(colorant"rgb(255,255,255)"),
          border(is_sel ? 2px : 1px, :solid, is_sel ? pal.accent : pal.line),
        label(pinfo.blank ? "Blank" : "Page $(pg)", 11px, color=pal.faint))
    end

    rot_badge = pinfo.rotation != 0 ? (
      Box(padding(4px, 1px), radius(4px), background(pal.hover),
        label("$(pinfo.rotation)°", 10px, color=pal.dim)),
    ) : ()

    move_btns = if is_cur && n > 1
      (
        _icon_btn!(v, (:pg_up, pg), "chevron-up", "Move Page Up";
                   act=_ -> move_page!(v, pg, -1), disabled=(pg <= 1), box_w=18px, box_h=18px, size=10px),
        _icon_btn!(v, (:pg_dn, pg), "chevron-down", "Move Page Down";
                   act=_ -> move_page!(v, pg, 1), disabled=(pg >= n), box_w=18px, box_h=18px, size=10px),
      )
    else
      ()
    end

    if pd !== nothing && pd.moved && pd.target == pg && pd.from != pg
      push!(items, Box(width(grow=grow), height(2px), radius(1px), background(pal.accent)))
    end

    card = _part!(() -> PageThumbCard(of=v, page=pg), v, (:pg_card, pg))
    card.of = v
    card.page = pg
    card.content = Column(width(grow=grow), padding(6px, 8px), child_gap=4px, radius(8px), Alignment.Center,
                          background(is_sel ? pal.select : clear),
      thumb_box,
      Row(fixed(px(thumb_w)), Alignment.Center, child_gap=4px,
        Box(padding(5px, 1px), radius(999px),
            background(is_cur ? pal.accent : pal.hover),
          label(string(pg), 10.5px, color=is_cur ? pal.on_accent : pal.dim, weight="Medium")),
        rot_badge...,
        Box(width(grow=grow)),
        move_btns...))
    push!(items, card)
  end
  below_h > 0 && push!(items, Box(width(grow=grow), height(px(max(0.0, below_h - gap)))))

  sel_pages = _target_pages(v)
  can_del = n > 1 && length(sel_pages) < n
  footer = Row(width(grow=grow), height(34px), padding(8px, 0px), child_gap=2px, Alignment.Center,
               border(1px, :solid, tint(pal.line, 0.65))[:top],
    _split_add_page_btn!(v, :sb_pg_add, "Page"; compact=true),
    Box(width(grow=grow)),
    _icon_btn!(v, :sb_pg_rot, "arrow-clockwise", "Rotate selected +90°";
               act=_ -> rotate_selected_pages!(v, 90), box_w=24px, box_h=24px, size=11px),
    _icon_btn!(v, :sb_pg_ext, "download", "Extract selected pages…";
               act=e -> begin
                 stem = isempty(v.path) ? "extracted" : splitext(basename(v.path))[1] * "-extracted"
                 out = choose_save_file(e.window, stem * ".pdf"; dir=(isempty(v.path) ? "" : dirname(v.path)))
                 out === nothing || extract_selected_pages!(v, out)
               end, box_w=24px, box_h=24px, size=11px),
    _icon_btn!(v, :sb_pg_del, "trash", "Delete selected pages";
               act=_ -> delete_selected_pages!(v), disabled=!can_del, box_w=24px, box_h=24px, size=11px))

  Column(width(grow=grow), height(grow=grow), Alignment.Start,
    reuse!(sb_scroll,
           Column(width(grow=grow), padding(6px), child_gap=6px, Alignment.Center, items...)),
    footer)
end

function _describe_sidebar_notes(v::PDFEditorView, pal, doc)
  filt_btn(f::Symbol, title::String) = _pill_button!(v, (:notes_filt, f), title;
                                                     active=(v.notes_filter == f),
                                                     act=_ -> (v.notes_filter = f; redraw_in!(v, 0)))

  filter_row = Row(width(grow=grow), padding(6px, 6px), child_gap=4px, Alignment.Center,
                   border(1px, :solid, pal.line)[:bottom],
    filt_btn(:all, "All"),
    filt_btn(:notes, "Notes"),
    filt_btn(:fields, "Fields"))

  items = Any[]
  if doc !== nothing && !doc.locked
    show_notes = v.notes_filter in (:all, :notes)
    show_fields = v.notes_filter in (:all, :fields)
    for pg in 1:length(doc.pages)
      pg_annots = show_notes ? [a for a in doc.annotations if a.page == pg] : PDFDoc.Annot[]
      pg_fields = show_fields ? [f for f in doc.fields if f.page == pg && f.kind != :button] : PDFDoc.FormField[]
      (isempty(pg_annots) && isempty(pg_fields)) && continue

      push!(items, Box(width(grow=grow), padding(6px, 6px, 2px, 6px),
                       label("Page $(pg)", 11px, color=pal.dim, weight="Semibold")))

      for a in pg_annots
        aid = a.id
        summary = !isempty(strip(a.text)) ? strip(a.text) :
                  !isempty(strip(a.stamp_label)) ? strip(a.stamp_label) :
                  _annot_kind_title(a.kind)
        is_sel = (v.selected_annot_id == aid)
        dot_col = _hex_to_rgba(a.color)
        row_p = _press!(v, (:sb_annot, aid); act=_ -> begin
          v.selected_annot_id = aid
          v.active_field_id = ""
          v.inspector_open = true
          b = _annot_pdf_bounds(a)
          b === nothing ? scroll_to_page!(v, pg) : scroll_to_rect!(v, pg, b)
          redraw_in!(v, 0)
        end) do hov
          Row(width(grow=grow), padding(6px, 5px), child_gap=6px, radius(6px), Alignment.Center,
              background(is_sel ? pal.select : hov ? pal.hover : clear),
            Box(fixed(8px), height(8px), radius(4px), background(dot_col),
                border(1px, :solid, colorant"rgba(0,0,0,0.18)")),
            Icon(_annot_kind_icon(a.kind), size=11px, color=pal.dim),
            Box(width(grow=grow), clip_x=true, label(elide(summary, 11.5px, 118px), 11.5px, color=pal.ink)),
            label("p.$(pg)", 10.5px, color=pal.faint))
        end
        del_btn = _icon_btn!(v, (:sb_annot_del, aid), "x", "Delete annotation";
                             act=_ -> begin
                               PDFCmd.delete_annot!(v.state, aid)
                               v.selected_annot_id == aid && (v.selected_annot_id = "")
                               redraw_in!(v, 0)
                             end, box_w=20px, box_h=20px, size=10px)
        push!(items, Row(width(grow=grow), child_gap=2px, Alignment.Center, row_p, del_btn))
      end

      for f in pg_fields
        fid = f.id
        fname = !isempty(strip(f.label)) ? strip(f.label) : (!isempty(strip(f.name)) ? strip(f.name) : f.id)
        fval = f.kind in (:checkbox, :radio) ? (f.checked ? "☑" : "☐") :
               (isempty(strip(f.value)) ? "—" : strip(f.value))
        is_act = (v.active_field_id == fid)
        row_p = _press!(v, (:sb_field, fid); act=_ -> begin
          v.selected_annot_id = ""
          v.active_field_id = fid
          scroll_to_rect!(v, pg, f.rect)
          if f.kind == :text && !f.read_only
            activate_field!(v, f)
          else
            redraw_in!(v, 0)
          end
        end) do hov
          Row(width(grow=grow), padding(6px, 5px), child_gap=6px, radius(6px), Alignment.Center,
              background(is_act ? pal.select : hov ? pal.hover : clear),
            Icon(f.kind in (:checkbox, :radio) ? "check2-square" : "input-cursor-text", size=11px, color=pal.accent),
            Column(width(grow=grow), Alignment.Start, clip_x=true,
              label(elide(fname, 11.5px, 134px), 11.5px, color=pal.ink),
              label(elide(fval, 10.5px, 134px), 10.5px, color=pal.dim)),
            label("p.$(pg)", 10.5px, color=pal.faint))
        end
        push!(items, row_p)
      end
    end
  end

  list_body = if isempty(items)
    msg = v.notes_filter == :fields ? "No form fields" :
          v.notes_filter == :notes ? "No annotations yet" : "No annotations or fields"
    Box(padding(14px), label(msg, 12px, color=pal.dim))
  else
    Scroll(width(grow=grow), height(grow=grow),
           Column(width(grow=grow), padding(6px), child_gap=2px, Alignment.Start, items...))
  end

  Column(width(grow=grow), height(grow=grow), Alignment.Start, filter_row, list_body)
end

# Smooth panel open/close animation state (stored externally so hot-reload stays instant)
const PANEL_ANIM_TIME = 0.24  # seconds, matching Ladder's SLIDE_TIME feel
const _PANEL_ANIMS = WeakKeyDict{PDFEditorView,Dict{Symbol,Tuple{Bool,Float64,Float64}}}()
const _SIDEBAR_COLLAPSED_W = WeakKeyDict{PDFEditorView,Float64}()
const _LAST_STRIP_MODE = WeakKeyDict{PDFEditorView,Symbol}()
const _RIBBON_COLLAPSED_W = WeakKeyDict{PDFEditorView,Float64}()
const _RIBBON_EXPANDED_W = WeakKeyDict{PDFEditorView,Dict{Symbol,Float64}}()

@inline function _ease_in_out_cubic(from::Float64, to::Float64, started::Float64, take::Float64)::Float64
  started <= 0.0 && return to
  u = (time() - started) / take
  u >= 1.0 && return to
  u <= 0.0 && return from
  e = u < 0.5 ? 4.0 * u^3 : 1.0 - (2.0 - 2.0 * u)^3 * 0.5
  from + (to - from) * e
end

function _panel_open_frac(v::PDFEditorView, key::Symbol, target::Bool;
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
      # Mark animation complete on this final resting frame
      st[key] = (target, to_val, 0.0)
    end
  end
  to_val
end

function _viewport_insets_animating(v::PDFEditorView)::Bool
  st = get(_PANEL_ANIMS, v, nothing)
  st === nothing && return false
  now_t = time()
  for key in (:inspector, :tool_strip)
    entry = get(st, key, nothing)
    entry === nothing && continue
    last_target, _, started = entry
    cur_target = key == :inspector ? v.inspector_open : _ribbon_has_tools(v)
    if cur_target != last_target || (started > 0.0 && (now_t - started) < PANEL_ANIM_TIME)
      return true
    end
  end
  false
end

"SolidCraft Browser-style collapsible floating Pages panel aligned top-left (animates smoothly)."
function describe_sidebar(v::PDFEditorView)
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return nothing
  pal = _palette(v)
  n = length(doc.pages)
  count_txt = n <= 1 ? "$(n)" : "$(v.current_page) / $(n)"

  over = _topbar_over(v)
  side = _tab_room(v)
  tab_r = _tab_round(v)
  corner = max(corner_room(v) - _panel_gap(v) - 1px, 0px)
  r_left = (_corner_round(v, 1), _panel_round(v), _panel_round(v), _panel_round(v))

  p = _panel_open_frac(v, :sidebar, v.sidebar_open)

  # Fully collapsed: compact pill hugging its content horizontally, vertically aligned with window controls & top toolbar
  if p <= 1e-3
    # Remember exact collapsed pill width so the opening transition starts seamlessly with zero jump
    if (sc = get(v.parts, :sidebar_card, nothing)) !== nothing
      sr = rect(sc)
      sr !== nothing && num(sr.width) > 40.0 && (_SIDEBAR_COLLAPSED_W[v] = Float64(num(sr.width)))
    end
    compact_btn = _press!(v, :pages_panel_title;
                          tip="Expand Pages",
                          act=_ -> (v.sidebar_open = true; redraw_in!(v, 0))) do hovered
      Row(height(26px), padding(8px, 0px), child_gap=6px, radius(tab_r), Alignment.Center,
          background(hovered ? pal.hover : clear),
        Icon("chevron-right", size=10px, color=(hovered ? pal.ink : pal.dim)),
        label("Pages", 12.5px, color=pal.ink, weight="Semibold"),
        label(count_txt, 11.5px, color=pal.dim))
    end
    return _card!(v, :sidebar_card,
      Row(_panel_look(v, pal, r_left)...,
          padding(over, side, over, corner > 0px ? 0px : side), child_gap=2px, align=Alignment.Center,
        (corner > 0px ? (Box(fixed(corner), height(26px)), _vsep(pal)) : ())...,
        compact_btn))
  end

  sb_w = max(SIDEBAR_W, corner > 0px ? corner + 132px : SIDEBAR_W)
  sb_w_f = Float64(num(sb_w))
  default_cw = Float64(num(corner)) + (corner > 0px ? 114.0 : 96.0)
  collapsed_w_f = clamp(get(_SIDEBAR_COLLAPSED_W, v, default_cw), 72.0, sb_w_f)
  cur_w_f = p >= 0.999 ? sb_w_f : (collapsed_w_f + (sb_w_f - collapsed_w_f) * p)

  title_btn = _press!(v, :pages_panel_title;
                      tip=(v.sidebar_open ? "Collapse Pages" : "Expand Pages"),
                      act=_ -> (v.sidebar_open = !v.sidebar_open; redraw_in!(v, 0))) do hovered
    Row(width(grow=grow), height(26px), padding(8px, 0px), child_gap=6px, radius(tab_r), Alignment.Center,
        background(hovered ? pal.hover : clear),
      Icon(v.sidebar_open ? "chevron-down" : "chevron-right", size=10px, color=(hovered ? pal.ink : pal.dim)),
      label("Pages", 12.5px, color=pal.ink, weight="Semibold"),
      Box(width(grow=grow)),
      label(count_txt, 11.5px, color=pal.dim))
  end
  header = Row(width(grow=grow),
               padding(over, side, over, corner > 0px ? 0px : side), child_gap=2px, align=Alignment.Center,
               border(1px, :solid, tint(pal.line, 0.7 * p))[:bottom],
    (corner > 0px ? (Box(fixed(corner), height(26px)), _vsep(pal)) : ())...,
    title_btn)

  tab_btn(tab::Symbol, title_str::String) = _pill_button!(v, (:sb_tab, tab), title_str;
                                                          active=(v.sidebar_tab == tab),
                                                          act=_ -> (v.sidebar_tab = tab; redraw_in!(v, 0)))

  # Estimate natural content height so the floating card hugs its items instead of stretching full height
  vh = v.canvas_rect[4] > 0.0 ? v.canvas_rect[4] : 760.0
  max_body_h = max(160.0, vh - 210.0)
  est_h = if v.sidebar_tab == :pages
    th_sum = 0.0
    for pg in 1:min(n, 20)
      dw, dh = PDFDoc.display_size(doc.pages[pg])
      th_sum += clamp(148.0 * (dh / max(1.0, dw)), 56.0, 208.0) + 40.0
    end
    th_sum + 48.0 # footer + padding
  elseif v.sidebar_tab == :toc
    isempty(doc.outline) ? 56.0 : max(80.0, length(doc.outline) * 30.0 + 20.0)
  else
    n_items = length(doc.annotations) + length(doc.fields)
    n_items == 0 ? 86.0 : max(110.0, n_items * 30.0 + 54.0)
  end
  body_h = clamp(est_h, 64.0, max_body_h)

  body = if v.sidebar_tab == :toc
    if isempty(doc.outline)
      Box(padding(14px), label("No table of contents", 12px, color=pal.dim))
    else
      items = Any[]
      _append_outline_items!(items, v, pal, doc.outline, 0, "")
      Scroll(width(grow=grow), height(grow=grow),
             Column(width(grow=grow), padding(6px), child_gap=2px, Alignment.Start, items...))
    end
  elseif v.sidebar_tab == :notes
    _describe_sidebar_notes(v, pal, doc)
  else
    _describe_sidebar_pages(v, pal, doc)
  end

  full_drawer = Column(fixed(sb_w), Alignment.Start,
    Row(width(grow=grow), height(32px), padding(6px, 0px), child_gap=4px, Alignment.Center,
        justify=Alignment.Center, border(1px, :solid, tint(pal.line, 0.55))[:bottom],
      tab_btn(:pages, "Pages"),
      tab_btn(:toc, "TOC"),
      tab_btn(:notes, "Notes")),
    Box(width(grow=grow), height(px(body_h)), Alignment.Start, body))

  drawer_slot = if p >= 0.999
    full_drawer
  else
    vis_h = (32.0 + body_h) * p
    Box(width(grow=grow), height(px(vis_h)), Alignment.Start, clip=true, full_drawer)
  end

  _card!(v, :sidebar_card,
    Column(fixed(px(cur_w_f)), _panel_look(v, pal, r_left)..., Alignment.Start,
      header,
      drawer_slot))
end

# ---------------------------------------------------------------------------
# Right Inspector (`describe_inspector`, 240px wide)
# ---------------------------------------------------------------------------

function _swatch_row(v::PDFEditorView, pal, key_prefix, current_hex::String, on_pick::Function;
                     include_none::Bool=false, colors=SWATCH_COLORS)
  cur_l = lowercase(strip(current_hex))
  hair = pal.dark ? RGBA(1.0, 1.0, 1.0, 0.24) : RGBA(0.0, 0.0, 0.0, 0.16)
  acc = convert(RGBA{Float64}, pal.accent)
  dim_ring = convert(RGBA{Float64}, pal.dim)
  swatches = Any[]
  if include_none
    on = isempty(cur_l)
    push!(swatches, _press!(v, (key_prefix, :none); tip="No fill", act=_ -> on_pick("")) do hov
      Box(fixed(22px), height(22px),
        SwatchDot(
          fill = convert(RGBA{Float64}, pal.bg),
          ring = on ? acc : (hov ? dim_ring : RGBA(0.0, 0.0, 0.0, 0.0)),
          ring_width = on ? 1.8 : (hov ? 1.2 : 0.0),
          hairline = hair,
          is_none = true,
          size = 22px,
        ))
    end)
  end
  for (hex, name) in colors
    on = (cur_l == lowercase(hex))
    rgba = _hex_to_rgba(hex)
    h = hex
    push!(swatches, _press!(v, (key_prefix, h); tip=name, act=_ -> on_pick(h)) do hov
      Box(fixed(22px), height(22px),
        SwatchDot(
          fill = rgba,
          ring = on ? acc : (hov ? dim_ring : RGBA(0.0, 0.0, 0.0, 0.0)),
          ring_width = on ? 1.8 : (hov ? 1.2 : 0.0),
          hairline = hair,
          is_none = false,
          size = 22px,
        ))
    end)
  end
  Row(width(grow=grow), child_gap=4px, Alignment.Center, swatches...)
end

function _section_heading(title::String, pal)
  Box(width(grow=grow), padding(4px, 0px, 2px, 0px),
    label(uppercase(title), 10px, color=pal.faint, weight="Semibold"))
end

function _hsep(pal)
  Box(width(grow=grow), height(1px), background(pal.line))
end

function commit_annot_note!(v::PDFEditorView)::Bool
  (v.state === nothing || v.annot_note_input === nothing || isempty(v.annot_note_id)) && return false
  idx = findfirst(a -> a.id == v.annot_note_id, v.state.doc.annotations)
  idx === nothing && return false
  txt = v.annot_note_input.text
  if v.state.doc.annotations[idx].text != txt
    PDFCmd.update_annot!(v.state, v.annot_note_id; text=txt)
    v.annot_note_synced_text = txt
    redraw_in!(v, 0)
    return true
  end
  v.annot_note_synced_text = txt
  false
end

"Render the collapsible right inspector panel (240px wide, animates smoothly)."
function describe_inspector(v::PDFEditorView)
  ip = _panel_open_frac(v, :inspector, v.inspector_open)
  ip <= 1e-3 && return nothing
  pal = _palette(v)
  doc = doc_of(v)
  sel = _selected_annot(v)

  sections = Any[]

  if sel !== nothing
    aid = sel.id
    push!(sections, Row(width(grow=grow), Alignment.Center,
      label(_annot_kind_title(sel.kind), 13px, color=pal.ink, weight="Semibold"),
      Box(width(grow=grow)),
      _icon_btn!(v, :insp_dup, "copy", "Duplicate annotation";
                 act=_ -> duplicate_selected_annot!(v), box_w=24px, box_h=24px, size=11px),
      _icon_btn!(v, :insp_del, "trash", "Delete annotation";
                 act=_ -> delete_selected_annot!(v), box_w=24px, box_h=24px, size=11px)))

    # Signature swapper when a placed signature is selected
    prof_insp = v.profile === nothing ? _ensure_profile!(v) : v.profile
    if _is_signature_annot(sel, prof_insp)
      push!(sections, _section_heading("Signature", pal))
      if !isempty(prof_insp.signatures)
        cur_sig_lbl = !isempty(strip(sel.stamp_label)) ? lowercase(strip(sel.stamp_label)) :
                      (let act_s = _active_signature(v); act_s === nothing ? "" : lowercase(strip(act_s.label)) end)
        sig_rows = Any[]
        for (si, sig_item) in enumerate(prof_insp.signatures)
          s_it = sig_item
          is_cur_sig = lowercase(strip(s_it.label)) == cur_sig_lbl
          push!(sig_rows, _press!(v, (:insp_swap_sig, si); tip="Swap to “$(s_it.label)”",
                                  act=_ -> _swap_selected_signature!(v, s_it)) do hov
            Row(width(grow=grow), height(28px), padding(8px, 0px), child_gap=6px, radius(6px), Alignment.Center,
                background(is_cur_sig ? pal.select : (hov ? pal.hover : clear)),
                border(1px, :solid, is_cur_sig ? pal.accent : tint(pal.line, 0.55)),
              Icon(is_cur_sig ? "check" : "pen", size=11px, color=(is_cur_sig ? pal.accent : pal.dim)),
              Box(width(grow=grow), clip_x=true,
                  label(s_it.label, 12px, color=pal.ink, weight=(is_cur_sig ? "Semibold" : "Medium"))),
              label(string(s_it.kind), 10.5px, color=pal.dim))
          end)
        end
        push!(sections, Column(width(grow=grow), child_gap=4px, Alignment.Start, sig_rows...))
      end
      push!(sections, _pill_button!(v, :insp_manage_sigs, "Manage Signatures…"; icon="pen",
                                    tip="Draw, type, or manage saved signatures",
                                    act=_ -> open_signature_picker!(v; target_page=0)))
    end

    # Color swatches
    push!(sections, _section_heading("Color", pal))
    push!(sections, _swatch_row(v, pal, :insp_col, sel.color,
                                hex -> (PDFCmd.update_annot!(v.state, aid; color=hex); redraw_in!(v, 0))))

    # Optional Fill color swatches for :rect, :oval, :freetext
    if sel.kind in (:rect, :oval, :freetext)
      fill_palette = (("#ffffff", "White"), SWATCH_COLORS[1:5]...)
      push!(sections, _section_heading("Fill", pal))
      push!(sections, _swatch_row(v, pal, :insp_fill, sel.fill_color,
                                  hex -> (PDFCmd.update_annot!(v.state, aid; fill_color=hex); redraw_in!(v, 0));
                                  include_none=true, colors=fill_palette))
    end

    # Font size & family for :freetext / :stamp
    if sel.kind in (:freetext, :stamp)
      fs = sel.font_size > 0 ? sel.font_size : 12.0
      cur_fam = isempty(sel.font_name) ? "Helvetica" : sel.font_name
      next_fam = FONT_FAMILIES[mod1(something(findfirst(==(cur_fam), FONT_FAMILIES), 1) + 1, length(FONT_FAMILIES))]
      push!(sections, _section_heading("Typography", pal))
      push!(sections, Row(width(grow=grow), child_gap=4px, Alignment.Center,
        _pill_button!(v, :insp_fs_dn, "A-"; tip="Decrease font size",
                      act=_ -> (PDFCmd.update_annot!(v.state, aid; font_size=max(6.0, fs - 2.0)); redraw_in!(v, 0))),
        Box(padding(4px, 0px), label("$(round(Int, fs))pt", 11.5px, color=pal.ink)),
        _pill_button!(v, :insp_fs_up, "A+"; tip="Increase font size",
                      act=_ -> (PDFCmd.update_annot!(v.state, aid; font_size=min(72.0, fs + 2.0)); redraw_in!(v, 0))),
        Box(width(grow=grow)),
        _pill_button!(v, :insp_fam, cur_fam; tip="Cycle font family",
                      act=_ -> (PDFCmd.update_annot!(v.state, aid; font_name=next_fam); redraw_in!(v, 0)))))
    end

    # Stroke width for drawing shapes
    if sel.kind in (:ink, :line, :arrow, :rect, :oval, :signature)
      push!(sections, _section_heading("Stroke Width", pal))
      sw_btns = [
        _pill_button!(v, (:insp_sw, sw), "$(round(Int, sw))pt";
                      active=isapprox(sel.stroke_width, sw; atol=0.25),
                      act=_ -> (PDFCmd.update_annot!(v.state, aid; stroke_width=sw); redraw_in!(v, 0)))
        for sw in STROKE_WIDTHS
      ]
      push!(sections, Row(width(grow=grow), child_gap=4px, Alignment.Center, sw_btns...))
    end

    # Opacity buttons
    push!(sections, _section_heading("Opacity", pal))
    op_btns = [
      _pill_button!(v, (:insp_op, op), "$(round(Int, op * 100))%";
                    active=isapprox(sel.opacity, op; atol=0.06),
                    act=_ -> (PDFCmd.update_annot!(v.state, aid; opacity=op); redraw_in!(v, 0)))
      for op in OPACITY_STEPS
    ]
    push!(sections, Row(width(grow=grow), child_gap=3px, Alignment.Center, op_btns...))

    # Editable comment / body text box for :note, :highlight, :underline, :strikeout, :freetext
    if sel.kind in (:note, :highlight, :underline, :strikeout, :freetext)
      if v.annot_note_input === nothing
        ti = TextInput(
          text=sel.text,
          cursor=length(sel.text),
          anchor=0,
          placeholder="Add comment or text…",
          font_family=SANS,
          font_size=12px,
          color=pal.ink,
          look=(_, inner) -> Row(width(grow=grow), height(grow=grow), padding(6px, 4px), Alignment.Start, clip=true, inner)
        )
        v.annot_note_input = _own!(v, ti)
        v.annot_note_id = aid
        v.annot_note_synced_text = sel.text
      else
        v.annot_note_input.color = pal.ink
        if v.annot_note_id != aid || sel.text != v.annot_note_synced_text
          v.annot_note_input.text = sel.text
          v.annot_note_input.cursor = v.annot_note_input.anchor = length(sel.text)
          v.annot_note_id = aid
          v.annot_note_synced_text = sel.text
        end
      end
      note_dirty = v.annot_note_input.text != sel.text
      push!(sections, Row(width(grow=grow), Alignment.Center,
        _section_heading(sel.kind == :freetext ? "Text" : "Comment", pal),
        Box(width(grow=grow)),
        (note_dirty ? (_pill_button!(v, :insp_note_apply, "Apply"; accent=true,
                                     tip="Apply comment edit  Enter",
                                     act=_ -> commit_annot_note!(v)),) : ())...))
      push!(sections, Box(width(grow=grow), height(58px), radius(6px),
                          background(pal.bg), border(1px, :solid, note_dirty ? pal.accent : pal.line),
                          v.annot_note_input))
    end
  else
    # Active tool defaults
    push!(sections, label("Tool Defaults", 13px, color=pal.ink, weight="Semibold"))

    push!(sections, _section_heading("Color", pal))
    push!(sections, _swatch_row(v, pal, :def_col, v.prop_color,
                                hex -> (v.prop_color = hex;
                                        v.tool in (:freetext, :fill_text, :fill_date) && (v.prop_text_color = hex);
                                        redraw_in!(v, 0))))

    next_fam = FONT_FAMILIES[mod1(something(findfirst(==(v.prop_font_name), FONT_FAMILIES), 1) + 1, length(FONT_FAMILIES))]
    push!(sections, _section_heading("Typography", pal))
    push!(sections, Row(width(grow=grow), child_gap=4px, Alignment.Center,
      _pill_button!(v, :def_fs_dn, "A-"; act=_ -> (v.prop_font_size = max(6.0, v.prop_font_size - 2.0); redraw_in!(v, 0))),
      Box(padding(4px, 0px), label("$(round(Int, v.prop_font_size))pt", 11.5px, color=pal.ink)),
      _pill_button!(v, :def_fs_up, "A+"; act=_ -> (v.prop_font_size = min(72.0, v.prop_font_size + 2.0); redraw_in!(v, 0))),
      Box(width(grow=grow)),
      _pill_button!(v, :def_fam, v.prop_font_name; act=_ -> (v.prop_font_name = next_fam; redraw_in!(v, 0)))))

    push!(sections, _section_heading("Stroke Width", pal))
    sw_btns = [
      _pill_button!(v, (:def_sw, sw), "$(round(Int, sw))pt";
                    active=isapprox(v.prop_stroke_width, sw; atol=0.25),
                    act=_ -> (v.prop_stroke_width = sw; redraw_in!(v, 0)))
      for sw in STROKE_WIDTHS
    ]
    push!(sections, Row(width(grow=grow), child_gap=4px, Alignment.Center, sw_btns...))

    push!(sections, _section_heading("Opacity", pal))
    op_btns = [
      _pill_button!(v, (:def_op, op), "$(round(Int, op * 100))%";
                    active=isapprox(v.prop_opacity, op; atol=0.06),
                    act=_ -> (v.prop_opacity = op; redraw_in!(v, 0)))
      for op in OPACITY_STEPS
    ]
    push!(sections, Row(width(grow=grow), child_gap=3px, Alignment.Center, op_btns...))

    if v.tool == :signature || v.mode == :sign
      prof_def = v.profile === nothing ? _ensure_profile!(v) : v.profile
      act_sig = _active_signature(v)
      push!(sections, _section_heading("Active Signature", pal))
      if isempty(prof_def.signatures)
        push!(sections, label("No saved signatures yet", 11.5px, color=pal.dim))
      else
        sig_rows = Any[]
        for (si, sig_item) in enumerate(prof_def.signatures)
          s_it = sig_item
          is_act = act_sig !== nothing && lowercase(strip(s_it.label)) == lowercase(strip(act_sig.label))
          push!(sig_rows, _press!(v, (:def_sig, si); tip="Use “$(s_it.label)” for Signature tool",
                                  act=_ -> (_set_active_signature!(v, s_it); v.tool = :signature; redraw_in!(v, 0))) do hov
            Row(width(grow=grow), height(28px), padding(8px, 0px), child_gap=6px, radius(6px), Alignment.Center,
                background(is_act ? pal.select : (hov ? pal.hover : clear)),
                border(1px, :solid, is_act ? pal.accent : tint(pal.line, 0.55)),
              Icon(is_act ? "check" : "pen", size=11px, color=(is_act ? pal.accent : pal.dim)),
              Box(width(grow=grow), clip_x=true,
                  label(s_it.label, 12px, color=pal.ink, weight=(is_act ? "Semibold" : "Medium"))),
              label(string(s_it.kind), 10.5px, color=pal.dim))
          end)
        end
        push!(sections, Column(width(grow=grow), child_gap=4px, Alignment.Start, sig_rows...))
      end
      push!(sections, _pill_button!(v, :def_manage_sigs, "Manage Signatures…"; icon="pen",
                                    tip="Draw, type, or manage saved signatures",
                                    act=_ -> open_signature_picker!(v; target_page=0)))
    end

    if v.tool == :stamp || v.mode == :sign
      push!(sections, _section_heading("Stamp Label", pal))
      row1 = [_pill_button!(v, (:def_stamp, lbl), lbl; active=(v.prop_stamp_label == lbl),
                            act=_ -> (v.prop_stamp_label = lbl; v.tool = :stamp; redraw_in!(v, 0)))
              for lbl in STAMP_LABELS[1:3]]
      row2 = [_pill_button!(v, (:def_stamp, lbl), lbl; active=(v.prop_stamp_label == lbl),
                            act=_ -> (v.prop_stamp_label = lbl; v.tool = :stamp; redraw_in!(v, 0)))
              for lbl in STAMP_LABELS[4:7]]
      push!(sections, Row(width(grow=grow), child_gap=4px, Alignment.Center, row1...))
      push!(sections, Row(width(grow=grow), child_gap=4px, Alignment.Center, row2...))
    end
  end

  # Autofill Profile & Quick Actions section
  push!(sections, _hsep(pal))
  push!(sections, _section_heading("Autofill Profile", pal))
  prof = v.profile === nothing ? _ensure_profile!(v) : v.profile
  has_profile_vals = any(val -> !isempty(strip(val)), values(prof.fields))
  if !has_profile_vals
    push!(sections, label("No autofill details saved yet", 11.5px, color=pal.dim))
  else
    shown_keys = isempty(prof.field_order) ? sort!(collect(keys(prof.fields))) : prof.field_order
    for k in shown_keys[1:min(4, length(shown_keys))]
      haskey(prof.fields, k) || continue
      val = strip(prof.fields[k])
      isempty(val) && continue
      push!(sections, Row(width(grow=grow), child_gap=6px, Alignment.Center,
        label(k * ":", 11px, color=pal.dim),
        Box(width(grow=grow), clip_x=true, label(elide(val, 11px, 145px), 11px, color=pal.ink))))
    end
  end
  push!(sections, Column(width(grow=grow), child_gap=4px, Alignment.Start,
    _pill_button!(v, :insp_edit_prof, "Edit Profile"; icon="person",
                  act=_ -> open_profile_file!(v, PDFForms.default_profile_path())),
    _pill_button!(v, :insp_fill_prof, "Fill from Profile"; icon="ui-checks-grid",
                  act=_ -> fill_from_profile!(v)),
    _pill_button!(v, :insp_detect, "Detect Flat Fields"; icon="search",
                  act=_ -> detect_flat_fields!(v))))

  # Document Actions section
  push!(sections, _hsep(pal))
  push!(sections, _section_heading("Document Actions", pal))
  is_locked = doc === nothing || doc.locked
  push!(sections, Column(width(grow=grow), child_gap=4px, Alignment.Start,
    _pill_button!(v, :insp_flat, "Save Flattened Copy…"; disabled=is_locked,
                  act=_ -> flatten_copy!(v)),
    _pill_button!(v, :insp_ocr, v.bg_job === nothing ? "Run OCR…" : "Running OCR…";
                  disabled=(is_locked || v.bg_job !== nothing),
                  act=_ -> run_ocr_async!(v)),
    _pill_button!(v, :insp_comp, "Compress PDF…"; disabled=is_locked,
                  act=_ -> compress_copy!(v)),
    _pill_button!(v, :insp_pw, "Password…"; icon="lock", disabled=(doc === nothing),
                  act=_ -> open_export_menu!(v))))

  # Fit the floating Inspector card to its content height, capping smoothly inside the viewport
  vh = v.canvas_rect[4] > 0.0 ? v.canvas_rect[4] : 760.0
  top_used = (_ribbon_has_tools(v) ? 80.0 : 44.0) + (v.find_open ? 42.0 : 0.0)
  max_body_h = max(140.0, vh - top_used - 36.0 - 64.0)

  card = _card!(v, :inspector_card,
    Column(fixed(INSPECTOR_W), _panel_look(v, pal, _panel_round(v))..., Alignment.Start,
      Row(width(grow=grow), height(36px), padding(0px, 12px, 0px, 12px), Alignment.Center,
          border(1px, :solid, tint(pal.line, 0.7))[:bottom],
        label("Inspector", 13px, color=pal.ink, weight="Semibold"),
        Box(width(grow=grow)),
        _icon_btn!(v, :insp_close, "x", "Close Inspector";
                   act=_ -> (v.inspector_open = false; redraw_in!(v, 0)), box_w=22px, box_h=22px, size=11px)),
      Scroll(width(grow=grow), height(max=px(max_body_h)),
             Column(width(grow=grow), padding(12px), child_gap=8px, Alignment.Start, sections...))))
  if ip >= 0.999
    return card
  end
  Box(fixed(px(Float64(num(INSPECTOR_W)) * ip)), Alignment.Start, clip=true, card)
end

# ---------------------------------------------------------------------------
# Signature Picker Modal & Programmatic Helpers
# ---------------------------------------------------------------------------

"Save a drawn signature (in 420×130 box coordinates) to `v.profile` (and `pdf-profile.md` if `persist=true`)."
function save_drawn_signature!(v::PDFEditorView, label::AbstractString,
                               strokes::Vector{Vector{NTuple{2,Float64}}};
                               color::AbstractString="#1a237e",
                               persist::Bool=true)::PDFForms.SavedSignature
  prof = _ensure_profile!(v)
  s = Signatures.Signature()
  s.name = get(prof.fields, "name", "")
  now_dt = Dates.now()
  for st in strokes
    isempty(st) && continue
    Signatures.sign!(s, NTuple{2,Float64}[(Float64(p[1]), Float64(p[2])) for p in st], now_dt)
  end
  saved = PDFForms.SavedSignature(
    label=String(strip(label)),
    kind=:drawn,
    signature=s,
    color=String(color)
  )
  stored = PDFForms.add_signature!(prof, saved)
  if persist
    try
      PDFForms.save_profile(prof)
    catch
    end
  end
  v.profile = prof
  stored
end

"Save a typed signature to `v.profile` (and `pdf-profile.md` if `persist=true`)."
function save_typed_signature!(v::PDFEditorView, label::AbstractString, text::AbstractString;
                               color::AbstractString="#1a237e",
                               font::AbstractString="Snell Roundhand",
                               persist::Bool=true)::PDFForms.SavedSignature
  prof = _ensure_profile!(v)
  saved = PDFForms.SavedSignature(
    label=String(strip(label)),
    kind=:typed,
    text=String(strip(text)),
    font=String(font),
    color=String(color)
  )
  stored = PDFForms.add_signature!(prof, saved)
  if persist
    try
      PDFForms.save_profile(prof)
    catch
    end
  end
  v.profile = prof
  stored
end

# Per-view currently selected signature label (stored externally so hot-reload stays instant)
const _ACTIVE_SIG_LABELS = WeakKeyDict{PDFEditorView,String}()

function _active_signature(v::PDFEditorView)::Union{Nothing,PDFForms.SavedSignature}
  prof = _ensure_profile!(v)
  isempty(prof.signatures) && return nothing
  lbl = get(_ACTIVE_SIG_LABELS, v, "")
  if !isempty(lbl)
    low = lowercase(strip(lbl))
    idx = findfirst(s -> lowercase(strip(s.label)) == low, prof.signatures)
    idx !== nothing && return prof.signatures[idx]
  end
  prof.signatures[1]
end

function _set_active_signature!(v::PDFEditorView, sig::PDFForms.SavedSignature)
  _ACTIVE_SIG_LABELS[v] = sig.label
  sig
end

function _is_signature_annot(a::Union{Nothing,PDFDoc.Annot}, prof=nothing)::Bool
  a === nothing && return false
  a.kind == :signature && return true
  if a.kind in (:image, :freetext) && !isempty(strip(a.stamp_label)) && prof !== nothing
    low = lowercase(strip(a.stamp_label))
    return any(s -> lowercase(strip(s.label)) == low, prof.signatures)
  end
  false
end

function _sig_inner_rect(r::PDFDoc.Rect)::PDFDoc.Rect
  pad = min(4.0, r.w * 0.12, r.h * 0.12)
  PDFDoc.Rect(r.x + pad, r.y + pad, max(4.0, r.w - 2.0 * pad), max(4.0, r.h - 2.0 * pad))
end

"Swap the currently selected placed signature annotation in-place to `sig` (single undo step)."
function _swap_selected_signature!(v::PDFEditorView, sig::PDFForms.SavedSignature)
  sel = _selected_annot(v)
  doc = doc_of(v)
  (sel === nothing || doc === nothing || v.state === nothing) && return nothing
  _set_active_signature!(v, sig)
  old_r = PDFDoc.normalize_rect(sel.rect)
  pg = sel.page
  op = sel.opacity

  # Re-fit box aspect ratio to the new signature around the existing center
  nat_w, nat_h = PDFForms.signature_natural_size(sig)
  target_h = clamp(old_r.h, 24.0, 96.0)
  target_w = clamp(target_h * (nat_w / max(nat_h, 1.0)), 24.0, 260.0)
  cx = old_r.x + old_r.w * 0.5
  cy = old_r.y + old_r.h * 0.5
  r = if 1 <= pg <= length(doc.pages)
    _view_box_to_pdf_rect(doc.pages[pg], (cx, cy), target_w, target_h; center=true)
  else
    PDFDoc.Rect(cx - target_w * 0.5, cy - target_h * 0.5, target_w, target_h)
  end

  if sig.kind == :drawn && !isempty(sig.signature.strokes) && sel.kind == :signature
    strokes = PDFForms.signature_strokes_in_rect(sig, _sig_inner_rect(r))
    a = PDFCmd.update_annot!(v.state, sel.id; rect=r, strokes=strokes, color=sig.color, stamp_label=sig.label)
    notify_user!(v, "Swapped signature to “$(sig.label)”")
    redraw_in!(v, 0)
    return a
  end

  new_annot = if sig.kind == :drawn && !isempty(sig.signature.strokes)
    PDFDoc.Annot(kind=:signature, page=pg, rect=r,
                 strokes=PDFForms.signature_strokes_in_rect(sig, _sig_inner_rect(r)),
                 color=sig.color, stroke_width=1.8, opacity=op, stamp_label=sig.label)
  elseif sig.kind == :image && !isempty(sig.image_path) && isfile(sig.image_path)
    PDFDoc.Annot(kind=:image, page=pg, rect=r,
                 image_path=sig.image_path, opacity=op, stamp_label=sig.label)
  elseif !isempty(sig.text)
    PDFDoc.Annot(kind=:freetext, page=pg, rect=r, text=sig.text, color=sig.color,
                 font_name="Times", font_size=clamp(r.h * 0.45, 14.0, 26.0),
                 opacity=op, stamp_label=sig.label)
  else
    return nothing
  end

  placed = nothing
  PDFCmd.batch!(v.state, "Swap Signature") do
    PDFCmd.delete_annot!(v.state, sel.id)
    placed = PDFCmd.add_annot!(v.state, new_annot)
  end
  if placed !== nothing
    _select_annot!(v, placed.id)
    notify_user!(v, "Swapped signature to “$(sig.label)”")
    redraw_in!(v, 0)
  end
  placed
end

"Handle selecting or creating a signature from the Signature modal."
function _commit_picked_signature!(v::PDFEditorView, sig::PDFForms.SavedSignature)
  _set_active_signature!(v, sig)
  if v.sig_picker_target_field !== nothing || v.sig_picker_target_pt !== nothing
    return _apply_saved_signature!(v, sig)
  end
  prof = v.profile === nothing ? _ensure_profile!(v) : v.profile
  sel = _selected_annot(v)
  if _is_signature_annot(sel, prof)
    return _swap_selected_signature!(v, sig)
  end
  v.tool = :signature
  notify_user!(v, "Active signature: “$(sig.label)”")
  redraw_in!(v, 0)
  sig
end

function _apply_saved_signature!(v::PDFEditorView, sig::PDFForms.SavedSignature;
                                 target_field::Union{Nothing,PDFDoc.FormField}=v.sig_picker_target_field,
                                 target_page::Int=v.sig_picker_target_page,
                                 target_pt::Union{Nothing,NTuple{2,Float64}}=v.sig_picker_target_pt)
  doc = doc_of(v)
  (doc === nothing || doc.locked || isempty(doc.pages)) && return nothing
  _set_active_signature!(v, sig)
  pg = target_field !== nothing ? target_field.page : clamp(target_page > 0 ? target_page : v.current_page, 1, length(doc.pages))
  pinfo = doc.pages[pg]

  rect = if target_field !== nothing
    PDFDoc.normalize_rect(target_field.rect)
  else
    nat_w, nat_h = PDFForms.signature_natural_size(sig)
    _view_box_to_pdf_rect(pinfo, target_pt, nat_w, nat_h; center=true)
  end

  if sig.kind == :drawn && !isempty(sig.signature.strokes)
    strokes = PDFForms.signature_strokes_in_rect(sig, target_field !== nothing ? rect : _sig_inner_rect(rect))
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:signature,
      page=pg,
      rect=rect,
      strokes=strokes,
      color=sig.color,
      stroke_width=1.8,
      stamp_label=sig.label,
    ))
    _select_annot!(v, a.id)
    notify_user!(v, "Placed signature “$(sig.label)”")
    redraw_in!(v, 0)
    return a
  elseif sig.kind == :image && !isempty(sig.image_path) && isfile(sig.image_path)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:image,
      page=pg,
      rect=rect,
      image_path=sig.image_path,
      stamp_label=sig.label,
    ))
    _select_annot!(v, a.id)
    notify_user!(v, "Placed signature image “$(sig.label)”")
    redraw_in!(v, 0)
    return a
  elseif !isempty(sig.text)
    if target_field !== nothing && !target_field.read_only
      if PDFCmd.set_field!(v.state, target_field.id, sig.text; by_id=true)
        target_field.synthetic || push!(v.dirty_field_ids, target_field.id)
      end
      notify_user!(v, "Signed as $(sig.text)")
      redraw_in!(v, 0)
      return target_field
    else
      a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
        kind=:freetext,
        page=pg,
        rect=rect,
        text=sig.text,
        color=sig.color,
        font_name="Times",
        font_size=clamp(rect.h * 0.45, 14.0, 26.0),
        stamp_label=sig.label,
      ))
      _select_annot!(v, a.id)
      notify_user!(v, "Placed signature “$(sig.text)”")
      redraw_in!(v, 0)
      return a
    end
  end
  nothing
end

"Programmatically place a saved signature (by `label`, or first saved signature) onto `page` inside `rect`."
function place_signature!(v::PDFEditorView, page::Integer, rect::PDFDoc.Rect;
                          label::AbstractString="",
                          sig::Union{Nothing,PDFForms.SavedSignature}=nothing)
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return nothing
  chosen = sig
  if chosen === nothing
    prof = _ensure_profile!(v)
    isempty(prof.signatures) && return nothing
    if isempty(strip(label))
      chosen = prof.signatures[1]
    else
      low = lowercase(strip(String(label)))
      idx = findfirst(s -> lowercase(strip(s.label)) == low, prof.signatures)
      chosen = idx === nothing ? prof.signatures[1] : prof.signatures[idx]
    end
  end
  pg = clamp(Int(page), 1, length(doc.pages))
  r = PDFDoc.normalize_rect(rect)
  if chosen.kind == :drawn && !isempty(chosen.signature.strokes)
    strokes = PDFForms.signature_strokes_in_rect(chosen, r)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:signature, page=pg, rect=r, strokes=strokes, color=chosen.color, stroke_width=1.8
    ))
    _select_annot!(v, a.id)
    redraw_in!(v, 0)
    return a
  elseif chosen.kind == :image && !isempty(chosen.image_path) && isfile(chosen.image_path)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:image, page=pg, rect=r, image_path=chosen.image_path
    ))
    _select_annot!(v, a.id)
    redraw_in!(v, 0)
    return a
  elseif !isempty(chosen.text)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:freetext, page=pg, rect=r, text=chosen.text, color=chosen.color,
      font_name="Times", font_size=clamp(r.h * 0.45, 14.0, 26.0)
    ))
    _select_annot!(v, a.id)
    redraw_in!(v, 0)
    return a
  end
  nothing
end

"Open the floating Signature Picker modal (Saved / Draw / Type tabs)."
function open_signature_picker!(v::PDFEditorView;
                                target_field::Union{Nothing,PDFDoc.FormField}=nothing,
                                target_page::Int=0,
                                target_pt::Union{Nothing,NTuple{2,Float64}}=nothing,
                                tab::Union{Nothing,Symbol}=nothing)
  v.state === nothing && return v
  commit_inline_edit!(v)
  prof = _ensure_profile!(v)
  v.export_sheet_open = false
  v.sig_picker_open = true
  v.sig_picker_target_field = target_field
  v.sig_picker_target_page = target_page > 0 ? target_page : (target_field !== nothing ? target_field.page : v.current_page)
  v.sig_picker_target_pt = target_pt
  v.sig_picker_tab = tab !== nothing ? tab : (isempty(prof.signatures) ? :draw : :saved)
  if v.sig_type_input === nothing
    default_name = get(prof.fields, "name", "")
    ti = TextInput(
      text=default_name,
      cursor=length(default_name),
      anchor=0,
      placeholder="Type your signature…",
      font_family=SANS,
      font_size=13px,
      color=colours.ink,
      look=(_, inner) -> Row(width(grow=grow), height(grow=grow), padding(8px, 0px), Alignment.Center, clip=true, inner)
    )
    v.sig_type_input = _own!(v, ti)
  elseif isempty(v.sig_type_input.text) && haskey(prof.fields, "name")
    v.sig_type_input.text = prof.fields["name"]
    v.sig_type_input.cursor = v.sig_type_input.anchor = length(v.sig_type_input.text)
  end
  if v.sig_label_input === nothing
    ti = TextInput(
      text="Default",
      cursor=7,
      anchor=0,
      placeholder="Signature label",
      font_family=SANS,
      font_size=12px,
      color=colours.ink,
      look=(_, inner) -> Row(width(grow=grow), height(grow=grow), padding(8px, 0px), Alignment.Center, clip=true, inner)
    )
    v.sig_label_input = _own!(v, ti)
  end
  redraw_in!(v, 0)
  v
end

function open_signature_picker!(v::PDFEditorView, field::Union{Nothing,PDFDoc.FormField}, w=nothing)
  open_signature_picker!(v; target_field=field, target_page=(field === nothing ? v.current_page : field.page))
end

function close_signature_picker!(v::PDFEditorView)
  v.sig_picker_open = false
  v.sig_draw_draft = nothing
  v.sig_picker_target_field = nothing
  v.sig_picker_target_pt = nothing
  redraw_in!(v, 0)
  v
end

function _describe_signature_picker(v::PDFEditorView, pal)
  v.sig_picker_open || return nothing
  prof = v.profile === nothing ? _ensure_profile!(v) : v.profile

  tab_btn(t::Symbol, title::String) = _pill_button!(v, (:sig_tab, t), title;
                                                    active=(v.sig_picker_tab == t),
                                                    act=_ -> (v.sig_picker_tab = t; redraw_in!(v, 0)))

  save_toggle = _press!(v, :sig_save_chk; act=_ -> (v.sig_save_to_profile = !v.sig_save_to_profile; redraw_in!(v, 0))) do hov
    Row(child_gap=6px, padding(4px, 3px), radius(6px), Alignment.Center, background(hov ? pal.hover : clear),
      Icon(v.sig_save_to_profile ? "check2-square" : "square", size=13px,
           color=v.sig_save_to_profile ? pal.accent : pal.dim),
      label("Save to Profile", 12px, color=pal.ink))
  end

  color_row = _swatch_row(v, pal, :sig_col, v.sig_draw_color,
                          hex -> (v.sig_draw_color = hex; redraw_in!(v, 0));
                          colors=SIG_COLORS)

  tab_body = if v.sig_picker_tab == :saved
    act_sig = _active_signature(v)
    cards = Any[]
    for (i, sig) in enumerate(prof.signatures)
      s = sig
      is_act = act_sig !== nothing && lowercase(strip(s.label)) == lowercase(strip(act_sig.label))
      preview = if s.kind == :drawn
        pv = _part!(() -> SavedSigPreview(), v, (:sig_prev, i))
        pv.strokes = s.signature.strokes
        pv.color = s.color
        pv
      elseif s.kind == :typed
        Box(fixed(180px), height(48px), radius(6px), Alignment.Center, justify=Alignment.Center,
            background(colorant"rgb(255,255,255)"), border(1px, :solid, pal.line), clip=true,
          Text(s.text, size=22px, family=isempty(s.font) ? "Snell Roundhand" : s.font,
               color=_hex_to_rgba(s.color), wrap=WrapMode.none))
      else
        Box(fixed(180px), height(48px), radius(6px), Alignment.Center, justify=Alignment.Center,
            background(colorant"rgb(255,255,255)"), border(1px, :solid, pal.line),
          label(elide(basename(s.image_path), 11.5px, 160px), 11.5px, color=pal.dim))
      end

      use_row = _press!(v, (:sig_use, i); act=_ -> begin
        _commit_picked_signature!(v, s)
        close_signature_picker!(v)
      end) do hov
        Row(width(grow=grow), padding(6px, 6px), child_gap=10px, radius(8px), Alignment.Center,
            background(is_act ? pal.select : (hov ? pal.hover : clear)),
            border(1px, :solid, (is_act || hov) ? pal.accent : pal.line),
          preview,
          Column(width(grow=grow), child_gap=5px, Alignment.Start,
            Row(child_gap=5px, Alignment.Center,
              label(s.label, 12.5px, color=pal.ink, weight=(is_act ? "Semibold" : "Medium")),
              (is_act ? (Icon("check", size=11px, color=pal.accent),) : ())...),
            label(string(s.kind), 11px, color=pal.dim)))
      end

      del_btn = _icon_btn!(v, (:sig_del, i), "x", "Delete saved signature";
                           act=_ -> begin
                             PDFForms.delete_signature!(prof, s.label)
                             try PDFForms.save_profile(prof) catch end
                             redraw_in!(v, 0)
                           end, box_w=24px, box_h=24px, size=11px)

      push!(cards, Row(width(grow=grow), child_gap=4px, Alignment.Center, use_row, del_btn))
    end

    list_el = if isempty(cards)
      Box(width(grow=grow), height(110px), Alignment.Center, justify=Alignment.Center,
        label("No saved signatures yet — draw or type one!", 12px, color=pal.dim))
    else
      Scroll(width(grow=grow), height(min=120px, max=210px),
             Column(width(grow=grow), child_gap=6px, Alignment.Start, cards...))
    end

    Column(width(grow=grow), child_gap=10px, Alignment.Start,
      list_el,
      Row(width(grow=grow), Alignment.Center,
        _pill_button!(v, :sig_import_img, "Import Image…"; icon="image",
                      act=e -> begin
                        p = choose_open_file(e.window; dir=(isempty(v.path) ? "" : dirname(v.path)),
                                             types=["png", "jpg", "jpeg", "webp", "tiff"])
                        if p !== nothing
                          sig_img = PDFForms.SavedSignature(label=splitext(basename(p))[1], kind=:image, image_path=abspath(p))
                          if v.sig_save_to_profile
                            PDFForms.add_signature!(prof, sig_img)
                            try PDFForms.save_profile(prof) catch end
                          end
                          _commit_picked_signature!(v, sig_img)
                          close_signature_picker!(v)
                        end
                      end),
        Box(width(grow=grow)),
        _pill_button!(v, :sig_go_draw, "Draw New"; accent=true,
                      act=_ -> (v.sig_picker_tab = :draw; redraw_in!(v, 0)))))

  elseif v.sig_picker_tab == :draw
    pad = _part!(() -> SignaturePad(of=v), v, :sig_pad)
    pad.of = v
    if v.sig_label_input === nothing
      ti = TextInput(
        text="Default",
        cursor=7,
        anchor=0,
        placeholder="Signature label",
        font_family=SANS,
        font_size=12px,
        color=pal.ink,
        look=(_, inner) -> Row(width(grow=grow), height(grow=grow), padding(8px, 0px), Alignment.Center, clip=true, inner)
      )
      v.sig_label_input = _own!(v, ti)
    else
      v.sig_label_input.color = pal.ink
    end
    has_strokes = !isempty(v.sig_draw_strokes) || (v.sig_draw_draft !== nothing && !isempty(v.sig_draw_draft))

    Column(width(grow=grow), child_gap=10px, Alignment.Start,
      pad,
      Row(width(grow=grow), child_gap=8px, Alignment.Center,
        label("Name:", 12px, color=pal.dim),
        Box(width(grow=grow), height(28px), radius(6px), background(pal.bg), border(1px, :solid, pal.line),
            v.sig_label_input)),
      Row(width(grow=grow), child_gap=8px, Alignment.Center,
        color_row,
        Box(width(grow=grow)),
        _pill_button!(v, :sig_clear, "Clear"; disabled=!has_strokes,
                      act=_ -> (empty!(v.sig_draw_strokes); v.sig_draw_draft = nothing; redraw_in!(v, 0)))),
      Row(width(grow=grow), child_gap=8px, Alignment.Center,
        save_toggle,
        Box(width(grow=grow)),
        _pill_button!(v, :sig_use_drawn, "Use Signature"; accent=true, disabled=!has_strokes,
                      act=_ -> begin
                        _finish_sig_pad_stroke!(v)
                        isempty(v.sig_draw_strokes) && return
                        lbl = v.sig_label_input === nothing ? "Default" : String(strip(v.sig_label_input.text))
                        sig_obj = if v.sig_save_to_profile
                          save_drawn_signature!(v, lbl, v.sig_draw_strokes; color=v.sig_draw_color, persist=true)
                        else
                          s = Signatures.Signature()
                          for st in v.sig_draw_strokes
                            Signatures.sign!(s, st, Dates.now())
                          end
                          PDFForms.SavedSignature(label=isempty(lbl) ? "Signature" : lbl, kind=:drawn,
                                                  signature=s, color=v.sig_draw_color)
                        end
                        _commit_picked_signature!(v, sig_obj)
                        empty!(v.sig_draw_strokes)
                        close_signature_picker!(v)
                      end)))

  else # :type
    if v.sig_type_input === nothing
      ti = TextInput(text=get(prof.fields, "name", ""), placeholder="Type your signature…",
                     font_family=SANS, font_size=13px, color=pal.ink,
                     look=(_, inner) -> Row(width(grow=grow), height(grow=grow), padding(8px, 0px), Alignment.Center, clip=true, inner))
      v.sig_type_input = _own!(v, ti)
    else
      v.sig_type_input.color = pal.ink
    end
    typed_txt = strip(v.sig_type_input.text)
    has_txt = !isempty(typed_txt)

    Column(width(grow=grow), child_gap=10px, Alignment.Start,
      Box(width(grow=grow), height(32px), radius(6px), background(pal.bg), border(1px, :solid, pal.line),
          v.sig_type_input),
      Box(fixed(px(Signatures.WIDE)), height(92px), radius(8px), Alignment.Center, justify=Alignment.Center,
          background(colorant"rgb(255,255,255)"), border(1px, :solid, pal.line), clip=true,
        Text(has_txt ? typed_txt : "Signature preview",
             size=30px, family="Snell Roundhand",
             color=has_txt ? _hex_to_rgba(v.sig_draw_color) : pal.faint,
             wrap=WrapMode.none)),
      Row(width(grow=grow), child_gap=8px, Alignment.Center, color_row),
      Row(width(grow=grow), child_gap=8px, Alignment.Center,
        save_toggle,
        Box(width(grow=grow)),
        _pill_button!(v, :sig_use_typed, "Use Signature"; accent=true, disabled=!has_txt,
                      act=_ -> begin
                        sig_obj = if v.sig_save_to_profile
                          save_typed_signature!(v, typed_txt, typed_txt; color=v.sig_draw_color, persist=true)
                        else
                          PDFForms.SavedSignature(label=typed_txt, kind=:typed, text=typed_txt, color=v.sig_draw_color)
                        end
                        _commit_picked_signature!(v, sig_obj)
                        close_signature_picker!(v)
                      end)))
  end

  modal = _card!(v, :sig_modal_card,
    Column(fixed(464px), padding(16px), child_gap=12px, radius(12px),
           background(pal.float), border(1px, :solid, pal.line), lifted, Alignment.Start,
      Row(width(grow=grow), child_gap=6px, Alignment.Center,
        Icon("pen", size=14px, color=pal.accent),
        label("Signature", 14px, color=pal.ink, weight="Semibold"),
        Box(width(grow=grow)),
        tab_btn(:saved, "Saved"),
        tab_btn(:draw, "Draw"),
        tab_btn(:type, "Type"),
        _icon_btn!(v, :sig_close, "x", "Close  Esc";
                   act=_ -> close_signature_picker!(v), box_w=24px, box_h=24px, size=11px)),
      tab_body))

  _backdrop!(v, :sig_backdrop, RGBA(0.0, 0.0, 0.0, 0.28), _ -> close_signature_picker!(v), modal)
end

# ---------------------------------------------------------------------------
# Phase 2 Direct Text Edit, Permanent Redaction & Export/Utilities Actions
# ---------------------------------------------------------------------------

"Mount the inline editor directly over baked PDF `span` on `page` for Phase 2 direct text editing."
function activate_text_edit!(v::PDFEditorView, page::Integer, span::PDFDoc.TextSpan;
                             existing_id::AbstractString="")
  v.state === nothing && return
  commit_inline_edit!(v)
  clear_selection!(v)
  v.active_field_id = ""
  v.active_annot_id = ""
  v.selected_annot_id = ""
  v.active_text_edit_span = deepcopy(span)
  v.active_text_edit_id = String(existing_id)
  scroll_to_rect!(v, page, span.rect)

  fs = max(4.0, (span.font_size > 0 ? span.font_size : 12.0) * v.effective_scale)
  ed = new_inline_editor(
    v, span.text, false, fs, :left;
    on_change = _ -> nothing,
    on_commit = _ -> (commit_inline_edit!(v); focus(_canvas(v)); nothing),
    on_tab = _ -> (commit_inline_edit!(v); focus(_canvas(v)); nothing),
    on_escape = () -> (cancel_inline_edit!(v); focus(_canvas(v)); nothing),
  )
  v.inline_editor = _own!(v, ed)
  v.inline_page = Int(page)
  v.inline_pdf_rect = PDFDoc.normalize_rect(span.rect)
  sync_inline_bounds!(v)
  inline_focus!(v.inline_editor)
  redraw_in!(v, 0)
  nothing
end

"""
Permanently apply all pending `doc.redactions` via `ContentEdit.apply_redactions!`,
reloading cleanly from disk and invalidating all caches. Returns `true` on success.
"""
function apply_redactions_now!(v::PDFEditorView)::Bool
  doc = doc_of(v)
  (doc === nothing || doc.locked || isempty(doc.redactions)) && return false
  commit_inline_edit!(v)
  pending = deepcopy(doc.redactions)
  n = length(pending)

  # Persist any unsaved form/annot/text changes first so redactions apply on latest content
  if edited(v)
    save!(v) || return false
  end

  try
    ContentEdit.apply_redactions!(v.path, v.path, pending; password=v.password)
    _evict_pictures_pdf!(v.path)
    PDFRender.clear_cache!(v.cache)
    load!(v; password=v.password)
    v.selected_redaction_id = ""
    notify_user!(v, "Applied $(n) permanent $(n == 1 ? "redaction" : "redactions")")
    redraw_in!(v, 0)
    true
  catch err
    msg = "Redaction failed: $(sprint(showerror, err))"
    v.error_message = msg
    notify_user!(v, msg; duration=5.0)
    false
  end
end

"Save the current PDF to a new path `out_path` and switch `v` to that file."
function save_as!(v::PDFEditorView, out_path::AbstractString)::Bool
  v.state === nothing && return false
  out_abs = abspath(String(out_path))
  ok = save!(v; out_path=out_abs)
  if ok
    v.path = out_abs
    v.state.doc.path = out_abs
    for (i, p) in enumerate(v.state.doc.pages)
      p.index = i
      p.source_index = i
      p.source_path = ""
      p.blank = false
    end
    if !isempty(v.state.doc.text_edits)
      empty!(v.state.doc.text_edits)
    end
    PDFCmd.mark_saved!(v.state)
    v.disk_mtime = isfile(out_abs) ? mtime(out_abs) : 0.0
    empty!(v.dirty_field_ids)
    empty!(v.page_spans_cache)
    notify_user!(v, "Saved as $(basename(out_abs))")
  end
  ok
end

function _encode_bgra_png(W::Int, H::Int, pixels::Vector{UInt32})::Vector{UInt8}
  Sys.isapple() || return UInt8[]
  GC.@preserve pixels begin
    with_pool() do
      cs = ccall((:CGColorSpaceCreateDeviceRGB, Pictures.CoreGraphics), Ptr{Cvoid}, ())
      ctx = ccall((:CGBitmapContextCreate, Pictures.CoreGraphics), Ptr{Cvoid},
                  (Ptr{Cvoid}, Csize_t, Csize_t, Csize_t, Csize_t, Ptr{Cvoid}, UInt32),
                  pointer(pixels), Csize_t(W), Csize_t(H), Csize_t(8), Csize_t(4 * W), cs, UInt32(2 | 8192))
      Pictures.release(cs)
      ctx == C_NULL && return UInt8[]
      cg = ccall((:CGBitmapContextCreateImage, Pictures.CoreGraphics), Ptr{Cvoid}, (Ptr{Cvoid},), ctx)
      Pictures.release(ctx)
      cg == C_NULL && return UInt8[]
      bytes = Pictures.png(cg)
      Pictures.release(cg)
      bytes
    end
  end
end

"Render `pages` (default: all pages) to PNG files in `out_dir` at `scale`. Returns written file paths."
function export_pages_png!(v::PDFEditorView, out_dir::AbstractString;
                           pages::Union{Nothing,AbstractVector{<:Integer}}=nothing,
                           scale::Real=2.0)::Vector{String}
  doc = doc_of(v)
  (doc === nothing || doc.locked || isempty(doc.pages)) && return String[]
  commit_inline_edit!(v)
  dir_abs = abspath(String(out_dir))
  mkpath(dir_abs)
  n = length(doc.pages)
  target = pages === nothing ? collect(1:n) : Int[Int(p) for p in pages if 1 <= p <= n]
  stem = isempty(v.path) ? "page" : splitext(basename(v.path))[1]
  written = String[]
  try
    for pg in target
      W, H, pixels = PDFRender.render_page_offscreen(
        doc, pg;
        scale=scale,
        dpr=1.0,
        cache=v.cache,
        show_form_tint=false,
        dirty_field_ids=v.dirty_field_ids,
      )
      bytes = _encode_bgra_png(W, H, pixels)
      isempty(bytes) && error("PNG encoding unavailable on this platform")
      out_file = joinpath(dir_abs, "$(stem)-page-$(lpad(pg, 3, '0')).png")
      write(out_file, bytes)
      push!(written, out_file)
    end
    notify_user!(v, "Exported $(length(written)) PNG $(length(written) == 1 ? "file" : "files")")
  catch err
    notify_user!(v, "PNG export failed: $(sprint(showerror, err))"; duration=5.0)
  end
  written
end

"""
Run Apple Vision OCR asynchronously on a background thread (`Threads.@spawn`).
Shows live progress in the toolbar while running, and reloads cleanly on completion
when polled by `poll_background!(v)`.
"""
function run_ocr_async!(v::PDFEditorView; pages=nothing)::Bool
  doc = doc_of(v)
  (doc === nothing || doc.locked) && (notify_user!(v, "Unlock PDF before running OCR"); return false)
  v.bg_job !== nothing && (notify_user!(v, "A background task is already running"); return false)
  commit_inline_edit!(v)
  if edited(v)
    save!(v) || return false
  end

  in_path = abspath(v.path)
  started_mtime = isfile(in_path) ? Float64(mtime(in_path)) : Float64(v.disk_mtime)
  pw = v.password
  pg_arg = pages === nothing ? nothing : collect(Int, pages)

  t = Threads.@spawn begin
    tmp_out = joinpath(dirname(in_path), ".$(basename(in_path)).ocr.$(getpid()).$(time_ns()).pdf")
    try
      res = PDFBridge.ocr_pdf(in_path, tmp_out; pages=pg_arg, password=pw)
      (res=res, tmp_out=tmp_out)
    catch
      isfile(tmp_out) && rm(tmp_out; force=true)
      rethrow()
    end
  end

  v.bg_job = (
    label = "Running OCR…",
    started = time(),
    task = t,
    on_done = (payload, err) -> begin
      if err !== nothing
        notify_user!(v, "OCR failed: $(sprint(showerror, err))"; duration=5.0)
      else
        res = payload.res
        tmp_out = payload.tmp_out
        same_doc = v.state !== nothing &&
                   !isempty(v.path) &&
                   abspath(v.path) == in_path &&
                   !edited(v) &&
                   isfile(in_path) &&
                   Float64(mtime(in_path)) == started_mtime
        if same_doc && isfile(tmp_out)
          try
            mv(tmp_out, in_path; force=true)
            _evict_pictures_pdf!(in_path)
            PDFRender.clear_cache!(v.cache)
            load!(v; password=v.password)
            n_pg = length(res.pages_ocr)
            notify_user!(v, "OCR complete: $(res.words_found) words on $(n_pg) $(n_pg == 1 ? "page" : "pages")")
          catch mv_err
            isfile(tmp_out) && rm(tmp_out; force=true)
            notify_user!(v, "OCR apply failed: $(sprint(showerror, mv_err))"; duration=5.0)
          end
        else
          isfile(tmp_out) && rm(tmp_out; force=true)
          notify_user!(v, "OCR skipped because the document changed"; duration=4.0)
        end
      end
      redraw_in!(v, 0)
      nothing
    end
  )
  notify_user!(v, "Running OCR in background…"; duration=2.0)
  redraw_in!(v, 0.1)
  true
end

"Write a compressed copy of the PDF (`<stem>-compressed.pdf` by default) via `PDFBridge.compress_pdf`."
function compress_copy!(v::PDFEditorView;
                        out_path::Union{Nothing,AbstractString}=nothing,
                        dpi::Real=150,
                        quality::Real=0.72)::Union{Nothing,String}
  doc = doc_of(v)
  (doc === nothing || doc.locked) && (notify_user!(v, "Unlock PDF before compressing"); return nothing)
  commit_inline_edit!(v)
  stem, ext = splitext(v.path)
  dest = out_path === nothing ? (stem * "-compressed" * (isempty(ext) ? ".pdf" : ext)) : String(out_path)
  dest_abs = abspath(dest)
  try
    res = if edited(v)
      mktempdir() do tmpdir
        staged = joinpath(tmpdir, "staged.pdf")
        PDFBridge.save_pdf(v.path, staged, doc; password=v.password)
        PDFBridge.compress_pdf(staged, dest_abs; dpi=dpi, quality=quality, password=v.password)
      end
    else
      PDFBridge.compress_pdf(v.path, dest_abs; dpi=dpi, quality=quality, password=v.password)
    end
    kb = max(1, round(Int, res.compressed_bytes / 1024))
    pct = res.original_bytes > 0 ? round(Int, (1.0 - res.compressed_bytes / res.original_bytes) * 100) : 0
    suffix = pct > 0 ? " (saved $(pct)%)" : ""
    notify_user!(v, "Compressed to $(kb) KB$(suffix): $(basename(dest_abs))")
    dest_abs
  catch err
    notify_user!(v, "Compress failed: $(sprint(showerror, err))"; duration=5.0)
    nothing
  end
end

"Encrypt `v.path` with `new_pw` using `PDFBridge.save_pdf`."
function set_password!(v::PDFEditorView, new_pw::AbstractString)::Bool
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return false
  pw_str = String(new_pw)
  isempty(pw_str) && (notify_user!(v, "Enter a non-empty password"); return false)
  commit_inline_edit!(v)
  try
    PDFBridge.save_pdf(v.path, v.path, doc; password=v.password, user_password=pw_str, owner_password=pw_str)
    v.password = pw_str
    doc.encrypted = true
    PDFCmd.mark_saved!(v.state)
    v.disk_mtime = isfile(v.path) ? mtime(v.path) : 0.0
    _evict_pictures_pdf!(v.path)
    PDFRender.invalidate_path!(v.cache, v.path)
    notify_user!(v, "Password protection enabled")
    redraw_in!(v, 0)
    true
  catch err
    notify_user!(v, "Set password failed: $(sprint(showerror, err))"; duration=5.0)
    false
  end
end

"Remove encryption from `v.path` using `PDFBridge.save_pdf`."
function remove_password!(v::PDFEditorView)::Bool
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return false
  commit_inline_edit!(v)
  try
    PDFBridge.save_pdf(v.path, v.path, doc; password=v.password, remove_password=true)
    v.password = ""
    doc.encrypted = false
    PDFCmd.mark_saved!(v.state)
    v.disk_mtime = isfile(v.path) ? mtime(v.path) : 0.0
    _evict_pictures_pdf!(v.path)
    PDFRender.invalidate_path!(v.cache, v.path)
    notify_user!(v, "Password protection removed")
    redraw_in!(v, 0)
    true
  catch err
    notify_user!(v, "Remove password failed: $(sprint(showerror, err))"; duration=5.0)
    false
  end
end

# ---------------------------------------------------------------------------
# Export & Utilities Modal Sheet (`open_export_menu!`)
# ---------------------------------------------------------------------------

"Open the Export & Utilities modal sheet."
function open_export_menu!(v::PDFEditorView, w=nothing)
  v.sig_picker_open = false
  v.export_sheet_open = true
  if v.export_pw_input === nothing
    ti = TextInput(
      text="",
      placeholder="New password…",
      hidden=true,
      font_family=SANS,
      font_size=12.5px,
      color=colours.ink,
      look=(_, inner) -> Row(width(grow=grow), height(grow=grow), padding(8px, 0px), Alignment.Center, clip=true, inner)
    )
    v.export_pw_input = _own!(v, ti)
  end
  redraw_in!(v, 0)
  v
end

function close_export_menu!(v::PDFEditorView)
  v.export_sheet_open = false
  redraw_in!(v, 0)
  v
end

function _describe_export_sheet(v::PDFEditorView, pal)
  v.export_sheet_open || return nothing
  doc = doc_of(v)
  is_locked = doc === nothing || doc.locked
  is_encrypted = doc !== nothing && (doc.encrypted || !isempty(v.password))
  ocr_busy = v.bg_job !== nothing

  if v.export_pw_input !== nothing
    v.export_pw_input.color = pal.ink
  end

  action_row(key, icon::String, title::String, subtitle::String, act;
             shortcut::String="", disabled::Bool=false) =
    _press!(v, (:exp_act, key); act=act, disabled=disabled) do hov
      Row(width(grow=grow), padding(10px, 8px), child_gap=10px, radius(8px), Alignment.Center,
          background(hov ? pal.hover : clear),
        Box(fixed(30px), height(30px), radius(7px), Alignment.Center, justify=Alignment.Center,
            background(pal.strip),
          Icon(icon, size=14px, color=disabled ? pal.faint : pal.accent)),
        Column(width(grow=grow), child_gap=5px, Alignment.Start,
          Row(width(grow=grow), child_gap=8px, Alignment.Center,
            label(title, 12.5px, color=disabled ? pal.faint : pal.ink, weight="Medium"),
            Box(width(grow=grow)),
            (isempty(shortcut) ? () : (label(shortcut, 11.5px, color=pal.dim),))...),
          label(subtitle, 11px, color=pal.dim)))
    end

  dir0 = isempty(v.path) ? "" : dirname(v.path)
  stem0 = isempty(v.path) ? "document" : splitext(basename(v.path))[1]

  sheet = _card!(v, :exp_sheet_card,
    Column(fixed(412px), padding(16px), child_gap=10px, radius(12px),
           background(pal.float), border(1px, :solid, pal.line), lifted, Alignment.Start,
      Row(width(grow=grow), Alignment.Center,
        Icon("download", size=14px, color=pal.accent),
        Box(width(7px)),
        label("Export & Utilities", 14px, color=pal.ink, weight="Semibold"),
        Box(width(grow=grow)),
        _icon_btn!(v, :exp_close, "x", "Close  Esc";
                   act=_ -> close_export_menu!(v), box_w=24px, box_h=24px, size=11px)),
      Column(width(grow=grow), child_gap=2px, Alignment.Start,
        action_row(:save, "save", "Save", "Write changes back to $(basename(v.path))",
                   _ -> (save!(v); close_export_menu!(v)); shortcut=key_tip("⌘S"), disabled=is_locked),
        action_row(:save_as, "file-earmark-arrow-down", "Save As…", "Save a copy to a new file",
                   e -> begin
                     p = choose_save_file(e.window, stem0 * "-copy.pdf"; dir=dir0)
                     p === nothing && return
                     save_as!(v, p)
                     close_export_menu!(v)
                   end; shortcut=key_tip("⇧⌘S"), disabled=is_locked),
        action_row(:flatten, "file-earmark-pdf", "Save Flattened Copy…", "Bake form fields and annotations into page content",
                   e -> begin
                     p = choose_save_file(e.window, stem0 * "-flattened.pdf"; dir=dir0)
                     p === nothing && return
                     flatten_copy!(v; out_path=p)
                     close_export_menu!(v)
                   end; disabled=is_locked),
        action_row(:png, "image", "Export Pages as PNG…", "Render crisp 2× PNG images of every page",
                   e -> begin
                     d = choose_open_directory(e.window; dir=dir0)
                     d === nothing && return
                     export_pages_png!(v, d)
                     close_export_menu!(v)
                   end; disabled=is_locked),
        action_row(:ocr, "search", ocr_busy ? "Running OCR…" : "Run OCR (Searchable Text)",
                   "Recognize scanned text via Apple Vision in background",
                   _ -> (run_ocr_async!(v); close_export_menu!(v)); disabled=(is_locked || ocr_busy)),
        action_row(:compress, "file-earmark", "Compress PDF…", "Reduce file size while preserving vector pages",
                   e -> begin
                     p = choose_save_file(e.window, stem0 * "-compressed.pdf"; dir=dir0)
                     p === nothing && return
                     compress_copy!(v; out_path=p)
                     close_export_menu!(v)
                   end; disabled=is_locked)),
      _hsep(pal),
      Column(width(grow=grow), child_gap=8px, Alignment.Start,
        Row(width(grow=grow), child_gap=6px, Alignment.Center,
          Icon("lock", size=12px, color=pal.dim),
          label("Password Protection", 12px, color=pal.ink, weight="Medium")),
        Row(width(grow=grow), child_gap=6px, Alignment.Center,
          Box(width(grow=grow), height(30px), radius(6px), background(pal.bg), border(1px, :solid, pal.line),
              v.export_pw_input),
          _pill_button!(v, :exp_set_pw, "Set"; accent=true, disabled=is_locked,
                        act=_ -> begin
                          pw = v.export_pw_input === nothing ? "" : v.export_pw_input.text
                          if set_password!(v, pw) && v.export_pw_input !== nothing
                            v.export_pw_input.text = ""
                            v.export_pw_input.cursor = v.export_pw_input.anchor = 0
                          end
                        end),
          _pill_button!(v, :exp_rm_pw, "Remove"; disabled=(is_locked || !is_encrypted),
                        act=_ -> remove_password!(v))))))

  _backdrop!(v, :exp_backdrop, RGBA(0.0, 0.0, 0.0, 0.25), _ -> close_export_menu!(v), sheet)
end

# ---------------------------------------------------------------------------
# Canvas Interactive Tool Handlers (`on_canvas_tool_press!` / `_drag!` / `_release!`)
# ---------------------------------------------------------------------------

function _page_pdf_clamped(v::PDFEditorView, page::Int, lx::Float64, ly::Float64)::Union{Nothing,NTuple{2,Float64}}
  doc = doc_of(v)
  (doc === nothing || !(1 <= page <= length(doc.pages)) || v.effective_scale <= 0.0) && return nothing
  lay = _layout_for_page(v, page)
  lay === nothing && return nothing
  cx = lx + v.scroll_x
  cy = ly + v.scroll_y
  vx = (cx - lay.x) / v.effective_scale
  vy = (cy - lay.y) / v.effective_scale
  PDFDoc.view_to_pdf(doc.pages[page], vx, vy)
end

function _resize_rect_in_view(pinfo::PDFDoc.PageInfo, orig_pdf::PDFDoc.Rect, handle::Symbol,
                              cur_pdf_x::Float64, cur_pdf_y::Float64;
                              from::Union{Nothing,NTuple{2,Float64}}=nothing)::PDFDoc.Rect
  vr = PDFDoc.pdf_rect_to_view(pinfo, orig_pdf)
  vx, vy = PDFDoc.pdf_to_view(pinfo, cur_pdf_x, cur_pdf_y)
  x1, y1, x2, y2 = vr.x, vr.y, vr.x + vr.w, vr.y + vr.h
  # The handles sit outside the object (PDFRender.selection_frame), so the press is a few
  # points off the edge. Move the edge by the pointer's movement, not to the pointer.
  if from !== nothing
    fx, fy = PDFDoc.pdf_to_view(pinfo, from[1], from[2])
    vx += (handle in (:nw, :w, :sw) ? x1 : x2) - fx
    vy += (handle in (:nw, :n, :ne) ? y1 : y2) - fy
  end
  if handle in (:nw, :w, :sw); x1 = vx; end
  if handle in (:ne, :e, :se); x2 = vx; end
  if handle in (:nw, :n, :ne); y1 = vy; end
  if handle in (:sw, :s, :se); y2 = vy; end
  nx1, nx2 = minmax(x1, x2)
  ny1, ny2 = minmax(y1, y2)
  min_sz = 8.0
  if nx2 - nx1 < min_sz
    if handle in (:nw, :w, :sw)
      nx1 = nx2 - min_sz
    else
      nx2 = nx1 + min_sz
    end
  end
  if ny2 - ny1 < min_sz
    if handle in (:nw, :n, :ne)
      ny1 = ny2 - min_sz
    else
      ny2 = ny1 + min_sz
    end
  end
  pa = PDFDoc.view_to_pdf(pinfo, nx1, ny1)
  pb = PDFDoc.view_to_pdf(pinfo, nx2, ny2)
  PDFDoc.normalize_rect(pa[1], pa[2], pb[1], pb[2])
end

function _hit_text_span(spans::Vector{PDFDoc.TextSpan}, px_pdf::Float64, py_pdf::Float64; tol::Float64=3.0)::Union{Nothing,PDFDoc.TextSpan}
  best = nothing
  best_d = Inf
  for sp in spans
    r = PDFDoc.normalize_rect(sp.rect)
    isempty(r) && continue
    padded = PDFDoc.Rect(r.x - tol, r.y - tol, r.w + 2tol, r.h + 2tol)
    if PDFDoc.contains_point(padded, px_pdf, py_pdf)
      cx, cy = r.x + r.w * 0.5, r.y + r.h * 0.5
      d = hypot(px_pdf - cx, py_pdf - cy)
      if d < best_d
        best_d = d
        best = sp
      end
    end
  end
  best
end

function _restore_annot_geom!(doc::PDFDoc.Document, orig::PDFDoc.Annot)
  idx = findfirst(a -> a.id == orig.id, doc.annotations)
  idx === nothing && return nothing
  a = doc.annotations[idx]
  a.rect = orig.rect
  a.quads = copy(orig.quads)
  a.strokes = [copy(st) for st in orig.strokes]
  a.line_points = orig.line_points
  a
end

function _apply_live_move!(doc::PDFDoc.Document, orig::PDFDoc.Annot, dx::Float64, dy::Float64)
  idx = findfirst(a -> a.id == orig.id, doc.annotations)
  idx === nothing && return nothing
  a = doc.annotations[idx]
  if !isempty(orig.rect)
    a.rect = PDFDoc.Rect(orig.rect.x + dx, orig.rect.y + dy, orig.rect.w, orig.rect.h)
  end
  if !isempty(orig.quads)
    a.quads = PDFDoc.Rect[PDFDoc.Rect(q.x + dx, q.y + dy, q.w, q.h) for q in orig.quads]
  end
  if !isempty(orig.strokes)
    a.strokes = Vector{NTuple{2,Float64}}[[(pt[1] + dx, pt[2] + dy) for pt in st] for st in orig.strokes]
  end
  if orig.kind in (:line, :arrow)
    x1, y1, x2, y2 = orig.line_points
    a.line_points = (x1 + dx, y1 + dy, x2 + dx, y2 + dy)
  end
  a
end

function _apply_live_resize!(doc::PDFDoc.Document, orig::PDFDoc.Annot, orig_r::PDFDoc.Rect, nr::PDFDoc.Rect)
  idx = findfirst(a -> a.id == orig.id, doc.annotations)
  idx === nothing && return nothing
  a = doc.annotations[idx]
  a.rect = nr
  sx = orig_r.w > 1e-3 ? nr.w / orig_r.w : 1.0
  sy = orig_r.h > 1e-3 ? nr.h / orig_r.h : 1.0
  if orig.kind in (:line, :arrow)
    x1, y1, x2, y2 = orig.line_points
    nx1 = orig_r.w > 1e-3 ? nr.x + (x1 - orig_r.x) * sx : nr.x
    ny1 = orig_r.h > 1e-3 ? nr.y + (y1 - orig_r.y) * sy : nr.y
    nx2 = orig_r.w > 1e-3 ? nr.x + (x2 - orig_r.x) * sx : nr.x + nr.w
    ny2 = orig_r.h > 1e-3 ? nr.y + (y2 - orig_r.y) * sy : nr.y + nr.h
    a.line_points = (nx1, ny1, nx2, ny2)
  elseif !isempty(orig.strokes)
    a.strokes = Vector{NTuple{2,Float64}}[[(nr.x + (pt[1] - orig_r.x) * sx, nr.y + (pt[2] - orig_r.y) * sy) for pt in st] for st in orig.strokes]
  end
  a
end

"Handle canvas tool press (drawing, markup, stamp, image, signature, edit text, redact, and select drag/resize)."
function on_canvas_tool_press!(v::PDFEditorView, page::Int, px_pdf::Float64, py_pdf::Float64, w)::Bool
  doc = doc_of(v)
  (doc === nothing || doc.locked || !(1 <= page <= length(doc.pages))) && return false
  t = v.tool

  # 1. Select mode: start live move drag on selected annotation (no inner draft ghost box)
  if t == :select
    a = _selected_annot(v)
    if a !== nothing && a.page == page
      b = _annot_pdf_bounds(a)
      if b !== nothing
        v.drag_state = (
          kind = :move,
          annot_id = a.id,
          annot_kind = a.kind,
          page = page,
          orig_annot = deepcopy(a),
          orig_rect = b,
          orig_line = a.line_points,
          start_pdf = (px_pdf, py_pdf),
          cur_pdf = (px_pdf, py_pdf),
        )
        v.draft_page = 0
        v.draft_rect = nothing
        v.draft_line = nothing
        return true
      end
    end
    return false
  end

  # 2. Text markup tools (:highlight, :underline, :strikeout)
  if t in (:highlight, :underline, :strikeout)
    clear_selection!(v)
    v.selected_annot_id = ""
    v.selection_page = page
    v.select_anchor = (px_pdf, py_pdf)
    v.drag_state = (kind=:markup_select, tool=t, page=page, anchor=(px_pdf, py_pdf))
    redraw_in!(v, 0)
    return true
  end

  # 3. FreeText box (:freetext): click places 180×28pt, drag places custom box
  if t == :freetext
    v.selected_annot_id = ""
    v.draft_page = page
    v.draft_rect = PDFDoc.Rect(px_pdf, py_pdf, 0.0, 0.0)
    v.draft_line = nothing
    v.draft_stroke = nothing
    v.drag_state = (kind=:freetext_create, page=page, start_pdf=(px_pdf, py_pdf), cur_pdf=(px_pdf, py_pdf))
    redraw_in!(v, 0)
    return true
  end

  # 4. Sticky Note (:note): 24×24pt icon, selects, opens Inspector + note editor
  if t == :note
    r = _view_box_to_pdf_rect(doc.pages[page], (px_pdf, py_pdf), 24.0, 24.0; center=true)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:note, page=page, rect=r, text="",
      color=v.prop_color, opacity=v.prop_opacity,
    ))
    v.selected_annot_id = a.id
    v.inspector_open = true
    activate_annot_text!(v, a)
    return true
  end

  # 5. Shapes (:line, :arrow, :rect, :oval)
  if t in (:line, :arrow, :rect, :oval)
    v.selected_annot_id = ""
    v.draft_page = page
    v.draft_stroke = nothing
    if t in (:line, :arrow)
      v.draft_line = (px_pdf, py_pdf, px_pdf, py_pdf)
      v.draft_rect = nothing
    else
      v.draft_rect = PDFDoc.Rect(px_pdf, py_pdf, 0.0, 0.0)
      v.draft_line = nothing
    end
    v.drag_state = (kind=:shape, tool=t, page=page, start_pdf=(px_pdf, py_pdf), cur_pdf=(px_pdf, py_pdf))
    redraw_in!(v, 0)
    return true
  end

  # 6. Freehand Pen (:ink)
  if t == :ink
    v.selected_annot_id = ""
    v.draft_page = page
    v.draft_stroke = NTuple{2,Float64}[(px_pdf, py_pdf)]
    v.draft_rect = nothing
    v.draft_line = nothing
    v.drag_state = (kind=:ink, page=page)
    redraw_in!(v, 0)
    return true
  end

  # 7. Eraser (:eraser)
  if t == :eraser
    _erase_at!(v, page, px_pdf, py_pdf)
    v.drag_state = (kind=:eraser, page=page)
    return true
  end

  # 8. Stamp (:stamp)
  if t == :stamp
    raw_lbl = isempty(strip(v.prop_stamp_label)) ? "APPROVED" : strip(v.prop_stamp_label)
    lbl = uppercase(raw_lbl) == "DATE" ? Dates.format(Dates.today(), "yyyy-mm-dd") : uppercase(raw_lbl)
    sw = clamp(length(lbl) * 11.5 + 24.0, 96.0, 220.0)
    sh = 34.0
    r = _view_box_to_pdf_rect(doc.pages[page], (px_pdf, py_pdf), sw, sh; center=true)
    col = lowercase(strip(v.prop_color)) == "#ffeb3b" ? "#e53935" : v.prop_color
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:stamp, page=page, rect=r, stamp_label=lbl, text=lbl,
      color=col, font_name=v.prop_font_name, font_size=14.0, opacity=v.prop_opacity,
    ))
    _select_annot!(v, a.id)
    redraw_in!(v, 0)
    return true
  end

  # 9. Image (:image)
  if t == :image
    p = choose_open_file(w; dir=(isempty(v.path) ? "" : dirname(v.path)),
                         types=["png", "jpg", "jpeg", "webp", "tiff", "heic"])
    if p !== nothing
      insert_image!(v, p; page=page, pt=(px_pdf, py_pdf))
    else
      notify_user!(v, "Drop a PNG/JPG onto the page or choose an image file")
    end
    return true
  end

  # 10. Signature (:signature): place the active signature directly without any confirmation dialog;
  # only open the signature creator if no saved signatures exist yet.
  if t == :signature
    sig = _active_signature(v)
    if sig !== nothing
      _apply_saved_signature!(v, sig; target_field=nothing, target_page=page, target_pt=(px_pdf, py_pdf))
    else
      open_signature_picker!(v; target_page=page, target_pt=(px_pdf, py_pdf), tab=:draw)
    end
    return true
  end

  # 11. Phase 2 Direct Text Edit (:edit_text)
  if t == :edit_text
    # Check existing pending TextEdits first so user can re-edit them
    for te in Iterators.reverse(doc.text_edits)
      te.page == page || continue
      if PDFDoc.contains_point(PDFDoc.Rect(te.rect.x - 3.0, te.rect.y - 3.0, te.rect.w + 6.0, te.rect.h + 6.0), px_pdf, py_pdf)
        sp = PDFDoc.TextSpan(page=page, rect=te.rect, text=te.replacement,
                             font_name=te.font_name, font_size=te.font_size, color=te.color)
        activate_text_edit!(v, page, sp; existing_id=te.id)
        return true
      end
    end
    spans = page_spans!(v, page)
    sp = _hit_text_span(spans, px_pdf, py_pdf)
    if sp !== nothing
      activate_text_edit!(v, page, sp)
      return true
    end
    notify_user!(v, "Click directly on a line of text to edit it")
    return true
  end

  # 12. Phase 2 Redact (:redact)
  if t == :redact
    v.selected_annot_id = ""
    v.draft_page = page
    v.draft_rect = PDFDoc.Rect(px_pdf, py_pdf, 0.0, 0.0)
    v.draft_line = nothing
    v.draft_stroke = nothing
    v.drag_state = (kind=:redact, page=page, start_pdf=(px_pdf, py_pdf), cur_pdf=(px_pdf, py_pdf))
    redraw_in!(v, 0)
    return true
  end

  false
end

# Support 5-arg tuple convention `(v, page, pdf_pt, screen_pt, ev)`
function on_canvas_tool_press!(v::PDFEditorView, page::Integer,
                               pdf_pt::NTuple{2,<:Real}, screen_pt, ev)::Bool
  w = ev !== nothing && hasproperty(ev, :window) ? ev.window : ev
  on_canvas_tool_press!(v, Int(page), Float64(pdf_pt[1]), Float64(pdf_pt[2]), w)
end

"Handle canvas pointer drag while a tool, move, or resize interaction is active."
function on_canvas_tool_drag!(v::PDFEditorView, lx::Float64, ly::Float64, w)::Bool
  ds = v.drag_state
  ds === nothing && return false
  doc = doc_of(v)
  doc === nothing && return false
  if w !== nothing && hasproperty(w, :keys) && !(Keys.mouse_left in w.keys)
    return on_canvas_tool_release!(v, lx, ly, w)
  end

  pt = _page_pdf_clamped(v, ds.page, lx, ly)
  pt === nothing && return true
  cx, cy = pt

  if ds.kind == :move
    dx = cx - ds.start_pdf[1]
    dy = cy - ds.start_pdf[2]
    v.drag_state = (
      kind=:move, annot_id=ds.annot_id, annot_kind=ds.annot_kind, page=ds.page,
      orig_annot=ds.orig_annot, orig_rect=ds.orig_rect, orig_line=ds.orig_line,
      start_pdf=ds.start_pdf, cur_pdf=(cx, cy)
    )
    _apply_live_move!(doc, ds.orig_annot, dx, dy)
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :resize
    pinfo = doc.pages[ds.page]
    nr = _resize_rect_in_view(pinfo, ds.orig_rect, ds.handle, cx, cy; from=ds.start_pdf)
    v.drag_state = (
      kind=:resize, annot_id=ds.annot_id, annot_kind=ds.annot_kind, page=ds.page,
      handle=ds.handle, orig_annot=ds.orig_annot, orig_rect=ds.orig_rect, orig_line=ds.orig_line,
      new_rect=nr, start_pdf=ds.start_pdf
    )
    _apply_live_resize!(doc, ds.orig_annot, ds.orig_rect, nr)
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :markup_select
    update_selection!(v, ds.page, cx, cy; force=false)
    return true

  elseif ds.kind == :freetext_create || ds.kind == :redact
    v.draft_page = ds.page
    v.draft_rect = PDFDoc.normalize_rect(ds.start_pdf[1], ds.start_pdf[2], cx, cy)
    v.drag_state = (kind=ds.kind, page=ds.page, start_pdf=ds.start_pdf, cur_pdf=(cx, cy))
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :shape
    v.draft_page = ds.page
    if ds.tool in (:line, :arrow)
      v.draft_line = (ds.start_pdf[1], ds.start_pdf[2], cx, cy)
    else
      v.draft_rect = PDFDoc.normalize_rect(ds.start_pdf[1], ds.start_pdf[2], cx, cy)
    end
    v.drag_state = (kind=:shape, tool=ds.tool, page=ds.page, start_pdf=ds.start_pdf, cur_pdf=(cx, cy))
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :ink
    if v.draft_stroke === nothing
      v.draft_stroke = NTuple{2,Float64}[(cx, cy)]
    elseif isempty(v.draft_stroke) || hypot(cx - v.draft_stroke[end][1], cy - v.draft_stroke[end][2]) >= 1.2
      push!(v.draft_stroke, (cx, cy))
    end
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :eraser
    _erase_at!(v, ds.page, cx, cy)
    return true
  end

  false
end

function on_canvas_tool_drag!(v::PDFEditorView, page::Integer,
                              pdf_pt::NTuple{2,<:Real}, screen_pt::NTuple{2,<:Real}, ev)::Bool
  w = ev !== nothing && hasproperty(ev, :window) ? ev.window : ev
  on_canvas_tool_drag!(v, Float64(screen_pt[1]), Float64(screen_pt[2]), w)
end

function _clear_drafts!(v::PDFEditorView)
  ds = v.drag_state
  if ds !== nothing && hasproperty(ds, :orig_annot) && (doc = doc_of(v)) !== nothing
    _restore_annot_geom!(doc, ds.orig_annot)
  end
  v.drag_state = nothing
  v.draft_page = 0
  v.draft_stroke = nothing
  v.draft_rect = nothing
  v.draft_line = nothing
  nothing
end

"Commit active tool, move, or resize drag on pointer release."
function on_canvas_tool_release!(v::PDFEditorView, lx::Float64, ly::Float64, w)::Bool
  ds = v.drag_state
  if ds === nothing
    _clear_drafts!(v)
    return false
  end
  doc = doc_of(v)
  if doc === nothing || doc.locked
    _clear_drafts!(v)
    return false
  end

  pt = _page_pdf_clamped(v, ds.page, lx, ly)

  if ds.kind == :move
    cx, cy = pt === nothing ? ds.cur_pdf : pt
    dx = cx - ds.start_pdf[1]
    dy = cy - ds.start_pdf[2]
    _clear_drafts!(v)
    if hypot(dx, dy) >= 0.5
      PDFCmd.move_annot!(v.state, ds.annot_id, dx, dy)
    end
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :resize
    nr = if pt !== nothing
      _resize_rect_in_view(doc.pages[ds.page], ds.orig_rect, ds.handle, pt[1], pt[2]; from=ds.start_pdf)
    else
      ds.new_rect
    end
    orig_r = ds.orig_rect
    aid = ds.annot_id
    akind = ds.annot_kind
    orig_lp = ds.orig_line
    _clear_drafts!(v)
    if nr != orig_r && !isempty(nr)
      if akind in (:line, :arrow)
        x1, y1, x2, y2 = orig_lp
        sx = orig_r.w > 1e-3 ? nr.w / orig_r.w : 1.0
        sy = orig_r.h > 1e-3 ? nr.h / orig_r.h : 1.0
        nx1 = orig_r.w > 1e-3 ? nr.x + (x1 - orig_r.x) * sx : nr.x
        ny1 = orig_r.h > 1e-3 ? nr.y + (y1 - orig_r.y) * sy : nr.y
        nx2 = orig_r.w > 1e-3 ? nr.x + (x2 - orig_r.x) * sx : nr.x + nr.w
        ny2 = orig_r.h > 1e-3 ? nr.y + (y2 - orig_r.y) * sy : nr.y + nr.h
        PDFCmd.update_annot!(v.state, aid; rect=nr, line_points=(nx1, ny1, nx2, ny2))
      else
        PDFCmd.resize_annot!(v.state, aid, nr)
      end
    end
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :markup_select
    tool = ds.tool
    pg = ds.page
    _clear_drafts!(v)
    if pt !== nothing
      update_selection!(v, pg, pt[1], pt[2]; force=true)
    end
    if !isempty(v.selection_quads)
      _create_markup_from_selection!(v, tool)
    else
      clear_selection!(v)
      redraw_in!(v, 0)
    end
    return true

  elseif ds.kind == :freetext_create
    x0, y0 = ds.start_pdf
    cx, cy = pt === nothing ? ds.cur_pdf : pt
    pg = ds.page
    _clear_drafts!(v)
    r = if hypot(cx - x0, cy - y0) < 8.0
      _view_box_to_pdf_rect(doc.pages[pg], (x0, y0), 180.0, 28.0; center=false)
    else
      nr = PDFDoc.normalize_rect(x0, y0, cx, cy)
      PDFDoc.Rect(nr.x, nr.y, max(40.0, nr.w), max(20.0, nr.h))
    end
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:freetext, page=pg, rect=r, text="",
      color=v.prop_text_color, fill_color=v.prop_fill_color,
      font_name=v.prop_font_name, font_size=v.prop_font_size,
      opacity=v.prop_opacity,
    ))
    activate_annot_text!(v, a)
    return true

  elseif ds.kind == :shape
    x0, y0 = ds.start_pdf
    cx, cy = pt === nothing ? ds.cur_pdf : pt
    pg = ds.page
    tool = ds.tool
    _clear_drafts!(v)
    if hypot(cx - x0, cy - y0) >= 3.0
      nr = PDFDoc.normalize_rect(x0, y0, cx, cy)
      a = if tool in (:line, :arrow)
        PDFCmd.add_annot!(v.state, PDFDoc.Annot(
          kind=tool, page=pg, rect=nr, line_points=(x0, y0, cx, cy),
          color=v.prop_color, stroke_width=v.prop_stroke_width, opacity=v.prop_opacity,
        ))
      else
        PDFCmd.add_annot!(v.state, PDFDoc.Annot(
          kind=tool, page=pg, rect=nr,
          color=v.prop_color, fill_color=v.prop_fill_color,
          stroke_width=v.prop_stroke_width, opacity=v.prop_opacity,
        ))
      end
      _select_annot!(v, a.id)
    end
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :ink
    pts = v.draft_stroke
    pg = ds.page
    _clear_drafts!(v)
    if pts !== nothing && !isempty(pts)
      simplified = length(pts) == 1 ? NTuple{2,Float64}[pts[1], pts[1]] : Sketches.simplify(pts, 0.6)
      minx = minimum(p[1] for p in simplified)
      maxx = maximum(p[1] for p in simplified)
      miny = minimum(p[2] for p in simplified)
      maxy = maximum(p[2] for p in simplified)
      pad = max(2.0, v.prop_stroke_width)
      bbox = PDFDoc.Rect(minx - pad, miny - pad, max(4.0, maxx - minx + 2pad), max(4.0, maxy - miny + 2pad))
      a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
        kind=:ink, page=pg, rect=bbox, strokes=[simplified],
        color=v.prop_color, stroke_width=v.prop_stroke_width, opacity=v.prop_opacity,
      ))
      _select_annot!(v, a.id)
    end
    redraw_in!(v, 0)
    return true

  elseif ds.kind == :eraser
    _clear_drafts!(v)
    return true

  elseif ds.kind == :redact
    x0, y0 = ds.start_pdf
    cx, cy = pt === nothing ? ds.cur_pdf : pt
    pg = ds.page
    _clear_drafts!(v)
    nr = PDFDoc.normalize_rect(x0, y0, cx, cy)
    if nr.w >= 4.0 && nr.h >= 4.0
      red = PDFCmd.mark_redaction!(v.state, PDFDoc.Redaction(page=pg, rect=nr, color="#000000", label=""))
      _select_redaction!(v, red.id)
    end
    redraw_in!(v, 0)
    return true
  end

  _clear_drafts!(v)
  false
end

function on_canvas_tool_release!(v::PDFEditorView, page::Integer,
                                 pdf_pt::NTuple{2,<:Real}, screen_pt::NTuple{2,<:Real}, ev)::Bool
  w = ev !== nothing && hasproperty(ev, :window) ? ev.window : ev
  on_canvas_tool_release!(v, Float64(screen_pt[1]), Float64(screen_pt[2]), w)
end

# ---------------------------------------------------------------------------
# Drag-and-Drop File Support (`.pdf` merge + `.png`/`.jpg` image insert)
# ---------------------------------------------------------------------------

"Handle dropped file paths on `v`: `.pdf` files merge after `v.current_page`; images insert onto canvas."
function handle_file_drop!(v::PDFEditorView, paths; drop_pos=nothing)::Int
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return 0
  handled_count = 0
  for raw in paths
    p = rstrip(String(raw), '/')
    isfile(p) || continue
    ext = lowercase(splitext(p)[2])
    if ext == ".pdf"
      n = insert_pdf_file!(v, p; after_page=v.current_page)
      n > 0 && (handled_count += 1)
    elseif ext in IMAGE_EXTS
      pg = v.current_page
      pt = nothing
      if drop_pos !== nothing
        lx, ly = canvas_local(v, num(drop_pos[1]), num(drop_pos[2]))
        hit = screen_to_page_pdf(v, lx, ly)
        if hit !== nothing
          pg = hit[1]
          pt = (hit[2], hit[3])
        end
      end
      a = insert_image!(v, p; page=pg, pt=pt)
      a !== nothing && (handled_count += 1)
    end
  end
  handled_count
end

onfiledrop(v::PDFEditorView, w, paths) = (handle_file_drop!(v, paths; drop_pos=(w === nothing ? nothing : w.mouse)); nothing)
onfiledrop(c::PDFCanvas, w, paths) = (handle_file_drop!(c.of::PDFEditorView, paths; drop_pos=(w === nothing ? nothing : w.mouse)); nothing)
onfiledrop(card::PageThumbCard, w, paths) = (handle_file_drop!(card.of::PDFEditorView, paths; drop_pos=nothing); nothing)

# ---------------------------------------------------------------------------
# Document Lifecycle (`load!`, `reload!`, `edited`, `save!`, `close!`, `poll_background!`)
# ---------------------------------------------------------------------------

doc_of(v::PDFEditorView)::Union{Nothing,PDFDoc.Document} = v.state === nothing ? nothing : v.state.doc

page_count(v::PDFEditorView)::Int = (d = doc_of(v); d === nothing ? 0 : length(d.pages))

edited(v::PDFEditorView)::Bool = v.state !== nothing && PDFCmd.edited(v.state)

function _evict_pictures_pdf!(path::AbstractString)
  isempty(path) && return
  ap = abspath(String(path))
  entry = pop!(Pictures.open_pdfs, ap, nothing)
  if entry !== nothing
    Pictures.release(entry[2])
  end
  nothing
end

function _ensure_profile!(v::PDFEditorView)::PDFForms.PDFProfile
  v.profile = try
    PDFForms.load_profile()
  catch
    PDFForms.PDFProfile()
  end
  v.profile
end

"""
Inspect `v.path` via `PDFBridge.inspect` and initialize `v.state::PDFCmd.EditState`.
Handles missing/unreadable files and password-locked PDFs cleanly without throwing.
"""
function load!(v::PDFEditorView; password::AbstractString=v.password)
  cancel_inline_edit!(v)
  clear_selection!(v)
  v.active_field_id = ""
  v.active_annot_id = ""
  v.selected_annot_id = ""
  v.selected_redaction_id = ""
  v.selected_text_edit_id = ""
  v.active_text_edit_span = nothing
  v.active_text_edit_id = ""
  v.annot_note_id = ""
  v.annot_note_synced_text = ""
  v.page_anchor = 0
  v.page_drag = nothing
  empty!(v.dirty_field_ids)
  empty!(v.page_spans_cache)
  empty!(v.search_hits)
  v.active_hit_idx = 0
  empty!(v.selected_pages)
  # Prune cached dynamic UI parts (keep persistent canvas/topbar grip if present)
  for k in collect(keys(v.parts))
    k in (:canvas, :topbar_grip) || delete!(v.parts, k)
  end
  v.error_message = ""
  v.unlock_error = ""
  v.draft_page = 0
  v.draft_stroke = nothing
  v.draft_rect = nothing
  v.draft_line = nothing
  v.drag_state = nothing
  PDFRender.clear_cache!(v.cache)

  if isempty(v.path) || !isfile(v.path)
    v.state = nothing
    v.disk_mtime = 0.0
    v.error_message = isempty(v.path) ? "No PDF file specified." : "File not found: $(v.path)"
    return v
  end

  pw = String(password)
  doc = try
    PDFBridge.inspect(v.path; password=pw)
  catch err
    v.state = nothing
    v.disk_mtime = 0.0
    v.error_message = "Could not open PDF: $(sprint(showerror, err))"
    return v
  end

  v.password = pw
  v.state = PDFCmd.EditState(doc)
  v.disk_mtime = isfile(v.path) ? mtime(v.path) : 0.0
  v.current_page = clamp(v.current_page, 1, max(1, length(doc.pages)))
  v.scroll_x = 0.0
  v.scroll_y = 0.0
  v.form_bar_dismissed = false

  if doc.locked && !isempty(pw)
    v.unlock_error = "Incorrect password. Please try again."
  end

  compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
  v
end

"Reload `v.path` from disk when unmodified (or unconditionally if `force=true`)."
function reload!(v::PDFEditorView; force::Bool=false)
  (!force && edited(v)) && return v
  _evict_pictures_pdf!(v.path)
  load!(v; password=v.password)
end

"""
Commit any active inline edit, persist `v.state.doc` atomically to `out_path`,
apply any pending Phase 2 `text_edits`, and invalidate all tile & CoreGraphics caches.
Returns `true` on success.
"""
function save!(v::PDFEditorView; out_path::AbstractString=v.path)::Bool
  v.state === nothing && return false
  doc = v.state.doc
  doc.locked && (notify_user!(v, "Unlock PDF before saving"); return false)
  isempty(out_path) && return false

  commit_inline_edit!(v)

  in_abs = abspath(v.path)
  out_abs = abspath(String(out_path))
  in_place = (in_abs == out_abs)

  try
    PDFBridge.save_pdf(in_abs, out_abs, doc; password=v.password)

    if !isempty(doc.text_edits)
      ContentEdit.apply_text_edits!(out_abs, out_abs, doc.text_edits; password=v.password)
      if in_place
        empty!(doc.text_edits)
      end
    end

    _evict_pictures_pdf!(out_abs)
    PDFRender.invalidate_path!(v.cache, out_abs)

    if in_place
      # Sync page source indices to the freshly written file on disk
      for (i, p) in enumerate(doc.pages)
        p.index = i
        p.source_index = i
        p.source_path = ""
        p.blank = false
      end
      PDFCmd.mark_saved!(v.state)
      v.disk_mtime = isfile(v.path) ? mtime(v.path) : 0.0
      empty!(v.dirty_field_ids)
      empty!(v.page_spans_cache)
      notify_user!(v, "Saved $(basename(out_abs))")
    else
      notify_user!(v, "Saved copy to $(basename(out_abs))")
    end
    v.error_message = ""
    redraw_in!(v, 0)
    true
  catch err
    msg = "Save failed: $(sprint(showerror, err))"
    v.error_message = msg
    notify_user!(v, msg; duration=5.0)
    false
  end
end

"Release all cached Skia tiles, thumbnails, decoded images, and CoreGraphics document handles."
function close!(v::PDFEditorView)
  cancel_inline_edit!(v)
  job = v.bg_job
  v.bg_job = nothing
  if job !== nothing && hasproperty(job, :task) && job.task isa Task && istaskdone(job.task)
    try
      payload = fetch(job.task)
      if payload isa NamedTuple && hasproperty(payload, :tmp_out) && isfile(payload.tmp_out)
        rm(payload.tmp_out; force=true)
      end
    catch
    end
  end
  PDFRender.clear_cache!(v.cache)
  _evict_pictures_pdf!(v.path)
  empty!(v.page_spans_cache)
  empty!(v.parts)
  nothing
end

"""
Poll asynchronous background jobs, status banner expiry, inline editor blur,
and external disk reloads. Returns `true` when a redraw should be scheduled.
"""
function poll_background!(v::PDFEditorView)::Bool
  needs_redraw = false

  # 1. Status toast expiration
  if !isempty(v.status_message) && v.status_until > 0.0 && time() >= v.status_until
    v.status_message = ""
    v.status_until = 0.0
    needs_redraw = true
  end

  # 2. Inline editor & inspector comment focus-loss commit
  w = window_of(v)
  if v.inline_editor !== nothing
    if w !== nothing && !inline_is_focused(v.inline_editor, w)
      commit_inline_edit!(v)
      needs_redraw = true
    end
  end
  if v.annot_note_input !== nothing && !isempty(v.annot_note_id)
    if w !== nothing && w.focus !== v.annot_note_input
      if commit_annot_note!(v)
        needs_redraw = true
      end
    end
  end

  # 3. Background job completion (used by Task 8 async OCR / compress / export)
  job = v.bg_job
  if job !== nothing
    t = job isa Task ? job : (hasproperty(job, :task) ? job.task : nothing)
    if t isa Task
      if istaskdone(t)
        v.bg_job = nothing
        on_done = job isa NamedTuple && hasproperty(job, :on_done) ? job.on_done : nothing
        try
          res = fetch(t)
          on_done === nothing || on_done(res, nothing)
        catch err
          if on_done !== nothing
            on_done(nothing, err)
          else
            notify_user!(v, "Task failed: $(sprint(showerror, err))"; duration=5.0)
          end
        end
        needs_redraw = true
      else
        redraw_in!(v, 0.1)
      end
    end
  end

  needs_redraw
end

function _snapshot_native_field_states(doc::PDFDoc.Document)::Dict{String,Tuple{String,Bool}}
  Dict{String,Tuple{String,Bool}}(f.id => (f.value, f.checked) for f in doc.fields if !f.synthetic)
end

function _mark_changed_native_fields!(v::PDFEditorView, before::Dict{String,Tuple{String,Bool}})
  doc = doc_of(v)
  doc === nothing && return
  for f in doc.fields
    f.synthetic && continue
    prev = get(before, f.id, nothing)
    if prev === nothing || prev != (f.value, f.checked)
      push!(v.dirty_field_ids, f.id)
    end
  end
  nothing
end

"Undo the most recent document edit step."
function undo!(v::PDFEditorView)::Bool
  v.state === nothing && return false
  commit_inline_edit!(v)
  before = _snapshot_native_field_states(v.state.doc)
  ok = PDFCmd.undo!(v.state)
  if ok
    _mark_changed_native_fields!(v, before)
    v.annot_note_id = ""
    empty!(v.page_spans_cache)
    v.current_page = clamp(v.current_page, 1, max(1, page_count(v)))
    if !isempty(v.selected_annot_id) && !any(a -> a.id == v.selected_annot_id, v.state.doc.annotations)
      v.selected_annot_id = ""
    end
    if !isempty(v.active_field_id) && !any(f -> f.id == v.active_field_id, v.state.doc.fields)
      v.active_field_id = ""
    end
    compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
    redraw_in!(v, 0)
  end
  ok
end

"Redo the most recently undone document edit step."
function redo!(v::PDFEditorView)::Bool
  v.state === nothing && return false
  commit_inline_edit!(v)
  before = _snapshot_native_field_states(v.state.doc)
  ok = PDFCmd.redo!(v.state)
  if ok
    _mark_changed_native_fields!(v, before)
    v.annot_note_id = ""
    empty!(v.page_spans_cache)
    v.current_page = clamp(v.current_page, 1, max(1, page_count(v)))
    compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
    redraw_in!(v, 0)
  end
  ok
end

# ---------------------------------------------------------------------------
# Layout Math & Viewport Navigation
# ---------------------------------------------------------------------------

function _visible_rows(v::PDFEditorView, n::Int)::Vector{Vector{Int}}
  n <= 0 && return Vector{Int}[]
  if v.view_mode == :single
    return [Int[clamp(v.current_page, 1, n)]]
  elseif v.view_mode == :spread
    rows = Vector{Int}[]
    i = 1
    while i <= n
      if i + 1 <= n
        push!(rows, Int[i, i + 1])
        i += 2
      else
        push!(rows, Int[i])
        i += 1
      end
    end
    return rows
  else # :scroll
    return [Int[i] for i in 1:n]
  end
end

function _ribbon_has_tools(v::PDFEditorView)::Bool
  doc = doc_of(v)
  n_reds = (doc === nothing || doc.locked) ? 0 : length(doc.redactions)
  v.toolbar_open || v.mode != :view || n_reds > 0
end

function _has_form_banner(v::PDFEditorView)::Bool
  doc = doc_of(v)
  (doc === nothing || doc.locked || v.form_bar_dismissed) && return false
  any(f -> !f.synthetic && f.kind != :button, doc.fields)
end

"Unobstructed viewport insets `(top, bottom, left, right)` in CSS px around floating SolidCraft-style panels."
function _viewport_insets(v::PDFEditorView)::NTuple{4,Float64}
  gap = Float64(num(_panel_gap(v)))
  tp = _panel_open_frac(v, :tool_strip, _ribbon_has_tools(v); advance=false)
  top_h = gap + 36.0 + tp * (Float64(num(TOOL_STRIP_H)) + 1.0)
  _has_form_banner(v) && (top_h += gap + 36.0)
  !isempty(v.error_message) && (top_h += gap + 36.0)
  bottom_h = gap + Float64(num(BOTTOM_PILL_H)) + 10.0
  insp_p = _panel_open_frac(v, :inspector, v.inspector_open; advance=false)
  left_w = 0.0
  right_w = insp_p * (Float64(num(INSPECTOR_W)) + 2.0 * gap)
  (top_h, bottom_h, left_w, right_w)
end

"""
Compute page positions `(page, x, y, w, h)` in content CSS pixels for viewport
`(vw, vh)`, resolve `fit_mode` (`:width`, `:page`, `:custom`), clamp scroll
offsets, and update `v.current_page` to the page nearest the viewport center.
"""
function compute_page_layouts!(v::PDFEditorView, vw::Float64, vh::Float64)
  doc = doc_of(v)
  if doc === nothing || isempty(doc.pages) || doc.locked || vw <= 0.0 || vh <= 0.0
    empty!(v.page_layouts)
    v.layout_key = nothing
    v.content_size = (0.0, 0.0)
    return v.page_layouts
  end

  n = length(doc.pages)
  v.current_page = clamp(v.current_page, 1, n)
  top_in, bot_in, left_in, right_in = _viewport_insets(v)
  doc_ver = v.state === nothing ? 0 : v.state.version
  key_page = (v.view_mode == :single || v.fit_mode == :page) ? v.current_page : 0
  key_zoom = v.fit_mode == :custom ? v.zoom : 0.0
  lkey = (objectid(doc), doc_ver, n, vw, vh, v.view_mode, v.fit_mode, key_zoom, top_in, bot_in, left_in, right_in, key_page)

  if v.layout_key == lkey && !isempty(v.page_layouts)
    content_w, content_h = v.content_size
  else
    rows = _visible_rows(v, n)
    avail_w = max(80.0, vw - left_in - right_in - 2.0 * CANVAS_PAD)
    avail_h = max(80.0, vh - top_in - bot_in - 2.0 * CANVAS_PAD)

    # Compute effective scale (CSS px per PDF pt)
    scale = if v.fit_mode == :width
      s_min = Inf
      for row in rows
        pt_w = sum(PDFDoc.display_size(doc.pages[pg])[1] for pg in row)
        gap = (length(row) - 1) * SPREAD_GAP_X
        if pt_w > 0.0
          s_min = min(s_min, max(1e-3, avail_w - gap) / pt_w)
        end
      end
      isfinite(s_min) ? clamp(s_min, MIN_ZOOM, MAX_ZOOM) : 1.0
    elseif v.fit_mode == :page
      cur_row_idx = findfirst(r -> v.current_page in r, rows)
      row = cur_row_idx === nothing ? rows[1] : rows[cur_row_idx]
      pt_w = sum(PDFDoc.display_size(doc.pages[pg])[1] for pg in row)
      pt_h = maximum(PDFDoc.display_size(doc.pages[pg])[2] for pg in row)
      gap = (length(row) - 1) * SPREAD_GAP_X
      sw = pt_w > 0.0 ? max(1e-3, avail_w - gap) / pt_w : 1.0
      sh = pt_h > 0.0 ? avail_h / pt_h : 1.0
      clamp(min(sw, sh), MIN_ZOOM, MAX_ZOOM)
    else
      clamp(v.zoom, MIN_ZOOM, MAX_ZOOM)
    end

    v.effective_scale = scale
    v.zoom = scale

    # Compute row dimensions and total content bounds
    row_widths = Float64[]
    row_heights = Float64[]
    sizehint!(row_widths, length(rows))
    sizehint!(row_heights, length(rows))
    max_row_w = 0.0
    total_h = top_in + CANVAS_PAD

    for (ri, row) in enumerate(rows)
      rw = 0.0
      rh = 0.0
      for (ci, pg) in enumerate(row)
        dw, dh = PDFDoc.display_size(doc.pages[pg])
        rw += dw * scale
        ci > 1 && (rw += SPREAD_GAP_X)
        rh = max(rh, dh * scale)
      end
      push!(row_widths, rw)
      push!(row_heights, rh)
      max_row_w = max(max_row_w, rw)
      total_h += rh
      ri < length(rows) && (total_h += PAGE_GAP_Y)
    end
    total_h += bot_in + CANVAS_PAD

    content_w = max(vw, left_in + right_in + max_row_w + 2.0 * CANVAS_PAD)
    content_h = max(vh, total_h)
    v.content_size = (content_w, content_h)

    empty!(v.page_layouts)
    y = if v.view_mode == :single && length(row_heights) == 1 && (row_heights[1] < avail_h)
      top_in + CANVAS_PAD + (avail_h - row_heights[1]) * 0.5
    else
      top_in + CANVAS_PAD
    end

    # Center horizontally within the unobstructed area between floating sidebar and inspector
    free_w = max(max_row_w + 2.0 * CANVAS_PAD, content_w - left_in - right_in)
    for (ri, row) in enumerate(rows)
      rw = row_widths[ri]
      rh = row_heights[ri]
      x = left_in + max(CANVAS_PAD, (free_w - rw) * 0.5)
      for pg in row
        dw, dh = PDFDoc.display_size(doc.pages[pg])
        pw = dw * scale
        ph = dh * scale
        py = y + (rh - ph) * 0.5
        push!(v.page_layouts, (page=pg, x=x, y=py, w=pw, h=ph))
        x += pw + SPREAD_GAP_X
      end
      y += rh + PAGE_GAP_Y
    end
    v.layout_key = lkey
  end

  # Clamp scroll offsets
  max_sx = max(0.0, content_w - vw)
  max_sy = max(0.0, content_h - vh)
  v.scroll_x = clamp(v.scroll_x, 0.0, max_sx)
  v.scroll_y = clamp(v.scroll_y, 0.0, max_sy)

  # Update current_page in continuous scroll / spread modes (O(log N) over sorted vertical centers)
  if v.view_mode != :single && !isempty(v.page_layouts)
    mid_y = v.scroll_y + top_in + max(40.0, vh - top_in - bot_in) * 0.5
    lays = v.page_layouts
    m = length(lays)
    lo, hi = 1, m
    while lo < hi
      mid = (lo + hi) >>> 1
      (lays[mid].y + lays[mid].h * 0.5) < mid_y ? (lo = mid + 1) : (hi = mid)
    end
    best_pg = v.current_page
    best_dist = Inf
    for idx in max(1, lo - 2):min(m, lo + 2)
      lay = lays[idx]
      d = abs((lay.y + lay.h * 0.5) - mid_y)
      if d < best_dist
        best_dist = d
        best_pg = lay.page
      end
    end
    v.current_page = best_pg
  end

  v.page_layouts
end

"Convert window-space `(wx, wy)` to canvas-local `(lx, ly)` CSS pixels."
@inline function canvas_local(v::PDFEditorView, wx::Real, wy::Real)::NTuple{2,Float64}
  (Float64(wx) - v.canvas_rect[1], Float64(wy) - v.canvas_rect[2])
end

function _layout_for_page(v::PDFEditorView, page::Integer)::Union{Nothing,PageLayout}
  idx = findfirst(l -> l.page == page, v.page_layouts)
  idx === nothing ? nothing : v.page_layouts[idx]
end

"""
Map canvas-local `(lx, ly)` to `(page, pdf_x, pdf_y)` in unrotated PDF points,
or `nothing` if `(lx, ly)` does not fall inside any visible page.
"""
function screen_to_page_pdf(v::PDFEditorView, lx::Real, ly::Real)::Union{Nothing,Tuple{Int,Float64,Float64}}
  doc = doc_of(v)
  (doc === nothing || v.effective_scale <= 0.0) && return nothing
  cx = Float64(lx) + v.scroll_x
  cy = Float64(ly) + v.scroll_y
  sc = v.effective_scale
  for lay in v.page_layouts
    if lay.x <= cx <= lay.x + lay.w && lay.y <= cy <= lay.y + lay.h
      1 <= lay.page <= length(doc.pages) || continue
      vx = (cx - lay.x) / sc
      vy = (cy - lay.y) / sc
      px_pdf, py_pdf = PDFDoc.view_to_pdf(doc.pages[lay.page], vx, vy)
      return (lay.page, px_pdf, py_pdf)
    end
  end
  nothing
end

"Map unrotated PDF point `(px_pdf, py_pdf)` on `page` to canvas-local `(sx, sy)` CSS pixels."
function page_pdf_to_screen(v::PDFEditorView, page::Integer, px_pdf::Real, py_pdf::Real)::Union{Nothing,Tuple{Float64,Float64}}
  doc = doc_of(v)
  (doc === nothing || !(1 <= page <= length(doc.pages)) || v.effective_scale <= 0.0) && return nothing
  lay = _layout_for_page(v, page)
  lay === nothing && return nothing
  vx, vy = PDFDoc.pdf_to_view(doc.pages[page], px_pdf, py_pdf)
  sc = v.effective_scale
  (lay.x + vx * sc - v.scroll_x, lay.y + vy * sc - v.scroll_y)
end

"Map unrotated PDF `Rect` on `page` to canvas-local `(sx, sy, sw, sh)` CSS pixels."
function page_pdf_rect_to_screen(v::PDFEditorView, page::Integer, r::PDFDoc.Rect)::Union{Nothing,NTuple{4,Float64}}
  doc = doc_of(v)
  (doc === nothing || !(1 <= page <= length(doc.pages)) || v.effective_scale <= 0.0) && return nothing
  lay = _layout_for_page(v, page)
  lay === nothing && return nothing
  vr = PDFDoc.pdf_rect_to_view(doc.pages[page], r)
  sc = v.effective_scale
  (lay.x + vr.x * sc - v.scroll_x, lay.y + vr.y * sc - v.scroll_y, vr.w * sc, vr.h * sc)
end

"Scroll (or switch in `:single` mode) so 1-based `page` is cleanly at the top of the viewport."
function scroll_to_page!(v::PDFEditorView, page::Integer)
  n = page_count(v)
  n == 0 && return v
  pg = clamp(Int(page), 1, n)
  v.current_page = pg
  vw, vh = v.canvas_rect[3], v.canvas_rect[4]
  compute_page_layouts!(v, vw, vh)
  if v.view_mode == :single
    v.scroll_y = 0.0
  else
    lay = _layout_for_page(v, pg)
    if lay !== nothing
      top_in, _, _, _ = _viewport_insets(v)
      max_sy = max(0.0, v.content_size[2] - vh)
      v.scroll_y = clamp(lay.y - top_in - CANVAS_PAD, 0.0, max_sy)
    end
  end
  v.current_page = pg
  sync_inline_bounds!(v)
  redraw_in!(v, 0)
  v
end

"Ensure `pdf_rect` on `page` is visible inside the viewport with comfortable margin."
function scroll_to_rect!(v::PDFEditorView, page::Integer, pdf_rect::PDFDoc.Rect)
  doc = doc_of(v)
  (doc === nothing || !(1 <= page <= length(doc.pages))) && return v
  vw, vh = v.canvas_rect[3], v.canvas_rect[4]
  if v.view_mode == :single && v.current_page != page
    v.current_page = Int(page)
    compute_page_layouts!(v, vw, vh)
  elseif isempty(v.page_layouts)
    compute_page_layouts!(v, vw, vh)
  end
  lay = _layout_for_page(v, page)
  lay === nothing && return scroll_to_page!(v, page)

  vr = PDFDoc.pdf_rect_to_view(doc.pages[page], pdf_rect)
  sc = v.effective_scale
  rx = lay.x + vr.x * sc
  ry = lay.y + vr.y * sc
  rw = vr.w * sc
  rh = vr.h * sc
  top_in, bot_in, left_in, right_in = _viewport_insets(v)
  margin = 36.0

  if ry < v.scroll_y + top_in + margin
    v.scroll_y = ry - top_in - margin
  elseif ry + rh > v.scroll_y + vh - bot_in - margin
    v.scroll_y = ry + rh - vh + bot_in + margin
  end
  if rx < v.scroll_x + left_in + margin
    v.scroll_x = rx - left_in - margin
  elseif rx + rw > v.scroll_x + vw - right_in - margin
    v.scroll_x = rx + rw - vw + right_in + margin
  end

  v.scroll_x = clamp(v.scroll_x, 0.0, max(0.0, v.content_size[1] - vw))
  v.scroll_y = clamp(v.scroll_y, 0.0, max(0.0, v.content_size[2] - vh))
  v.current_page = Int(page)
  sync_inline_bounds!(v)
  redraw_in!(v, 0)
  v
end

"""
Set zoom to `new_zoom` (switching `fit_mode` to `:custom`), keeping the point
under canvas-local `anchor` (defaults to viewport center) stationary.
"""
function set_zoom!(v::PDFEditorView, new_zoom::Real; anchor::Union{Nothing,NTuple{2,Float64}}=nothing)
  vw, vh = v.canvas_rect[3], v.canvas_rect[4]
  ax, ay = anchor === nothing ? (vw * 0.5, vh * 0.5) : anchor
  old_scale = max(1e-3, v.effective_scale)
  hit = screen_to_page_pdf(v, ax, ay)
  old_cx = v.scroll_x + ax
  old_cy = v.scroll_y + ay

  clamped = clamp(Float64(new_zoom), MIN_ZOOM, MAX_ZOOM)
  v.fit_mode = :custom
  v.zoom = clamped
  v.last_moved = time()
  compute_page_layouts!(v, vw, vh)

  if hit !== nothing
    pg, px_pdf, py_pdf = hit
    lay = _layout_for_page(v, pg)
    doc = doc_of(v)
    if lay !== nothing && doc !== nothing && 1 <= pg <= length(doc.pages)
      vx, vy = PDFDoc.pdf_to_view(doc.pages[pg], px_pdf, py_pdf)
      new_cx = lay.x + vx * v.effective_scale
      new_cy = lay.y + vy * v.effective_scale
      v.scroll_x = new_cx - ax
      v.scroll_y = new_cy - ay
    end
  else
    ratio = v.effective_scale / old_scale
    v.scroll_x = old_cx * ratio - ax
    v.scroll_y = old_cy * ratio - ay
  end

  v.scroll_x = clamp(v.scroll_x, 0.0, max(0.0, v.content_size[1] - vw))
  v.scroll_y = clamp(v.scroll_y, 0.0, max(0.0, v.content_size[2] - vh))
  sync_inline_bounds!(v)
  redraw_in!(v, 0)
  v
end

zoom_in!(v::PDFEditorView; anchor=nothing) = set_zoom!(v, v.effective_scale * ZOOM_FACTOR; anchor=anchor)
zoom_out!(v::PDFEditorView; anchor=nothing) = set_zoom!(v, v.effective_scale / ZOOM_FACTOR; anchor=anchor)
zoom_actual!(v::PDFEditorView; anchor=nothing) = set_zoom!(v, 1.0; anchor=anchor)

function zoom_fit_width!(v::PDFEditorView)
  v.fit_mode = :width
  compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
  sync_inline_bounds!(v)
  redraw_in!(v, 0)
  v
end

function zoom_fit_page!(v::PDFEditorView)
  v.fit_mode = :page
  compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
  sync_inline_bounds!(v)
  redraw_in!(v, 0)
  v
end

function set_view_mode!(v::PDFEditorView, mode::Symbol)
  mode in (:scroll, :single, :spread) || return v
  pg = v.current_page
  v.view_mode = mode
  compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
  scroll_to_page!(v, pg)
  v
end

function step_page!(v::PDFEditorView, delta::Int)
  n = page_count(v)
  n == 0 && return v
  step = (v.view_mode == :spread && abs(delta) == 1) ? 2 * sign(delta) : delta
  scroll_to_page!(v, clamp(v.current_page + step, 1, n))
end

function _annot_relevant_to_tool(v::PDFEditorView, a::PDFDoc.Annot, tool::Symbol)::Bool
  tool == :select && return true
  if tool == :signature
    prof = v.profile === nothing ? _ensure_profile!(v) : v.profile
    return _is_signature_annot(a, prof)
  elseif tool in (:fill_text, :fill_date)
    return a.kind == :freetext
  elseif tool == :fill_check
    return a.kind == :check
  elseif tool == :fill_cross
    return a.kind == :cross
  elseif tool == :fill_dot
    return a.kind == :dot
  elseif tool in (:highlight, :underline, :strikeout, :freetext, :note,
                  :rect, :oval, :line, :arrow, :ink, :stamp, :image)
    return a.kind == tool
  end
  false
end

"Deselect any currently selected object that isn't relevant to the active tool/mode."
function _sync_selection_to_tool!(v::PDFEditorView; mode_switched::Bool=false)
  t = v.tool
  if t == :select
    # When switching specifically into :fill mode, deselect non-fill shapes/redactions/text edits
    if mode_switched && v.mode == :fill
      sel = _selected_annot(v)
      if sel !== nothing && !(sel.kind in (:freetext, :check, :cross, :dot))
        v.selected_annot_id = ""
      end
      v.selected_redaction_id = ""
      v.selected_text_edit_id = ""
    end
    return nothing
  end

  sel = _selected_annot(v)
  if sel !== nothing && !_annot_relevant_to_tool(v, sel, t)
    v.selected_annot_id = ""
  end
  if t != :redact
    v.selected_redaction_id = ""
  end
  if t != :edit_text
    v.selected_text_edit_id = ""
  end
  if !(t in (:fill_text, :fill_check, :fill_cross, :fill_dot, :fill_date))
    v.active_field_id = ""
  end
  if !(t in (:highlight, :underline, :strikeout))
    clear_selection!(v)
  end
  nothing
end

function set_mode!(v::PDFEditorView, m::Symbol)
  commit_inline_edit!(v)
  old_mode = v.mode
  if m == v.mode && m != :view
    v.mode = :view
    v.toolbar_open = false
    v.tool = :select
  else
    v.mode = m
    v.toolbar_open = (m != :view)
    if m == :view
      v.tool = :select
    elseif m == :fill
      v.tool = :select
      v.show_form_tint = true
    elseif m == :annotate
      v.tool = :highlight
    elseif m == :sign
      v.tool = :signature
    elseif m == :pages
      v.mode = :view
      v.toolbar_open = false
      v.sidebar_open = true
      v.sidebar_tab = :pages
      v.tool = :select
    elseif m == :edit
      v.tool = :edit_text
    end
  end
  _sync_selection_to_tool!(v; mode_switched=(v.mode != old_mode))
  redraw_in!(v, 0)
  v
end

function set_tool!(v::PDFEditorView, tool::Symbol; mode::Union{Nothing,Symbol}=nothing)
  commit_inline_edit!(v)
  old_mode = v.mode
  v.tool = tool
  if mode !== nothing
    v.mode = mode
    v.toolbar_open = (mode != :view)
  elseif tool != :select && v.mode == :view
    v.toolbar_open = true
  end
  # If real text is already selected, clicking/pressing Highlight, Underline, or Strikeout marks it immediately!
  if tool in (:highlight, :underline, :strikeout) && v.selection_page > 0 && !isempty(v.selection_quads)
    _create_markup_from_selection!(v, tool)
  end
  _sync_selection_to_tool!(v; mode_switched=(v.mode != old_mode))
  redraw_in!(v, 0)
  v
end

# ---------------------------------------------------------------------------
# Hit Testing, Inline Form Filling & Form Actions
# ---------------------------------------------------------------------------

"Return the topmost interactive `FormField` on `page` containing PDF point `(px, py)`, or `nothing`."
function hit_form_field(doc::PDFDoc.Document, page::Integer, px_pdf::Real, py_pdf::Real)::Union{Nothing,PDFDoc.FormField}
  for i in length(doc.fields):-1:1
    f = doc.fields[i]
    f.page == page || continue
    f.kind == :button && continue
    r = PDFDoc.normalize_rect(f.rect)
    if PDFDoc.contains_point(r, px_pdf, py_pdf)
      return f
    end
  end
  nothing
end

"Return the topmost `Annot` on `page` containing PDF point `(px, py)`, or `nothing`."
function hit_annot(doc::PDFDoc.Document, page::Integer, px_pdf::Real, py_pdf::Real; tol::Float64=4.0)::Union{Nothing,PDFDoc.Annot}
  fx, fy = Float64(px_pdf), Float64(py_pdf)
  for i in length(doc.annotations):-1:1
    a = doc.annotations[i]
    a.page == page || continue
    if !isempty(a.quads)
      for q in a.quads
        qn = PDFDoc.normalize_rect(q)
        if PDFDoc.contains_point(PDFDoc.Rect(qn.x - tol, qn.y - tol, qn.w + 2tol, qn.h + 2tol), fx, fy)
          return a
        end
      end
    end
    r = PDFDoc.normalize_rect(a.rect)
    if !isempty(r) && PDFDoc.contains_point(PDFDoc.Rect(r.x - tol, r.y - tol, r.w + 2tol, r.h + 2tol), fx, fy)
      return a
    end
    if a.kind == :line || a.kind == :arrow
      x1, y1, x2, y2 = a.line_points
      dx, dy = x2 - x1, y2 - y1
      len2 = dx * dx + dy * dy
      t = len2 > 1e-6 ? clamp(((fx - x1) * dx + (fy - y1) * dy) / len2, 0.0, 1.0) : 0.0
      dist = hypot(fx - (x1 + t * dx), fy - (y1 + t * dy))
      dist <= max(tol, a.stroke_width + 3.0) && return a
    end
  end
  nothing
end

"Recompute canvas-local `v.inline_bounds` from `v.inline_page` and `v.inline_pdf_rect`."
function sync_inline_bounds!(v::PDFEditorView)
  if v.inline_editor === nothing || v.inline_page <= 0 || isempty(v.inline_pdf_rect)
    v.inline_bounds = (0.0, 0.0, 0.0, 0.0)
    return v.inline_bounds
  end
  sr = page_pdf_rect_to_screen(v, v.inline_page, v.inline_pdf_rect)
  if sr === nothing
    v.inline_bounds = (0.0, 0.0, 0.0, 0.0)
  else
    v.inline_bounds = sr
  end
  v.inline_bounds
end

"Commit the active inline form field, FreeText/Note annotation, or Phase 2 text edit into `v.state` and unmount it."
function commit_inline_edit!(v::PDFEditorView)
  ed = v.inline_editor
  ed === nothing && return false
  val = inline_text(ed)
  fid = v.active_field_id
  aid = v.active_annot_id
  te_span = v.active_text_edit_span
  te_id = v.active_text_edit_id
  te_page = v.inline_page

  v.inline_editor = nothing
  v.inline_bounds = (0.0, 0.0, 0.0, 0.0)
  v.inline_page = 0
  v.inline_pdf_rect = PDFDoc.Rect()
  v.active_annot_id = ""
  v.active_text_edit_span = nothing
  v.active_text_edit_id = ""

  changed = false
  if v.state !== nothing
    if !isempty(fid)
      idx = findfirst(f -> f.id == fid, v.state.doc.fields)
      if idx !== nothing
        f = v.state.doc.fields[idx]
        if f.kind in (:text, :signature) && !f.read_only
          if PDFCmd.set_field!(v.state, fid, val; by_id=true, enforce_maxlen=(f.max_len > 0))
            f.synthetic || push!(v.dirty_field_ids, fid)
            changed = true
          end
        end
      end
    elseif !isempty(aid)
      idx = findfirst(a -> a.id == aid, v.state.doc.annotations)
      if idx !== nothing
        if v.state.doc.annotations[idx].text != val
          PDFCmd.update_annot!(v.state, aid; text=val)
          if v.annot_note_input !== nothing && v.annot_note_id == aid
            v.annot_note_input.text = val
            v.annot_note_input.cursor = v.annot_note_input.anchor = length(val)
            v.annot_note_synced_text = val
          end
          changed = true
        end
      end
    elseif te_span !== nothing && te_page > 0
      if !isempty(te_id)
        old_idx = findfirst(t -> t.id == te_id, v.state.doc.text_edits)
        if old_idx !== nothing
          old_te = v.state.doc.text_edits[old_idx]
          if val != old_te.replacement
            PDFCmd.batch!(v.state, "Edit Text") do
              PDFCmd.delete_text_edit!(v.state, te_id)
              if val != old_te.original
                te = PDFCmd.add_text_edit!(v.state, PDFDoc.TextEdit(
                  page=old_te.page, rect=old_te.rect, original=old_te.original, replacement=val,
                  font_name=old_te.font_name, font_size=old_te.font_size, color=old_te.color
                ))
                v.selected_text_edit_id = te.id
              else
                v.selected_text_edit_id = ""
              end
            end
            changed = true
          end
        end
      elseif val != te_span.text
        te = PDFCmd.add_text_edit!(v.state, PDFDoc.TextEdit(
          page=te_page,
          rect=te_span.rect,
          original=te_span.text,
          replacement=val,
          font_name=isempty(te_span.font_name) ? "Helvetica" : te_span.font_name,
          font_size=(te_span.font_size > 0 ? te_span.font_size : 12.0),
          color=isempty(te_span.color) ? "#000000" : te_span.color,
        ))
        v.selected_text_edit_id = te.id
        changed = true
      end
    end
  end

  redraw_in!(v, 0)
  changed
end

"Dismiss the active inline editor without applying unpersisted changes."
function cancel_inline_edit!(v::PDFEditorView)
  v.inline_editor === nothing && return
  v.inline_editor = nothing
  v.inline_bounds = (0.0, 0.0, 0.0, 0.0)
  v.inline_page = 0
  v.inline_pdf_rect = PDFDoc.Rect()
  v.active_annot_id = ""
  v.active_text_edit_span = nothing
  v.active_text_edit_id = ""
  redraw_in!(v, 0)
  nothing
end

"Mount and focus an inline text editor directly over `field`."
function activate_field!(v::PDFEditorView, field::PDFDoc.FormField)
  v.state === nothing && return
  commit_inline_edit!(v)
  clear_selection!(v)
  v.selected_annot_id = ""
  v.active_field_id = field.id
  scroll_to_rect!(v, field.page, field.rect)

  if field.read_only || !(field.kind in (:text, :signature))
    redraw_in!(v, 0)
    return
  end

  sr = page_pdf_rect_to_screen(v, field.page, field.rect)
  rh = sr === nothing ? 20.0 : sr[4]
  fs = field.font_size > 0 ? field.font_size * v.effective_scale :
       clamp(rh * (field.multiline ? 0.28 : 0.62), 9.0, max(12.0, 14.0 * v.effective_scale))

  fid = field.id
  is_synth = field.synthetic
  ed = new_inline_editor(
    v, field.value, field.multiline, fs, field.align;
    on_change = txt -> begin
      # Mark native field dirty on first keystroke so old appearance stays masked
      is_synth || push!(v.dirty_field_ids, fid)
      nothing
    end,
    on_commit = _ -> begin
      commit_inline_edit!(v)
      focus(_canvas(v))
      nothing
    end,
    on_tab = delta -> begin
      tab_field!(v, delta)
      nothing
    end,
    on_escape = () -> begin
      cancel_inline_edit!(v)
      focus(_canvas(v))
      nothing
    end
  )

  v.inline_editor = _own!(v, ed)
  v.inline_page = field.page
  v.inline_pdf_rect = PDFDoc.normalize_rect(field.rect)
  sync_inline_bounds!(v)
  inline_focus!(v.inline_editor)
  redraw_in!(v, 0)
  nothing
end

"Mount and focus an inline text editor directly over a `:freetext` or `:note` annotation."
function activate_annot_text!(v::PDFEditorView, annot::PDFDoc.Annot)
  v.state === nothing && return
  commit_inline_edit!(v)
  clear_selection!(v)
  v.active_field_id = ""
  _select_annot!(v, annot.id)
  v.active_annot_id = annot.id
  scroll_to_rect!(v, annot.page, annot.rect)

  fs = max(4.0, (annot.font_size > 0 ? annot.font_size : 12.0) * v.effective_scale)
  ed = new_inline_editor(
    v, annot.text, true, fs, annot.align;
    on_change = _ -> nothing,
    on_commit = _ -> begin
      commit_inline_edit!(v)
      focus(_canvas(v))
      nothing
    end,
    on_tab = _ -> begin
      commit_inline_edit!(v)
      focus(_canvas(v))
      nothing
    end,
    on_escape = () -> begin
      cancel_inline_edit!(v)
      focus(_canvas(v))
      nothing
    end
  )

  v.inline_editor = _own!(v, ed)
  v.inline_page = annot.page
  v.inline_pdf_rect = PDFDoc.normalize_rect(annot.rect)
  sync_inline_bounds!(v)
  inline_focus!(v.inline_editor)
  redraw_in!(v, 0)
  nothing
end

"Open a dropdown popup menu for `:choice` form field `field`."
function open_choice_menu!(v::PDFEditorView, field::PDFDoc.FormField, w)
  (v.state === nothing || w === nothing) && return
  field.read_only && return
  commit_inline_edit!(v)
  v.active_field_id = field.id
  opts = field.options
  if isempty(opts)
    # Editable combobox with no predefined options falls back to inline text input
    activate_field!(v, field)
    return
  end
  sr = page_pdf_rect_to_screen(v, field.page, field.rect)
  mx = sr === nothing ? w.mouse[1] : px(v.canvas_rect[1] + sr[1])
  my = sr === nothing ? w.mouse[2] : px(v.canvas_rect[2] + sr[2] + sr[4] + 2.0)
  mw = sr === nothing ? 180px : px(clamp(sr[3], 120.0, 320.0))
  fid = field.id
  is_synth = field.synthetic
  show_menu!(w, opts, mx, my, mw, theme=theme(v), item_height=26px, lift=3.0, onselect=idx -> begin
    if 1 <= idx <= length(opts) && v.state !== nothing
      if PDFCmd.set_field!(v.state, fid, opts[idx]; by_id=true)
        is_synth || push!(v.dirty_field_ids, fid)
        redraw_in!(v, 0)
      end
    end
    nothing
  end)
  nothing
end

function _mark_radio_siblings_dirty!(v::PDFEditorView, field::PDFDoc.FormField)
  doc = doc_of(v)
  doc === nothing && return
  for g in doc.fields
    if g.kind == :radio && !g.synthetic && (g.id == field.id || (!isempty(field.name) && g.name == field.name))
      push!(v.dirty_field_ids, g.id)
    end
  end
  nothing
end

"Toggle or open the currently focused non-text form field (called on click or Space)."
function toggle_active_field!(v::PDFEditorView, w=window_of(v))::Bool
  doc = doc_of(v)
  (doc === nothing || isempty(v.active_field_id)) && return false
  idx = findfirst(f -> f.id == v.active_field_id, doc.fields)
  idx === nothing && return false
  f = doc.fields[idx]
  f.read_only && return false
  if f.kind == :checkbox
    if PDFCmd.set_field!(v.state, f.id, !f.checked; by_id=true)
      f.synthetic || push!(v.dirty_field_ids, f.id)
      redraw_in!(v, 0)
    end
    return true
  elseif f.kind == :radio
    if PDFCmd.set_field!(v.state, f.id, true; by_id=true)
      _mark_radio_siblings_dirty!(v, f)
      redraw_in!(v, 0)
    end
    return true
  elseif f.kind == :choice
    open_choice_menu!(v, f, w)
    return true
  elseif f.kind == :signature
    sig = _active_signature(v)
    if sig !== nothing
      _apply_saved_signature!(v, sig; target_field=f, target_page=f.page, target_pt=nothing)
    else
      open_signature_picker!(v, f, w)
    end
    return true
  end
  false
end

"""
Advance focus to the next (`delta > 0`) or previous (`delta < 0`) interactive
form field in visual reading order, wrapping cleanly across pages.
"""
function tab_field!(v::PDFEditorView, delta::Int=1)::Bool
  doc = doc_of(v)
  doc === nothing && return false
  commit_inline_edit!(v)
  ordered = [f for f in PDFDoc.sorted_fields(doc; include_readonly=false) if f.kind != :button]
  isempty(ordered) && return false

  cur_idx = isempty(v.active_field_id) ? nothing : findfirst(f -> f.id == v.active_field_id, ordered)
  n = length(ordered)
  next_idx = if cur_idx === nothing
    delta >= 0 ? 1 : n
  else
    mod1(cur_idx + (delta >= 0 ? 1 : -1), n)
  end

  target = ordered[next_idx]
  v.active_field_id = target.id
  scroll_to_rect!(v, target.page, target.rect)

  if target.kind == :text
    activate_field!(v, target)
  else
    focus(_canvas(v))
    redraw_in!(v, 0)
  end
  true
end

"Return cached line-level `PDFDoc.TextSpan`s for 1-based `page` of `v`."
function page_spans!(v::PDFEditorView, page::Integer)::Vector{PDFDoc.TextSpan}
  pg = Int(page)
  if !haskey(v.page_spans_cache, pg) && length(v.page_spans_cache) >= 32
    empty!(v.page_spans_cache)
  end
  get!(v.page_spans_cache, pg) do
    doc = doc_of(v)
    (doc === nothing || !(1 <= pg <= length(doc.pages)) || doc.locked) && return PDFDoc.TextSpan[]
    pinfo = doc.pages[pg]
    (pinfo.blank || pinfo.source_index <= 0) && return PDFDoc.TextSpan[]
    src = isempty(pinfo.source_path) ? v.path : pinfo.source_path
    try
      ContentEdit.extract_text_blocks(src, pinfo.source_index; password=v.password)
    catch
      PDFDoc.TextSpan[]
    end
  end
end

"Autofill matching form fields on `v` from `pdf-profile.md`."
function fill_from_profile!(v::PDFEditorView; overwrite::Bool=false)::Int
  v.state === nothing && return 0
  commit_inline_edit!(v)
  prof = _ensure_profile!(v)
  has_vals = any(val -> !isempty(strip(val)), values(prof.fields))
  if !has_vals
    notify_user!(v, "No autofill details saved yet.";
                 duration=7.0,
                 action_label="Enter form details",
                 action=() -> open_profile_file!(v, PDFForms.default_profile_path()))
    return 0
  end
  filled_ids = PDFForms.fill_from_profile!(v.state, prof; overwrite=overwrite)
  for fid in filled_ids
    idx = findfirst(f -> f.id == fid || f.name == fid, v.state.doc.fields)
    if idx !== nothing && !v.state.doc.fields[idx].synthetic
      push!(v.dirty_field_ids, v.state.doc.fields[idx].id)
    end
  end
  n = length(filled_ids)
  notify_user!(v, n == 0 ? "No empty matching fields to fill" :
                  "Filled $(n) $(n == 1 ? "field" : "fields") from profile")
  redraw_in!(v, 0)
  n
end

"Detect flat-form blank lines and checkboxes on `page` and register them as synthetic fields."
function detect_flat_fields!(v::PDFEditorView; page::Int=v.current_page)::Int
  doc = doc_of(v)
  (doc === nothing || doc.locked || !(1 <= page <= length(doc.pages))) && return 0
  commit_inline_edit!(v)
  pinfo = doc.pages[page]
  spans = page_spans!(v, page)
  detected = try
    PDFForms.detect_flat_fields(v.path, pinfo, spans;
                                lines_fn=Pictures.pdf_lines,
                                existing_fields=doc.fields)
  catch err
    notify_user!(v, "Field detection failed: $(sprint(showerror, err))"; duration=4.0)
    return 0
  end
  PDFCmd.set_synthetic_fields!(v.state, detected; page=page)
  v.show_form_tint = true
  n = length(detected)
  notify_user!(v, n == 0 ? "No flat-form blanks detected on page $(page)" :
                  "Detected $(n) fillable $(n == 1 ? "blank" : "blanks") on page $(page)")
  redraw_in!(v, 0)
  n
end

"Clear all editable form field values on `v` in one undoable step."
function clear_form!(v::PDFEditorView)::Int
  v.state === nothing && return 0
  commit_inline_edit!(v)
  before = _snapshot_native_field_states(v.state.doc)
  n = PDFCmd.clear_form!(v.state)
  _mark_changed_native_fields!(v, before)
  notify_user!(v, n == 0 ? "Form is already empty" : "Cleared $(n) form $(n == 1 ? "field" : "fields")")
  redraw_in!(v, 0)
  n
end

"Write a flattened copy (`<stem>-flattened.pdf` by default) baking all form values and annotations into page content."
function flatten_copy!(v::PDFEditorView; out_path::Union{Nothing,AbstractString}=nothing)::Union{Nothing,String}
  v.state === nothing && return nothing
  doc = v.state.doc
  doc.locked && (notify_user!(v, "Unlock PDF before flattening"); return nothing)
  commit_inline_edit!(v)
  stem, ext = splitext(v.path)
  dest = out_path === nothing ? (stem * "-flattened" * (isempty(ext) ? ".pdf" : ext)) : String(out_path)
  dest_abs = abspath(dest)
  try
    mktempdir() do tmpdir
      staged = joinpath(tmpdir, "staged.pdf")
      PDFBridge.save_pdf(v.path, staged, doc; password=v.password)
      if !isempty(doc.text_edits)
        ContentEdit.apply_text_edits!(staged, staged, doc.text_edits; password=v.password)
      end
      PDFBridge.flatten_pdf(staged, dest_abs; password=v.password)
    end
    notify_user!(v, "Saved flattened copy: $(basename(dest_abs))")
    dest_abs
  catch err
    notify_user!(v, "Flatten failed: $(sprint(showerror, err))"; duration=5.0)
    nothing
  end
end

# ---------------------------------------------------------------------------
# Search (`⌘F`) & Text Selection (`⌘C`)
# ---------------------------------------------------------------------------

function _ensure_find_input!(v::PDFEditorView)::TextInput
  if v.find_input === nothing
    ti = TextInput(
      text=v.find_query,
      cursor=length(v.find_query),
      anchor=0,
      placeholder="Find in PDF…",
      font_family=SANS,
      font_size=12.5px,
      color=colours.ink,
      look=(_, inner) -> Row(width(grow=grow), height(grow=grow), Alignment.Center, clip=true, inner)
    )
    v.find_input = _own!(v, ti)
  end
  v.find_input
end

function open_find!(v::PDFEditorView)
  v.find_open = true
  ti = _ensure_find_input!(v)
  ti.anchor = 0
  ti.cursor = length(ti.text)
  focus(ti)
  redraw_in!(v, 0)
  v
end

function close_find!(v::PDFEditorView)
  v.find_open = false
  empty!(v.search_hits)
  v.active_hit_idx = 0
  focus(_canvas(v))
  redraw_in!(v, 0)
  v
end

function run_find!(v::PDFEditorView, query::AbstractString)
  q = String(query)
  v.find_query = q
  if v.find_input !== nothing && v.find_input.text != q
    v.find_input.text = q
    v.find_input.cursor = v.find_input.anchor = length(q)
  end
  doc = doc_of(v)
  if doc === nothing || doc.locked || isempty(strip(q))
    empty!(v.search_hits)
    v.active_hit_idx = 0
    redraw_in!(v, 0)
    return v.search_hits
  end
  hits = try
    PDFBridge.search(v.path, q; password=v.password)
  catch
    PDFDoc.SearchHit[]
  end
  v.search_hits = hits
  if isempty(hits)
    v.active_hit_idx = 0
  else
    # Pick first hit on or after current_page for intuitive reading flow
    idx = findfirst(h -> h.page >= v.current_page, hits)
    v.active_hit_idx = idx === nothing ? 1 : idx
    _jump_to_active_hit!(v)
  end
  redraw_in!(v, 0)
  v.search_hits
end

function _jump_to_active_hit!(v::PDFEditorView)
  (1 <= v.active_hit_idx <= length(v.search_hits)) || return
  hit = v.search_hits[v.active_hit_idx]
  if !isempty(hit.quads)
    scroll_to_rect!(v, hit.page, PDFDoc.union_rect(hit.quads))
  else
    scroll_to_page!(v, hit.page)
  end
  nothing
end

function next_find_hit!(v::PDFEditorView, delta::Int=1)
  n = length(v.search_hits)
  n == 0 && return v
  if v.active_hit_idx <= 0
    v.active_hit_idx = delta >= 0 ? 1 : n
  else
    v.active_hit_idx = mod1(v.active_hit_idx + (delta >= 0 ? 1 : -1), n)
  end
  _jump_to_active_hit!(v)
  redraw_in!(v, 0)
  v
end

function clear_selection!(v::PDFEditorView)
  v.selecting = false
  v.selection_page = 0
  v.selection_text = ""
  empty!(v.selection_quads)
  nothing
end

function update_selection!(v::PDFEditorView, page::Int, x2::Float64, y2::Float64; force::Bool=false)
  doc = doc_of(v)
  (doc === nothing || doc.locked || !(1 <= page <= length(doc.pages))) && return
  now = time()
  if !force && (now - v.last_select_query) < SELECT_THROTTLE_S
    return
  end
  v.last_select_query = now
  pinfo = doc.pages[page]
  (pinfo.blank || pinfo.source_index <= 0) && return
  src = isempty(pinfo.source_path) ? v.path : pinfo.source_path
  x1, y1 = v.select_anchor
  try
    txt, quads = PDFBridge.select_text(src, pinfo.source_index, x1, y1, x2, y2; password=v.password)
    v.selection_page = page
    v.selection_text = txt
    v.selection_quads = quads
    redraw_in!(v, 0)
  catch
    # Ignore transient selection failures on blank/image-only pages
  end
  nothing
end

function copy_selection!(v::PDFEditorView, w=window_of(v))::Bool
  isempty(v.selection_text) && return false
  if w !== nothing
    clipboard!(w, v.selection_text)
  else
    clipboard(v.selection_text)
  end
  notify_user!(v, "Copied selection")
  true
end

function unlock!(v::PDFEditorView)
  ti = v.unlock_input
  pw = ti === nothing ? "" : ti.text
  isempty(pw) && (v.unlock_error = "Enter a password to unlock this PDF."; return v)
  load!(v; password=pw)
  if doc_of(v) !== nothing && !doc_of(v).locked
    v.unlock_input = nothing
    v.unlock_error = ""
    notify_user!(v, "PDF unlocked")
  end
  redraw_in!(v, 0)
  v
end

# ---------------------------------------------------------------------------
# Quiet-by-Default Chrome UI (`describe(v::PDFEditorView)`)
# ---------------------------------------------------------------------------

_canvas(v::PDFEditorView)::PDFCanvas = _part!(() -> PDFCanvas(of=v), v, :canvas)

function _press!(look::Function, v::PDFEditorView, key; act=nothing, twice=nothing, other=nothing, tip="", disabled=false)
  p = _part!(Press, v, key)
  p.look = look
  p.act = act
  p.twice = twice
  p.other = other
  p.tip = String(tip)
  p.disabled = disabled
  p
end

function _icon_btn!(v::PDFEditorView, key, icon::String, tip::String;
                    act=nothing, active::Bool=false, disabled::Bool=false, size=13px, box_w=26px, box_h=26px)
  pal = _palette(v)
  _press!(v, key; act=act, tip=tip, disabled=disabled) do hovered
    bg = active ? pal.select : (hovered ? pal.hover : clear)
    fg = disabled ? pal.faint : (active ? pal.accent : (hovered ? pal.ink : pal.dim))
    Box(width(box_w), height(box_h), radius(6px), Alignment.Center, justify=Alignment.Center,
        background(bg),
      Icon(icon, size=size, color=fg))
  end
end

function _pill_button!(v::PDFEditorView, key, title::String;
                       act=nothing, icon::String="", tip::String="",
                       active::Bool=false, accent::Bool=false, disabled::Bool=false)
  pal = _palette(v)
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
    Row(height(26px), padding(8px, 0px), child_gap=5px, radius(6px), Alignment.Center, background(bg),
      (isempty(icon) ? () : (Icon(icon, size=12px, color=fg),))...,
      label(title, 12px, color=fg, weight=(active || accent ? "Semibold" : "Medium")))
  end
end

"Combined split button for adding pages: default click inserts a blank page, chevron opens Blank / PDF choices."
function _split_add_page_btn!(v::PDFEditorView, key, title::String; compact::Bool=false)
  pal = _palette(v)
  main_key = (key, :main)
  menu_key = (key, :menu)
  h_outer = compact ? 24px : 26px
  h_inner = compact ? 22px : 24px
  pad_l = compact ? 6px : 8px
  pad_r = compact ? 5px : 7px
  chev_w = compact ? 18px : 20px

  main_btn = _press!(v, main_key; tip="Insert blank page",
                     act=_ -> _insert_blank_after_current!(v)) do hovered
    fg = hovered ? pal.ink : pal.dim
    Row(height(h_inner), padding(0px, pad_r, 0px, pad_l), child_gap=4px,
        radius(5px, 0px, 0px, 5px), Alignment.Center,
        background(hovered ? pal.hover : clear),
      Icon("plus", size=11px, color=fg),
      label(title, 12px, color=fg, weight="Medium"))
  end

  chev_btn = _press!(v, menu_key; tip="Insert blank page or PDF…",
                     act=e -> begin
                       w = e.window
                       w === nothing && return
                       hide_tooltip!(w)
                       b = get(v.parts, main_key, nothing)
                       c = get(v.parts, menu_key, nothing)
                       r_main = b === nothing ? nothing : rect(b)
                       r_chev = c === nothing ? nothing : rect(c)
                       r_ref = r_main !== nothing ? r_main : r_chev
                       mx = r_ref !== nothing ? r_ref.left : w.mouse[1]
                       my = if r_ref !== nothing
                         below = r_ref.top + r_ref.height + 4px
                         view_bot = v.canvas_rect[2] + v.canvas_rect[4]
                         (view_bot > 0 && num(below) + 64.0 > view_bot) ? (r_ref.top - 66px) : below
                       else
                         w.mouse[2]
                       end
                       mtheme = Theme(size=12px, surface=pal.float, text=pal.ink, dim=pal.dim,
                                      line=pal.line, hover=pal.hover, select=pal.select, family=SANS)
                       show_menu!(w, ["Insert Blank Page", "Insert PDF…"], mx, my, 156px,
                                  theme=mtheme, item_height=26px, lift=3.0, onselect=idx -> begin
                         if idx == 1
                           _insert_blank_after_current!(v)
                         elseif idx == 2
                           p = choose_open_file(w; dir=(isempty(v.path) ? "" : dirname(v.path)), types=["pdf"])
                           p === nothing || insert_pdf_file!(v, p; after_page=v.current_page)
                         end
                         nothing
                       end)
                     end) do hovered
    Box(width(chev_w), height(h_inner), radius(0px, 5px, 5px, 0px),
        Alignment.Center, justify=Alignment.Center,
        background(hovered ? pal.hover : clear),
      Icon("chevron-down", size=9px, color=(hovered ? pal.ink : pal.dim)))
  end

  Row(height(h_outer), radius(6px), Alignment.Center,
      border(1px, :solid, tint(pal.line, 0.85)),
    main_btn,
    Box(width(1px), height(compact ? 12px : 14px), background(tint(pal.line, 0.75))),
    chev_btn)
end

function _vsep(pal)
  Box(width(7px), height(16px), Alignment.Center, justify=Alignment.Center,
    Box(width(1px), height(16px), background(tint(pal.line, 0.8))))
end

# SolidCraft-inspired floating panel geometry & styling (modeled on `cad/view.jl`)
_panel_gap(v::PDFEditorView) = button_line(v) === nothing && edge_rounds(v) === nothing ? 8px : 5px
_corner_round(v::PDFEditorView, i::Int) = (r = edge_rounds(v); r === nothing ? 9px : max(r[i] - _panel_gap(v), 0px))
_panel_round(v::PDFEditorView) = edge_rounds(v) === nothing ? 9px : maximum(i -> _corner_round(v, i), 1:4)
_tab_room(v::PDFEditorView) = _panel_gap(v) == 5px ? 3px : 8px
_tab_round(v::PDFEditorView) = _panel_gap(v) == 5px ? max(_corner_round(v, 1) - _tab_room(v), 2px) : 6px
_ribbon_inset(v::PDFEditorView) = _panel_gap(v) + 1px + _tab_room(v)
function _topbar_over(v::PDFEditorView)
  bl = button_line(v)
  side = _tab_room(v)
  bl === nothing ? (side == 3px ? 3px : 5px) : max(bl - _panel_gap(v) - 1px - 13px, 3px)
end
_panel_colour(pal) = tint(pal.float, 0.97)
_panel_look(v::PDFEditorView, pal, r=_panel_round(v)) = (
  background(_panel_colour(pal)),
  r isa Tuple ? radius(r...) : radius(r),
  border(1px, :solid, pal.line),
  shadow(0, 3, 14, RGBA(0, 0, 0, pal.dark ? 0.35 : 0.12)),
)

"Symbol-only vector tool button (`PDFGlyph`) with SolidCraft styling and rich tooltip."
function _glyph_tool_btn!(v::PDFEditorView, key, glyph_name::String, tip::String;
                          act=nothing, active::Bool=false, disabled::Bool=false,
                          title::String="", glyph_size=18px)
  pal = _palette(v)
  acc = convert(RGBA{Float64}, pal.accent)
  _press!(v, key; act=act, tip=tip, disabled=disabled) do hovered
    bg = active ? pal.select : (hovered ? pal.hover : clear)
    fg = disabled ? pal.faint : (active ? pal.accent : (hovered ? pal.ink : pal.dim))
    fg_rgba = convert(RGBA{Float64}, fg)
    accent_rgba = active ? acc : (hovered ? acc : convert(RGBA{Float64}, pal.dim))
    if isempty(title)
      Box(width(30px), height(28px), radius(6px), Alignment.Center, justify=Alignment.Center,
          background(bg),
        PDFGlyph(name=glyph_name, size=glyph_size, color=fg_rgba, accent=accent_rgba))
    else
      Row(height(28px), padding(8px, 0px), child_gap=5px, radius(6px), Alignment.Center, background(bg),
        PDFGlyph(name=glyph_name, size=glyph_size - 2px, color=fg_rgba, accent=accent_rgba),
        label(title, 12px, color=fg, weight=(active ? "Semibold" : "Medium")))
    end
  end
end

function _describe_center_grip(v::PDFEditorView, pal)
  over = _topbar_over(v)
  topbar_h = 26px + 2 * over + 2px
  grip = _part!(Grip, v, :topbar_grip)
  gr = rect(grip)
  room = gr === nothing ? 280px : max(40px, gr.width - 12px)
  grip.inside = file_part(v, room, pal.canvas)
  Box(width(grow=grow), height(topbar_h), Alignment.Center, grip)
end

function _describe_topbar(v::PDFEditorView, pal)
  side = _tab_room(v)
  has_undo = v.state !== nothing && PDFCmd.can_undo(v.state)
  has_redo = v.state !== nothing && PDFCmd.can_redo(v.state)
  is_dirty = edited(v)
  show_edit_actions = v.toolbar_open || v.mode != :view || is_dirty || has_undo || has_redo

  tab_r = _tab_round(v)
  mode_tab(m::Symbol, title::String, tip::String) = begin
    on = (v.mode == m)
    _press!(v, (:mode, m); tip=tip, act=_ -> set_mode!(v, m)) do hovered
      Box(height(26px), padding(10px, 0px), radius(tab_r), Alignment.Center, justify=Alignment.Center,
          background(on ? pal.select : (hovered ? pal.hover : clear)),
        label(title, 12.5px, color=(on ? pal.ink : (hovered ? pal.ink : pal.dim)),
              weight=(on ? "Semibold" : "Medium")))
    end
  end

  edit_controls = if show_edit_actions
    (
      _vsep(pal),
      _icon_btn!(v, :tb_undo, "arrow-counterclockwise", "Undo  ⌘Z";
                 act=_ -> undo!(v), disabled=!has_undo, box_w=26px, box_h=26px, size=14px),
      _icon_btn!(v, :tb_redo, "arrow-clockwise", "Redo  ⇧⌘Z";
                 act=_ -> redo!(v), disabled=!has_redo, box_w=26px, box_h=26px, size=14px),
      _icon_btn!(v, :tb_save, "save", "Save  ⌘S";
                 act=_ -> save!(v), active=is_dirty, disabled=!is_dirty, box_w=26px, box_h=26px, size=14px),
    )
  else
    ()
  end

  bg_pill = if v.bg_job !== nothing
    lbl = (v.bg_job isa NamedTuple && hasproperty(v.bg_job, :label)) ? v.bg_job.label : "Working…"
    dots = "." ^ (1 + (floor(Int, time() * 3) % 3))
    (
      Row(height(24px), padding(8px, 0px), child_gap=4px, radius(999px), Alignment.Center,
          background(pal.select),
        Icon("stopwatch", size=11px, color=pal.accent),
        label(replace(lbl, "…" => "") * dots, 11.5px, color=pal.accent, weight="Medium")),
    )
  else
    ()
  end

  Row(height(26px), padding(0px, side, 0px, side), child_gap=2px,
      align=Alignment.Center,
    bg_pill...,
    mode_tab(:fill, "Fill", "Fill form fields and flat blanks"),
    mode_tab(:annotate, "Annotate", "Highlight, comment, shapes, and draw"),
    mode_tab(:sign, "Sign", "Place signatures, stamps, and images"),
    mode_tab(:edit, "Edit", "Direct text editing and redaction"),
    _vsep(pal),
    _press!(v, (:mode, :export); tip="Save, flatten, OCR, and export",
            act=e -> open_export_menu!(v, e.window)) do hovered
      on = v.export_sheet_open
      Box(height(26px), padding(9px, 0px), radius(tab_r), Alignment.Center, justify=Alignment.Center,
          background(on ? pal.select : (hovered ? pal.hover : clear)),
        label("Export", 12px, color=(on ? pal.accent : (hovered ? pal.ink : pal.dim)),
              weight=(on ? "Semibold" : "Medium")))
    end,
    _vsep(pal),
    _icon_btn!(v, :tb_find, "search", "Find in PDF  ⌘F";
               act=_ -> (v.find_open ? close_find!(v) : open_find!(v)),
               active=v.find_open, box_w=26px, box_h=26px, size=14px),
    _icon_btn!(v, :tb_inspector, "sliders", "Toggle Inspector";
               act=_ -> (v.inspector_open = !v.inspector_open; redraw_in!(v, 0)),
               active=v.inspector_open, box_w=26px, box_h=26px, size=14px),
    edit_controls...,
    # It's last, as in Ladder's top bar, so its slider opens out to the left and the ladder stays under the mouse
    ((l = levels_button(v)) === nothing ? () : (_vsep(pal), l))...)
end

function _describe_tool_strip(v::PDFEditorView, pal; mode_override::Union{Nothing,Symbol}=nothing)
  doc = doc_of(v)
  n_reds = (doc === nothing || doc.locked) ? 0 : length(doc.redactions)
  eff_mode = mode_override === nothing ? v.mode : mode_override
  show_strip = mode_override !== nothing || v.toolbar_open || eff_mode != :view || n_reds > 0
  show_strip || return nothing

  sym_tool(tool::Symbol, glyph::String, tip::String; title::String="") =
    _glyph_tool_btn!(v, (:tool, tool), glyph, tip; title=title, active=(v.tool == tool),
                     act=_ -> set_tool!(v, tool))

  items = Any[]
  if eff_mode == :fill
    append!(items, Any[
      sym_tool(:select, "select", "Select or click fields  V"),
      sym_tool(:fill_text, "fill_text", "Click anywhere to type text  F"; title="Type"),
      sym_tool(:fill_check, "fill_check", "Place checkmark"),
      sym_tool(:fill_cross, "fill_cross", "Place cross mark"),
      sym_tool(:fill_dot, "fill_dot", "Place dot mark"),
      sym_tool(:fill_date, "fill_date", "Place today's date  D"; title="Date"),
      _vsep(pal),
      _pill_button!(v, :fill_profile, "Fill Profile"; tip="Autofill fields from pdf-profile.md",
                    act=_ -> fill_from_profile!(v)),
      _pill_button!(v, :fill_detect, "Detect Fields"; tip="Detect blank lines & checkboxes on this page",
                    act=_ -> detect_flat_fields!(v)),
      _pill_button!(v, :fill_clear, "Clear"; tip="Clear all editable form fields",
                    act=_ -> clear_form!(v)),
      _pill_button!(v, :fill_tint, "Field Tint"; active=v.show_form_tint,
                    tip="Toggle subtle shading over form fields",
                    act=_ -> (v.show_form_tint = !v.show_form_tint; redraw_in!(v, 0))),
      _pill_button!(v, :fill_edit_prof, "Profile…"; tip="Open pdf-profile.md",
                    act=_ -> open_profile_file!(v, PDFForms.default_profile_path())),
    ])
  elseif eff_mode == :annotate
    # Crisp vector symbols (no words for shapes like rectangle/oval/line/arrow)
    append!(items, Any[
      sym_tool(:select, "select", "Select  (V)"),
      _vsep(pal),
      sym_tool(:highlight, "highlight", "Highlight  (H)"),
      sym_tool(:underline, "underline", "Underline  (U)"),
      sym_tool(:strikeout, "strikeout", "Strikethrough  (K)"),
      _vsep(pal),
      sym_tool(:freetext, "freetext", "Text Box  (T)"),
      sym_tool(:note, "note", "Sticky Note  (N)"),
      _vsep(pal),
      sym_tool(:line, "line", "Line"),
      sym_tool(:arrow, "arrow", "Arrow"),
      sym_tool(:rect, "rect", "Rectangle"),
      sym_tool(:oval, "oval", "Oval"),
      _vsep(pal),
      sym_tool(:ink, "ink", "Freehand Pen  (P)"),
      sym_tool(:eraser, "eraser", "Eraser  (E)"),
    ])
  elseif eff_mode == :sign
    append!(items, Any[
      sym_tool(:signature, "signature", "Place signature  (G)"; title="Signature"),
      sym_tool(:stamp, "stamp", "Place stamp"; title="Stamp"),
      sym_tool(:image, "image", "Insert image"; title="Image"),
      sym_tool(:fill_date, "fill_date", "Insert today's date  (D)"; title="Date"),
      _vsep(pal),
      _pill_button!(v, :sign_open_pad, "Signatures…"; tip="Manage & pick saved signatures",
                    act=_ -> open_signature_picker!(v; target_page=0)),
    ])
  elseif eff_mode == :edit
    append!(items, Any[
      sym_tool(:select, "select", "Select  (V)"),
      _vsep(pal),
      sym_tool(:edit_text, "edit_text", "Edit baked PDF text in place"; title="Edit Text"),
      sym_tool(:redact, "redact", "Mark area for permanent redaction"; title="Redact"),
    ])
  end

  if n_reds > 0
    isempty(items) || push!(items, _vsep(pal))
    crimson_bg = colorant"rgb(198,40,40)"
    crimson_hov = colorant"rgb(168,28,28)"
    apply_btn = _press!(v, :red_apply; tip="Permanently remove underlying text & content in marked areas",
                        act=_ -> apply_redactions_now!(v)) do hov
      Row(height(26px), padding(10px, 0px), child_gap=5px, radius(6px), Alignment.Center,
          background(hov ? crimson_hov : crimson_bg),
        Icon("exclamation-triangle", size=11px, color=colorant"rgb(255,255,255)"),
        label("Apply Redactions Permanently", 12px, color=colorant"rgb(255,255,255)", weight="Semibold"))
    end
    clear_btn = _pill_button!(v, :red_clear, "Clear"; tip="Clear pending redaction marks",
                              act=_ -> (PDFCmd.clear_redactions!(v.state); v.selected_redaction_id = ""; redraw_in!(v, 0)))
    push!(items, Row(height(28px), padding(6px, 0px), child_gap=6px, radius(7px), Alignment.Center,
                     background(pal.err_bg), border(1px, :solid, pal.err_line),
      label("$(n_reds) pending $(n_reds == 1 ? "redaction" : "redactions")", 12px, color=pal.err_ink, weight="Semibold"),
      apply_btn,
      clear_btn))
  end

  isempty(items) && return nothing

  Row(height(TOOL_STRIP_H), padding(0px, 8px, 0px, 8px), child_gap=3px,
      align=Alignment.Center, clip_x=true,
    items...,
    _vsep(pal),
    _icon_btn!(v, :strip_close, "x", "Hide toolbar";
               act=_ -> (v.mode = :view; v.toolbar_open = false; v.tool = :select; redraw_in!(v, 0)),
               box_w=22px, box_h=22px, size=11px))
end

"Right-aligned compact floating toolbar card holding mode tabs, actions, and animated tool strip."
function _describe_ribbon(v::PDFEditorView, pal)
  over = _topbar_over(v)
  v.mode != :view && (_LAST_STRIP_MODE[v] = v.mode)
  has_tools = _ribbon_has_tools(v)
  tp = _panel_open_frac(v, :tool_strip, has_tools)
  r_right = (_panel_round(v), _corner_round(v, 2), _panel_round(v), _panel_round(v))

  # Measure resting widths so width + height smoothly interpolate between collapsed and expanded states
  rc_node = get(v.parts, :ribbon_card, nothing)
  rc_rect = rc_node === nothing ? nothing : rect(rc_node)
  strip_mode = v.mode != :view ? v.mode : get(_LAST_STRIP_MODE, v, :view)

  if tp <= 1e-3
    rc_rect !== nothing && num(rc_rect.width) > 120.0 && (_RIBBON_COLLAPSED_W[v] = Float64(num(rc_rect.width)))
    return _card!(v, :ribbon_card,
      Column(_panel_look(v, pal, r_right)...,
             padding(over, 0px, over, 0px), child_gap=0px, Alignment.End,
        _describe_topbar(v, pal)))
  end

  strip = _describe_tool_strip(v, pal; mode_override=(strip_mode == :view ? nothing : strip_mode))
  if strip === nothing
    return _card!(v, :ribbon_card,
      Column(_panel_look(v, pal, r_right)...,
             padding(over, 0px, over, 0px), child_gap=0px, Alignment.End,
        _describe_topbar(v, pal)))
  end

  if tp >= 0.999
    if rc_rect !== nothing && num(rc_rect.width) > 120.0 && strip_mode != :view
      get!(_RIBBON_EXPANDED_W, v, Dict{Symbol,Float64}())[strip_mode] = Float64(num(rc_rect.width))
    end
    return _card!(v, :ribbon_card,
      Column(_panel_look(v, pal, r_right)...,
             padding(over, 0px, 0px, 0px), child_gap=0px, Alignment.End,
        Box(padding(0px, 0px, over, 0px), _describe_topbar(v, pal)),
        Box(width(grow=grow), height(1px), background(tint(pal.line, 0.55))),
        strip))
  end

  # Smoothly unfold height and width simultaneously while keeping topbar pinned top-right
  default_exp_w = strip_mode == :fill ? 640.0 :
                  strip_mode == :annotate ? 470.0 :
                  strip_mode == :sign ? 410.0 : 340.0
  collapsed_w = get(_RIBBON_COLLAPSED_W, v, 360.0)
  exp_map = get(_RIBBON_EXPANDED_W, v, nothing)
  expanded_w = max(collapsed_w, exp_map === nothing ? default_exp_w : get(exp_map, strip_mode, default_exp_w))
  cur_w = collapsed_w + (expanded_w - collapsed_w) * tp
  vis_h = Float64(num(TOOL_STRIP_H)) * tp
  strip_slot = Box(fixed(px(max(20.0, cur_w - 2.0))), height(px(vis_h)), Alignment.Start, justify=Alignment.End,
                   clip=true, strip)

  _card!(v, :ribbon_card,
    Column(_panel_look(v, pal, r_right)...,
           padding(over, 0px, 0px, 0px), child_gap=0px, Alignment.End,
      Box(padding(0px, 0px, over, 0px), _describe_topbar(v, pal)),
      Box(width(grow=grow), height(1px), background(tint(pal.line, 0.55 * tp))),
      strip_slot))
end

function _describe_form_banner(v::PDFEditorView, pal)
  doc = doc_of(v)
  (doc === nothing || doc.locked || v.form_bar_dismissed) && return nothing
  n_native = count(f -> !f.synthetic && f.kind != :button, doc.fields)
  n_native > 0 || return nothing

  # It's under the toolbar, at the right, so the toolbar keeps its room beside the file's name in a narrow window
  _card!(v, :form_banner_card,
    Row(height(FORM_BANNER_H), padding(0px, 12px, 0px, 12px), child_gap=6px, radius(_panel_round(v)),
        Alignment.Center, background(pal.banner_bg),
        border(1px, :solid, pal.banner_line),
        shadow(0, 2, 10, RGBA(0, 0, 0, pal.dark ? 0.3 : 0.08)),
      Icon("ui-checks-grid", size=12px, color=pal.accent),
      label("This PDF has $(n_native) fillable form $(n_native == 1 ? "field" : "fields")", 12px, color=pal.ink),
      Box(width(8px)),
      _pill_button!(v, :fb_fill, "Fill with Profile"; accent=true,
                    tip="Autofill fields from pdf-profile.md",
                    act=_ -> fill_from_profile!(v)),
      _pill_button!(v, :fb_detect, "Detect Fields";
                    tip="Detect additional flat-form blanks",
                    act=_ -> detect_flat_fields!(v)),
      _pill_button!(v, :fb_clear, "Clear Form";
                    tip="Clear all editable form fields",
                    act=_ -> clear_form!(v)),
      _pill_button!(v, :fb_flatten, "Flatten Copy";
                    tip="Write a read-only flattened PDF copy",
                    act=_ -> flatten_copy!(v)),
      _icon_btn!(v, :fb_dismiss, "x", "Dismiss";
                 act=_ -> (v.form_bar_dismissed = true; redraw_in!(v, 0)),
                 box_w=22px, box_h=22px, size=11px)))
end

function _describe_error_banner(v::PDFEditorView, pal)
  isempty(v.error_message) && return nothing
  Row(width(grow=grow), justify=Alignment.Center,
    _card!(v, :err_banner_card,
      Row(width(max=720px), padding(12px, 7px), child_gap=8px, radius(_panel_round(v)), Alignment.Center,
          background(pal.err_bg),
          border(1px, :solid, pal.err_line),
          shadow(0, 2, 10, RGBA(0, 0, 0, pal.dark ? 0.3 : 0.08)),
        Icon("exclamation-triangle", size=13px, color=pal.err_ink),
        Box(width(grow=grow), Alignment.Start, label(v.error_message, 12px, color=pal.err_ink)),
        _icon_btn!(v, :err_dismiss, "x", "Dismiss";
                   act=_ -> (v.error_message = ""; redraw_in!(v, 0)),
                   box_w=22px, box_h=22px, size=11px))))
end

function _describe_locked_overlay(v::PDFEditorView, pal)
  doc = doc_of(v)
  (doc === nothing || !doc.locked) && return nothing

  if v.unlock_input === nothing
    ti = TextInput(
      text="",
      placeholder="Password",
      hidden=true,
      font_family=SANS,
      font_size=13px,
      color=pal.ink,
      look=(_, inner) -> Row(width(grow=grow), height(grow=grow), padding(8px, 0px), Alignment.Center, clip=true, inner)
    )
    v.unlock_input = _own!(v, ti)
  else
    v.unlock_input.color = pal.ink
  end

  Column(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.Center,
    _card!(v, :locked_card,
      Column(fixed(320px), padding(20px), child_gap=12px, _panel_look(v, pal, 10px)..., Alignment.Start,
        Row(child_gap=8px, Alignment.Center,
          Icon("lock", size=15px, color=pal.accent),
          label("Password Required", 14px, color=pal.ink, weight="Semibold")),
        label("Enter the password to view $(basename(v.path)).", 12px, color=pal.dim),
        Box(width(grow=grow), height(32px), radius(6px),
            background(pal.bg), border(1px, :solid, pal.line),
          v.unlock_input),
        (isempty(v.unlock_error) ? () : (label(v.unlock_error, 11.5px, color=pal.err_ink),))...,
        Row(width(grow=grow), justify=Alignment.End,
          _pill_button!(v, :unlock_btn, "Unlock"; accent=true, act=_ -> unlock!(v))))))
end

function _describe_find_bar(v::PDFEditorView, pal)
  v.find_open || return nothing
  ti = _ensure_find_input!(v)
  ti.color = pal.ink
  if ti.text != v.find_query
    run_find!(v, ti.text)
  end

  n_hits = length(v.search_hits)
  count_str = isempty(strip(v.find_query)) ? "" :
              (n_hits == 0 ? "0 / 0" : "$(v.active_hit_idx) / $(n_hits)")

  _card!(v, :find_bar_card,
    Row(fixed(FIND_BAR_W), height(34px), padding(8px, 0px), child_gap=4px,
        _panel_look(v, pal, _panel_round(v))..., Alignment.Center,
      Icon("search", size=12px, color=pal.dim),
      Box(width(grow=grow), height(24px), ti),
      (isempty(count_str) ? () : (Box(padding(4px, 0px), label(count_str, 11.5px, color=pal.dim)),))...,
      _icon_btn!(v, :find_prev, "chevron-up", "Previous Match  ⇧⌘G";
                 act=_ -> next_find_hit!(v, -1), disabled=(n_hits == 0), box_w=22px, box_h=22px, size=11px),
      _icon_btn!(v, :find_next, "chevron-down", "Next Match  ⌘G";
                 act=_ -> next_find_hit!(v, 1), disabled=(n_hits == 0), box_w=22px, box_h=22px, size=11px),
      _icon_btn!(v, :find_close, "x", "Close Find  Esc";
                 act=_ -> close_find!(v), box_w=22px, box_h=22px, size=11px)))
end

function _dismiss_status_toast!(v::PDFEditorView)
  v.status_message = ""
  v.status_until = 0.0
  delete!(_STATUS_TOAST_ACTIONS, v)
  redraw_in!(v, 0)
  nothing
end

function _describe_status_toast(v::PDFEditorView, pal)
  isempty(v.status_message) && return nothing
  if v.status_until > 0.0 && time() >= v.status_until
    v.status_message = ""
    v.status_until = 0.0
    delete!(_STATUS_TOAST_ACTIONS, v)
    return nothing
  end
  act_pair = get(_STATUS_TOAST_ACTIONS, v, nothing)
  link_el = if act_pair !== nothing
    lbl, fn = act_pair
    (
      _press!(v, :toast_action; tip=lbl, act=_ -> begin
        _dismiss_status_toast!(v)
        fn()
      end) do hov
        Row(height(30px), padding(12px, 0px), child_gap=5px, radius(7px), Alignment.Center,
            background(hov ? pal.select : tint(pal.select, 0.6)),
          label(lbl, 13px, color=pal.accent, weight="Semibold"),
          Icon("chevron-right", size=10px, color=pal.accent))
      end,
    )
  else
    ()
  end

  _card!(v, :status_toast_card,
    Row(padding(16px, 12px), child_gap=12px, _panel_look(v, pal, 12px)..., align=Alignment.Center,
      Icon("info-circle", size=16px, color=pal.accent),
      label(v.status_message, 13.5px, color=pal.ink, weight="Medium"),
      link_el...,
      _icon_btn!(v, :toast_close, "x", "Dismiss";
                 act=_ -> _dismiss_status_toast!(v), box_w=24px, box_h=24px, size=12px)))
end

function _describe_bottom_pill(v::PDFEditorView, pal)
  doc = doc_of(v)
  (doc === nothing || doc.locked || isempty(doc.pages)) && return nothing
  n = length(doc.pages)
  pct = "$(round(Int, v.effective_scale * 100))%"
  mode_label = v.view_mode == :scroll ? "Scroll" : (v.view_mode == :single ? "Single" : "Spread")
  next_mode = v.view_mode == :scroll ? :single : (v.view_mode == :single ? :spread : :scroll)

  Row(width(grow=grow), justify=Alignment.Center,
    _card!(v, :bottom_pill_card,
      Row(height(BOTTOM_PILL_H), padding(6px, 0px), child_gap=2px,
          _panel_look(v, pal, _panel_round(v))..., Alignment.Center,
        _icon_btn!(v, :pill_prev, "chevron-left", "Previous Page";
                   act=_ -> step_page!(v, -1), disabled=(v.current_page <= 1), box_w=24px, box_h=24px, size=11px),
        Box(padding(4px, 0px), label("$(v.current_page) / $(n)", 12px, color=pal.ink)),
        _icon_btn!(v, :pill_next, "chevron-right", "Next Page";
                   act=_ -> step_page!(v, 1), disabled=(v.current_page >= n), box_w=24px, box_h=24px, size=11px),
        _vsep(pal),
        _icon_btn!(v, :pill_zout, "dash", "Zoom Out  ⌘-";
                   act=_ -> zoom_out!(v), disabled=(v.effective_scale <= MIN_ZOOM + 1e-3), box_w=24px, box_h=24px, size=12px),
        _press!(v, :pill_pct; tip="Reset to 100%  ⌘1", act=_ -> zoom_actual!(v)) do hovered
          Box(height(24px), padding(5px, 0px), radius(5px), Alignment.Center,
              background(hovered ? pal.hover : clear),
            label(pct, 12px, color=pal.ink))
        end,
        _icon_btn!(v, :pill_zin, "plus", "Zoom In  ⌘+";
                   act=_ -> zoom_in!(v), disabled=(v.effective_scale >= MAX_ZOOM - 1e-3), box_w=24px, box_h=24px, size=12px),
        _press!(v, :pill_fit; tip="Toggle Fit Width / Fit Page  ⌘0",
                act=_ -> (v.fit_mode == :width ? zoom_fit_page!(v) : zoom_fit_width!(v))) do hovered
          active = v.fit_mode != :custom
          Box(height(24px), padding(6px, 0px), radius(5px), Alignment.Center,
              background(active ? pal.select : hovered ? pal.hover : clear),
            label(v.fit_mode == :page ? "Page" : "Fit", 11.5px, color=active ? pal.accent : pal.dim, weight="Medium"))
        end,
        _vsep(pal),
        _press!(v, :pill_view; tip="Switch Scroll / Single / Spread",
                act=_ -> set_view_mode!(v, next_mode)) do hovered
          Box(height(24px), padding(6px, 0px), radius(5px), Alignment.Center,
              background(hovered ? pal.hover : clear),
            label(mode_label, 11.5px, color=pal.dim, weight="Medium"))
        end)))
end

function _describe_inline_overlay(v::PDFEditorView)
  v.inline_editor === nothing && return nothing
  sync_inline_bounds!(v)
  bx, by, bw, bh = v.inline_bounds
  vw, vh = v.canvas_rect[3], v.canvas_rect[4]
  (bw <= 1.0 || bh <= 1.0) && return nothing
  # Hide visually if completely scrolled out of viewport
  (bx + bw <= 0.0 || by + bh <= 0.0 || bx >= vw || by >= vh) && return nothing

  # Center the baked PDF text-edit box vertically on the span's exact cap-height center
  # (matching TextInput's `ct.top + m.capHeight` baseline placement) and expand outward
  # horizontally by `border(1px) + padding_left(2px) = 3px` so text stays at exact `(bx, by)`.
  if v.active_text_edit_span !== nothing
    sp = v.active_text_edit_span
    fs = max(4.0, (sp.font_size > 0 ? sp.font_size : 12.0) * v.effective_scale)
    cur_txt = inline_text(v.inline_editor)
    est_w = max(bw, length(cur_txt) * fs * 0.68 + 10.0)
    chrome_x = 3.0
    cap_cy = by + 0.411 * bh
    oh = max(bh + 2.0, fs * 1.3 + 2.0)
    bx = max(0.0, bx - chrome_x)
    by = max(0.0, cap_cy - oh * 0.5)
    bw = min(max(16.0, vw - bx - 4.0), max(bw + 2.0 * chrome_x + 12.0, est_w + 2.0 * chrome_x + 12.0))
    bh = oh
  elseif !isempty(v.active_annot_id)
    a = _selected_annot(v)
    if a !== nothing && a.kind == :note
      bw = max(bw, 180.0)
      bh = max(bh, 56.0)
    elseif a !== nothing && a.kind == :freetext
      # Expand outward by 1px border so FreeText lines stay in the exact same position
      bx = max(0.0, bx - 1.0)
      by = max(0.0, by - 1.0)
      bw += 2.0
      bh += 2.0
    end
  end

  Box(width(grow=grow), height(grow=grow), Alignment.Start, justify=Alignment.Start, clip=true,
      padding(px(max(0.0, by)), 0px, 0px, px(max(0.0, bx))),
    Box(fixed(px(max(16.0, bw))), height(px(max(12.0, bh))), Alignment.Start, v.inline_editor))
end

function describe(v::PDFEditorView)
  # Auto-load on first frame if constructed with a path
  if !isempty(v.path) && v.state === nothing && isempty(v.error_message)
    load!(v)
  end
  poll_background!(v)

  pal = _palette(v)
  gap = _panel_gap(v)

  # Center column: transparent top drag grip (with filename crumb), error banner, locked card
  center_items = Any[_describe_center_grip(v, pal)]
  err_bar = _describe_error_banner(v, pal)
  err_bar === nothing || push!(center_items, err_bar)
  locked_layer = _describe_locked_overlay(v, pal)
  locked_layer === nothing || push!(center_items, locked_layer)

  # Right column: right-aligned compact toolbar, the form bar under it, Find bar, and Inspector
  right_items = Any[_describe_ribbon(v, pal)]
  form_bar = _describe_form_banner(v, pal)
  form_bar === nothing || push!(right_items, form_bar)
  find_bar = _describe_find_bar(v, pal)
  find_bar === nothing || push!(right_items, find_bar)
  insp = describe_inspector(v)
  insp === nothing || push!(right_items, insp)

  # Left column: top-left Pages toolbar (compact when collapsed, hugs thumbnails when expanded)
  sb = describe_sidebar(v)
  top_cols = Any[]
  sb === nothing || push!(top_cols, sb)
  push!(top_cols, Column(width(grow=grow), height(grow=grow), child_gap=gap, Alignment.Center, center_items...))
  push!(top_cols, Column(height(grow=grow), child_gap=gap, Alignment.End, right_items...))

  chrome_rows = Any[
    Row(width(grow=grow), height(grow=grow), child_gap=gap, Alignment.Start, top_cols...),
  ]
  pill = _describe_bottom_pill(v, pal)
  pill === nothing || push!(chrome_rows, pill)

  layers = Any[_canvas(v)]
  inline_layer = _describe_inline_overlay(v)
  inline_layer === nothing || push!(layers, inline_layer)
  push!(layers, Column(width(grow=grow), height(grow=grow), padding(gap), child_gap=gap, Alignment.Start, chrome_rows...))
  toast = _describe_status_toast(v, pal)
  if toast !== nothing
    push!(layers, Box(width(grow=grow), height(grow=grow), padding(16px),
                      Alignment.End, justify=Alignment.End, toast))
  end
  sig_layer = _describe_signature_picker(v, pal)
  sig_layer === nothing || push!(layers, sig_layer)
  exp_layer = _describe_export_sheet(v, pal)
  exp_layer === nothing || push!(layers, exp_layer)

  er = edge_rounds(v)
  round_attrs = er === nothing ? () : (radius(er...),)
  Stack(width(grow=grow), height(grow=grow), Alignment.Start, background(pal.canvas), round_attrs..., layers...)
end

# Quick page helpers wired into Pages tool strip
function _rotate_current!(v::PDFEditorView, delta_deg::Int)
  doc = doc_of(v)
  (doc === nothing || doc.locked || !(1 <= v.current_page <= length(doc.pages))) && return
  commit_inline_edit!(v)
  PDFCmd.rotate_page!(v.state, v.current_page, delta_deg)
  compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
  redraw_in!(v, 0)
  nothing
end

function _insert_blank_after_current!(v::PDFEditorView)
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return
  commit_inline_edit!(v)
  pg = clamp(v.current_page, 0, length(doc.pages))
  w, h = pg >= 1 ? (doc.pages[pg].width, doc.pages[pg].height) : (612.0, 792.0)
  PDFCmd.insert_blank_page!(v.state, pg + 1; width=w, height=h)
  empty!(v.page_spans_cache)
  scroll_to_page!(v, pg + 1)
  nothing
end

function _delete_current_page!(v::PDFEditorView)
  doc = doc_of(v)
  (doc === nothing || doc.locked || length(doc.pages) <= 1) && return
  commit_inline_edit!(v)
  pg = clamp(v.current_page, 1, length(doc.pages))
  PDFCmd.delete_pages!(v.state, [pg])
  scroll_to_page!(v, min(pg, page_count(v)))
  nothing
end

# ---------------------------------------------------------------------------
# Canvas Rendering (`draw(ctx, size, ui::ConcreteRect, c::PDFCanvas)`)
# ---------------------------------------------------------------------------

draw(ctx, size, ui::ConcreteRect, c::PDFCanvas) = begin
  v = c.of::PDFEditorView
  left, top, vw, vh = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  v.canvas_rect = (left, top, vw, vh)
  (vw <= 0.0 || vh <= 0.0) && return nothing

  pal = _palette(v)
  bg_paint = Skia.sk_paint_new()
  Skia.sk_paint_set_color(bg_paint, _color_to_argb(pal.canvas))
  Skia.sk_paint_set_style(bg_paint, Skia.SK_PAINT_STYLE_FILL)
  Skia.sk_canvas_draw_rect(ctx, Ref(Skia.sk_rect_t(Float32(left), Float32(top), Float32(left + vw), Float32(top + vh))), bg_paint)
  Skia.sk_paint_delete(bg_paint)

  doc = doc_of(v)
  (doc === nothing || doc.locked || isempty(doc.pages)) && return nothing

  old_bounds = v.inline_bounds
  compute_page_layouts!(v, vw, vh)
  new_bounds = sync_inline_bounds!(v)
  if v.inline_editor !== nothing &&
     (abs(new_bounds[1] - old_bounds[1]) + abs(new_bounds[2] - old_bounds[2]) +
      abs(new_bounds[3] - old_bounds[3]) + abs(new_bounds[4] - old_bounds[4])) > 0.5
    redraw_in!(v, 0)
  end

  dpr = _canvas_density(ctx)
  clip_tuple = (left, top, vw, vh)
  sc = v.effective_scale
  active_fid = isempty(v.active_field_id) ? nothing : v.active_field_id
  active_aid = isempty(v.active_annot_id) ? nothing : v.active_annot_id
  sel_aid = isempty(v.selected_annot_id) ? nothing : v.selected_annot_id
  active_hit = (1 <= v.active_hit_idx <= length(v.search_hits)) ? v.active_hit_idx : nothing

  anim_fast = _viewport_insets_animating(v)
  with_clip(ctx, ui.left, ui.top, ui.width, ui.height) do
    for lay in v.page_layouts
      ox = left + lay.x - v.scroll_x
      oy = top + lay.y - v.scroll_y
      if ox + lay.w + 24.0 < left || oy + lay.h + 24.0 < top ||
         ox - 24.0 > left + vw || oy - 24.0 > top + vh
        continue
      end
      PDFRender.draw_page_base!(ctx, v.cache, doc, lay.page, ox, oy, sc, dpr, clip_tuple;
                                fast_preview=anim_fast)
      PDFRender.draw_page_overlays!(
        ctx, v.cache, doc, lay.page, ox, oy, sc;
        show_form_tint = v.show_form_tint,
        active_field_id = active_fid,
        dirty_field_ids = v.dirty_field_ids,
        active_annot_id = active_aid,
        selected_annot_id = sel_aid,
        search_hits = v.search_hits,
        active_hit = active_hit,
        selection_quads = (v.selection_page == lay.page) ? v.selection_quads : PDFDoc.Rect[],
        draft_stroke = (v.draft_page == lay.page) ? v.draft_stroke : nothing,
        draft_rect = (v.draft_page == lay.page) ? v.draft_rect : nothing,
        draft_line = (v.draft_page == lay.page) ? v.draft_line : nothing,
        draft_kind = (v.drag_state !== nothing && hasproperty(v.drag_state, :annot_kind) && v.drag_state.kind == :move && v.drag_state.annot_kind == :arrow) ? :arrow : v.tool,
        draft_color = (v.drag_state !== nothing && hasproperty(v.drag_state, :kind) && v.drag_state.kind in (:move, :resize)) ? "#1a73e8" : v.prop_color,
        draft_stroke_width = v.prop_stroke_width,
      )
    end
  end
  nothing
end

# ---------------------------------------------------------------------------
# Pointer, Scroll, Pinch & Keyboard Event Handling
# ---------------------------------------------------------------------------

function _place_fill_stamp!(v::PDFEditorView, page::Int, px_pdf::Float64, py_pdf::Float64)
  doc = doc_of(v)
  (doc === nothing || !(1 <= page <= length(doc.pages))) && return
  pinfo = doc.pages[page]
  t = v.tool
  if t == :fill_text
    r = _view_box_to_pdf_rect(pinfo, (px_pdf, py_pdf), 160.0, 22.0; center=false)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:freetext, page=page, rect=r, text="",
      color=v.prop_text_color, font_name=v.prop_font_name, font_size=v.prop_font_size,
    ))
    activate_annot_text!(v, a)
  elseif t == :fill_check || t == :fill_cross || t == :fill_dot
    kind = t == :fill_check ? :check : (t == :fill_cross ? :cross : :dot)
    sz = kind == :dot ? 10.0 : 14.0
    r = _view_box_to_pdf_rect(pinfo, (px_pdf, py_pdf), sz, sz; center=true)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(kind=kind, page=page, rect=r, color=v.prop_text_color))
    _select_annot!(v, a.id)
    redraw_in!(v, 0)
  elseif t == :fill_date
    today_str = Dates.format(Dates.today(), "yyyy-mm-dd")
    r = _view_box_to_pdf_rect(pinfo, (px_pdf, py_pdf), 96.0, 18.0; center=false)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:freetext, page=page, rect=r, text=today_str,
      color=v.prop_text_color, font_name=v.prop_font_name, font_size=v.prop_font_size,
    ))
    _select_annot!(v, a.id)
    redraw_in!(v, 0)
  end
  nothing
end

function _ensure_resize_cursors!()
  mod = parentmodule(cursor)
  (isdefined(mod, :cursor_shapes) && isdefined(mod, :GLFW)) || return nothing
  shapes = getfield(mod, :cursor_shapes)
  glfw = getfield(mod, :GLFW)
  if !haskey(shapes, :resize_y) && isdefined(glfw, :RESIZE_NS_CURSOR)
    shapes[:resize_y] = getfield(glfw, :RESIZE_NS_CURSOR)
  end
  if !haskey(shapes, :resize_nwse) && isdefined(glfw, :RESIZE_NWSE_CURSOR)
    shapes[:resize_nwse] = getfield(glfw, :RESIZE_NWSE_CURSOR)
  end
  if !haskey(shapes, :resize_nesw) && isdefined(glfw, :RESIZE_NESW_CURSOR)
    shapes[:resize_nesw] = getfield(glfw, :RESIZE_NESW_CURSOR)
  end
  nothing
end

function _resize_handle_cursor(h::Symbol)::Symbol
  _ensure_resize_cursors!()
  sym = if h in (:e, :w)
    :resize_x
  elseif h in (:n, :s)
    :resize_y
  elseif h in (:nw, :se)
    :resize_nwse
  elseif h in (:ne, :sw)
    :resize_nesw
  else
    return :arrow
  end
  mod = parentmodule(cursor)
  shapes = isdefined(mod, :cursor_shapes) ? getfield(mod, :cursor_shapes) : nothing
  (shapes !== nothing && haskey(shapes, sym)) ? sym : :hand
end

cursor(c::PDFCanvas) = begin
  v = c.of::PDFEditorView
  v.pan_grab !== nothing && return :hand
  w = window_of(c)
  w !== nothing && (Keys.space in w.keys) && return :hand
  ds = v.drag_state
  if ds !== nothing && ds.kind == :resize
    return _resize_handle_cursor(ds.handle)
  end
  v.tool == :edit_text && return :ibeam
  if v.tool in (:fill_text, :fill_check, :fill_cross, :fill_dot, :fill_date,
                :highlight, :underline, :strikeout, :freetext, :note,
                :line, :arrow, :rect, :oval, :ink, :eraser, :signature, :stamp, :image, :redact)
    return :crosshair
  end
  if w !== nothing && doc_of(v) !== nothing
    lx, ly = canvas_local(v, num(w.mouse[1]), num(w.mouse[2]))
    sel = _selected_annot(v)
    if sel !== nothing
      sb = _annot_screen_bounds(v, sel)
      if sb !== nothing
        h = PDFRender.hit_resize_handle(PDFRender.selection_frame(sb), lx, ly; tol=7.0)
        h != :none && return _resize_handle_cursor(h)
      end
    end
    hit = screen_to_page_pdf(v, lx, ly)
    if hit !== nothing
      f = hit_form_field(doc_of(v), hit[1], hit[2], hit[3])
      if f !== nothing
        return f.kind == :text ? :ibeam : :hand
      end
    end
  end
  :arrow
end

onkey(c::PDFCanvas, e::KeyPress{Keys.mouse_middle}) = begin
  v = c.of::PDFEditorView
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])
  v.pan_grab = (mx, my, v.scroll_x, v.scroll_y)
  focus(c)
  handled
end

onkey(c::PDFCanvas, ::KeyRelease{Keys.mouse_middle}) = begin
  v = c.of::PDFEditorView
  v.pan_grab = nothing
  handled
end

onkey(c::PDFCanvas, e::KeyPress{Keys.mouse_left}) = begin
  v = c.of::PDFEditorView
  w = e.window
  doc = doc_of(v)
  mx, my = num(w.mouse[1]), num(w.mouse[2])

  # Space + drag pans the viewport cleanly
  if Keys.space in w.keys
    v.pan_grab = (mx, my, v.scroll_x, v.scroll_y)
    focus(c)
    return handled
  end

  if doc === nothing || doc.locked
    focus(c)
    return handled
  end

  now = time()
  is_double = (now - v.last_click_time) < DOUBLE_CLICK_S &&
              hypot(mx - v.last_click_pos[1], my - v.last_click_pos[2]) < 6.0
  v.last_click_time = now
  v.last_click_pos = (mx, my)

  lx, ly = canvas_local(v, mx, my)
  hit = screen_to_page_pdf(v, lx, ly)
  if hit === nothing
    commit_inline_edit!(v)
    clear_selection!(v)
    v.active_field_id = ""
    v.selected_annot_id = ""
    focus(c)
    redraw_in!(v, 0)
    return handled
  end

  pg, px_pdf, py_pdf = hit
  v.current_page = pg

  # 0. Selected annotation 8-handle resize takes top priority in :select mode
  if v.tool == :select && !isempty(v.selected_annot_id)
    sel = _selected_annot(v)
    if sel !== nothing && sel.page == pg
      sb = _annot_screen_bounds(v, sel)
      if sb !== nothing
        h = PDFRender.hit_resize_handle(PDFRender.selection_frame(sb), lx, ly; tol=7.0)
        if h != :none
          commit_inline_edit!(v)
          clear_selection!(v)
          orig_b = _annot_pdf_bounds(sel)
          if orig_b !== nothing
            v.drag_state = (
              kind = :resize,
              annot_id = sel.id,
              annot_kind = sel.kind,
              page = pg,
              handle = h,
              orig_annot = deepcopy(sel),
              orig_rect = orig_b,
              orig_line = sel.line_points,
              new_rect = orig_b,
              start_pdf = (Float64(px_pdf), Float64(py_pdf)),
            )
            v.draft_page = 0
            v.draft_rect = nothing
            v.draft_line = nothing
            focus(c)
            redraw_in!(v, 0)
            return handled
          end
        end
      end
    end
  end

  # 1. Interactive form fields take priority in :select (unless clicking already-selected annot) and :fill_* tools
  if v.tool in (:select, :fill_text, :fill_check, :fill_cross, :fill_dot, :fill_date)
    sel_hit = (v.tool == :select && !isempty(v.selected_annot_id)) ? hit_annot(doc, pg, px_pdf, py_pdf) : nothing
    if sel_hit === nothing || sel_hit.id != v.selected_annot_id
      f = hit_form_field(doc, pg, px_pdf, py_pdf)
      if f !== nothing
        if f.kind == :text
          activate_field!(v, f)
        elseif f.kind == :checkbox
          commit_inline_edit!(v)
          v.active_field_id = f.id
          v.selected_annot_id = ""
          if !f.read_only && PDFCmd.set_field!(v.state, f.id, !f.checked; by_id=true)
            f.synthetic || push!(v.dirty_field_ids, f.id)
          end
          focus(c)
          redraw_in!(v, 0)
        elseif f.kind == :radio
          commit_inline_edit!(v)
          v.active_field_id = f.id
          v.selected_annot_id = ""
          if !f.read_only && PDFCmd.set_field!(v.state, f.id, true; by_id=true)
            _mark_radio_siblings_dirty!(v, f)
          end
          focus(c)
          redraw_in!(v, 0)
        elseif f.kind == :choice
          open_choice_menu!(v, f, w)
        elseif f.kind == :signature
          commit_inline_edit!(v)
          v.active_field_id = f.id
          v.selected_annot_id = ""
          sig = _active_signature(v)
          if sig !== nothing
            _apply_saved_signature!(v, sig; target_field=f, target_page=f.page, target_pt=nothing)
          else
            open_signature_picker!(v, f, w)
          end
        end
        return handled
      end
    end
  end

  # 2. Quick flat-form Fill stamp tools
  if v.tool in (:fill_text, :fill_check, :fill_cross, :fill_dot, :fill_date)
    commit_inline_edit!(v)
    _place_fill_stamp!(v, pg, px_pdf, py_pdf)
    v.inline_editor === nothing && focus(c)
    return handled
  end

  # 3. Delegate non-select tools to Task 8 tool handler
  if v.tool != :select
    commit_inline_edit!(v)
    if on_canvas_tool_press!(v, pg, px_pdf, py_pdf, w)
      (v.inline_editor === nothing && !v.sig_picker_open) && focus(c)
      return handled
    end
  end

  # 4. Select mode: hit existing annotations, pending redactions/text edits, or begin text selection drag
  commit_inline_edit!(v)
  v.active_field_id = ""
  a = hit_annot(doc, pg, px_pdf, py_pdf)
  if a !== nothing
    clear_selection!(v)
    _select_annot!(v, a.id)
    if is_double && a.kind in (:freetext, :note)
      activate_annot_text!(v, a)
    else
      on_canvas_tool_press!(v, pg, px_pdf, py_pdf, w)
      focus(c)
      redraw_in!(v, 0)
    end
    return handled
  end

  # Check pending redaction or text edit hit so Backspace/Delete removes it
  for red in Iterators.reverse(doc.redactions)
    red.page == pg || continue
    if PDFDoc.contains_point(red.rect, px_pdf, py_pdf)
      clear_selection!(v)
      _select_redaction!(v, red.id)
      focus(c)
      redraw_in!(v, 0)
      return handled
    end
  end
  for te in Iterators.reverse(doc.text_edits)
    te.page == pg || continue
    if PDFDoc.contains_point(te.rect, px_pdf, py_pdf)
      clear_selection!(v)
      _select_text_edit!(v, te.id)
      if is_double
        sp = PDFDoc.TextSpan(page=pg, rect=te.rect, text=te.replacement,
                             font_name=te.font_name, font_size=te.font_size, color=te.color)
        activate_text_edit!(v, pg, sp; existing_id=te.id)
      else
        focus(c)
        redraw_in!(v, 0)
      end
      return handled
    end
  end

  v.selected_annot_id = ""
  v.selected_redaction_id = ""
  v.selected_text_edit_id = ""
  clear_selection!(v)
  v.selecting = true
  v.selection_page = pg
  v.select_anchor = (px_pdf, py_pdf)
  focus(c)
  redraw_in!(v, 0)
  handled
end

onkey(c::PDFCanvas, e::KeyRelease{Keys.mouse_left}) = begin
  v = c.of::PDFEditorView
  v.pan_grab = nothing
  lx, ly = canvas_local(v, num(e.window.mouse[1]), num(e.window.mouse[2]))
  if v.selecting
    v.selecting = false
    hit = screen_to_page_pdf(v, lx, ly)
    if hit !== nothing && hit[1] == v.selection_page
      dist = hypot(hit[2] - v.select_anchor[1], hit[3] - v.select_anchor[2])
      if dist >= 2.0
        update_selection!(v, hit[1], hit[2], hit[3]; force=true)
      end
    end
  else
    on_canvas_tool_release!(v, lx, ly, e.window)
  end
  handled
end

onmouse(c::PDFCanvas, e::MouseMove) = begin
  v = c.of::PDFEditorView
  w = e.window
  mx, my = num(e.position[1]), num(e.position[2])

  if v.pan_grab !== nothing
    if !(Keys.mouse_left in w.keys || Keys.mouse_middle in w.keys)
      v.pan_grab = nothing
      return handled
    end
    sx0, sy0, ox, oy = v.pan_grab
    vw, vh = v.canvas_rect[3], v.canvas_rect[4]
    v.scroll_x = clamp(ox - (mx - sx0), 0.0, max(0.0, v.content_size[1] - vw))
    v.scroll_y = clamp(oy - (my - sy0), 0.0, max(0.0, v.content_size[2] - vh))
    v.last_moved = time()
    sync_inline_bounds!(v)
    redraw_in!(v, 0)
    return handled
  end

  lx, ly = canvas_local(v, mx, my)

  if v.selecting
    if !(Keys.mouse_left in w.keys)
      v.selecting = false
      return handled
    end
    hit = screen_to_page_pdf(v, lx, ly)
    if hit !== nothing && hit[1] == v.selection_page
      update_selection!(v, hit[1], hit[2], hit[3]; force=false)
    end
    return handled
  end

  if (v.drag_state !== nothing || v.draft_stroke !== nothing || v.draft_rect !== nothing || v.draft_line !== nothing)
    if on_canvas_tool_drag!(v, lx, ly, w)
      return handled
    end
  end

  handled
end

onscroll(c::PDFCanvas, e::MouseScroll) = begin
  v = c.of::PDFEditorView
  w = e.window
  dx, dy = num(e.delta[1]), num(e.delta[2])
  if Keys.cmd in w.keys
    lx, ly = canvas_local(v, num(w.mouse[1]), num(w.mouse[2]))
    factor = exp(dy / (e.wheel ? 6.0 : 30.0))
    set_zoom!(v, v.effective_scale * factor; anchor=(lx, ly))
    return handled
  end

  vw, vh = v.canvas_rect[3], v.canvas_rect[4]
  step = 30.0
  v.scroll_x = clamp(v.scroll_x - dx * step, 0.0, max(0.0, v.content_size[1] - vw))
  v.scroll_y = clamp(v.scroll_y - dy * step, 0.0, max(0.0, v.content_size[2] - vh))
  v.last_moved = time()
  compute_page_layouts!(v, vw, vh)
  sync_inline_bounds!(v)
  redraw_in!(v, 0)
  handled
end

onpinch(c::PDFCanvas, e::Pinch) = begin
  v = c.of::PDFEditorView
  lx, ly = canvas_local(v, num(e.window.mouse[1]), num(e.window.mouse[2]))
  set_zoom!(v, v.effective_scale * Float64(e.scale); anchor=(lx, ly))
  handled
end

# ---------------------------------------------------------------------------
# Window-Wide Drag Cleanup & Keyboard Shortcuts on `PDFEditorView`
# ---------------------------------------------------------------------------

onkey(v::PDFEditorView, e::KeyRelease{Keys.mouse_left}) = begin
  cleaned = false
  if v.page_drag !== nothing
    _commit_page_drag!(v)
    cleaned = true
  end
  if v.sig_draw_draft !== nothing
    _finish_sig_pad_stroke!(v)
    cleaned = true
  end
  if v.pan_grab !== nothing
    v.pan_grab = nothing
    cleaned = true
  end
  if v.selecting
    v.selecting = false
    cleaned = true
  end
  if v.drag_state !== nothing
    lx, ly = canvas_local(v, num(e.window.mouse[1]), num(e.window.mouse[2]))
    on_canvas_tool_release!(v, lx, ly, e.window)
    cleaned = true
  end
  cleaned ? handled : nothing
end

function _in_text_input(v::PDFEditorView, w)::Bool
  w === nothing && return false
  f = w.focus
  f === nothing && return false
  v.inline_editor !== nothing && inline_is_focused(v.inline_editor, w) && return true
  v.find_input !== nothing && f === v.find_input && return true
  v.unlock_input !== nothing && f === v.unlock_input && return true
  v.annot_note_input !== nothing && f === v.annot_note_input && return true
  v.sig_type_input !== nothing && f === v.sig_type_input && return true
  v.sig_label_input !== nothing && f === v.sig_label_input && return true
  v.export_pw_input !== nothing && f === v.export_pw_input && return true
  f isa TextInput && return true
  false
end

_is_typing_input(v::PDFEditorView, w)::Bool = _in_text_input(v, w)
@inline _modal_open(v::PDFEditorView)::Bool = v.sig_picker_open || v.export_sheet_open

onkey(v::PDFEditorView, e::KeyPress{Keys.s}) = begin
  m = _mods(e.window)
  if m == (true, false, false, false)
    save!(v)
    return handled
  elseif m == (true, true, false, false)
    dir0 = isempty(v.path) ? "" : dirname(v.path)
    stem0 = isempty(v.path) ? "document" : splitext(basename(v.path))[1]
    p = choose_save_file(e.window, stem0 * "-copy.pdf"; dir=dir0)
    p === nothing || save_as!(v, p)
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.z}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  m = _mods(e.window)
  m == (true, false, false, false) ? (undo!(v); handled) :
  m == (true, true, false, false) ? (redo!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.y}) = begin
  (Sys.isapple() || _in_text_input(v, e.window) || _modal_open(v)) && return nothing
  _mods(e.window) == (true, false, false, false) ? (redo!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.f}) = begin
  _modal_open(v) && return nothing
  _mods(e.window) == (true, false, false, false) ? (open_find!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.g}) = begin
  _modal_open(v) && return nothing
  m = _mods(e.window)
  if m == (true, false, false, false)
    v.find_open || open_find!(v)
    next_find_hit!(v, 1)
    return handled
  elseif m == (true, true, false, false)
    v.find_open || open_find!(v)
    next_find_hit!(v, -1)
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.c}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  if _mods(e.window) == (true, false, false, false) && !isempty(v.selection_text)
    copy_selection!(v, e.window)
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.equal}) = begin
  m = _mods(e.window)
  (m == (true, false, false, false) || m == (true, true, false, false)) ? (zoom_in!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.plus}) = begin
  m = _mods(e.window)
  (m == (true, false, false, false) || m == (true, true, false, false)) ? (zoom_in!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.minus}) = begin
  _mods(e.window) == (true, false, false, false) ? (zoom_out!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.var"0"}) = begin
  _mods(e.window) == (true, false, false, false) ? (zoom_fit_width!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.var"1"}) = begin
  _mods(e.window) == (true, false, false, false) ? (zoom_actual!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.left_bracket}) = begin
  _modal_open(v) && return nothing
  _mods(e.window) == (true, false, false, false) ? (rotate_selected_pages!(v, -90); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.right_bracket}) = begin
  _modal_open(v) && return nothing
  _mods(e.window) == (true, false, false, false) ? (rotate_selected_pages!(v, 90); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.tab}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  m = _mods(e.window)
  if m == (false, false, false, false) || m == (false, true, false, false)
    tab_field!(v, m[2] ? -1 : 1) && return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.enter}) = begin
  w = e.window
  if v.unlock_input !== nothing && w.focus === v.unlock_input
    unlock!(v)
    return handled
  elseif v.export_sheet_open && v.export_pw_input !== nothing && w.focus === v.export_pw_input
    if set_password!(v, v.export_pw_input.text)
      v.export_pw_input.text = ""
      v.export_pw_input.cursor = v.export_pw_input.anchor = 0
    end
    return handled
  elseif v.annot_note_input !== nothing && w.focus === v.annot_note_input
    commit_annot_note!(v)
    focus(_canvas(v))
    return handled
  elseif v.find_open && v.find_input !== nothing && w.focus === v.find_input
    if v.find_input.text != v.find_query
      run_find!(v, v.find_input.text)
    else
      next_find_hit!(v, Keys.shft in w.keys ? -1 : 1)
    end
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.escape}) = begin
  _unmod(e.window) || return nothing
  if v.sig_picker_open
    close_signature_picker!(v)
    return handled
  elseif v.export_sheet_open
    close_export_menu!(v)
    return handled
  elseif v.find_open
    close_find!(v)
    return handled
  elseif v.inline_editor !== nothing
    cancel_inline_edit!(v)
    focus(_canvas(v))
    return handled
  elseif !isempty(v.selection_text) || !isempty(v.selection_quads)
    clear_selection!(v)
    redraw_in!(v, 0)
    return handled
  elseif !isempty(v.active_field_id) || !isempty(v.selected_annot_id) ||
         !isempty(v.selected_redaction_id) || !isempty(v.selected_text_edit_id)
    v.active_field_id = ""
    v.selected_annot_id = ""
    v.selected_redaction_id = ""
    v.selected_text_edit_id = ""
    redraw_in!(v, 0)
    return handled
  elseif v.tool != :select
    v.tool = :select
    redraw_in!(v, 0)
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.space}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  _unmod(e.window) || return nothing
  if toggle_active_field!(v, e.window)
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.backspace}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  if _unmod(e.window) && delete_selected_annot!(v)
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.delete}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  if _unmod(e.window) && delete_selected_annot!(v)
    return handled
  end
  nothing
end

function _scroll_by!(v::PDFEditorView, dy::Float64)
  vw, vh = v.canvas_rect[3], v.canvas_rect[4]
  max_sy = max(0.0, v.content_size[2] - vh)
  v.scroll_y = clamp(v.scroll_y + dy, 0.0, max_sy)
  compute_page_layouts!(v, vw, vh)
  sync_inline_bounds!(v)
  redraw_in!(v, 0)
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.pagedown}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  _unmod(e.window) || return nothing
  if v.view_mode == :single || v.view_mode == :spread
    step_page!(v, 1)
  else
    _scroll_by!(v, max(120.0, v.canvas_rect[4] * 0.85))
  end
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.pageup}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  _unmod(e.window) || return nothing
  if v.view_mode == :single || v.view_mode == :spread
    step_page!(v, -1)
  else
    _scroll_by!(v, -max(120.0, v.canvas_rect[4] * 0.85))
  end
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.down}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  m = _mods(e.window)
  if !isempty(v.selected_annot_id) && (m == (false, false, false, false) || m == (false, true, false, false))
    _nudge_selected_annot!(v, 0.0, m[2] ? 10.0 : 1.0)
    return handled
  end
  _unmod(e.window) || return nothing
  if v.view_mode == :single && v.content_size[2] <= v.canvas_rect[4] + 2.0
    step_page!(v, 1)
  else
    _scroll_by!(v, 80.0)
  end
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.up}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  m = _mods(e.window)
  if !isempty(v.selected_annot_id) && (m == (false, false, false, false) || m == (false, true, false, false))
    _nudge_selected_annot!(v, 0.0, m[2] ? -10.0 : -1.0)
    return handled
  end
  _unmod(e.window) || return nothing
  if v.view_mode == :single && v.content_size[2] <= v.canvas_rect[4] + 2.0
    step_page!(v, -1)
  else
    _scroll_by!(v, -80.0)
  end
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.right}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  m = _mods(e.window)
  if !isempty(v.selected_annot_id) && (m == (false, false, false, false) || m == (false, true, false, false))
    _nudge_selected_annot!(v, m[2] ? 10.0 : 1.0, 0.0)
    return handled
  end
  _unmod(e.window) || return nothing
  step_page!(v, 1)
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.left}) = begin
  (_in_text_input(v, e.window) || _modal_open(v)) && return nothing
  m = _mods(e.window)
  if !isempty(v.selected_annot_id) && (m == (false, false, false, false) || m == (false, true, false, false))
    _nudge_selected_annot!(v, m[2] ? -10.0 : -1.0, 0.0)
    return handled
  end
  _unmod(e.window) || return nothing
  step_page!(v, -1)
  handled
end

# Single-letter tool shortcuts when not typing in an input field or modal
ontype(v::PDFEditorView, e::Typed) = begin
  w = e.window
  (_in_text_input(v, w) || _modal_open(v)) && return nothing
  (Keys.cmd in w.keys || Keys.ctrl in w.keys || Keys.opt in w.keys) && return nothing
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return nothing

  ch = lowercase(string(e.char))
  if ch == "v"
    set_tool!(v, :select; mode=:view)
    return handled
  elseif ch == "f"
    set_tool!(v, :fill_text; mode=:fill)
    return handled
  elseif ch == "d"
    set_tool!(v, :fill_date; mode=:fill)
    return handled
  elseif ch == "h"
    set_tool!(v, :highlight; mode=:annotate)
    return handled
  elseif ch == "u"
    set_tool!(v, :underline; mode=:annotate)
    return handled
  elseif ch == "k"
    set_tool!(v, :strikeout; mode=:annotate)
    return handled
  elseif ch == "t"
    set_tool!(v, :freetext; mode=:annotate)
    return handled
  elseif ch == "n"
    set_tool!(v, :note; mode=:annotate)
    return handled
  elseif ch == "s"
    if v.mode == :annotate
      shapes = (:rect, :oval, :arrow, :line)
      nxt = shapes[mod1(something(findfirst(==(v.tool), shapes), 0) + 1, length(shapes))]
      set_tool!(v, nxt; mode=:annotate)
    else
      set_tool!(v, :signature; mode=:sign)
    end
    return handled
  elseif ch == "p"
    set_tool!(v, :ink; mode=:annotate)
    return handled
  elseif ch == "e"
    set_tool!(v, :eraser; mode=:annotate)
    return handled
  elseif ch == "g"
    v.sidebar_open = !v.sidebar_open
    v.sidebar_open && (v.sidebar_tab = :pages)
    redraw_in!(v, 0)
    return handled
  end
  nothing
end
