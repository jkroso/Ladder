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
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress KeyRelease MouseMove Typed onkey onmouse ontype onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode Theme describe reuse! window_of focus theme handled draw hittest rect popup! close_popup! show_menu! show_tooltip! hide_tooltip! ishovered cursor redraw_in! MouseScroll Pinch with_clip with_round_clip drag_window! onpinch TextInput Icon clipboard!
@use Colors: Colorant, RGBA, RGB, @colorant_str, red, green, blue
@use Skia
@use Dates: Dates
@use InteractiveUtils: clipboard
@use "../look" SANS SERIF MONO TOPBAR_H colours dark_page tint lifted label elide fixed grow clear num
@use "../files/pictures" => Pictures
@use "./document" => PDFDoc
@use "./commands" => PDFCmd
@use "./bridge" => PDFBridge
@use "./forms" => PDFForms
@use "./render" => PDFRender
@use "./content_edit" => ContentEdit

export PDFEditorView, PDFCanvas, PDFInlineInput,
       file_part, corner_room, button_line, edge_rounds,
       new_inline_editor, inline_text, inline_set_text!, inline_focus!, inline_is_focused,
       open_profile_file!, notify_user!,
       describe_sidebar, describe_inspector, open_signature_picker!, open_export_menu!,
       on_canvas_tool_press!, on_canvas_tool_drag!, on_canvas_tool_release!,
       doc_of, page_count, load!, reload!, edited, save!, close!, poll_background!,
       undo!, redo!,
       compute_page_layouts!, canvas_local, screen_to_page_pdf, page_pdf_to_screen, page_pdf_rect_to_screen,
       scroll_to_page!, scroll_to_rect!,
       set_zoom!, zoom_in!, zoom_out!, zoom_fit_width!, zoom_fit_page!, zoom_actual!,
       set_view_mode!, step_page!, set_mode!, set_tool!,
       hit_form_field, hit_annot, activate_field!, activate_annot_text!,
       commit_inline_edit!, cancel_inline_edit!, sync_inline_bounds!,
       tab_field!, toggle_active_field!, open_choice_menu!,
       fill_from_profile!, detect_flat_fields!, clear_form!, flatten_copy!, page_spans!,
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
const TOOL_STRIP_H = 36px
const FORM_BANNER_H = 32px
const BOTTOM_PILL_H = 32px
const FIND_BAR_W = 310px
const SELECT_THROTTLE_S = 0.08
const DOUBLE_CLICK_S = 0.38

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
  Box(padding(10px, 6px), Text(String(words), size=12px, family=SANS, color=colorant"rgb(240,240,240)", wrap=WrapMode.none))
end

"Modifier tuple `(cmd, shift, opt, ctrl)` from window `w`."
@inline _mods(w) = (Keys.cmd in w.keys, Keys.shft in w.keys, Keys.opt in w.keys, Keys.ctrl in w.keys)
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

onkey(p::Press, e::KeyPress{Keys.mouse_left}) = begin
  p.disabled && return handled
  now = time()
  is_twice = p.twice !== nothing && (now - p.clicked) < DOUBLE_CLICK_S
  p.clicked = is_twice ? 0.0 : now
  p.quiet = true
  hide_tooltip!(e.window)
  is_twice ? p.twice(e) : (p.act === nothing || p.act(e))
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
onkey(::Press, ::KeyRelease{Keys.mouse_left}) = handled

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

function PDFInlineInput(text::AbstractString, multiline::Bool, font_size::Float64, align::Symbol;
                        on_change=nothing, on_commit=nothing, on_tab=nothing, on_escape=nothing)
  s = String(text)
  f = PDFInlineInput(
    multiline=multiline,
    font_size=max(7.0, font_size),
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
    font_family=SANS,
    font_size=px(clamp(font_size, 8.0, 28.0)),
    color=colorant"rgb(20,20,24)",
    look=(_, inner) -> Row(
      width(grow=grow), height(grow=grow),
      padding(3px, 1px),
      Alignment.Center,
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
      background(RGBA(1.0, 1.0, 1.0, 0.96)),
      border(1.5px, :solid, colorant"rgb(26,115,232)"),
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

  # Shared tool properties (for Task 8 inspector & drawing tools)
  prop_color::String = "#ffeb3b"
  prop_fill_color::String = ""
  prop_text_color::String = "#111111"
  prop_font_name::String = "Helvetica"
  prop_font_size::Float64 = 12.0
  prop_stroke_width::Float64 = 2.0
  prop_opacity::Float64 = 1.0
  prop_stamp_label::String = "APPROVED"

  # Background jobs, status, autofill profile & Task 8 shared slots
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
function file_part(v::PDFEditorView, room, ground)
  pal = _palette(v)
  raw = isempty(v.path) ? "Untitled PDF" : basename(v.path)
  name = edited(v) ? raw * " — edited" : raw
  shown = elide(name, 13px, room)
  label(shown, 13px, color=pal.ink, weight="Medium")
end

"Left-side topbar inset reserved for macOS traffic lights when `crumb_in_page`."
corner_room(v::PDFEditorView) = 0px

"Vertical center line of window traffic lights when flush with the window top, or `nothing`."
button_line(v::PDFEditorView) = nothing

"Corner radii `(tl, tr, br, bl)` of the enclosing window or Agent Mode card, or `nothing`."
edge_rounds(v::PDFEditorView) = nothing

"""
Construct an inline text editor for active form fields and FreeText annotations.
Default uses `PDFInlineInput` (`UI.TextInput`); `pdf/pdf_view.jl` may specialize
this to Ladder's `small_editor`.
"""
function new_inline_editor(v::PDFEditorView, text::AbstractString, multiline::Bool,
                           font_size::Float64, align::Symbol;
                           on_change=nothing, on_commit=nothing,
                           on_tab=nothing, on_escape=nothing)
  PDFInlineInput(text, multiline, font_size, align;
                 on_change=on_change, on_commit=on_commit,
                 on_tab=on_tab, on_escape=on_escape)
end

"Open `pdf-profile.md` at `path` in the host editor. Default shows its path in the status banner."
function open_profile_file!(v::PDFEditorView, path::AbstractString)
  notify_user!(v, "Profile file: $(path)")
  nothing
end

"Show a transient user notification banner on `v` (host may also trigger a Ladder toast)."
function notify_user!(v::PDFEditorView, msg::AbstractString; duration::Float64=3.0)
  v.status_message = String(msg)
  v.status_until = time() + max(0.5, duration)
  redraw_in!(v, max(0.5, duration) + 0.05)
  nothing
end

# Task 8 Clean Extension Seams (default implementations work standalone in Task 7)

"Render the optional left sidebar when `v.sidebar_open`. Extended by Task 8."
function describe_sidebar(v::PDFEditorView)
  v.sidebar_open || return nothing
  pal = _palette(v)
  doc = doc_of(v)
  n = page_count(v)
  tab_btn(tab::Symbol, title::String) = begin
    on = v.sidebar_tab == tab
    _pill_button!(v, (:sb_tab, tab), title; active=on,
                  act=_ -> (v.sidebar_tab = tab))
  end
  body = if v.sidebar_tab == :toc
    if doc === nothing || isempty(doc.outline)
      Box(padding(14px), label("No table of contents", 12px, color=pal.dim))
    else
      items = Any[]
      for (i, node) in enumerate(doc.outline)
        pg = node.page
        p = _press!(v, (:toc_item, i); act=_ -> scroll_to_page!(v, pg)) do hovered
          Row(width(grow=grow), padding(8px, 6px), radius(6px), Alignment.Center,
              background(hovered ? pal.hover : clear),
            Box(width(grow=grow), clip_x=true, label(elide(node.title, 12px, 150px), 12px, color=pal.ink)),
            label(string(pg), 11px, color=pal.dim))
        end
        push!(items, p)
      end
      Scroll(width(grow=grow), height(grow=grow),
             Column(width(grow=grow), padding(6px), child_gap=2px, Alignment.Start, items...))
    end
  elseif v.sidebar_tab == :notes
    if doc === nothing || isempty(doc.annotations)
      Box(padding(14px), label("No annotations yet", 12px, color=pal.dim))
    else
      items = Any[]
      for (i, a) in enumerate(doc.annotations)
        aid = a.id
        pg = a.page
        summary = isempty(a.text) ? string(a.kind) : a.text
        p = _press!(v, (:note_item, i); act=_ -> (v.selected_annot_id = aid; scroll_to_page!(v, pg))) do hovered
          Row(width(grow=grow), padding(8px, 6px), radius(6px), Alignment.Center,
              background(v.selected_annot_id == aid ? pal.select : hovered ? pal.hover : clear),
            Box(width(grow=grow), clip_x=true, label(elide(summary, 12px, 150px), 12px, color=pal.ink)),
            label("p.$(pg)", 11px, color=pal.dim))
        end
        push!(items, p)
      end
      Scroll(width(grow=grow), height(grow=grow),
             Column(width(grow=grow), padding(6px), child_gap=2px, Alignment.Start, items...))
    end
  else # :pages
    items = Any[]
    for pg in 1:n
      on = (pg == v.current_page)
      p = _press!(v, (:pg_item, pg); act=_ -> scroll_to_page!(v, pg)) do hovered
        Row(width(grow=grow), padding(10px, 7px), radius(6px), Alignment.Center,
            background(on ? pal.select : hovered ? pal.hover : clear),
          Icon("file-earmark", size=12px, color=on ? pal.accent : pal.dim),
          Box(width(6px)),
          label("Page $(pg)", 12.5px, color=pal.ink, weight=on ? "Medium" : ""))
      end
      push!(items, p)
    end
    Scroll(width(grow=grow), height(grow=grow),
           Column(width(grow=grow), padding(6px), child_gap=2px, Alignment.Start, items...))
  end

  Column(fixed(210px), height(grow=grow), background(pal.bar),
         border(1px, :solid, pal.line)[:right], Alignment.Start,
    Row(width(grow=grow), height(34px), padding(6px, 0px), child_gap=4px, Alignment.Center,
        border(1px, :solid, pal.line)[:bottom],
      tab_btn(:pages, "Pages"),
      tab_btn(:toc, "TOC"),
      tab_btn(:notes, "Notes")),
    body)
end

"Render the optional right inspector panel when `v.inspector_open`. Extended by Task 8."
describe_inspector(v::PDFEditorView) = nothing

"""
Activate a signature form field or signature placement. Default places the first
saved signature from `pdf-profile.md` (if present); Task 8 extends this with a
full draw/type/image signature pad popup.
"""
function open_signature_picker!(v::PDFEditorView, field::Union{Nothing,PDFDoc.FormField}, w)
  v.state === nothing && return
  prof = _ensure_profile!(v)
  if !isempty(prof.signatures)
    sig = prof.signatures[1]
    if field !== nothing
      if sig.kind == :drawn && !isempty(sig.signature.strokes)
        strokes = PDFForms.signature_strokes_in_rect(sig, field.rect)
        PDFCmd.add_annot!(v.state, PDFDoc.Annot(
          kind=:signature,
          page=field.page,
          rect=field.rect,
          strokes=strokes,
          color=sig.color,
          stroke_width=1.8,
        ))
        notify_user!(v, "Placed signature “$(sig.label)”")
      elseif sig.kind == :image && !isempty(sig.image_path) && isfile(sig.image_path)
        PDFCmd.add_annot!(v.state, PDFDoc.Annot(
          kind=:image,
          page=field.page,
          rect=field.rect,
          image_path=sig.image_path,
        ))
        notify_user!(v, "Placed signature image “$(sig.label)”")
      elseif !isempty(sig.text)
        if PDFCmd.set_field!(v.state, field.id, sig.text; by_id=true)
          field.synthetic || push!(v.dirty_field_ids, field.id)
        end
        notify_user!(v, "Signed as $(sig.text)")
      end
      redraw_in!(v, 0)
      return
    end
  end
  # Fallback when no saved signature exists yet: type signature directly into field if available
  if field !== nothing && !field.read_only
    activate_field!(v, field)
  else
    notify_user!(v, "No saved signatures in pdf-profile.md yet")
  end
  nothing
end

"Open the Export action menu anchored under the Export button. Extended by Task 8."
function open_export_menu!(v::PDFEditorView, w)
  w === nothing && return
  items = String[
    "Save  ⌘S",
    "Save Flattened Copy…",
    "Fill from Profile",
    "Detect Flat Form Fields",
    "Edit Autofill Profile…",
  ]
  btn = get(v.parts, (:mode, :export), nothing)
  r = btn === nothing ? nothing : rect(btn)
  mx = r === nothing ? w.mouse[1] : max(8px, r.left + r.width - 200px)
  my = r === nothing ? w.mouse[2] : (r.top + r.height + 4px)
  show_menu!(w, items, mx, my, 210px, theme=theme(v), item_height=28px, lift=3.0, onselect=idx -> begin
    idx == 1 && save!(v)
    idx == 2 && flatten_copy!(v)
    idx == 3 && fill_from_profile!(v)
    idx == 4 && detect_flat_fields!(v)
    idx == 5 && open_profile_file!(v, PDFForms.default_profile_path())
    nothing
  end)
  nothing
end

"Task 8 extension hook for non-select drawing/markup tool press on the canvas. Returns `true` if handled."
on_canvas_tool_press!(v::PDFEditorView, page::Int, px_pdf::Float64, py_pdf::Float64, w)::Bool = false

"Task 8 extension hook for canvas drag while a tool or annotation drag is active. Returns `true` if handled."
on_canvas_tool_drag!(v::PDFEditorView, lx::Float64, ly::Float64, w)::Bool = false

"Task 8 extension hook for canvas pointer release while a tool or annotation drag is active. Returns `true` if handled."
on_canvas_tool_release!(v::PDFEditorView, lx::Float64, ly::Float64, w)::Bool = false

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
  empty!(v.dirty_field_ids)
  empty!(v.page_spans_cache)
  empty!(v.search_hits)
  v.active_hit_idx = 0
  empty!(v.selected_pages)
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
  PDFRender.clear_cache!(v.cache)
  _evict_pictures_pdf!(v.path)
  empty!(v.page_spans_cache)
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

  # 2. Inline editor focus-loss commit
  if v.inline_editor !== nothing
    w = window_of(v)
    if w !== nothing && !inline_is_focused(v.inline_editor, w)
      commit_inline_edit!(v)
      needs_redraw = true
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

"""
Compute page positions `(page, x, y, w, h)` in content CSS pixels for viewport
`(vw, vh)`, resolve `fit_mode` (`:width`, `:page`, `:custom`), clamp scroll
offsets, and update `v.current_page` to the page nearest the viewport center.
"""
function compute_page_layouts!(v::PDFEditorView, vw::Float64, vh::Float64)
  doc = doc_of(v)
  if doc === nothing || isempty(doc.pages) || doc.locked || vw <= 0.0 || vh <= 0.0
    empty!(v.page_layouts)
    v.content_size = (0.0, 0.0)
    return v.page_layouts
  end

  n = length(doc.pages)
  v.current_page = clamp(v.current_page, 1, n)
  rows = _visible_rows(v, n)
  avail_w = max(80.0, vw - 2.0 * CANVAS_PAD)
  avail_h = max(80.0, vh - 2.0 * CANVAS_PAD)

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
  total_h = CANVAS_PAD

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
  total_h += CANVAS_PAD + 44.0 # extra breathing room for bottom floating pill

  content_w = max(vw, max_row_w + 2.0 * CANVAS_PAD)
  content_h = max(vh, total_h)
  v.content_size = (content_w, content_h)

  empty!(v.page_layouts)
  y = if v.view_mode == :single && length(row_heights) == 1 && (row_heights[1] + 2.0 * CANVAS_PAD < vh)
    max(CANVAS_PAD, (vh - row_heights[1]) * 0.5)
  else
    CANVAS_PAD
  end

  for (ri, row) in enumerate(rows)
    rw = row_widths[ri]
    rh = row_heights[ri]
    x = max(CANVAS_PAD, (content_w - rw) * 0.5)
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

  # Clamp scroll offsets
  max_sx = max(0.0, content_w - vw)
  max_sy = max(0.0, content_h - vh)
  v.scroll_x = clamp(v.scroll_x, 0.0, max_sx)
  v.scroll_y = clamp(v.scroll_y, 0.0, max_sy)

  # Update current_page in continuous scroll / spread modes
  if v.view_mode != :single && !isempty(v.page_layouts)
    mid_y = v.scroll_y + vh * 0.5
    best_pg = v.current_page
    best_dist = Inf
    for lay in v.page_layouts
      cy = lay.y + lay.h * 0.5
      d = abs(cy - mid_y)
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
      max_sy = max(0.0, v.content_size[2] - vh)
      v.scroll_y = clamp(lay.y - CANVAS_PAD, 0.0, max_sy)
    end
  end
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
  margin = 48.0

  if ry < v.scroll_y + margin
    v.scroll_y = ry - margin
  elseif ry + rh > v.scroll_y + vh - margin
    v.scroll_y = ry + rh - vh + margin
  end
  if rx < v.scroll_x + margin
    v.scroll_x = rx - margin
  elseif rx + rw > v.scroll_x + vw - margin
    v.scroll_x = rx + rw - vw + margin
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

function set_mode!(v::PDFEditorView, m::Symbol)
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
      v.sidebar_open = true
      v.sidebar_tab = :pages
      v.tool = :select
    elseif m == :edit
      v.tool = :edit_text
    end
  end
  redraw_in!(v, 0)
  v
end

function set_tool!(v::PDFEditorView, tool::Symbol; mode::Union{Nothing,Symbol}=nothing)
  commit_inline_edit!(v)
  v.tool = tool
  if mode !== nothing
    v.mode = mode
    v.toolbar_open = (mode != :view)
  elseif tool != :select && v.mode == :view
    v.toolbar_open = true
  end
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

"Commit the active inline form field or FreeText annotation edit into `v.state` and unmount it."
function commit_inline_edit!(v::PDFEditorView)
  ed = v.inline_editor
  ed === nothing && return false
  val = inline_text(ed)
  fid = v.active_field_id
  aid = v.active_annot_id

  v.inline_editor = nothing
  v.inline_bounds = (0.0, 0.0, 0.0, 0.0)
  v.inline_page = 0
  v.inline_pdf_rect = PDFDoc.Rect()
  v.active_annot_id = ""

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
          changed = true
        end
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
  v.selected_annot_id = annot.id
  v.active_annot_id = annot.id
  scroll_to_rect!(v, annot.page, annot.rect)

  fs = max(9.0, (annot.font_size > 0 ? annot.font_size : 12.0) * v.effective_scale)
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
    open_signature_picker!(v, f, w)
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
  get!(v.page_spans_cache, pg) do
    doc = doc_of(v)
    (doc === nothing || !(1 <= pg <= length(doc.pages)) || doc.locked) && return PDFDoc.TextSpan[]
    pinfo = doc.pages[pg]
    (pinfo.blank || pinfo.source_index <= 0) && return PDFDoc.TextSpan[]
    src = isempty(pinfo.source_path) ? v.path : pinfo.source_path
    try
      _, spans = PDFBridge.page_text(src, pinfo.source_index; password=v.password)
      spans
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
  if isempty(prof.fields)
    notify_user!(v, "No autofill fields found in pdf-profile.md")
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

"Write a flattened copy (`<stem>-flattened.pdf`) baking all form values and annotations into page content."
function flatten_copy!(v::PDFEditorView)::Union{Nothing,String}
  v.state === nothing && return nothing
  doc = v.state.doc
  doc.locked && (notify_user!(v, "Unlock PDF before flattening"); return nothing)
  commit_inline_edit!(v)
  stem, ext = splitext(v.path)
  out_path = stem * "-flattened" * (isempty(ext) ? ".pdf" : ext)
  try
    mktempdir() do tmpdir
      staged = joinpath(tmpdir, "staged.pdf")
      PDFBridge.save_pdf(v.path, staged, doc; password=v.password)
      if !isempty(doc.text_edits)
        ContentEdit.apply_text_edits!(staged, staged, doc.text_edits; password=v.password)
      end
      PDFBridge.flatten_pdf(staged, out_path; password=v.password)
    end
    notify_user!(v, "Saved flattened copy: $(basename(out_path))")
    out_path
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

function _vsep(pal)
  Box(width(7px), height(16px), Alignment.Center, justify=Alignment.Center,
    Box(width(1px), height(16px), background(pal.line)))
end

function _describe_topbar(v::PDFEditorView, pal)
  corner = corner_room(v)
  grip = _part!(Grip, v, :topbar_grip)
  gr = rect(grip)
  room = gr === nothing ? 420px : max(60px, gr.width - 12px)
  grip.inside = file_part(v, room, pal.bar)

  has_undo = v.state !== nothing && PDFCmd.can_undo(v.state)
  has_redo = v.state !== nothing && PDFCmd.can_redo(v.state)
  is_dirty = edited(v)
  show_edit_actions = v.toolbar_open || is_dirty || has_undo || has_redo

  mode_btn(m::Symbol, title::String, tip::String) =
    _pill_button!(v, (:mode, m), title; active=(v.mode == m), tip=tip, act=_ -> set_mode!(v, m))

  edit_controls = if show_edit_actions
    (
      _vsep(pal),
      _icon_btn!(v, :tb_undo, "arrow-counterclockwise", "Undo  ⌘Z";
                 act=_ -> undo!(v), disabled=!has_undo),
      _icon_btn!(v, :tb_redo, "arrow-clockwise", "Redo  ⇧⌘Z";
                 act=_ -> redo!(v), disabled=!has_redo),
      _icon_btn!(v, :tb_save, "save", "Save  ⌘S";
                 act=_ -> save!(v), active=is_dirty, disabled=!is_dirty),
    )
  else
    ()
  end

  bl = button_line(v)
  bar_h = bl === nothing ? TOPBAR_H : max(TOPBAR_H, 2 * bl)

  Row(width(grow=grow), height(bar_h), padding(0px, 10px, 0px, 10px), child_gap=4px,
      Alignment.Center, background(pal.bar),
      border(1px, :solid, pal.line)[:bottom],
    (corner > 0px ? (Box(fixed(corner), height(26px)),) : ())...,
    _icon_btn!(v, :tb_sidebar, "layout-sidebar", "Toggle Sidebar  G";
               act=_ -> (v.sidebar_open = !v.sidebar_open; redraw_in!(v, 0)),
               active=v.sidebar_open),
    Box(width(4px)),
    grip,
    mode_btn(:fill, "Fill", "Fill form fields and flat blanks"),
    mode_btn(:annotate, "Annotate", "Highlight, comment, and draw"),
    mode_btn(:sign, "Sign", "Place signatures, stamps, and images"),
    mode_btn(:pages, "Pages", "Organize, rotate, insert, and delete pages"),
    mode_btn(:edit, "Edit", "Direct text editing and redaction"),
    _pill_button!(v, (:mode, :export), "Export"; tip="Save, flatten, OCR, and export",
                  act=e -> open_export_menu!(v, e.window)),
    _vsep(pal),
    _icon_btn!(v, :tb_find, "search", "Find in PDF  ⌘F";
               act=_ -> (v.find_open ? close_find!(v) : open_find!(v)),
               active=v.find_open),
    edit_controls...)
end

function _describe_tool_strip(v::PDFEditorView, pal)
  (v.toolbar_open || v.mode != :view) || return nothing

  tool_btn(tool::Symbol, title::String, tip::String; icon::String="") =
    _pill_button!(v, (:tool, tool), title; icon=icon, tip=tip, active=(v.tool == tool),
                  act=_ -> set_tool!(v, tool))

  items = Any[]
  if v.mode == :fill
    append!(items, Any[
      tool_btn(:select, "Select", "Select or click fields  V"),
      tool_btn(:fill_text, "Type", "Click anywhere to type text  F"),
      tool_btn(:fill_check, "✓", "Place checkmark"),
      tool_btn(:fill_cross, "✕", "Place cross mark"),
      tool_btn(:fill_dot, "•", "Place dot mark"),
      tool_btn(:fill_date, "Date", "Place today's date"),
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
  elseif v.mode == :annotate
    append!(items, Any[
      tool_btn(:select, "Select", "Select tool  V"),
      tool_btn(:highlight, "Highlight", "Highlight text  H"),
      tool_btn(:underline, "Underline", "Underline text  U"),
      tool_btn(:strikeout, "Strike", "Strikethrough text  K"),
      _vsep(pal),
      tool_btn(:freetext, "Text", "Text box  T"),
      tool_btn(:note, "Note", "Sticky note  N"),
      _vsep(pal),
      tool_btn(:line, "Line", "Draw line"),
      tool_btn(:arrow, "Arrow", "Draw arrow"),
      tool_btn(:rect, "Rect", "Draw rectangle"),
      tool_btn(:oval, "Oval", "Draw oval"),
      tool_btn(:ink, "Draw", "Freehand ink  P"),
      tool_btn(:eraser, "Eraser", "Erase annotation  E"),
    ])
  elseif v.mode == :sign
    append!(items, Any[
      tool_btn(:signature, "Signature", "Place signature  S"),
      tool_btn(:stamp, "Stamp", "Place stamp"),
      tool_btn(:image, "Image", "Insert image"),
      tool_btn(:fill_date, "Date", "Insert today's date"),
    ])
  elseif v.mode == :pages
    append!(items, Any[
      _pill_button!(v, :pg_rot_l, "Rotate Left"; tip="Rotate current page -90°  ⌘[",
                    act=_ -> _rotate_current!(v, -90)),
      _pill_button!(v, :pg_rot_r, "Rotate Right"; tip="Rotate current page +90°  ⌘]",
                    act=_ -> _rotate_current!(v, 90)),
      _pill_button!(v, :pg_blank, "Insert Blank"; tip="Insert blank page after current page",
                    act=_ -> _insert_blank_after_current!(v)),
      _pill_button!(v, :pg_del, "Delete Page"; tip="Delete current page",
                    disabled=(page_count(v) <= 1),
                    act=_ -> _delete_current_page!(v)),
    ])
  elseif v.mode == :edit
    append!(items, Any[
      tool_btn(:select, "Select", "Select tool  V"),
      tool_btn(:edit_text, "Edit Text", "Edit baked PDF text in place"),
      tool_btn(:redact, "Redact", "Mark area for permanent redaction"),
    ])
  end

  isempty(items) && return nothing

  Row(width(grow=grow), height(TOOL_STRIP_H), padding(0px, 12px, 0px, 12px), child_gap=4px,
      Alignment.Center, background(pal.strip),
      border(1px, :solid, pal.line)[:bottom],
      clip_x=true,
    items...,
    Box(width(grow=grow)),
    _icon_btn!(v, :strip_close, "x", "Hide toolbar";
               act=_ -> (v.mode = :view; v.toolbar_open = false; v.tool = :select; redraw_in!(v, 0)),
               box_w=22px, box_h=22px, size=11px))
end

function _describe_form_banner(v::PDFEditorView, pal)
  doc = doc_of(v)
  (doc === nothing || doc.locked || v.form_bar_dismissed) && return nothing
  n_native = count(f -> !f.synthetic && f.kind != :button, doc.fields)
  n_native > 0 || return nothing

  Row(width(grow=grow), height(FORM_BANNER_H), padding(0px, 12px, 0px, 12px), child_gap=6px,
      Alignment.Center, background(pal.banner_bg),
      border(1px, :solid, pal.banner_line)[:bottom],
    Icon("ui-checks-grid", size=12px, color=pal.accent),
    label("This PDF has $(n_native) fillable form $(n_native == 1 ? "field" : "fields")", 12px, color=pal.ink),
    Box(width(grow=grow)),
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
               box_w=22px, box_h=22px, size=11px))
end

function _describe_error_banner(v::PDFEditorView, pal)
  isempty(v.error_message) && return nothing
  Row(width(grow=grow), padding(12px, 6px), child_gap=8px, Alignment.Center,
      background(pal.err_bg),
      border(1px, :solid, pal.err_line)[:bottom],
    Icon("exclamation-triangle", size=13px, color=pal.err_ink),
    Box(width(grow=grow), Alignment.Start, label(v.error_message, 12px, color=pal.err_ink)),
    _icon_btn!(v, :err_dismiss, "x", "Dismiss";
               act=_ -> (v.error_message = ""; redraw_in!(v, 0)),
               box_w=22px, box_h=22px, size=11px))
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
    Column(fixed(320px), padding(20px), child_gap=12px, radius(10px),
           background(pal.float), border(1px, :solid, pal.line), lifted, Alignment.Start,
      Row(child_gap=8px, Alignment.Center,
        Icon("lock", size=15px, color=pal.accent),
        label("Password Required", 14px, color=pal.ink, weight="Semibold")),
      label("Enter the password to view $(basename(v.path)).", 12px, color=pal.dim),
      Box(width(grow=grow), height(32px), radius(6px),
          background(pal.bg), border(1px, :solid, pal.line),
        v.unlock_input),
      (isempty(v.unlock_error) ? () : (label(v.unlock_error, 11.5px, color=pal.err_ink),))...,
      Row(width(grow=grow), justify=Alignment.End,
        _pill_button!(v, :unlock_btn, "Unlock"; accent=true, act=_ -> unlock!(v)))))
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

  Column(width(grow=grow), height(grow=grow), Alignment.End, justify=Alignment.Start,
         padding(12px, 16px, 0px, 0px),
    Row(fixed(FIND_BAR_W), height(34px), padding(8px, 0px), child_gap=4px, radius(8px),
        Alignment.Center, background(pal.float), border(1px, :solid, pal.line), lifted,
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

function _describe_status_toast(v::PDFEditorView, pal)
  isempty(v.status_message) && return nothing
  if v.status_until > 0.0 && time() >= v.status_until
    v.status_message = ""
    v.status_until = 0.0
    return nothing
  end
  Column(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.Start,
         padding(12px, 0px, 0px, 0px),
    Box(padding(12px, 6px), radius(999px),
        background(pal.pill), border(1px, :solid, pal.line), lifted,
      label(v.status_message, 12px, color=pal.ink)))
end

function _describe_bottom_pill(v::PDFEditorView, pal)
  doc = doc_of(v)
  (doc === nothing || doc.locked || isempty(doc.pages)) && return nothing
  n = length(doc.pages)
  pct = "$(round(Int, v.effective_scale * 100))%"
  mode_label = v.view_mode == :scroll ? "Scroll" : (v.view_mode == :single ? "Single" : "Spread")
  next_mode = v.view_mode == :scroll ? :single : (v.view_mode == :single ? :spread : :scroll)

  Column(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.End,
         padding(0px, 0px, 14px, 0px),
    Row(height(BOTTOM_PILL_H), padding(6px, 0px), child_gap=2px, radius(999px),
        Alignment.Center, background(pal.pill), border(1px, :solid, pal.line), lifted,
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
      end))
end

function _describe_inline_overlay(v::PDFEditorView)
  v.inline_editor === nothing && return nothing
  sync_inline_bounds!(v)
  bx, by, bw, bh = v.inline_bounds
  vw, vh = v.canvas_rect[3], v.canvas_rect[4]
  (bw <= 1.0 || bh <= 1.0) && return nothing
  # Hide visually if completely scrolled out of viewport
  (bx + bw <= 0.0 || by + bh <= 0.0 || bx >= vw || by >= vh) && return nothing

  Box(width(grow=grow), height(grow=grow), Alignment.Start, justify=Alignment.Start, clip=true,
      padding(px(max(0.0, by)), 0px, 0px, px(max(0.0, bx))),
    Box(fixed(px(max(16.0, bw))), height(px(max(16.0, bh))), Alignment.Start, v.inline_editor))
end

function _describe_canvas_stack(v::PDFEditorView, pal)
  layers = Any[_canvas(v)]
  inline_layer = _describe_inline_overlay(v)
  inline_layer === nothing || push!(layers, inline_layer)
  locked_layer = _describe_locked_overlay(v, pal)
  locked_layer === nothing || push!(layers, locked_layer)
  find_layer = _describe_find_bar(v, pal)
  find_layer === nothing || push!(layers, find_layer)
  toast_layer = _describe_status_toast(v, pal)
  toast_layer === nothing || push!(layers, toast_layer)
  pill_layer = _describe_bottom_pill(v, pal)
  pill_layer === nothing || push!(layers, pill_layer)

  Stack(width(grow=grow), height(grow=grow), Alignment.Start, layers...)
end

function describe(v::PDFEditorView)
  # Auto-load on first frame if constructed with a path
  if !isempty(v.path) && v.state === nothing && isempty(v.error_message)
    load!(v)
  end
  poll_background!(v)

  pal = _palette(v)
  top_rows = Any[_describe_topbar(v, pal)]

  strip = _describe_tool_strip(v, pal)
  strip === nothing || push!(top_rows, strip)

  form_bar = _describe_form_banner(v, pal)
  form_bar === nothing || push!(top_rows, form_bar)

  err_bar = _describe_error_banner(v, pal)
  err_bar === nothing || push!(top_rows, err_bar)

  body_cols = Any[]
  sb = describe_sidebar(v)
  sb === nothing || push!(body_cols, sb)
  push!(body_cols, _describe_canvas_stack(v, pal))
  insp = describe_inspector(v)
  insp === nothing || push!(body_cols, insp)

  push!(top_rows, Row(width(grow=grow), height(grow=grow), Alignment.Start, body_cols...))

  er = edge_rounds(v)
  round_attrs = er === nothing ? () : (radius(er...),)
  Column(width(grow=grow), height(grow=grow), Alignment.Start, background(pal.bg), round_attrs..., top_rows...)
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

  with_clip(ctx, ui.left, ui.top, ui.width, ui.height) do
    for lay in v.page_layouts
      ox = left + lay.x - v.scroll_x
      oy = top + lay.y - v.scroll_y
      if ox + lay.w + 24.0 < left || oy + lay.h + 24.0 < top ||
         ox - 24.0 > left + vw || oy - 24.0 > top + vh
        continue
      end
      PDFRender.draw_page_base!(ctx, v.cache, doc, lay.page, ox, oy, sc, dpr, clip_tuple)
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
        draft_kind = v.tool,
        draft_color = v.prop_color,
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
  v.state === nothing && return
  t = v.tool
  if t == :fill_text
    r = PDFDoc.Rect(px_pdf, py_pdf - 14.0, 160.0, 22.0)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:freetext, page=page, rect=r, text="",
      color=v.prop_text_color, font_name=v.prop_font_name, font_size=v.prop_font_size,
    ))
    activate_annot_text!(v, a)
  elseif t == :fill_check || t == :fill_cross || t == :fill_dot
    kind = t == :fill_check ? :check : (t == :fill_cross ? :cross : :dot)
    sz = kind == :dot ? 10.0 : 14.0
    r = PDFDoc.Rect(px_pdf - sz * 0.5, py_pdf - sz * 0.5, sz, sz)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(kind=kind, page=page, rect=r, color=v.prop_text_color))
    v.selected_annot_id = a.id
    redraw_in!(v, 0)
  elseif t == :fill_date
    today_str = Dates.format(Dates.today(), "yyyy-mm-dd")
    r = PDFDoc.Rect(px_pdf, py_pdf - 8.0, 96.0, 18.0)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind=:freetext, page=page, rect=r, text=today_str,
      color=v.prop_text_color, font_name=v.prop_font_name, font_size=v.prop_font_size,
    ))
    v.selected_annot_id = a.id
    redraw_in!(v, 0)
  end
  nothing
end

cursor(c::PDFCanvas) = begin
  v = c.of::PDFEditorView
  v.pan_grab !== nothing && return :grabbing
  w = window_of(c)
  w !== nothing && (Keys.space in w.keys) && return :grab
  if v.tool in (:fill_text, :fill_check, :fill_cross, :fill_dot, :fill_date,
                :highlight, :underline, :strikeout, :freetext, :note,
                :line, :arrow, :rect, :oval, :ink, :eraser, :signature, :stamp, :image, :redact)
    return :crosshair
  end
  if w !== nothing && doc_of(v) !== nothing
    lx, ly = canvas_local(v, num(w.mouse[1]), num(w.mouse[2]))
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

  # 1. Interactive form fields take priority in :select and :fill_* tools
  if v.tool in (:select, :fill_text, :fill_check, :fill_cross, :fill_dot, :fill_date)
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
        open_signature_picker!(v, f, w)
      end
      return handled
    end
  end

  # 2. Quick flat-form Fill stamp tools
  if v.tool in (:fill_text, :fill_check, :fill_cross, :fill_dot, :fill_date)
    commit_inline_edit!(v)
    _place_fill_stamp!(v, pg, px_pdf, py_pdf)
    return handled
  end

  # 3. Delegate non-select tools to Task 8 extension hook
  if v.tool != :select
    commit_inline_edit!(v)
    if on_canvas_tool_press!(v, pg, px_pdf, py_pdf, w)
      return handled
    end
  end

  # 4. Select mode: hit existing annotations or begin text selection drag
  commit_inline_edit!(v)
  v.active_field_id = ""
  a = hit_annot(doc, pg, px_pdf, py_pdf)
  if a !== nothing
    clear_selection!(v)
    v.selected_annot_id = a.id
    if is_double && a.kind in (:freetext, :note)
      activate_annot_text!(v, a)
    else
      # Give Task 8 a chance to start annotation drag/resize if loaded
      on_canvas_tool_press!(v, pg, px_pdf, py_pdf, w)
      focus(c)
      redraw_in!(v, 0)
    end
    return handled
  end

  v.selected_annot_id = ""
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
# Keyboard Shortcuts on `PDFEditorView`
# ---------------------------------------------------------------------------

function _is_typing_input(v::PDFEditorView, w)::Bool
  w === nothing && return false
  f = w.focus
  f === nothing && return false
  v.inline_editor !== nothing && inline_is_focused(v.inline_editor, w) && return true
  v.find_input !== nothing && f === v.find_input && return true
  v.unlock_input !== nothing && f === v.unlock_input && return true
  f isa TextInput && return true
  false
end

onkey(v::PDFEditorView, e::KeyPress{Keys.s}) = begin
  _mods(e.window) == (true, false, false, false) ? (save!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.z}) = begin
  _is_typing_input(v, e.window) && return nothing
  m = _mods(e.window)
  m == (true, false, false, false) ? (undo!(v); handled) :
  m == (true, true, false, false) ? (redo!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.f}) = begin
  _mods(e.window) == (true, false, false, false) ? (open_find!(v); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.g}) = begin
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
  _is_typing_input(v, e.window) && return nothing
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
  _mods(e.window) == (true, false, false, false) ? (_rotate_current!(v, -90); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.right_bracket}) = begin
  _mods(e.window) == (true, false, false, false) ? (_rotate_current!(v, 90); handled) : nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.tab}) = begin
  m = _mods(e.window)
  if m == (false, false, false, false) || m == (false, true, false, false)
    v.find_open && e.window.focus === v.find_input && return nothing
    v.unlock_input !== nothing && e.window.focus === v.unlock_input && return nothing
    tab_field!(v, m[2] ? -1 : 1) && return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.enter}) = begin
  w = e.window
  if v.unlock_input !== nothing && w.focus === v.unlock_input
    unlock!(v)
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
  if v.find_open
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
  elseif !isempty(v.active_field_id) || !isempty(v.selected_annot_id)
    v.active_field_id = ""
    v.selected_annot_id = ""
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
  _is_typing_input(v, e.window) && return nothing
  _unmod(e.window) || return nothing
  if toggle_active_field!(v, e.window)
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.backspace}) = begin
  _is_typing_input(v, e.window) && return nothing
  if _unmod(e.window) && v.state !== nothing && !isempty(v.selected_annot_id)
    PDFCmd.delete_annot!(v.state, v.selected_annot_id)
    v.selected_annot_id = ""
    redraw_in!(v, 0)
    return handled
  end
  nothing
end

onkey(v::PDFEditorView, e::KeyPress{Keys.delete}) = begin
  _is_typing_input(v, e.window) && return nothing
  if _unmod(e.window) && v.state !== nothing && !isempty(v.selected_annot_id)
    PDFCmd.delete_annot!(v.state, v.selected_annot_id)
    v.selected_annot_id = ""
    redraw_in!(v, 0)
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
  _is_typing_input(v, e.window) && return nothing
  _unmod(e.window) || return nothing
  if v.view_mode == :single || v.view_mode == :spread
    step_page!(v, 1)
  else
    _scroll_by!(v, max(120.0, v.canvas_rect[4] * 0.85))
  end
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.pageup}) = begin
  _is_typing_input(v, e.window) && return nothing
  _unmod(e.window) || return nothing
  if v.view_mode == :single || v.view_mode == :spread
    step_page!(v, -1)
  else
    _scroll_by!(v, -max(120.0, v.canvas_rect[4] * 0.85))
  end
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.down}) = begin
  _is_typing_input(v, e.window) && return nothing
  _unmod(e.window) || return nothing
  if v.view_mode == :single && v.content_size[2] <= v.canvas_rect[4] + 2.0
    step_page!(v, 1)
  else
    _scroll_by!(v, 80.0)
  end
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.up}) = begin
  _is_typing_input(v, e.window) && return nothing
  _unmod(e.window) || return nothing
  if v.view_mode == :single && v.content_size[2] <= v.canvas_rect[4] + 2.0
    step_page!(v, -1)
  else
    _scroll_by!(v, -80.0)
  end
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.right}) = begin
  _is_typing_input(v, e.window) && return nothing
  _unmod(e.window) || return nothing
  step_page!(v, 1)
  handled
end

onkey(v::PDFEditorView, e::KeyPress{Keys.left}) = begin
  _is_typing_input(v, e.window) && return nothing
  _unmod(e.window) || return nothing
  step_page!(v, -1)
  handled
end

# Single-letter tool shortcuts when not typing in an input field
ontype(v::PDFEditorView, e::Typed) = begin
  w = e.window
  _is_typing_input(v, w) && return nothing
  (Keys.cmd in w.keys || Keys.ctrl in w.keys || Keys.opt in w.keys) && return nothing
  doc = doc_of(v)
  (doc === nothing || doc.locked) && return nothing

  ch = lowercase(String(e.char))
  if ch == "v"
    set_tool!(v, :select; mode=:view)
    return handled
  elseif ch == "f"
    set_tool!(v, :fill_text; mode=:fill)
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
    set_tool!(v, :signature; mode=:sign)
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
