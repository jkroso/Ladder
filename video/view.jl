# Core interactive UI for Ladder's `.cut` non-destructive video editor:
# top bar, aspect-preserving Skia composition viewer, transport bar,
# interactive multi-track Skia timeline, side panel tabs (Media Bin, Live
# Transcript rough-cut editor, Clip/Project Inspector), Export sheet,
# keyboard shortcuts, and file drop.
#
#     VideoView(path="demo.cut")
#
# Task 9 wires the chrome hooks (`file_part`, `corner_room`, `button_line`,
# `edge_rounds`) into Ladder's main window.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Window Keys KeyPress KeyRelease MouseMove Typed onkey onmouse onscroll onfiledrop flt
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode Image Text TextAlign width height GrowType Alignment radius ConcreteRect SemanticUI WrapMode describe reuse! window_of focus theme handled draw rect cursor redraw_in! MouseScroll with_clip ishovered show_tooltip! hide_tooltip! drag_window! skia_font TextInput Icon ElasticSlider show_menu! ColorPicker popup! popups Bubble system_menu click_starts! click_ends!
@use Colors: Colorant, RGBA, RGB, HSV, @colorant_str, red, green, blue, alpha
@use Printf: @sprintf
@use Skia
@use "./cut" => Cuts
@use "./commands" => Commands
@use "./media" => Media
@use "./compose" => Compose
@use "./export" => Export
@use "./playback" => Playback
@use "../look" key_tip

# --- layout & colour constants -------------------------------------------------------

const grow = GrowType.Grow
const CLEAR = RGBA(0.0, 0.0, 0.0, 0.0)

const TOPBAR_H = 44px
const TRANSPORT_H = 36px
const TIMELINE_BAR_H = 32px

const LANE_HEADER_W = 54.0
const RULER_H = 24.0
const LANE_H = 34.0
const TRIM_EDGE_PX = 6.0
const MIN_PX_PER_SEC = 0.5
const MAX_PX_PER_SEC = 400.0
const VIEWER_PAD = 12.0

const STAGE_BG_U32 = 0xff141518
const PLAYHEAD_U32 = 0xffef4444
const SELECT_BLUE_U32 = 0xff3b82f6
const DEFAULT_MARKER_U32 = 0xfff59e0b

const SPEED_PRESETS = (0.5, 1.0, 1.5, 2.0)

num(x) = Float64(hasproperty(x, :value) ? x.value : x)

faded(c::Colorant, a::Real) = RGBA(red(c), green(c), blue(c), clamp(alpha(c) * Float64(a), 0.0, 1.0))

bright(c::Colorant) = 0.299 * Float64(red(c)) + 0.587 * Float64(green(c)) + 0.114 * Float64(blue(c))

dark(t) = bright(t.surface) < 0.5

words(s, size=12px; color=theme().text, weight="") =
  Text(String(s), size=size, subfamily=weight, color=color, wrap=WrapMode.none)

@inline function _rgba_u32(r::UInt8, g::UInt8, b::UInt8, a::UInt8=0xff)::UInt32
  (UInt32(a) << 24) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(b)
end

@inline function _with_alpha(c::UInt32, a::Real)::UInt32
  ab = round(UInt8, clamp(Float64(a), 0.0, 1.0) * 255.0)
  (UInt32(ab) << 24) | (c & 0x00ffffff)
end

function _clip_fill_u32(kind::Symbol)::UInt32
  if kind == :video
    return 0xff2b5b84
  elseif kind == :audio
    return 0xff227a56
  elseif kind == :text
    return 0xffb86b1b
  elseif kind == :captions
    return 0xff5b46a8
  elseif kind == :image
    return 0xff1e7c85
  end
  0xff475569
end

# --- small reusable UI parts ---------------------------------------------------------

"Clickable button/chip control with hover feedback and optional tooltip."
@def mutable struct Press <: SemanticUI
  look::Any = nothing
  act::Any = nothing
  other::Any = nothing
  tip::String = ""
  quiet::Bool = false
  drags::Bool = false   # a drag starts from it, so it acts as soon as the mouse button goes down
end

describe(p::Press) = (ishovered(p) || (p.quiet = false); p.look(ishovered(p)))
cursor(::Press) = :hand

# A click acts when the mouse button comes up over the part (see UI.jl's `click_starts!`), and a drag starts at once
onkey(p::Press, e::KeyPress{Keys.mouse_left}) = begin
  p.quiet = true
  hide_tooltip!(e.window)
  p.drags ? (p.act === nothing || p.act(e)) : click_starts!(p, e)
  handled
end
onkey(p::Press, e::KeyPress{Keys.mouse_right}) = begin
  hide_tooltip!(e.window)
  p.other === nothing || p.other(e)
  handled
end
onkey(p::Press, e::KeyRelease{Keys.mouse_left}) = p.drags ? nothing : click_ends!(() -> p.act === nothing || p.act(e), p, e)

const TIP_INK = colorant"rgb(236,236,238)"
tip_label(s, t=theme()) = Box(padding(8px, 5px), Text(key_tip(String(s)), size=11.5px, family=t.family, color=TIP_INK, wrap=WrapMode.none))

onmouse(p::Press, e::MouseMove) = begin
  Keys.mouse_left in e.window.keys && return nothing
  (p.quiet || isempty(p.tip) || rect(p) === nothing) ||
    show_tooltip!(e.window, tip_label(p.tip, theme(p)), p, placement=:bottom, gap=5px)
  handled
end

"Draggable titlebar region for moving the host window."
@def mutable struct Grip <: SemanticUI
  inside::Any = nothing
end

describe(g::Grip) = Row(width(grow=grow), height(28px), Alignment.Center, g.inside)
onkey(g::Grip, ::KeyPress{Keys.mouse_left}) = (w = window_of(g); w === nothing || drag_window!(w); handled)
onkey(::Grip, ::KeyRelease{Keys.mouse_left}) = nothing

"Modal/floating card that swallows clicks so they don't fall through to canvases."
@def mutable struct OverlayCard <: SemanticUI
  look::Any = nothing
end

describe(c::OverlayCard) = c.look()
onkey(::OverlayCard, ::KeyPress{Keys.mouse_left}) = handled
onkey(::OverlayCard, ::KeyRelease{Keys.mouse_left}) = nothing
onkey(::OverlayCard, ::KeyPress{Keys.mouse_right}) = handled
onmouse(::OverlayCard, e::MouseMove) = Keys.mouse_left in e.window.keys ? nothing : handled

const SIDE_DEFAULT_W = 320.0   # the panel at the right, with the edge that makes it wider
const SIDE_MIN_W = 240.0
const SIDE_MAX_W = 560.0
const SIDE_EDGE_W = 6.0

"""
How far the panel at the right is from the edges of the stage that it lies
over, as SolidCraft's panels lie over the design
"""
const PANEL_GAP = 8.0
"How round the corners of the panel at the right are"
const PANEL_ROUND = 10px
"How tall the line with the name of the panel at the right is"
const PANEL_HEAD_H = 40.0

"How a panel over the stage looks: the theme's surface, a little see-through, with a border, round corners and a shadow"
panel_look(t) = (background(faded(t.surface, 0.97)), radius(PANEL_ROUND), border(1px, :solid, t.line),
                 shadow(0, 3, 14, RGBA(0, 0, 0, dark(t) ? 0.35 : 0.12)))

"""
The edge at the left of the panel at the right, in the gap between the panel
and the stage. A drag of it makes the panel wider or narrower. It shows a line
only while the mouse is on it.
"""
@def mutable struct SideEdge <: SemanticUI
  of::Any = nothing   # owning VideoView
end

describe(s::SideEdge) = begin
  v = s.of
  t = v === nothing ? theme(s) : theme(v)
  active = v !== nothing && v.drag !== nothing && v.drag.kind == :side_resize
  line_col = (active || ishovered(s)) ? t.accent : CLEAR
  Row(width(px(SIDE_EDGE_W)), height(grow=grow), Alignment.Center, justify=Alignment.Center, name="SideEdge",
    Box(width(2px), height(grow=grow), background(line_col)))
end

cursor(::SideEdge) = :resize_x

onkey(s::SideEdge, e::KeyPress{Keys.mouse_left}) = begin
  v = s.of
  v === nothing && return nothing
  v.drag = (kind=:side_resize, start_x=num(e.window.mouse[1]), orig_w=v.side_width)
  redraw_in!(v, 0)
  handled
end

onmouse(s::SideEdge, e::MouseMove) = begin
  v = s.of
  (v === nothing || v.drag === nothing || v.drag.kind != :side_resize) && return nothing
  if !(Keys.mouse_left in e.window.keys)
    _finish_drag!(v)
    return handled
  end
  _update_side_drag!(v, num(e.position[1]), e.window) ? handled : nothing
end

onkey(s::SideEdge, ::KeyRelease{Keys.mouse_left}) = begin
  v = s.of
  v === nothing && return nothing
  _finish_drag!(v)
  handled
end

"""
The edge between the viewer and the timeline. Drag it up to make the timeline
taller, and down to make it shorter.
"""
@def mutable struct TimelineEdge <: SemanticUI
  of::Any = nothing   # owning VideoView
end

const TIMELINE_EDGE_H = 5.0
const TIMELINE_MIN_H = 110.0
const TIMELINE_MAX_H = 520.0

describe(s::TimelineEdge) = begin
  v = s.of
  t = v === nothing ? theme(s) : theme(v)
  hot = ishovered(s) || (v !== nothing && v.drag !== nothing && v.drag.kind == :timeline_resize)
  Column(width(grow=grow), height(px(TIMELINE_EDGE_H)), Alignment.Center, justify=Alignment.Center,
         name="TimelineEdge", background(t.surface),
    Box(width(grow=grow), height(2px), background(hot ? t.accent : CLEAR)))
end

onkey(s::TimelineEdge, e::KeyPress{Keys.mouse_left}) = begin
  v = s.of
  v === nothing && return nothing
  v.drag = (kind=:timeline_resize, start_y=num(e.window.mouse[2]), orig_h=v.timeline_h)
  redraw_in!(v, 0)
  handled
end

onmouse(s::TimelineEdge, e::MouseMove) = begin
  v = s.of
  v === nothing && return nothing
  redraw_in!(v, 0)
  (v.drag === nothing || v.drag.kind != :timeline_resize) && return handled
  if !(Keys.mouse_left in e.window.keys)
    _finish_drag!(v)
    return handled
  end
  _update_timeline_resize!(v, num(e.position[2]))
  handled
end

onkey(s::TimelineEdge, ::KeyRelease{Keys.mouse_left}) = begin
  v = s.of
  v === nothing && return nothing
  _finish_drag!(v)
  handled
end

"Custom Skia canvas rendering the live composition preview."
@def mutable struct ViewerCanvas <: SemanticUI
  of::Any = nothing
end

describe(::ViewerCanvas) = Box(width(grow=grow), height(grow=grow))

"Custom Skia canvas rendering the multi-track timeline, waveforms, markers, and playhead."
@def mutable struct TimelineCanvas <: SemanticUI
  of::Any = nothing
end

describe(tl::TimelineCanvas) = begin
  v = tl.of
  h = v === nothing ? 220.0 : clamp(Float64(v.timeline_h), TIMELINE_MIN_H, TIMELINE_MAX_H)
  Box(width(grow=grow), height(px(h)))
end

# --- main VideoView state ------------------------------------------------------------

@def mutable struct VideoView <: SemanticUI
  path::String = ""
  fill::Bool = true
  height::px = 480px
  doc::Any = nothing
  disk_mtime::Float64 = 0.0
  clock::Playback.TimelineClock = Playback.TimelineClock()
  pool::Playback.ClipPool = Playback.ClipPool()
  image_cache::Compose.ImageCache = Compose.ImageCache()
  selected::Vector{String} = String[]
  side_tab::Symbol = :media          # :media, :transcript, :inspector, :none
  side_width::Float64 = SIDE_DEFAULT_W
  px_per_sec::Float64 = 60.0
  scroll_x::Float64 = 0.0
  fitting::Bool = true               # the timeline zooms to show the whole video, until a person zooms or scrolls it
  fit_w::Float64 = 0.0               # the width of the lanes when it last zoomed to fit
  live_edit::Any = nothing           # the last change a slider or a dragged label made, so a drag is one step of undo
  timeline_h::Float64 = 220.0
  drag::Any = nothing                # :playhead, :move, :trim_in, :trim_out, :slip, :viewer_pos, :viewer_click
  media_cache::Dict{String,Media.MediaInfo} = Dict{String,Media.MediaInfo}()
  waveforms::Dict{String,Vector{Float32}} = Dict{String,Vector{Float32}}()
  transcripts::Media.TranscriptStore = Media.TranscriptStore()
  export_open::Bool = false
  export_preset::String = "mp4"
  export_work_only::Bool = false
  export_out::String = ""
  export_job::Any = nothing
  status_msg::String = ""
  status_until::Float64 = 0.0
  readonly::Bool = false
  viewer_node::Any = nothing
  timeline_node::Any = nothing
  # Internal stable-identity caches & geometry state
  parts::Dict{Any,Any} = Dict{Any,Any}()
  viewer_area::NTuple{4,Float64} = (0.0, 0.0, 1.0, 1.0)
  timeline_area::NTuple{4,Float64} = (0.0, 0.0, 1.0, 1.0)
  hover_hit::Any = :none
  warnings_dismissed::Bool = false
  focused_once::Bool = false
  waveform_lock::ReentrantLock = ReentrantLock()
  waveform_pending::Set{String} = Set{String}()
  waveform_inbox::Vector{Pair{String,Vector{Float32}}} = Pair{String,Vector{Float32}}[]
  media_files::Vector{String} = String[]
  media_files_at::Float64 = 0.0
  probe_lock::ReentrantLock = ReentrantLock()
  probe_pending::Set{String} = Set{String}()
  probe_failed::Set{String} = Set{String}()
  probe_inbox::Vector{Pair{String,Union{Nothing,Media.MediaInfo}}} = Pair{String,Union{Nothing,Media.MediaInfo}}[]
  text_edit_clip::String = ""
  text_edit_ver::Int = -1
  text_edit_was_focused::Bool = false
  text_edit_coalesce::Bool = false
  bg_edit_ver::Int = -1
  bg_edit_was_focused::Bool = false
  bg_edit_coalesce::Bool = false
  export_out_synced::String = ""
end

"Return or create a persistent child node under `key` with parent set to `v`."
function part!(make, v::VideoView, key)
  get!(v.parts, key) do
    n = make()
    n.parent === nothing && setfield!(n, :parent, v)
    n
  end
end

"Return or update a persistent `Press` button node under `key`."
function press!(look, v::VideoView, key; act=nothing, other=nothing, tip="", drags=false)
  p = part!(Press, v, key)
  p.look, p.act, p.other, p.tip, p.drags = look, act, other, tip, drags
  p
end

function _viewer_node!(v::VideoView)::ViewerCanvas
  if v.viewer_node === nothing
    n = ViewerCanvas(of=v)
    setfield!(n, :parent, v)
    v.viewer_node = n
  end
  v.viewer_node::ViewerCanvas
end

function _timeline_node!(v::VideoView)::TimelineCanvas
  if v.timeline_node === nothing
    n = TimelineCanvas(of=v)
    setfield!(n, :parent, v)
    v.timeline_node = n
  end
  v.timeline_node::TimelineCanvas
end

# --- chrome hooks (overridden in video/video_view.jl for Ladder integration) ---------

base_dir(v::VideoView)::String = isempty(v.path) ? (try pwd() catch; homedir() end) : dirname(abspath(v.path))

function file_part(v, room, ground)
  t = theme(v)
  name = isempty(v.path) ? "Untitled.cut" : basename(v.path)
  label = edited(v) ? "$name — edited" : name
  words(label, 12.5px; color=t.text, weight="Medium")
end

corner_room(v) = 0px
button_line(v) = nothing
edge_rounds(v) = nothing

"What goes at the right end of the toolbar, after Save, or `nothing`. In Ladder it's the ladder of the top bar, which goes to the file's other levels."
levels_button(v) = nothing

"True when the files of the video's folder show somewhere other than the Media panel, as Ladder's sidebar shows them. Then the panel has no tab."
media_elsewhere(v) = false

"The file whose clips the timeline outlines, as a full path, or `nothing`: the file that the mouse is over in the Media panel"
hovered_file(v) = _hovered_media(v)

"Hook to detect when a text input has keyboard focus so bare shortcuts pass through."
editing_text(::VideoView, w) = w !== nothing && w.focus isa TextInput

# --- lifecycle & persistence ---------------------------------------------------------

"Lazily open `v.path` into a `Commands.Document` and configure cache directory."
function load!(v::VideoView)::Commands.Document
  v.doc !== nothing && return v.doc::Commands.Document
  doc = Commands.open_document(v.path)
  if !isempty(v.path)
    v.transcripts.cache_dir = Media.cache_dir(v.path)
    v.disk_mtime = isfile(v.path) ? Float64(mtime(v.path)) : 0.0
  end
  v.doc = doc
  doc
end

"True when the document has unsaved edits."
edited(v::VideoView)::Bool = v.doc !== nothing && Commands.edited(v.doc)

"Display a transient status message in the top bar."
function set_status!(v::VideoView, msg::AbstractString; duration::Float64=2.5)
  v.status_msg = String(msg)
  v.status_until = time() + max(0.2, duration)
  v
end

"Cancel any in-flight mouse drag and clear playhead scrubbing state."
function _cancel_drag!(v::VideoView)
  v.drag = nothing
  v.clock.scrubbing = false
  v
end

"Flush any focused inspector text input (`:insp_text` or `:insp_bg`) before saving."
function _flush_focused_inputs!(v::VideoView)
  w = window_of(v)
  w === nothing && return nothing
  f = w.focus
  if f === get(v.parts, :insp_text, nothing)
    apply_inspector_text!(v) || (v.text_edit_ver = -1)
  elseif f === get(v.parts, :insp_bg, nothing)
    apply_project_bg!(v) || (v.bg_edit_ver = -1)
  end
  nothing
end

"Save the document to disk, updating `disk_mtime` and showing a brief toast."
function save!(v::VideoView)::Bool
  v.readonly && return false
  _flush_focused_inputs!(v)
  doc = load!(v)
  target = isempty(doc.path) ? v.path : doc.path
  if isempty(target)
    set_status!(v, "No file path")
    return false
  end
  Commands.save!(doc, target)
  v.path = target
  v.disk_mtime = isfile(target) ? Float64(mtime(target)) : 0.0
  set_status!(v, "Saved")
  true
end

"Reload `.cut` text from disk (e.g. after returning from raw text mode) and prune stale selection."
function reload!(v::VideoView)
  _cancel_drag!(v)
  doc = load!(v)
  if !isempty(v.path) && isfile(v.path)
    Commands.reload_text!(doc, read(v.path, String))
    v.disk_mtime = Float64(mtime(v.path))
    v.warnings_dismissed = false
    existing = Set(c.id for c in doc.cut.clips)
    filter!(id -> id in existing, v.selected)
    Playback.seek!(v.clock, v.clock.playhead, doc.cut)
    set_status!(v, "Reloaded")
  end
  doc
end

"Cached media probe helper keyed by absolute file path (probes synchronously on miss)."
function probe_cached!(v::VideoView, path::AbstractString)::Union{Nothing,Media.MediaInfo}
  p = abspath(String(path))
  isfile(p) || return nothing
  cached = get(v.media_cache, p, nothing)
  mt = Float64(mtime(p))
  if cached !== nothing && cached.mtime == mt
    return cached
  end
  cdir = isempty(v.transcripts.cache_dir) ? nothing : v.transcripts.cache_dir
  info = try Media.probe(p; cache_dir=cdir) catch; nothing end
  if info !== nothing
    v.media_cache[p] = info
    lock(v.probe_lock) do
      delete!(v.probe_failed, p)
    end
  end
  info
end

"Drain background media probe results onto the UI thread."
function _drain_probes!(v::VideoView)::Bool
  got = false
  lock(v.probe_lock) do
    if !isempty(v.probe_inbox)
      for (p, info) in v.probe_inbox
        if info !== nothing
          v.media_cache[p] = info
          delete!(v.probe_failed, p)
        else
          push!(v.probe_failed, p)
        end
        delete!(v.probe_pending, p)
      end
      empty!(v.probe_inbox)
      got = true
    end
  end
  got
end

function _has_pending_probes(v::VideoView)::Bool
  lock(v.probe_lock) do
    !isempty(v.probe_pending) || !isempty(v.probe_inbox)
  end
end

"Non-blocking media probe lookup for UI rendering; queues a background probe on miss."
function _probe_nonblocking!(v::VideoView, path::AbstractString)::Union{Nothing,Media.MediaInfo}
  p = abspath(String(path))
  isfile(p) || return nothing
  cached = get(v.media_cache, p, nothing)
  mt = Float64(mtime(p))
  if cached !== nothing && cached.mtime == mt
    return cached
  end
  should_spawn = lock(v.probe_lock) do
    if p in v.probe_failed || p in v.probe_pending
      false
    elseif length(v.probe_pending) >= 4
      false
    else
      push!(v.probe_pending, p)
      true
    end
  end
  if should_spawn
    cdir = isempty(v.transcripts.cache_dir) ? nothing : v.transcripts.cache_dir
    Threads.@spawn begin
      info = try
        isfile(p) ? Media.probe(p; cache_dir=cdir) : nothing
      catch
        nothing
      end
      lock(v.probe_lock) do
        push!(v.probe_inbox, p => info)
      end
    end
    redraw_in!(v, 0.05)
  elseif _has_pending_probes(v)
    redraw_in!(v, 0.05)
  end
  nothing
end

"Drain background waveform peak results onto the UI thread."
function _drain_waveforms!(v::VideoView)::Bool
  got = false
  lock(v.waveform_lock) do
    if !isempty(v.waveform_inbox)
      for (p, peaks) in v.waveform_inbox
        v.waveforms[p] = peaks
        delete!(v.waveform_pending, p)
      end
      empty!(v.waveform_inbox)
      got = true
    end
  end
  got
end

function _has_pending_waveforms(v::VideoView)::Bool
  lock(v.waveform_lock) do
    !isempty(v.waveform_pending) || !isempty(v.waveform_inbox)
  end
end

"How many peaks a waveform has, over its whole file: enough for a bar every 3px at a close zoom."
const WAVEFORM_BINS = 1000

"Non-blocking waveform request: spawns background decoding so `draw` never stalls."
function _request_waveform!(v::VideoView, abs_path::String)
  haskey(v.waveforms, abs_path) && return nothing
  isfile(abs_path) || return nothing
  already = lock(v.waveform_lock) do
    if abs_path in v.waveform_pending
      true
    else
      push!(v.waveform_pending, abs_path)
      false
    end
  end
  already && (redraw_in!(v, 0.05); return nothing)

  cdir = isempty(v.transcripts.cache_dir) ? nothing : v.transcripts.cache_dir
  Threads.@spawn begin
    peaks = try
      Media.waveform(abs_path; bins=WAVEFORM_BINS, cache_dir=cdir)
    catch
      zeros(Float32, WAVEFORM_BINS)
    end
    lock(v.waveform_lock) do
      push!(v.waveform_inbox, abs_path => peaks)
    end
  end
  redraw_in!(v, 0.05)
  nothing
end

"Poll running background transcriptions and exports; returns `true` while any remain active."
function poll_background!(v::VideoView)::Bool
  Media.poll_transcriptions!(v.transcripts)
  if v.export_job !== nothing && !v.export_job.done
    if Export.poll!(v.export_job)
      if v.export_job.ok
        set_status!(v, "Exported $(basename(v.export_job.out_path))"; duration=4.0)
      else
        set_status!(v, "Export failed: $(v.export_job.problem)"; duration=5.0)
      end
    end
  end
  !isempty(v.transcripts.active) || (v.export_job !== nothing && !v.export_job.done)
end

"Pause both the timeline clock and all active native clip players."
function pause!(v::VideoView)
  Playback.pause!(v.clock)
  Playback.pause_all!(v.pool)
  v
end

"""
Advance playback clock, synchronize the `ClipPool`, poll transcriptions,
waveforms, media probes, and export jobs. Returns `true` when another frame should be scheduled.
"""
function tick!(v::VideoView)::Bool
  doc = load!(v)
  _drain_waveforms!(v)
  _drain_probes!(v)
  _sync_text_inputs!(v)
  Playback.tick!(v.clock, doc.cut)
  Playback.sync!(v.pool, doc.cut, v.clock; base_dir=base_dir(v))
  bg_active = poll_background!(v)

  playing = v.clock.playing
  buffering = any(cp -> !Playback.failed(cp) && !Playback.ready(cp), values(v.pool.players))
  pending_wf = _has_pending_waveforms(v)
  pending_pr = _has_pending_probes(v)

  playing || bg_active || buffering || pending_wf || pending_pr
end

"Pause playback, release native players and image caches, and cancel any active export."
function close!(v::VideoView)
  _cancel_drag!(v)
  Playback.pause!(v.clock)
  Playback.close!(v.pool)
  Compose.clear!(v.image_cache)
  if v.export_job !== nothing && !v.export_job.done
    Export.cancel!(v.export_job)
  end
  empty!(v.waveforms)
  empty!(v.media_cache)
  empty!(v.parts)
  v
end

# --- pure timeline geometry, formatting & hit-testing helpers ------------------------

"Format seconds as `MM:SS.cc` (or `H:MM:SS.cc` for >= 1h) for transport readouts."
function format_timecode(s::Real)::String
  f = Float64(s)
  (!isfinite(f) || f <= 0.0) && return "00:00.00"
  total_cs = round(Int, f * 100.0)
  cs = total_cs % 100
  total_s = total_cs ÷ 100
  sec = total_s % 60
  total_m = total_s ÷ 60
  min = total_m % 60
  hr = total_m ÷ 60
  if hr > 0
    return @sprintf("%d:%02d:%02d.%02d", hr, min, sec, cs)
  end
  @sprintf("%02d:%02d.%02d", min, sec, cs)
end

function _format_speed(rate::Real)::String
  r = abs(Float64(rate))
  (!isfinite(r) || r <= 0.0) && (r = 1.0)
  s = Cuts.format_num(round(r; digits=2))
  rate < 0.0 ? "-$(s)×" : "$(s)×"
end

"""
Return tracks ordered top-to-bottom for timeline display:
video tracks descending (`v3`, `v2`, `v1`, always at least `"v1"`),
followed by audio tracks ascending (`a1`, `a2`, ..., always at least `"a1"`).
"""
function ordered_tracks(cut::Cuts.Cut)::Vector{String}
  v_set = Set{String}(["v1"])
  a_set = Set{String}(["a1"])
  for c in cut.clips
    trk = strip(c.track)
    isempty(trk) && continue
    if Cuts.is_audio_track(trk)
      push!(a_set, trk)
    else
      push!(v_set, trk)
    end
  end
  v_tracks = sort!(collect(v_set); by=t -> (Cuts.track_order(t), t), rev=true)
  a_tracks = sort!(collect(a_set); by=t -> (Cuts.track_order(t), t))
  vcat(v_tracks, a_tracks)
end

"Map timeline time `t` (seconds) to x pixel coordinate given left track origin `track_x0`."
time_to_x(v::VideoView, t::Real, track_x0::Real)::Float64 =
  Float64(track_x0) + (Float64(t) - v.scroll_x) * v.px_per_sec

"Map x pixel coordinate back to non-negative timeline time (seconds)."
x_to_time(v::VideoView, x::Real, track_x0::Real)::Float64 =
  max(0.0, v.scroll_x + (Float64(x) - Float64(track_x0)) / max(v.px_per_sec, 1e-6))

"""
Snap timeline position `t` within `snap_px / v.px_per_sec` seconds to `0.0`,
`v.clock.playhead`, clip starts/ends (excluding `exclude_id`), and marker timestamps.
"""
function snap_time(v::VideoView, t::Real; exclude_id::String="", snap_px::Float64=8.0)::Float64
  tf = max(0.0, Float64(t))
  tol = Float64(snap_px) / max(v.px_per_sec, 1e-6)
  best = tf
  best_dist = tol + 1e-12

  @inline function check!(cand::Float64)
    isfinite(cand) || return
    d = abs(cand - tf)
    if d <= tol && d < best_dist
      best_dist = d
      best = cand
    end
  end

  check!(0.0)
  check!(v.clock.playhead)
  doc = load!(v)
  for m in doc.cut.markers
    check!(m.at)
  end
  for c in doc.cut.clips
    c.id == exclude_id && continue
    check!(c.at)
    check!(Cuts.clip_end(c))
  end
  best
end

"""
How far in seconds two clips can overlap and still not stack: half a frame. A
clip's end comes from its source length over its speed, so a clip that should end
where the next starts can end a fraction of a millisecond after it.
"""
overlap_slack(cut::Cuts.Cut)::Float64 = 0.5 / max(cut.fps, 1.0)
"The space in pixels between two clips stacked in one lane."
const STACK_GAP = 1.0

"""
Where each clip sits in its lane, as `id => (level, levels)`. Clips on one track
that overlap in time share the lane: they stack in `levels` rows, and `level` 1
is the top row. A clip that overlaps no other clip gets `(1, 1)` and fills the lane.
Clips that overlap by less than `overlap_slack` don't stack.
"""
function stack_levels(cut::Cuts.Cut)::Dict{String,Tuple{Int,Int}}
  out = Dict{String,Tuple{Int,Int}}()
  slack = overlap_slack(cut)
  by_track = Dict{String,Vector{Cuts.Clip}}()
  for c in cut.clips
    push!(get!(() -> Cuts.Clip[], by_track, c.track), c)
  end
  for clips in values(by_track)
    sort!(clips; by=c -> (c.at, Cuts.clip_end(c)))
    i = 1
    while i <= length(clips)
      # A group is a run of clips that each overlap an earlier one of the run
      j = i
      group_end = Cuts.clip_end(clips[i])
      while j < length(clips) && clips[j+1].at < group_end - slack
        j += 1
        group_end = max(group_end, Cuts.clip_end(clips[j]))
      end
      # Each clip takes the highest row that is free at its start
      row_ends = Float64[]
      rows = Int[]
      for k in i:j
        c = clips[k]
        l = findfirst(e -> e <= c.at + slack, row_ends)
        if l === nothing
          push!(row_ends, Cuts.clip_end(c))
          l = length(row_ends)
        else
          row_ends[l] = Cuts.clip_end(c)
        end
        push!(rows, l)
      end
      for k in i:j
        out[clips[k].id] = (rows[k-i+1], length(row_ends))
      end
      i = j + 1
    end
  end
  out
end

"""
The top and the height of a clip in the lane whose top is `ly`. A clip that
shares its lane gets one row of it, unless it is `open`: then it fills the
lane, so that its name can be read.
"""
function clip_band(ly::Real, level::Int, levels::Int, open::Bool)::NTuple{2,Float64}
  top = Float64(ly) + 3.0
  full = LANE_H - 6.0
  (levels <= 1 || open) && return (top, full)
  h = (full - STACK_GAP * (levels - 1)) / levels
  (top + (level - 1) * (h + STACK_GAP), h)
end

"The id of the clip that fills its lane: the one being dragged, or else the one under the mouse."
function open_clip(v::VideoView)::String
  d = v.drag
  d !== nothing && hasproperty(d, :clip_id) && return String(d.clip_id)
  h = v.hover_hit
  h isa Tuple && length(h) == 2 && h[1] in (:clip, :trim_in, :trim_out, :fade_in, :fade_out) && return String(h[2])
  ""
end

"What `x` is on in clip `c`: one of its two trim edges, its body, or `nothing`."
function _hit_clip(v::VideoView, c::Cuts.Clip, x::Float64, track_x0::Float64)
  cx0 = time_to_x(v, c.at, track_x0)
  cx1 = time_to_x(v, Cuts.clip_end(c), track_x0)
  cw = cx1 - cx0
  (x >= cx0 - 2.0 && x <= cx1 + 2.0) || return nothing
  edge = min(TRIM_EDGE_PX, max(2.0, cw * 0.25))
  if cw >= 6.0 && x <= cx0 + edge
    (:trim_in, c.id)
  elseif cw >= 6.0 && x >= cx1 - edge
    (:trim_out, c.id)
  elseif x >= cx0 && x <= cx1
    (:clip, c.id)
  else
    nothing
  end
end

"""
Hit-test window point `(px_x, px_y)` against timeline rectangle `r = (x, y, w, h)`.
Returns `:ruler`, `(:trim_in, clip_id)`, `(:trim_out, clip_id)`, `(:clip, clip_id)`,
`(:track_bg, track_name)`, or `:none`.

Clips that overlap in one lane each own a row of it (see `stack_levels`). The
open clip (see `open_clip`) also owns the rest of the lane over its time, where
no other clip's row is.
"""
function hit_timeline(v::VideoView, px_x::Real, px_y::Real, r::NTuple{4,Float64})
  rx, ry, rw, rh = r
  x = Float64(px_x)
  y = Float64(px_y)
  (x < rx || x > rx + rw || y < ry || y > ry + rh) && return :none

  track_x0 = rx + LANE_HEADER_W
  if y < ry + RULER_H
    return x >= track_x0 ? :ruler : :none
  end

  doc = load!(v)
  tracks = ordered_tracks(doc.cut)
  row = floor(Int, (y - (ry + RULER_H)) / LANE_H) + 1
  (1 <= row <= length(tracks)) || return :none
  trk = tracks[row]
  x < track_x0 && return :none
  ly = ry + RULER_H + (row - 1) * LANE_H
  levels = stack_levels(doc.cut)

  # A fade handle, at a top corner of a clip that fills its lane, comes before any clip's edges or body
  open = open_clip(v)
  for i in length(doc.cut.clips):-1:1
    c = doc.cut.clips[i]
    c.track == trk || continue
    (get(levels, c.id, (1, 1))[2] == 1 || c.id == open) || continue
    hit = _hit_fade(v, c, x, y, ly + 3.0, track_x0)
    hit === nothing || return hit
  end

  # Iterate in reverse so the later of two touching clips wins hit-testing
  for i in length(doc.cut.clips):-1:1
    c = doc.cut.clips[i]
    c.track == trk || continue
    level, n = get(levels, c.id, (1, 1))
    if n > 1
      row_h = LANE_H / n
      (ly + (level - 1) * row_h <= y < ly + level * row_h) || continue
    end
    hit = _hit_clip(v, c, x, track_x0)
    hit === nothing || return hit
  end

  open = open_clip(v)
  if !isempty(open)
    i = findfirst(c -> c.id == open && c.track == trk, doc.cut.clips)
    if i !== nothing
      hit = _hit_clip(v, doc.cut.clips[i], x, track_x0)
      hit === nothing || return hit
    end
  end

  (:track_bg, trk)
end

"How much of the stage's right side the panel at the right covers, with its gap: 0 while no panel is open"
side_room(v::VideoView)::Float64 = v.readonly || v.side_tab == :none ? 0.0 : v.side_width + PANEL_GAP

"""
Compute aspect-preserving letterboxed composition rect inside viewer rect `r`,
left of the panel that lies over the right of the stage, so that it covers none of the video.
"""
function viewer_comp_rect(v::VideoView, r::NTuple{4,Float64})::NTuple{4,Float64}
  rx, ry, rw, rh = r
  pad = VIEWER_PAD
  rw = max(rw - side_room(v), 1.0)
  iw = max(1.0, rw - 2.0 * pad)
  ih = max(1.0, rh - 2.0 * pad)
  cut = load!(v).cut
  fx, fy, fw, fh = Compose.compute_fit_rect(cut.width, cut.height, iw, ih, "contain")
  (rx + pad + fx, ry + pad + fy, fw, fh)
end

"Build a lightweight preview `Cut` reflecting live drag offsets without mutating `doc.cut`."
function _preview_cut(v::VideoView, cut::Cuts.Cut)::Cuts.Cut
  d = v.drag
  (d === nothing || !get(d, :moved, false)) && return cut
  kind = d.kind
  kind in (:viewer_pos, :move, :trim_in, :trim_out, :slip, :fade_in, :fade_out) || return cut

  idx = findfirst(c -> c.id == d.clip_id, cut.clips)
  idx === nothing && return cut

  clips = copy(cut.clips)
  c = Cuts.deep_copy(clips[idx])
  if kind == :viewer_pos
    c.pos = d.cur_xy
  elseif kind == :move
    c.at = d.cur_at
    c.track = d.cur_track
  elseif kind == :trim_in
    delta = d.delta
    if !d.ripple
      c.at = max(0.0, d.orig_at + delta)
    end
    c.dur = max(Commands.min_dur(cut), d.orig_dur - delta)
    if c.kind == :video || c.kind == :audio
      c.in_pt = max(0.0, d.orig_in + delta * c.speed)
    end
  elseif kind == :trim_out
    delta = d.delta
    c.dur = max(Commands.min_dur(cut), d.orig_dur + delta)
    if c.kind == :video || c.kind == :audio
      base_out = d.orig_out > d.orig_in ? d.orig_out : d.orig_in + d.orig_dur * c.speed
      c.out_pt = max(c.in_pt, base_out + delta * c.speed)
    end
  elseif kind == :fade_in
    c.fade_in = d.cur
  elseif kind == :fade_out
    c.fade_out = d.cur
  elseif kind == :slip
    if c.kind == :video || c.kind == :audio
      src_dur = d.orig_out > d.orig_in ? (d.orig_out - d.orig_in) : c.dur * c.speed
      new_in = max(0.0, d.orig_in + d.delta * c.speed)
      c.in_pt = new_in
      c.out_pt = new_in + src_dur
    end
  end
  clips[idx] = c

  Cuts.Cut(
    width=cut.width, height=cut.height, fps=cut.fps, bg=cut.bg,
    work=cut.work, markers=cut.markers, clips=clips, extra=cut.extra,
  )
end

# --- editing actions -----------------------------------------------------------------

function _prune_selection!(v::VideoView, cut::Cuts.Cut)
  existing = Set(c.id for c in cut.clips)
  filter!(id -> id in existing, v.selected)
  v
end

function undo!(v::VideoView)::Bool
  v.readonly && return false
  _cancel_drag!(v)
  doc = load!(v)
  ok = Commands.undo!(doc)
  if ok
    _prune_selection!(v, doc.cut)
    Playback.seek!(v.clock, v.clock.playhead, doc.cut)
    set_status!(v, "Undid")
    redraw_in!(v, 0)
  end
  ok
end

function redo!(v::VideoView)::Bool
  v.readonly && return false
  _cancel_drag!(v)
  doc = load!(v)
  ok = Commands.redo!(doc)
  if ok
    _prune_selection!(v, doc.cut)
    Playback.seek!(v.clock, v.clock.playhead, doc.cut)
    set_status!(v, "Redid")
    redraw_in!(v, 0)
  end
  ok
end

"Split selected straddling clip(s), or topmost active video clip at playhead."
function split_at_playhead!(v::VideoView)::Bool
  v.readonly && return false
  _cancel_drag!(v)
  doc = load!(v)
  t = v.clock.playhead
  md = Commands.min_dur(doc.cut)

  straddles(c) = !c.lock && t >= c.at + md - 1e-9 && t <= Cuts.clip_end(c) - md + 1e-9

  targets = String[]
  for cid in v.selected
    c = Commands.find_clip(doc, cid)
    c !== nothing && straddles(c) && push!(targets, cid)
  end

  if isempty(targets)
    # Pick topmost unlocked visual clip straddling playhead; fall back to audio clip
    best_vis = nothing
    best_vis_ord = (-1, -1)
    best_aud = nothing
    for c in doc.cut.clips
      straddles(c) || continue
      if !Cuts.is_audio_track(c.track) && c.kind != :audio
        ord = Cuts.track_order(c.track)
        if best_vis === nothing || ord >= best_vis_ord
          best_vis = c
          best_vis_ord = ord
        end
      elseif best_aud === nothing
        best_aud = c
      end
    end
    chosen = best_vis !== nothing ? best_vis : best_aud
    chosen !== nothing && push!(targets, chosen.id)
  end

  if isempty(targets)
    set_status!(v, "No clip at playhead to split")
    return false
  end

  new_sel = String[]
  try
    if length(targets) == 1
      _, tail = Commands.split_clip!(doc, targets[1], t)
      push!(new_sel, tail.id)
    else
      Commands.batch!(doc, "Split clips") do
        for cid in targets
          _, tail = Commands.split_clip!(doc, cid, t)
          push!(new_sel, tail.id)
        end
      end
    end
    v.selected = new_sel
    redraw_in!(v, 0)
    return true
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    return false
  end
end

function delete_selected!(v::VideoView; ripple::Bool=false)::Int
  v.readonly && return 0
  _cancel_drag!(v)
  isempty(v.selected) && return 0
  doc = load!(v)
  try
    n = Commands.delete_clips!(doc, copy(v.selected); ripple=ripple)
    if n > 0
      empty!(v.selected)
      Playback.seek!(v.clock, v.clock.playhead, doc.cut)
      set_status!(v, ripple ? "Ripple deleted $n clip(s)" : "Deleted $n clip(s)")
      redraw_in!(v, 0)
    end
    return n
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    return 0
  end
end

function set_work_in!(v::VideoView)
  v.readonly && return load!(v).cut.work
  doc = load!(v)
  t = max(0.0, v.clock.playhead)
  cur = doc.cut.work
  dur = max(Cuts.duration(doc.cut), t)
  hi = (cur !== nothing && cur[2] >= t) ? cur[2] : max(t, dur)
  Commands.set_work!(doc, (t, hi))
  set_status!(v, "Work in: $(Cuts.format_time(t))")
  redraw_in!(v, 0)
  doc.cut.work
end

function set_work_out!(v::VideoView)
  v.readonly && return load!(v).cut.work
  doc = load!(v)
  t = max(0.0, v.clock.playhead)
  cur = doc.cut.work
  lo = (cur !== nothing && cur[1] <= t) ? cur[1] : 0.0
  Commands.set_work!(doc, (lo, t))
  set_status!(v, "Work out: $(Cuts.format_time(t))")
  redraw_in!(v, 0)
  doc.cut.work
end

function clear_work!(v::VideoView)
  v.readonly && return load!(v).cut.work
  doc = load!(v)
  Commands.set_work!(doc, nothing)
  set_status!(v, "Cleared work range")
  redraw_in!(v, 0)
  nothing
end

function add_marker_at_playhead!(v::VideoView; label::AbstractString="Marker")
  v.readonly && return nothing
  doc = load!(v)
  m = Commands.add_marker!(doc, v.clock.playhead, label)
  set_status!(v, "Added marker at $(Cuts.format_time(m.at))")
  redraw_in!(v, 0)
  m
end

function add_text_clip!(v::VideoView)
  v.readonly && return nothing
  doc = load!(v)
  has_v1 = any(c -> c.track == "v1", doc.cut.clips)
  trk = has_v1 ? "v2" : "v1"
  c = Commands.add_clip!(doc; kind=:text, id="title", track=trk, at=v.clock.playhead,
                         dur=3.0, text="Title", pos="center", font_size=56.0, color="#ffffff")
  v.selected = [c.id]
  set_status!(v, "Added text '$(c.id)'")
  redraw_in!(v, 0)
  c
end

function add_captions_clip!(v::VideoView)
  v.readonly && return nothing
  doc = load!(v)
  phrases = Media.project_transcript(doc.cut, v.transcripts; base_dir=base_dir(v))
  cues = if !isempty(phrases)
    Media.cues_from_transcript(phrases)
  else
    [Cuts.CaptionCue(0.0, 3.0, "Caption text")]
  end
  at_t = isempty(phrases) ? v.clock.playhead : 0.0
  dur_t = isempty(cues) ? 3.0 : max(3.0, maximum(q.stop for q in cues))
  trk = any(c -> c.track == "v2", doc.cut.clips) ? "v3" : "v2"
  c = Commands.add_clip!(doc; kind=:captions, id="captions", track=trk, at=at_t,
                         dur=dur_t, caption_style="bottom", cues=cues)
  v.selected = [c.id]
  set_status!(v, "Added captions '$(c.id)'")
  redraw_in!(v, 0)
  c
end

function zoom_timeline!(v::VideoView, factor::Real)
  v.fitting = false
  v.px_per_sec = clamp(v.px_per_sec * Float64(factor), MIN_PX_PER_SEC, MAX_PX_PER_SEC)
  redraw_in!(v, 0)
  v.px_per_sec
end

"""
Zoom the timeline so the whole video fits its width, and scroll it to the start. It
keeps the whole video in view as the window changes size, until a person zooms or
scrolls it. `track_w` is the width of the lanes in pixels: the timeline's own, once
it has been drawn.
"""
function fit_timeline!(v::VideoView, track_w::Real=v.timeline_area[3] - LANE_HEADER_W)
  v.fitting = true
  _fit!(v, track_w)
  redraw_in!(v, 0)
  v.px_per_sec
end

"Zoom the timeline to show the whole video in lanes `track_w` pixels wide, with no redraw."
function _fit!(v::VideoView, track_w::Real)
  track_w > 40.0 || return nothing
  dur = max(Cuts.duration(load!(v).cut), 1.0)
  # A little room after the end, so the last clip's edge can be grabbed
  v.px_per_sec = clamp((track_w - 24.0) / dur, MIN_PX_PER_SEC, MAX_PX_PER_SEC)
  v.scroll_x = 0.0
  v.fit_w = Float64(track_w)
  nothing
end

"""
While the timeline is zoomed to fit, zoom it again when its lanes change width, or
when the video grows past their end. A video that gets shorter keeps the zoom, so
the clips don't jump after a trim.
"""
function _keep_fit!(v::VideoView, track_w::Float64)
  (v.fitting && v.drag === nothing) || return nothing
  dur = Cuts.duration(load!(v).cut)
  past_end = dur * v.px_per_sec > track_w - 4.0
  (abs(v.fit_w - track_w) > 0.5 || past_end) && _fit!(v, track_w)
  nothing
end

function cycle_speed!(v::VideoView)
  cur = abs(v.clock.rate)
  idx = findfirst(s -> abs(s - cur) < 0.05, SPEED_PRESETS)
  next_speed = SPEED_PRESETS[idx === nothing ? 2 : mod1(idx + 1, length(SPEED_PRESETS))]
  v.clock.rate = v.clock.rate < 0.0 ? -next_speed : next_speed
  redraw_in!(v, 0)
  v.clock.rate
end

function _unique_dest_path(dir::String, filename::String)::String
  cand = joinpath(dir, filename)
  !ispath(cand) && return cand
  stem, ext = splitext(filename)
  n = 2
  while true
    alt = joinpath(dir, "$(stem)-$(n)$(ext)")
    !ispath(alt) && return alt
    n += 1
  end
end

"Handle media files dropped onto `VideoView`, copying external files into the project folder."
function drop_files!(v::VideoView, paths)
  v.readonly && return nothing
  doc = load!(v)
  bdir = isdir(base_dir(v)) ? realpath(base_dir(v)) : abspath(base_dir(v))
  bdir_prefix = endswith(bdir, '/') ? bdir : bdir * "/"

  # Prepare specs before mutating so multi-file drops commit in a single undoable batch
  specs = Tuple{Symbol,String,String,Float64}[]
  for raw_p in paths
    raw_clean = rstrip(String(raw_p), '/')
    isfile(raw_clean) || continue
    src_abs = realpath(raw_clean)
    kind = Media.media_kind(src_abs)
    kind == :other && continue

    rel_src = src_abs
    resolved_for_probe = src_abs
    if startswith(src_abs, bdir_prefix)
      rel_src = relpath(src_abs, bdir)
    elseif isdir(bdir)
      try
        dest = _unique_dest_path(bdir, basename(src_abs))
        cp(src_abs, dest)
        rel_src = relpath(dest, bdir)
        resolved_for_probe = dest
      catch
        rel_src = src_abs
      end
    end

    info = probe_cached!(v, resolved_for_probe)
    dur = if kind == :image
      Cuts.DEFAULT_STILL_DUR
    elseif info !== nothing && info.dur > 0.0
      info.dur
    else
      3.0
    end

    stem = splitext(basename(rel_src))[1]
    base_id = isempty(stem) ? "clip" : replace(stem, r"[^A-Za-z0-9_-]+" => "_")
    push!(specs, (kind, base_id, rel_src, dur))
  end

  isempty(specs) && return nothing

  v1_end = 0.0
  a1_end = 0.0
  for c in doc.cut.clips
    c.track == "v1" && (v1_end = max(v1_end, Cuts.clip_end(c)))
    c.track == "a1" && (a1_end = max(a1_end, Cuts.clip_end(c)))
  end

  added = String[]
  add_all! = () -> begin
    for (kind, base_id, rel_src, dur) in specs
      c = if kind == :audio
        clip = Commands.add_clip!(doc; kind=:audio, id=base_id, track="a1",
                                  src=rel_src, at=a1_end, in_pt=0.0, out_pt=dur, dur=dur)
        a1_end = Cuts.clip_end(clip)
        clip
      elseif kind == :image
        clip = Commands.add_clip!(doc; kind=:image, id=base_id, track="v1",
                                  src=rel_src, at=v1_end, dur=dur)
        v1_end = Cuts.clip_end(clip)
        clip
      else
        clip = Commands.add_clip!(doc; kind=:video, id=base_id, track="v1",
                                  src=rel_src, at=v1_end, in_pt=0.0, out_pt=dur, dur=dur)
        v1_end = Cuts.clip_end(clip)
        clip
      end
      push!(added, c.id)
    end
  end

  try
    if length(specs) == 1
      add_all!()
    else
      Commands.batch!(add_all!, doc, "Add $(length(specs)) dropped clips")
    end
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
  end

  if !isempty(added)
    v.selected = added
    v.media_files_at = 0.0
    set_status!(v, "Added $(length(added)) clip(s)")
    redraw_in!(v, 0)
  end
  nothing
end

onfiledrop(v::VideoView, w::Window, paths) = drop_files!(v, paths)

# --- Media Bin, Transcript, Inspector & Export actions -------------------------------

"Refresh the cached list of media files in `base_dir(v)`."
function refresh_media_bin!(v::VideoView; force::Bool=true)::Vector{String}
  now = time()
  if force || v.media_files_at == 0.0 || (now - v.media_files_at) > 2.0
    v.media_files = Media.list_project_media(base_dir(v))
    v.media_files_at = now
    if force
      lock(v.probe_lock) do
        empty!(v.probe_failed)
      end
      redraw_in!(v, 0)
    end
  end
  v.media_files
end

"""
What the file `rel_path` of the project's folder makes on the timeline: its `kind`
(`:video`, `:audio` or `:image`), its length `dur` in seconds (`3.0` when the file can't be
read, and `Cuts.DEFAULT_STILL_DUR` for a picture), and an `id` for its clip made from the
file's name. `nothing` for another kind of file.
"""
function _media_clip_spec(v::VideoView, rel_path::AbstractString)
  full_path = Media.resolve_path(String(rel_path), base_dir(v))
  kind = Media.media_kind(full_path)
  kind == :other && return nothing
  info = probe_cached!(v, full_path)
  dur = kind == :image ? Cuts.DEFAULT_STILL_DUR : info !== nothing && info.dur > 0.0 ? info.dur : 3.0
  stem = splitext(basename(String(rel_path)))[1]
  (kind=kind, dur=dur, id=isempty(stem) ? "clip" : replace(stem, r"[^A-Za-z0-9_-]+" => "_"))
end

"A clip that shows all of the file `rel_path`, as `spec` (from `_media_clip_spec`) says, at `at` seconds on `track`"
function _media_clip(spec, rel_path::AbstractString, track::AbstractString, at::Real; id::String=spec.id)
  if spec.kind == :image
    Cuts.Clip(kind=:image, id=id, track=String(track), src=String(rel_path), at=Float64(at), dur=spec.dur)
  else
    Cuts.Clip(kind=spec.kind, id=id, track=String(track), src=String(rel_path), at=Float64(at),
              in_pt=0.0, out_pt=spec.dur, dur=spec.dur)
  end
end

"""
Add all of the file `rel_path` of the project's folder to the timeline, at `at` seconds on
`track`. With no `track`, a sound goes on `a1` and a video or a picture on `v1`. With no
`at`, it goes at the end of its track. It gets the file's length (see `_media_clip_spec`).
Selects the new clip and returns it, or `nothing`.
"""
function add_media_to_timeline!(v::VideoView, rel_path::AbstractString; track=nothing, at=nothing)
  v.readonly && return nothing
  _cancel_drag!(v)
  doc = load!(v)
  rel_s = String(rel_path)
  spec = _media_clip_spec(v, rel_s)
  spec === nothing && return nothing
  trk = track === nothing ? (spec.kind == :audio ? "a1" : "v1") : String(track)
  start = at !== nothing ? Float64(at) :
    maximum((Cuts.clip_end(c) for c in doc.cut.clips if c.track == trk); init=0.0)

  try
    clip = Commands.add_clip!(doc, _media_clip(spec, rel_s, trk, start))
    v.selected = [clip.id]
    set_status!(v, "Added $(basename(rel_s))")
    redraw_in!(v, 0)
    return clip
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    return nothing
  end
end

"The full path of the file that the clip source `src` names"
_source_path(v::VideoView, src::AbstractString) = abspath(Media.resolve_path(String(src), base_dir(v)))

"How many clips of the project show each file, by the file's full path"
function _media_uses(v::VideoView)::Dict{String,Int}
  uses = Dict{String,Int}()
  for c in load!(v).cut.clips
    isempty(c.src) && continue
    p = _source_path(v, c.src)
    uses[p] = get(uses, p, 0) + 1
  end
  uses
end

"Select the clips that show the file `rel_path` of the project's folder. Returns how many there are."
function select_media_uses!(v::VideoView, rel_path::AbstractString)::Int
  p = _source_path(v, rel_path)
  v.selected = [c.id for c in load!(v).cut.clips if !isempty(c.src) && _source_path(v, c.src) == p]
  isempty(v.selected) && set_status!(v, "The video doesn't use $(basename(p)) yet")
  redraw_in!(v, 0)
  length(v.selected)
end

"""
Start a drag of the file `rel_path` from the Media panel, from the press `e`. Let go over
the timeline, it adds the file there (see `_update_media_drag!`). Let go without a move,
it selects the clips that show the file.
"""
function _start_media_drag!(v::VideoView, rel_path::AbstractString, e)
  spec = _media_clip_spec(v, rel_path)
  spec === nothing && return nothing
  doc = load!(v)
  # The button comes up at the node that has the keyboard
  focus(v)
  v.drag = (kind=:media_place, rel=String(rel_path), spec=spec, ghost=Cuts.unique_clip_id(doc.cut, spec.id),
            start=(num(e.window.mouse[1]), num(e.window.mouse[2])), moved=false, track=nothing, at=0.0)
  nothing
end

"""
The lane under `my` when it takes a clip of `kind`, or else the first lane that does:
`a1` for a sound, and `v1` for a video or a picture.
"""
function _media_track_at(v::VideoView, my::Float64, kind::Symbol)::String
  r = v.timeline_area
  tracks = ordered_tracks(load!(v).cut)
  row = floor(Int, (my - (r[2] + RULER_H)) / LANE_H) + 1
  if 1 <= row <= length(tracks) && Cuts.is_audio_track(tracks[row]) == (kind == :audio)
    return tracks[row]
  end
  kind == :audio ? "a1" : "v1"
end

"""
Follow the mouse in a drag from the Media panel. Over the timeline, the file lands where
the mouse is: on the lane under it (see `_media_track_at`) and at its time, snapped to
the clips near it unless ⌘ is held. Off the timeline it lands nowhere.
"""
function _update_media_drag!(v::VideoView, mx::Float64, my::Float64, w)::Bool
  d = v.drag
  (d === nothing || d.kind != :media_place) && return false
  moved = d.moved || hypot(mx - d.start[1], my - d.start[2]) > 3.0
  r = v.timeline_area
  track_x0 = r[1] + LANE_HEADER_W
  over = !v.readonly && track_x0 <= mx <= r[1] + r[3] && r[2] <= my <= r[2] + r[4]
  trk = over ? _media_track_at(v, my, d.spec.kind) : nothing
  t = max(0.0, x_to_time(v, mx, track_x0))
  at = !over ? 0.0 : (Sys.isapple() ? Keys.cmd : Keys.ctrl) in w.keys ? t : snap_time(v, t)
  v.drag = merge(d, (moved=moved, track=trk, at=at))
  redraw_in!(v, 0)
  true
end

"The cut with the file that a drag from the Media panel would add, where it would land, so the timeline shows it there"
function _with_placing(v::VideoView, cut::Cuts.Cut)::Cuts.Cut
  d = v.drag
  (d === nothing || d.kind != :media_place || !d.moved || d.track === nothing) && return cut
  Cuts.Cut(width=cut.width, height=cut.height, fps=cut.fps, bg=cut.bg, work=cut.work, markers=cut.markers,
           clips=[cut.clips; _media_clip(d.spec, d.rel, d.track, d.at; id=d.ghost)], extra=cut.extra)
end

"The id of the clip that a drag from the Media panel shows on the timeline, or an empty string"
_placing_id(v::VideoView) = (d = v.drag; d !== nothing && d.kind == :media_place ? d.ghost : "")

"""
Start or load cached on-device transcription for `rel_path`. A toast at the bottom right
of the stage follows it (see `toast_transcript!`).
"""
function transcribe_media!(v::VideoView, rel_path::AbstractString)::Symbol
  load!(v)
  full_path = abspath(Media.resolve_path(String(rel_path), base_dir(v)))
  res = Media.start_transcription!(v.transcripts, full_path)
  toast_transcript!(v, full_path)
  res
end

# --- Toasts of transcriptions ----------------------------------------------------------
#
# A transcription starts from the menu of a clip (see `_clip_menu`), and a toast at the
# bottom right of the stage follows it. While macOS writes down what is said, the toast
# shows how far it has got. Then it says what came of it. A toast of words that macOS
# wrote down goes by itself after `TOAST_SECS`, and its Show Transcript button opens the
# panel that lists them. A toast of a failure stays until its × closes it.

"The toasts of each video editor: the file that each is about, and when it goes (`Inf` until it's done)"
const TOASTS = WeakKeyDict{VideoView,Vector{Tuple{String,Float64}}}()
"How long the toast of a transcription that worked stays, in seconds"
const TOAST_SECS = 8.0
"How wide a toast is"
const TOAST_W = 300.0
# The colours of the toast of a failure, on a light stage and a dark one: those of Ladder's toasts of an error
const TOAST_FAILED_LIGHT = (bg=colorant"#fee2e2", line=colorant"#dc2626", ink=colorant"#991b1b")
const TOAST_FAILED_DARK = (bg=colorant"#341a1d", line=colorant"#f87171", ink=colorant"#fca5a5")

"Show a toast that follows the transcription of the file at `path`, in place of an earlier one about it"
function toast_transcript!(v::VideoView, path::AbstractString)
  p = String(path)
  list = get!(() -> Tuple{String,Float64}[], TOASTS, v)
  filter!(it -> it[1] != p, list)
  push!(list, (p, Inf))
  redraw_in!(v, 0)
  nothing
end

"Close the toast about the file at `path`. A failure that it told of is forgotten, so the file can be transcribed again."
function close_toast!(v::VideoView, path::AbstractString)
  list = get(TOASTS, v, nothing)
  list === nothing || filter!(it -> it[1] != path, list)
  delete!(v.transcripts.errors, path)
  redraw_in!(v, 0)
  nothing
end

"What has come of the transcription of the file at `p`: `:running`, `:failed`, `:done` or `:none`"
_transcript_state(v::VideoView, p::AbstractString) =
  haskey(v.transcripts.active, p) ? :running : haskey(v.transcripts.errors, p) ? :failed :
  haskey(v.transcripts.cache, p) ? :done : :none

"The toast about the transcription of the file at `p`"
function _toast_card(v::VideoView, p::String)
  t = theme(v)
  name = basename(p)
  state = _transcript_state(v, p)
  failed = state == :failed
  c = failed ? (dark(t) ? TOAST_FAILED_DARK : TOAST_FAILED_LIGHT) : (bg=faded(t.surface, 0.97), line=t.line, ink=t.text)
  close_btn = _icon_btn(v, (:toast_close, p), "x-lg"; h=22px, pad_x=5px, icon_size=11px, tip="Close",
                        act=_ -> close_toast!(v, p))
  icon, title = state == :running ? ("card-text", "Transcribing $(name)") :
                failed ? ("exclamation-circle-fill", "Couldn't transcribe $(name)") :
                ("check-circle-fill", "Transcribed $(name)")
  head = Row(width(grow=grow), child_gap=8px, Alignment.Center,
    Icon(icon, size=14px, color=failed ? c.line : t.accent),
    Box(width(grow=grow), Alignment.Start, clip_x=true, words(title, 12.5px; color=c.ink, weight="Semibold")),
    (state == :running ? () : (close_btn,))...)
  body = if state == :running
    job = v.transcripts.active[p]
    downloading = hasproperty(job, :downloading) && Bool(job.downloading)
    done_f = hasproperty(job, :done) ? clamp(Float64(job.done), 0.0, 1.0) : 0.0
    how_far = downloading ? "macOS is fetching what it needs for the language" :
              done_f > 0.01 ? "$(round(Int, done_f * 100))% done" : "Starting"
    (_progress_bar(v, downloading ? 0.15 : done_f, TOAST_W - 26.0; h=4px),
     words(how_far, 11px; color=t.dim))
  elseif failed
    # The title names the file, so a message that starts with its name, as "walk.mp4 has no sound…" does, starts with "It"
    err = v.transcripts.errors[p]
    startswith(err, name * " ") && (err = "It " * chopprefix(err, name * " "))
    (Text(err, size=11.5px, color=c.ink, wrap=WrapMode.words),)
  else
    n = length(v.transcripts.cache[p])
    said = n == 0 ? "macOS heard no words in it." : n == 1 ? "macOS wrote down 1 phrase." : "macOS wrote down $(n) phrases."
    (Text(said, size=11.5px, color=t.dim, wrap=WrapMode.words),
     Row(width(grow=grow), justify=Alignment.End, Alignment.Center,
       _pill_btn(v, (:toast_show, p), "Show Transcript"; h=24px, pad_x=10px, tip="Open the Transcript panel, which lists what was said",
                 act=_ -> (close_toast!(v, p); v.side_tab = :transcript; _sync_text_inputs!(v); redraw_in!(v, 0)))))
  end
  card = part!(OverlayCard, v, (:toast, p))
  card.look = () -> Column(width(px(TOAST_W)), padding(12px, 10px), child_gap=7px, Alignment.Start,
    background(c.bg), radius(PANEL_ROUND), border(1px, :solid, c.line),
    shadow(0, 3, 14, RGBA(0, 0, 0, dark(t) ? 0.35 : 0.12)),
    head, body...)
  card
end

"""
The toasts of transcriptions, one over the other at the bottom right of the stage, left of
the panel at the right when it shows. The newest is at the bottom.
"""
function describe_toasts(v::VideoView)
  list = get(TOASTS, v, nothing)
  list === nothing && return nothing
  now = time()
  # The toast of a transcription that worked starts to count down when the transcription ends
  for (i, (p, until)) in enumerate(list)
    _transcript_state(v, p) == :done && until == Inf && (list[i] = (p, now + TOAST_SECS))
  end
  filter!(((p, until),) -> until > now && _transcript_state(v, p) != :none, list)
  isempty(list) && return nothing
  soonest = minimum(last, list)
  isfinite(soonest) && redraw_in!(v, soonest - now + 0.02)
  Row(width(grow=grow), height(grow=grow), padding(px(PANEL_GAP), px(PANEL_GAP + side_room(v)), px(PANEL_GAP), px(PANEL_GAP)),
      justify=Alignment.End, Alignment.End,
    Column(width(px(TOAST_W)), child_gap=8px, Alignment.Start, (_toast_card(v, p) for (p, _) in list)...))
end

"Start transcription for every video/audio source used in `doc.cut` not yet transcribed."
function transcribe_all!(v::VideoView)::Int
  doc = load!(v)
  bdir = base_dir(v)
  seen = Set{String}()
  started = 0
  total_sources = 0
  for c in doc.cut.clips
    (c.kind == :video || c.kind == :audio) || continue
    isempty(strip(c.src)) && continue
    abs_p = abspath(Media.resolve_path(c.src, bdir))
    abs_p in seen && continue
    push!(seen, abs_p)
    total_sources += 1
    if haskey(v.transcripts.cache, abs_p) || haskey(v.transcripts.cache, c.src) ||
       haskey(v.transcripts.active, abs_p)
      continue
    end
    res = Media.start_transcription!(v.transcripts, abs_p)
    (res == :started || res == :cached) && (started += 1)
  end
  if total_sources == 0
    set_status!(v, "No video/audio clips to transcribe")
  elseif started == 0
    set_status!(v, "All timeline clips already transcribed")
  else
    set_status!(v, "Transcribing $(started) file(s)…")
  end
  redraw_in!(v, 0)
  started
end

"""
Non-destructively cut (split and ripple-delete) a projected transcript phrase from
the timeline in a single undoable batch.
"""
function cut_transcript_phrase!(v::VideoView, phrase::Media.TimelinePhrase)::Bool
  v.readonly && return false
  _cancel_drag!(v)
  doc = load!(v)
  clip = Commands.find_clip(doc, phrase.clip_id)
  trk = clip !== nothing ? clip.track : "v1"
  span = max(0.0, phrase.t_end - phrase.t_start)
  try
    Commands.cut_ranges!(doc, [(phrase.t_start, phrase.t_end)]; keep=false, track=trk)
    _prune_selection!(v, doc.cut)
    new_t = if v.clock.playhead >= phrase.t_end
      max(0.0, v.clock.playhead - span)
    elseif v.clock.playhead > phrase.t_start
      phrase.t_start
    else
      v.clock.playhead
    end
    Playback.seek!(v.clock, new_t, doc.cut)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=base_dir(v))
    set_status!(v, "Cut phrase ($(Cuts.format_dur(span)))")
    redraw_in!(v, 0)
    return true
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    return false
  end
end

"""
Convert the current projected timeline transcript into a `:captions` clip on the
top video track, replacing any existing unlocked `:captions` clip inside a single
undoable `Commands.batch!`.
"""
function generate_captions_from_transcript!(v::VideoView)
  v.readonly && return nothing
  _cancel_drag!(v)
  doc = load!(v)
  phrases = Media.project_transcript(doc.cut, v.transcripts; base_dir=base_dir(v))
  if isempty(phrases)
    set_status!(v, "No transcript phrases to caption")
    return nothing
  end
  cues = Media.cues_from_transcript(phrases)
  if isempty(cues)
    set_status!(v, "No caption cues generated")
    return nothing
  end

  max_v = 1
  for c in doc.cut.clips
    c.kind == :captions && continue
    Cuts.is_audio_track(c.track) && continue
    ord = Cuts.track_order(c.track)
    ord[1] == 1 && (max_v = max(max_v, ord[2]))
  end
  trk = "v$(max_v + 1)"
  dur_t = max(Commands.min_dur(doc.cut), maximum(q.stop for q in cues))

  try
    new_clip = Commands.batch!(doc, "Generate captions from transcript") do
      old_ids = String[c.id for c in doc.cut.clips if c.kind == :captions && !c.lock]
      !isempty(old_ids) && Commands.delete_clips!(doc, old_ids; ripple=false)
      Commands.add_clip!(doc; kind=:captions, id="captions", track=trk,
                         at=0.0, dur=dur_t, caption_style="bottom", cues=cues)
    end
    v.selected = [new_clip.id]
    set_status!(v, "Generated $(length(cues)) caption cue(s)")
    redraw_in!(v, 0)
    return new_clip
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    return nothing
  end
end

function _single_selected_clip(v::VideoView, doc::Commands.Document)::Union{Nothing,Cuts.Clip}
  length(v.selected) == 1 || return nothing
  Commands.find_clip(doc, v.selected[1])
end

"Update project composition settings (`width`, `height`, `fps`, `bg`) via `Commands.set_project!`."
function set_project_settings!(v::VideoView; width=nothing, height=nothing, fps=nothing, bg=nothing)::Bool
  v.readonly && return false
  doc = load!(v)
  try
    Commands.set_project!(doc; width=width, height=height, fps=fps, bg=bg)
    redraw_in!(v, 0)
    return true
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    return false
  end
end

"Update validated properties on `clip_id` via `Commands.set_prop!`."
function set_clip_prop!(v::VideoView, clip_id::AbstractString; kwargs...)::Bool
  v.readonly && return false
  doc = load!(v)
  try
    Commands.set_prop!(doc, clip_id; kwargs...)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=base_dir(v))
    redraw_in!(v, 0)
    return true
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    return false
  end
end

"Set a single effect parameter (`brightness`, `contrast`, `saturation`, `blur`) on `clip_id`."
function set_clip_fx!(v::VideoView, clip_id::AbstractString, key::AbstractString, val::Real)::Bool
  v.readonly && return false
  doc = load!(v)
  clip = Commands.find_clip(doc, clip_id)
  clip === nothing && return false
  k = lowercase(strip(String(key)))
  new_fx = copy(clip.fx)
  fv = round(Float64(val); digits=3)
  default_v = (k == "contrast" || k == "saturation") ? 1.0 : 0.0
  if abs(fv - default_v) < 1e-4
    delete!(new_fx, k)
  else
    new_fx[k] = fv
  end
  set_clip_prop!(v, clip_id; fx=new_fx)
end

"Reset all visual effects (`fx`) on `clip_id`."
function reset_clip_fx!(v::VideoView, clip_id::AbstractString)::Bool
  set_clip_prop!(v, clip_id; fx=Dict{String,Float64}())
end

"Commit the inspector text `TextInput` to the selected `:text` clip if modified.
When `coalesce=true` and the top undo entry is already an edit of the same clip's text,
updates that entry in place so continuous typing undoes in a single `⌘Z`."
function apply_inspector_text!(v::VideoView; clip_id::AbstractString="", coalesce::Bool=false)::Bool
  v.readonly && return false
  inp = get(v.parts, :insp_text, nothing)
  inp isa TextInput || return false
  doc = load!(v)
  cid = isempty(clip_id) ? (length(v.selected) == 1 ? v.selected[1] : v.text_edit_clip) : String(clip_id)
  isempty(cid) && return false
  clip = Commands.find_clip(doc, cid)
  (clip === nothing || clip.kind != :text || clip.lock) && return false
  inp.text == clip.text && return false
  label = "Edit text $(clip.id)"
  if coalesce && doc.batch_depth == 0 && doc.cursor > 0 && doc.cursor == length(doc.history) &&
     doc.history[doc.cursor].label == label
    clip.text = inp.text
    doc.history[doc.cursor] = Commands.HistoryEntry(label, doc.history[doc.cursor].before, Cuts.deep_copy(doc.cut))
    doc.version += 1
    v.text_edit_ver = doc.version
    v.text_edit_clip = clip.id
    redraw_in!(v, 0)
    return true
  end
  ok = try
    Commands.commit!(doc, label) do cut
      c = Commands.find_clip(cut, clip.id)
      c === nothing && error("Clip not found")
      c.text = inp.text
    end
    redraw_in!(v, 0)
    true
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    false
  end
  ok && (v.text_edit_ver = doc.version; v.text_edit_clip = clip.id)
  ok
end

"True when `s` is a complete `#rgb`, `#rgba`, `#rrggbb`, or `#rrggbbaa` hex colour."
_is_valid_hex_color(s::AbstractString) = occursin(r"^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$", strip(s))

"Commit the project background color `TextInput` to `doc.cut.bg` if valid and modified."
function apply_project_bg!(v::VideoView; coalesce::Bool=false)::Bool
  v.readonly && return false
  inp = get(v.parts, :insp_bg, nothing)
  inp isa TextInput || return false
  doc = load!(v)
  val = String(strip(inp.text))
  (isempty(val) || !_is_valid_hex_color(val) || val == doc.cut.bg) && return false
  label = "Set project background"
  if coalesce && doc.batch_depth == 0 && doc.cursor > 0 && doc.cursor == length(doc.history) &&
     doc.history[doc.cursor].label == label
    doc.cut.bg = val
    doc.history[doc.cursor] = Commands.HistoryEntry(label, doc.history[doc.cursor].before, Cuts.deep_copy(doc.cut))
    doc.version += 1
    v.bg_edit_ver = doc.version
    redraw_in!(v, 0)
    return true
  end
  ok = try
    Commands.commit!(doc, label) do cut
      cut.bg = val
    end
    redraw_in!(v, 0)
    true
  catch e
    set_status!(v, sprint(showerror, e); duration=3.0)
    false
  end
  ok && (v.bg_edit_ver = doc.version)
  ok
end

"Compute the default relative export output path (`exports/<stem><ext>`)."
function default_export_path(v::VideoView, preset::AbstractString=v.export_preset)::String
  stem = isempty(v.path) ? "export" : splitext(basename(v.path))[1]
  isempty(stem) && (stem = "export")
  joinpath("exports", stem * Export.preset_ext(preset))
end

"Switch `v.export_preset` and automatically update the `v.export_out` extension."
function set_export_preset!(v::VideoView, preset::AbstractString)::String
  p = lowercase(strip(String(preset)))
  p in Export.PRESETS || error("Unsupported export preset '$preset'")
  inp = get(v.parts, :export_out_input, nothing)
  if inp isa TextInput && inp.text != v.export_out_synced
    v.export_out = inp.text
    v.export_out_synced = inp.text
  end
  old_ext = Export.preset_ext(v.export_preset)
  new_ext = Export.preset_ext(p)
  v.export_preset = p

  cur = strip(v.export_out)
  if isempty(cur)
    v.export_out = default_export_path(v, p)
  else
    base, ext = splitext(cur)
    known_exts = (".mp4", ".mov", ".webm", ".m4a", ".png", ".srt", lowercase(old_ext))
    if isempty(ext) || lowercase(ext) in known_exts
      v.export_out = base * new_ext
    else
      v.export_out = cur * new_ext
    end
  end

  if inp isa TextInput
    inp.text = v.export_out
    inp.cursor = inp.anchor = length(inp.text)
    v.export_out_synced = v.export_out
  end
  redraw_in!(v, 0)
  v.export_out
end

"Start an export job for `v` using current preset, scope, output path, and playhead."
function start_export_job!(v::VideoView)::Export.ExportJob
  doc = load!(v)
  if v.export_job !== nothing && !v.export_job.done
    Export.cancel!(v.export_job)
  end
  inp = get(v.parts, :export_out_input, nothing)
  if inp isa TextInput && inp.text != v.export_out_synced
    v.export_out = inp.text
    v.export_out_synced = inp.text
  end
  raw_out = strip(v.export_out)
  rel_out = isempty(raw_out) ? default_export_path(v, v.export_preset) : String(raw_out)
  v.export_out = rel_out
  if inp isa TextInput
    inp.text = rel_out
    v.export_out_synced = rel_out
  end
  resolved_out = Media.resolve_path(rel_out, base_dir(v))
  work_only = v.export_work_only && doc.cut.work !== nothing

  job = try
    Export.start_export(doc.cut, resolved_out;
      base_dir=base_dir(v), preset=v.export_preset,
      work_only=work_only, at=v.clock.playhead)
  catch e
    Export.ExportJob(
      out_path=resolved_out, preset=v.export_preset,
      done=true, ok=false, problem=sprint(showerror, e),
    )
  end

  v.export_job = job
  if job.done
    if job.ok
      set_status!(v, "Exported $(basename(job.out_path))"; duration=4.0)
    else
      set_status!(v, "Export failed: $(job.problem)"; duration=5.0)
    end
  else
    set_status!(v, "Exporting $(basename(job.out_path))…"; duration=3.0)
  end
  redraw_in!(v, 0)
  job
end

"Synchronize persistent inspector and export `TextInput` fields on focus/blur and document changes."
function _sync_text_inputs!(v::VideoView)
  doc = load!(v)
  w = window_of(v)
  sel = _single_selected_clip(v, doc)

  # 1. Inspector :text clip text field (auto-applies live while typing)
  text_inp = get(v.parts, :insp_text, nothing)
  text_mounted = !v.readonly && v.side_tab == :inspector && sel !== nothing && sel.kind == :text
  text_focused = w !== nothing && text_inp isa TextInput && w.focus === text_inp
  if text_focused && !text_mounted
    !isempty(v.text_edit_clip) && (apply_inspector_text!(v; clip_id=v.text_edit_clip, coalesce=v.text_edit_coalesce) || (v.text_edit_ver = -1))
    focus(v)
    text_focused = false
    v.text_edit_was_focused = false
    v.text_edit_coalesce = false
  elseif text_focused && text_mounted
    if text_inp.text != sel.text
      if sel.lock
        text_inp.text = sel.text
        text_inp.cursor = text_inp.anchor = length(text_inp.text)
      else
        if apply_inspector_text!(v; clip_id=sel.id, coalesce=v.text_edit_coalesce)
          v.text_edit_coalesce = true
        end
      end
    end
  elseif v.text_edit_was_focused && !text_focused && !isempty(v.text_edit_clip)
    apply_inspector_text!(v; clip_id=v.text_edit_clip, coalesce=v.text_edit_coalesce) || (v.text_edit_ver = -1)
    v.text_edit_coalesce = false
  end
  v.text_edit_was_focused = text_focused
  if !text_focused
    v.text_edit_coalesce = false
    if text_mounted
      if text_inp isa TextInput && (v.text_edit_clip != sel.id || v.text_edit_ver != doc.version)
        text_inp.text = sel.text
        text_inp.cursor = text_inp.anchor = length(text_inp.text)
        v.text_edit_clip = sel.id
        v.text_edit_ver = doc.version
      end
    else
      v.text_edit_clip = ""
      v.text_edit_ver = -1
    end
  end

  # 2. Inspector project bg hex field (auto-applies live when valid hex)
  bg_inp = get(v.parts, :insp_bg, nothing)
  bg_mounted = !v.readonly && v.side_tab == :inspector && sel === nothing
  bg_focused = w !== nothing && bg_inp isa TextInput && w.focus === bg_inp
  if bg_focused && !bg_mounted
    apply_project_bg!(v; coalesce=v.bg_edit_coalesce) || (v.bg_edit_ver = -1)
    focus(v)
    bg_focused = false
    v.bg_edit_was_focused = false
    v.bg_edit_coalesce = false
  elseif bg_focused && bg_mounted
    if bg_inp.text != doc.cut.bg && _is_valid_hex_color(bg_inp.text)
      if apply_project_bg!(v; coalesce=v.bg_edit_coalesce)
        v.bg_edit_coalesce = true
      end
    end
  elseif v.bg_edit_was_focused && !bg_focused
    apply_project_bg!(v; coalesce=v.bg_edit_coalesce) || (v.bg_edit_ver = -1)
    v.bg_edit_coalesce = false
  end
  v.bg_edit_was_focused = bg_focused
  if !bg_focused
    v.bg_edit_coalesce = false
    if bg_inp isa TextInput && v.bg_edit_ver != doc.version
      bg_inp.text = doc.cut.bg
      bg_inp.cursor = bg_inp.anchor = length(bg_inp.text)
      v.bg_edit_ver = doc.version
    end
  end

  # 3. Export output path field (two-way sync)
  exp_inp = get(v.parts, :export_out_input, nothing)
  exp_mounted = !v.readonly && v.export_open
  exp_focused = w !== nothing && exp_inp isa TextInput && w.focus === exp_inp
  if exp_inp isa TextInput
    if v.export_out != v.export_out_synced
      exp_inp.text = v.export_out
      exp_inp.cursor = exp_inp.anchor = length(exp_inp.text)
      v.export_out_synced = v.export_out
    elseif exp_inp.text != v.export_out
      v.export_out = exp_inp.text
      v.export_out_synced = exp_inp.text
    end
    if exp_focused && !exp_mounted
      focus(v)
    end
  end
  nothing
end

# --- Skia drawing helpers ------------------------------------------------------------

function _sk_fill_rect(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                       x::Real, y::Real, w::Real, h::Real, color::UInt32)
  (w <= 0.0 || h <= 0.0) && return nothing
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
  Skia.sk_paint_set_color(paint, color)
  r = Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)))
  Skia.sk_canvas_draw_rect(canvas, r, paint)
  nothing
end

function _sk_stroke_rect(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                         x::Real, y::Real, w::Real, h::Real, color::UInt32, stroke_w::Real=1.0)
  (w <= 0.0 || h <= 0.0) && return nothing
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_STROKE)
  Skia.sk_paint_set_stroke_width(paint, Float32(stroke_w))
  Skia.sk_paint_set_color(paint, color)
  r = Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)))
  Skia.sk_canvas_draw_rect(canvas, r, paint)
  nothing
end

"Fill `path` with `color`."
function _sk_fill_path(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t}, path::Ptr{Skia.sk_path_t}, color::UInt32)
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
  Skia.sk_paint_set_color(paint, color)
  Skia.sk_canvas_draw_path(canvas, path, paint)
  nothing
end

"Draw the line of `path` in `color`, `width` pixels wide."
function _sk_stroke_path(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t}, path::Ptr{Skia.sk_path_t},
                         color::UInt32, width::Real)
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_STROKE)
  Skia.sk_paint_set_stroke_width(paint, Float32(width))
  Skia.sk_paint_set_color(paint, color)
  Skia.sk_canvas_draw_path(canvas, path, paint)
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
  nothing
end

function _sk_round_rect(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                        x::Real, y::Real, w::Real, h::Real, rad::Real, color::UInt32;
                        stroke_w::Real=0.0)
  (w <= 0.0 || h <= 0.0) && return nothing
  if stroke_w > 0.0
    Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(paint, Float32(stroke_w))
  else
    Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
  end
  Skia.sk_paint_set_color(paint, color)
  r = Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)))
  Skia.sk_canvas_draw_round_rect(canvas, r, Float32(rad), Float32(rad), paint)
  nothing
end

function _sk_text(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                  font_raw::Ptr{Skia.sk_font_t}, text::AbstractString,
                  x::Real, y::Real, color::UInt32)
  (isempty(text) || font_raw == C_NULL) && return nothing
  s = String(text)
  str = String(s)
  blob = GC.@preserve str Skia.sk_textblob_make_from_text(pointer(str), Csize_t(ncodeunits(str)), font_raw, Skia.SK_TEXT_ENCODING_UTF8)
  blob == C_NULL && return nothing
  try
    Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
    Skia.sk_paint_set_color(paint, color)
    Skia.sk_canvas_draw_text_blob(canvas, blob, Float32(x), Float32(y), paint)
  finally
    Skia.sk_textblob_unref(blob)
  end
  nothing
end

# --- ViewerCanvas Skia draw & interaction --------------------------------------------

"Return the single selected visual clip if active at `playhead`, or `nothing`."
function _active_selected_visual(v::VideoView, cut::Cuts.Cut)::Union{Nothing,Cuts.Clip}
  length(v.selected) == 1 || return nothing
  c = Commands.find_clip(cut, v.selected[1])
  c === nothing && return nothing
  (c.on && c.kind != :audio && !Cuts.is_audio_track(c.track) && c.dur > 0.0) || return nothing
  t = v.clock.playhead
  (c.at <= t && t < Cuts.clip_end(c)) ? c : nothing
end

"""
Where `clip` shows in the viewer, whose frame is drawn in `comp_rect`: `(x, y, w, h)`
in window pixels, or `nothing` when it shows nothing at the playhead.
"""
function _viewer_clip_box(v::VideoView, clip::Cuts.Clip, cut::Cuts.Cut, comp_rect::NTuple{4,Float64})
  size = nothing
  if clip.kind in (:video, :image) && !isempty(clip.src)
    info = get(v.media_cache, abspath(Media.resolve_path(clip.src, base_dir(v))), nothing)
    info !== nothing && info.width > 0 && info.height > 0 && (size = (info.width, info.height))
  end
  box = Compose.clip_box(clip, cut, v.clock.playhead; media_size=size)
  box === nothing && return nothing
  cx, cy, cw, _ = comp_rect
  k = cw / max(cut.width, 1)
  (cx + box[1] * k, cy + box[2] * k, box[3] * k, box[4] * k)
end

"Draw the video preview stage and composition into rectangle `r = (x, y, w, h)`."
function draw_viewer!(canvas::Ptr{Skia.sk_canvas_t}, v::VideoView, r::NTuple{4,Float64})
  rx, ry, rw, rh = r
  (canvas == C_NULL || rw <= 0.0 || rh <= 0.0) && return nothing
  # The panel at the right is as tall as the stage at most, which it learns from this area: a new one draws it again
  r != v.viewer_area && v.side_tab != :none && redraw_in!(v, 0)
  v.viewer_area = r

  doc = load!(v)
  render_cut = _preview_cut(v, doc.cut)
  comp_rect = viewer_comp_rect(v, r)

  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  try
    Skia.sk_canvas_save(canvas)
    try
      clip_r = Ref(Skia.sk_rect_t(Float32(rx), Float32(ry), Float32(rx + rw), Float32(ry + rh)))
      Skia.sk_canvas_clip_rect_with_operation(canvas, clip_r, Skia.SK_CLIP_OP_INTERSECT, true)

      # Stage surround
      _sk_fill_rect(canvas, paint, rx, ry, rw, rh, STAGE_BG_U32)

      # Subtle frame border around composition
      cx, cy, cw, ch = comp_rect
      _sk_stroke_rect(canvas, paint, cx - 0.5, cy - 0.5, cw + 1.0, ch + 1.0, 0x44ffffff, 1.0)

      # Live Skia composition
      bdir = base_dir(v)
      fp = Playback.frame_provider(v.pool, doc.cut, v.clock; base_dir=bdir)
      Compose.draw_composition!(canvas, render_cut, v.clock.playhead, comp_rect;
                                frame_provider=fp, image_cache=v.image_cache, base_dir=bdir)

      # Crisp blue selection indicator when a single visual clip is selected & active
      sel_clip = _active_selected_visual(v, render_cut)
      # The outline goes round what the clip covers: a title's box, or its picture
      box = sel_clip === nothing ? nothing : _viewer_clip_box(v, sel_clip, render_cut, comp_rect)
      if box !== nothing
        bx, by, bw, bh = box
        _sk_stroke_rect(canvas, paint, bx - 1.0, by - 1.0, bw + 2.0, bh + 2.0, SELECT_BLUE_U32, 2.0)
        # Corner handles
        hs = 6.0
        for (hx, hy) in ((bx - 3.0, by - 3.0), (bx + bw - 3.0, by - 3.0), (bx - 3.0, by + bh - 3.0), (bx + bw - 3.0, by + bh - 3.0))
          _sk_fill_rect(canvas, paint, hx, hy, hs, hs, SELECT_BLUE_U32)
        end
      end
    finally
      Skia.sk_canvas_restore(canvas)
    end
  finally
    Skia.sk_paint_delete(paint)
  end
  nothing
end

draw(ctx, size, ui::ConcreteRect, c::ViewerCanvas) = begin
  v = c.of
  v === nothing && return nothing
  r = (num(ui.left), num(ui.top), max(num(ui.width), 1.0), max(num(ui.height), 1.0))
  draw_viewer!(ctx, v, r)
end

cursor(c::ViewerCanvas) = begin
  v = c.of
  v === nothing && return :arrow
  if v.drag !== nothing && v.drag.kind == :viewer_pos
    return :hand
  end
  doc = v.doc
  (doc !== nothing && _active_selected_visual(v, doc.cut) !== nothing) ? :hand : :arrow
end

function _resolve_clip_base_xy(clip::Cuts.Clip, cut::Cuts.Cut)::Tuple{Float64,Float64}
  if clip.pos isa Tuple{Real,Real}
    return (Float64(clip.pos[1]), Float64(clip.pos[2]))
  end
  # Approximate starting offset from preset so dragging starts smoothly near current spot
  if clip.kind == :video || clip.kind == :image
    sc = (isfinite(clip.scale) && clip.scale > 0.0) ? clip.scale : 1.0
    return Compose._media_pos_offset(clip.pos, cut.width * sc, cut.height * sc, Float64(cut.width), Float64(cut.height))
  end
  preset = clip.pos isa AbstractString ? lowercase(strip(clip.pos)) : ""
  if isempty(preset) && clip.kind == :captions
    preset = isempty(strip(clip.caption_style)) ? "bottom" : lowercase(strip(clip.caption_style))
  end
  cw, ch = Float64(cut.width), Float64(cut.height)
  if preset == "top"
    return (0.0, -0.35 * ch)
  elseif preset == "bottom"
    return (0.0, 0.35 * ch)
  elseif preset == "left"
    return (-0.30 * cw, 0.0)
  elseif preset == "right"
    return (0.30 * cw, 0.0)
  elseif preset == "top-left"
    return (-0.30 * cw, -0.35 * ch)
  elseif preset == "top-right"
    return (0.30 * cw, -0.35 * ch)
  elseif preset == "bottom-left"
    return (-0.30 * cw, 0.35 * ch)
  elseif preset == "bottom-right"
    return (0.30 * cw, 0.35 * ch)
  end
  (0.0, 0.0)
end

onkey(c::ViewerCanvas, e::KeyPress{Keys.mouse_left}) = begin
  v = c.of
  v === nothing && return nothing
  doc = load!(v)
  focus(v)
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])

  sel_clip = _active_selected_visual(v, doc.cut)
  if !v.readonly && sel_clip !== nothing && !sel_clip.lock
    base_xy = _resolve_clip_base_xy(sel_clip, doc.cut)
    v.drag = (
      kind=:viewer_pos, clip_id=sel_clip.id, doc_version=doc.version,
      base_xy=base_xy, cur_xy=base_xy,
      start_mouse=(mx, my), moved=false,
    )
  else
    v.drag = (kind=:viewer_click, start_mouse=(mx, my), moved=false)
  end
  handled
end

"Make the timeline taller or shorter as the mouse drags its edge to `my`. The viewer keeps 160px at least."
function _update_timeline_resize!(v::VideoView, my::Float64)::Bool
  d = v.drag
  (d === nothing || d.kind != :timeline_resize) && return false
  vr = rect(v)
  view_h = vr === nothing ? 800.0 : num(vr.height)
  room = view_h - num(TOPBAR_H) - num(TRANSPORT_H) - num(TIMELINE_BAR_H) - TIMELINE_EDGE_H - 160.0
  v.timeline_h = clamp(round(d.orig_h + (d.start_y - my)), TIMELINE_MIN_H, clamp(room, TIMELINE_MIN_H, TIMELINE_MAX_H))
  redraw_in!(v, 0)
  true
end

function _update_side_drag!(v::VideoView, mx::Float64, w)::Bool
  d = v.drag
  (d === nothing || d.kind != :side_resize) && return false
  vr = rect(v)
  view_w = vr === nothing ? 1000.0 : num(vr.width)
  max_w = clamp(view_w - 260.0, SIDE_MIN_W, SIDE_MAX_W)
  v.side_width = clamp(round(d.orig_w + (d.start_x - mx)), SIDE_MIN_W, max_w)
  redraw_in!(v, 0)
  true
end

function _update_viewer_drag!(v::VideoView, mx::Float64, my::Float64)
  d = v.drag
  d === nothing && return false
  if d.kind == :viewer_pos
    doc = load!(v)
    if d.doc_version != doc.version || v.readonly
      _cancel_drag!(v)
      return true
    end
    dx_scr = mx - d.start_mouse[1]
    dy_scr = my - d.start_mouse[2]
    if d.moved || hypot(dx_scr, dy_scr) > 4.0
      _, _, cw, ch = viewer_comp_rect(v, v.viewer_area)
      dx_comp = dx_scr * (doc.cut.width / max(cw, 1.0))
      dy_comp = dy_scr * (doc.cut.height / max(ch, 1.0))
      nx = round(d.base_xy[1] + dx_comp; digits=1)
      ny = round(d.base_xy[2] + dy_comp; digits=1)
      v.drag = (
        kind=:viewer_pos, clip_id=d.clip_id, doc_version=d.doc_version,
        base_xy=d.base_xy, cur_xy=(nx, ny),
        start_mouse=d.start_mouse, moved=true,
      )
      redraw_in!(v, 0)
    end
    return true
  elseif d.kind == :viewer_click
    if hypot(mx - d.start_mouse[1], my - d.start_mouse[2]) > 4.0
      v.drag = (kind=:viewer_click, start_mouse=d.start_mouse, moved=true)
    end
    return true
  end
  false
end

function _finish_drag!(v::VideoView)
  d = v.drag
  d === nothing && return nothing
  v.drag = nothing
  doc = load!(v)

  if d.kind == :playhead
    v.clock.scrubbing = false
  elseif d.kind == :viewer_click
    if !d.moved
      Playback.toggle!(v.clock, doc.cut)
    end
  elseif d.kind == :media_place
    if !d.moved
      select_media_uses!(v, d.rel)
    elseif d.track !== nothing
      add_media_to_timeline!(v, d.rel; track=d.track, at=d.at)
    end
  elseif v.readonly || (hasproperty(d, :doc_version) && d.doc_version != doc.version)
    v.clock.scrubbing = false
  elseif d.kind == :viewer_pos
    if d.moved
      try
        Commands.set_prop!(doc, d.clip_id; pos=d.cur_xy)
      catch e
        set_status!(v, sprint(showerror, e); duration=3.0)
      end
    else
      Playback.toggle!(v.clock, doc.cut)
    end
  elseif d.kind == :move && d.moved
    at_changed = abs(d.cur_at - d.orig_at) > 1e-6
    trk_changed = d.cur_track != d.orig_track
    if at_changed || trk_changed
      try
        Commands.move_clip!(doc, d.clip_id;
                            at=at_changed ? d.cur_at : nothing,
                            track=trk_changed ? d.cur_track : nothing)
      catch e
        set_status!(v, sprint(showerror, e); duration=3.0)
      end
    end
  elseif d.kind == :trim_in && d.moved && abs(d.delta) > 1e-6
    try
      Commands.trim_clip!(doc, d.clip_id; in_delta=d.delta, ripple=d.ripple)
    catch e
      set_status!(v, sprint(showerror, e); duration=3.0)
    end
  elseif d.kind == :trim_out && d.moved && abs(d.delta) > 1e-6
    try
      Commands.trim_clip!(doc, d.clip_id; out_delta=d.delta, ripple=d.ripple)
    catch e
      set_status!(v, sprint(showerror, e); duration=3.0)
    end
  elseif d.kind in (:fade_in, :fade_out) && d.moved && abs(d.cur - d.orig) > 1e-6
    try
      if d.kind == :fade_in
        Commands.set_prop!(doc, d.clip_id; fade_in=d.cur)
      else
        Commands.set_prop!(doc, d.clip_id; fade_out=d.cur)
      end
    catch e
      set_status!(v, sprint(showerror, e); duration=3.0)
    end
  elseif d.kind == :slip && d.moved && abs(d.delta) > 1e-6
    try
      Commands.slip_clip!(doc, d.clip_id, d.delta)
    catch e
      set_status!(v, sprint(showerror, e); duration=3.0)
    end
  end

  redraw_in!(v, 0)
  nothing
end

onmouse(c::ViewerCanvas, e::MouseMove) = begin
  v = c.of
  (v === nothing || v.drag === nothing) && return nothing
  if !(Keys.mouse_left in e.window.keys)
    _finish_drag!(v)
    return handled
  end
  mx, my = num(e.position[1]), num(e.position[2])
  (_update_side_drag!(v, mx, e.window) || _update_viewer_drag!(v, mx, my)) ? handled : nothing
end

onkey(c::ViewerCanvas, ::KeyRelease{Keys.mouse_left}) = begin
  v = c.of
  v === nothing && return nothing
  _finish_drag!(v)
  handled
end

# --- TimelineCanvas Skia draw & interaction ------------------------------------------

const RULER_STEPS = (0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0, 300.0, 600.0, 900.0, 1800.0)

function _ruler_step(px_per_sec::Float64)::Float64
  for s in RULER_STEPS
    s * px_per_sec >= 56.0 && return s
  end
  3600.0
end

function _clip_display_label(c::Cuts.Clip)::String
  if c.kind == :text && !isempty(strip(c.text))
    # The timeline cuts it to fit its clip
    return replace(strip(c.text), r"\s+" => " ")
  elseif !isempty(strip(c.src))
    # A clip that its maker named shows its name: one named after its file shows the file
    file = basename(c.src)
    plain(x) = lowercase(replace(x, r"[^A-Za-z0-9]+" => ""))
    named = !isempty(strip(c.id)) && !startswith(plain(c.id), plain(first(splitext(file))))
    return named ? "$(c.id) · $(file)" : file
  elseif !isempty(strip(c.id))
    return c.id
  end
  String(c.kind)
end

"`text` cut short with an ellipsis so it is no wider than `room` pixels in `font`, or an empty string when not even one letter fits."
function _fit_text(font::Ptr{Skia.sk_font_t}, text::AbstractString, room::Real)::String
  s = String(text)
  Compose._measure_text(font, s) <= room && return s
  chars = collect(s)
  lo, hi = 0, length(chars)
  while lo < hi
    mid = (lo + hi + 1) >>> 1
    Compose._measure_text(font, String(@view chars[1:mid]) * "…") <= room ? (lo = mid) : (hi = mid - 1)
  end
  lo == 0 ? "" : rstrip(String(@view chars[1:lo])) * "…"
end

"How far the baseline of `font`'s capitals lies below the middle of a line of it, so the words sit in the middle."
function _half_cap(font::Ptr{Skia.sk_font_t})::Float64
  m = Ref{Skia.sk_font_metrics_t}()
  Skia.sk_font_get_metrics(font, m)
  cap = Float64(m[].capHeight)
  (isfinite(cap) && cap > 0.0 ? cap : 7.0) / 2
end

"""
Where a clip's name goes in the rectangle `(x0, y0, w, h)`, as `(text, x, baseline, width)`:
in the middle of it, across and up and down. A name too wide for it starts 6px from
its left and ends in an ellipsis.
"""
function _label_spot(font::Ptr{Skia.sk_font_t}, label::AbstractString,
                     x0::Float64, y0::Float64, w::Float64, h::Float64)
  text = _fit_text(font, label, w - 12.0)
  tw = Compose._measure_text(font, text)
  (text, x0 + (w - tw) / 2, y0 + h / 2 + _half_cap(font), tw)
end

"The height in pixels of a marker's label on the ruler."
const MARKER_CHIP_H = 12.0

"""
Where each marker's label goes on the ruler, left to right: `(marker, x0, x1, text)`.
`x0` is the marker's time. A label reaches no further than the next marker, and its
text is cut short to fit, so labels never cover each other. A marker with no room
for words gets a label of a few pixels, as a flag.
"""
function marker_chips(v::VideoView, cut::Cuts.Cut, track_x0::Float64, right::Float64,
                      font::Ptr{Skia.sk_font_t}=skia_font("Helvetica Neue", px(9.5), "Medium").raw)
  ms = sort(cut.markers; by=m -> m.at)
  chips = NamedTuple{(:marker, :x0, :x1, :text),Tuple{Cuts.Marker,Float64,Float64,String}}[]
  for (i, m) in enumerate(ms)
    x0 = time_to_x(v, m.at, track_x0)
    limit = i < length(ms) ? time_to_x(v, ms[i+1].at, track_x0) - 2.0 : right + 400.0
    (limit < track_x0 || x0 > right) && continue
    label = strip(m.label)
    want = isempty(label) ? 5.0 : Compose._measure_text(font, label) + 9.0
    x1 = min(x0 + want, limit)
    # Words that don't fit end in an ellipsis; a label too short for one letter shows none
    text = x1 < x0 + want ? _fit_text(font, label, x1 - x0 - 9.0) : String(label)
    push!(chips, (marker=m, x0=x0, x1=max(x1, x0 + 3.0), text=text))
  end
  chips
end

"A waveform peak below this is silence."
const SILENT_PEAK = 0.015

"True when the source of `clip` has a sound above silence, as far as its waveform is known."
function _audible(v::VideoView, clip::Cuts.Clip)::Bool
  isempty(clip.src) && return false
  peaks = get(v.waveforms, abspath(Media.resolve_path(clip.src, base_dir(v))), nothing)
  if peaks === nothing
    _request_waveform!(v, abspath(Media.resolve_path(clip.src, base_dir(v))))
    return false
  end
  any(>=(SILENT_PEAK * 2), peaks)
end

"True when the timeline shows the name of `clip`: always, but a video's only while the mouse is over it, so its frames are clear, or while it is dragged in from the Media panel."
function _shows_name(v::VideoView, clip::Cuts.Clip)::Bool
  (clip.kind != :video || clip.id == _placing_id(v)) && return true
  h = v.hover_hit
  h isa Tuple && length(h) == 2 && h[1] in (:clip, :trim_in, :trim_out, :fade_in, :fade_out) && h[2] == clip.id
end

"Draw waveform peak bars inside clip rectangle `(x0, y0, w, h)` using cached peaks, culled to `[left, right]`."
function _draw_clip_waveform!(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                              v::VideoView, clip::Cuts.Clip,
                              x0::Float64, y0::Float64, w::Float64, h::Float64,
                              left::Float64=x0, right::Float64=x0 + w)
  (w < 4.0 || h < 8.0 || isempty(clip.src)) && return nothing
  (x0 + w < left || x0 > right) && return nothing
  abs_path = abspath(Media.resolve_path(clip.src, base_dir(v)))
  peaks = get(v.waveforms, abs_path, nothing)
  if peaks === nothing
    _request_waveform!(v, abs_path)
    return nothing
  end
  nbins = length(peaks)
  nbins == 0 && return nothing

  # Map clip source slice [in_pt, out_pt] onto peak bins if source duration is known
  info = get(v.media_cache, abs_path, nothing)
  src_total = (info !== nothing && info.dur > 0.0) ? info.dur : max(clip.out_pt, clip.in_pt + clip.dur * clip.speed, 1e-3)
  u0 = clamp(clip.in_pt / max(src_total, 1e-3), 0.0, 1.0)
  out_t = clip.out_pt > clip.in_pt ? clip.out_pt : clip.in_pt + clip.dur * clip.speed
  u1 = clamp(out_t / max(src_total, 1e-3), u0, 1.0)
  u1 <= u0 && (u0 = 0.0; u1 = 1.0)

  step_px = 3.0
  n_bars = max(1, floor(Int, w / step_px))
  i0 = max(0, floor(Int, (left - x0) / step_px))
  i1 = min(n_bars - 1, ceil(Int, (right - x0) / step_px))
  i0 <= i1 || return nothing
  # The waves sit in the middle of the clip, as its name does
  mid_y = y0 + h * 0.5
  max_amp = h * 0.4
  wf_col = clip.on ? 0x55ffffff : 0x28ffffff

  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
  Skia.sk_paint_set_color(paint, wf_col)

  r = Ref(Skia.sk_rect_t(0f0, 0f0, 0f0, 0f0))
  for i in i0:i1
    frac = n_bars == 1 ? 0.5 : i / (n_bars - 1)
    u = u0 + frac * (u1 - u0)
    b = clamp(round(Int, u * (nbins - 1)) + 1, 1, nbins)
    amp = Float64(peaks[b])
    # Silence draws nothing, not a dotted line
    amp < SILENT_PEAK && continue
    bar_h = max(1.0, amp * max_amp * 2.0)
    bx = x0 + i * step_px
    by = mid_y - bar_h * 0.5
    r[] = Skia.sk_rect_t(Float32(bx), Float32(by), Float32(bx + 1.8), Float32(by + bar_h))
    Skia.sk_canvas_draw_rect(canvas, r, paint)
  end
  nothing
end

# --- filmstrips and caption lines in clips ------------------------------------------

"Filmstrips of video files by path (see `Media.filmstrip`): `:making` while one is made, `nothing` when it can't be."
const FILMSTRIPS = Dict{String,Any}()
"Pictures of video and image files by path, for the Media panel (see `Media.thumbnail`), kept as `FILMSTRIPS` are"
const THUMBNAILS = Dict{String,Any}()
const FILMSTRIP_LOCK = ReentrantLock()
const MEDIA_SEM = Base.Semaphore(4)

"""
What `make()` gives for the file at `abs_path`, kept in `table`, or `nothing` while it is
made. The first call starts `make` on another thread, and the view draws again until it
is there. When `make` throws, the file gets `nothing` for good.
"""
function _made!(make, v::VideoView, table::Dict{String,Any}, abs_path::String)
  got = lock(() -> get(table, abs_path, missing), FILMSTRIP_LOCK)
  if got === missing
    isfile(abs_path) || return nothing
    lock(FILMSTRIP_LOCK) do
      length(table) > 512 && filter!(p -> p.second === :making, table)
      table[abs_path] = :making
    end
    Threads.@spawn begin
      made = Base.acquire(MEDIA_SEM) do
        try make() catch; nothing end
      end
      lock(() -> (table[abs_path] = made), FILMSTRIP_LOCK)
    end
    redraw_in!(v, 0.1)
    return nothing
  elseif got === :making
    redraw_in!(v, 0.1)
    return nothing
  end
  got
end

_cache_dir(v::VideoView) = isempty(v.transcripts.cache_dir) ? nothing : v.transcripts.cache_dir

"The filmstrip of the video file at `abs_path`, or `nothing` while it is made (see `_made!`)"
_filmstrip(v::VideoView, abs_path::String) =
  _made!(() -> Media.filmstrip(abs_path; cache_dir=_cache_dir(v)), v, FILMSTRIPS, abs_path)

# The size of a file's picture in the Media panel
const THUMB_W = 64
const THUMB_H = 36

"A PNG of the video or image file at `abs_path` for the Media panel, or `nothing` while it is made (see `_made!`)"
_thumbnail(v::VideoView, abs_path::String) =
  _made!(() -> Media.thumbnail(abs_path; w=2THUMB_W, h=2THUMB_H, cache_dir=_cache_dir(v)), v, THUMBNAILS, abs_path)

"""
Draw the frames of the video clip `clip` side by side in its rectangle `(x0, y0, w, h)`,
each the frame of its source that plays at that point of the timeline. Only frames
between `left` and `right` are drawn. Returns `true` when it drew them.
"""
function _draw_clip_filmstrip!(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                               v::VideoView, clip::Cuts.Clip,
                               x0::Float64, y0::Float64, w::Float64, h::Float64,
                               left::Float64, right::Float64)::Bool
  (h < 14.0 || w < 4.0 || isempty(clip.src)) && return false
  made = _filmstrip(v, abspath(Media.resolve_path(clip.src, base_dir(v))))
  made === nothing && return false
  png, every, count, cols = made
  img = Compose.load_image!(v.image_cache, png)
  img == C_NULL && return false
  fw = Float64(Skia.sk_image_get_width(img)) / cols
  fh = Float64(Skia.sk_image_get_height(img)) / cld(count, cols)
  (fw <= 0.0 || fh <= 0.0) && return false
  tw = h * fw / fh
  speed = (isfinite(clip.speed) && clip.speed > 0.0) ? clip.speed : 1.0

  Skia.sk_canvas_save(canvas)
  try
    # The frames take the clip's round corners
    shape = Skia.sk_path_new()
    try
      Skia.sk_path_add_rounded_rect(shape, Ref(Skia.sk_rect_t(Float32(x0), Float32(y0), Float32(x0 + w), Float32(y0 + h))),
                                    5f0, 5f0, Skia.SK_PATH_DIRECTION_CW)
      Skia.sk_canvas_clip_path_with_operation(canvas, shape, Skia.SK_CLIP_OP_INTERSECT, true)
    finally
      Skia.sk_path_delete(shape)
    end
    Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
    Skia.sk_paint_set_color(paint, 0xffffffff)
    x = x0 + max(0, floor(Int, (max(x0, left) - x0) / tw)) * tw
    stop = min(x0 + w, right)
    while x < stop
      t_src = clip.in_pt + ((x + tw * 0.5 - x0) / max(v.px_per_sec, 1e-6)) * speed
      k = clamp(round(Int, t_src / every), 0, count - 1)
      sx, sy = (k % cols) * fw, (k ÷ cols) * fh
      src = Ref(Skia.sk_rect_t(Float32(sx), Float32(sy), Float32(sx + fw), Float32(sy + fh)))
      dst = Ref(Skia.sk_rect_t(Float32(x), Float32(y0), Float32(x + tw), Float32(y0 + h)))
      Skia.sk_canvas_draw_image_rect(canvas, img, src, dst, Ref(Compose.SAMPLING), paint, Skia.SRC_RECT_CONSTRAINT_STRICT)
      x += tw
    end
    # A clip that is turned off shows its frames dimmed, as its colour is
    clip.on || _sk_fill_rect(canvas, paint, x0, y0, w, h, 0x99000000)
    # A band of the clip's colour along the foot shows what kind of clip it is
    base = _clip_fill_u32(clip.kind)
    _sk_fill_rect(canvas, paint, x0, y0 + h - 3.0, w, 3.0, clip.on ? base : _with_alpha(base, 0.38))
  finally
    Skia.sk_canvas_restore(canvas)
  end
  true
end

"""
Draw the lines of captions clip `clip` in its rectangle `(x0, y0, w, h)`: a band for
each line, as long as the line shows, with its words in the middle of it. The clip's
own name goes in the middle of the space before its first line, if it fits there.
Returns `true` when it drew them, so the clip's name isn't drawn again over them.
"""
function _draw_caption_lines!(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                              v::VideoView, clip::Cuts.Clip,
                              x0::Float64, y0::Float64, w::Float64, h::Float64,
                              left::Float64, right::Float64)::Bool
  (h < 20.0 || isempty(clip.cues)) && return false
  font = skia_font("Helvetica Neue", px(10), "").raw
  ink = clip.on ? 0xf2ffffff : 0x88ffffff
  top, bh = y0 + 3.0, h - 6.0
  for cue in clip.cues
    cx0 = x0 + cue.start * v.px_per_sec
    cx1 = x0 + cue.stop * v.px_per_sec
    (cx1 < left || cx0 > right || cx1 - cx0 < 2.0) && continue
    _sk_round_rect(canvas, paint, cx0 + 0.5, top, cx1 - cx0 - 1.0, bh, 3.0, 0x2effffff)
    cx1 - cx0 < 16.0 && continue
    words, wx, base, _ = _label_spot(font, replace(strip(cue.text), r"\s+" => " "), cx0, top, cx1 - cx0, bh)
    _sk_text(canvas, paint, font, words, wx, base, ink)
  end
  first_x = x0 + minimum(cue.start for cue in clip.cues) * v.px_per_sec
  name_font = skia_font("Helvetica Neue", px(11), "Medium").raw
  name = _clip_display_label(clip)
  if Compose._measure_text(name_font, name) + 12.0 <= first_x - x0
    text, nx, base, _ = _label_spot(name_font, name, x0, y0, first_x - x0, h)
    _sk_text(canvas, paint, name_font, text, nx, base, ink)
  end
  true
end

# --- the shape of a clip, and its fades -----------------------------------------------

"How far in from a clip's end a fade handle stays when the fade is short, so it is clear of the trim edge."
const FADE_HANDLE_MIN = 9.0
"How far below the top of a clip the middle of a fade handle is."
const FADE_HANDLE_Y = 4.0

"The lengths in pixels of `clip`'s fade in and fade out in a clip `cw` pixels wide. Two fades never take more than the clip."
function _fade_px(clip::Cuts.Clip, cw::Float64, px_per_sec::Float64)::Tuple{Float64,Float64}
  fin = max(0.0, clip.fade_in) * px_per_sec
  fout = max(0.0, clip.fade_out) * px_per_sec
  fin + fout > cw && ((fin, fout) = (fin, fout) .* (cw / (fin + fout)))
  (fin, fout)
end

"""
The outline of a clip in the rectangle `(x0, y0, w, h)`: its corners rounded by `rad`,
except a top corner with a fade, which is cut on a slope `fin` (fade in) or `fout`
(fade out) pixels long. The caller deletes the path.
"""
function _clip_shape(x0::Float64, y0::Float64, w::Float64, h::Float64, rad::Float64,
                     fin::Float64, fout::Float64)::Ptr{Skia.sk_path_t}
  x1, y1 = x0 + w, y0 + h
  r = Float32(max(0.0, min(rad, w / 2, h / 2)))
  f(x) = Float32(x)
  p = Skia.sk_path_new()
  Skia.sk_path_move_to(p, f(x0 + r), f(y1))
  Skia.sk_path_quad_to(p, f(x0), f(y1), f(x0), f(y1 - r))
  if fin >= 2.0
    Skia.sk_path_line_to(p, f(x0 + fin), f(y0))
  else
    Skia.sk_path_line_to(p, f(x0), f(y0 + r))
    Skia.sk_path_quad_to(p, f(x0), f(y0), f(x0 + r), f(y0))
  end
  if fout >= 2.0
    Skia.sk_path_line_to(p, f(x1 - fout), f(y0))
    Skia.sk_path_line_to(p, f(x1), f(y1 - r))
  else
    Skia.sk_path_line_to(p, f(x1 - r), f(y0))
    Skia.sk_path_quad_to(p, f(x1), f(y0), f(x1), f(y0 + r))
    Skia.sk_path_line_to(p, f(x1), f(y1 - r))
  end
  Skia.sk_path_quad_to(p, f(x1), f(y1), f(x1 - r), f(y1))
  Skia.sk_path_close(p)
  p
end

"Where the fade in and fade out handles of a clip `cw` pixels wide from `cx0` are, across: at the top of each slope."
function _fade_handle_xs(cx0::Float64, cw::Float64, fin::Float64, fout::Float64)::Tuple{Float64,Float64}
  hi = max(FADE_HANDLE_MIN, cw - FADE_HANDLE_MIN)
  (cx0 + clamp(fin, FADE_HANDLE_MIN, hi), cx0 + cw - clamp(fout, FADE_HANDLE_MIN, hi))
end

"True when a clip drawn `cw` × `ch` pixels has fade handles: it's unlocked, not squeezed into a stacked row, and wide enough for two."
_has_fade_handles(clip::Cuts.Clip, cw::Float64, ch::Float64, stacked::Bool)::Bool =
  !clip.lock && !stacked && ch >= 20.0 && cw >= 2 * FADE_HANDLE_MIN + 8.0

"""
What `(x, y)` is on among the fade handles of clip `c`, whose top is at `top`:
`(:fade_in, id)`, `(:fade_out, id)`, or `nothing`.
"""
function _hit_fade(v::VideoView, c::Cuts.Clip, x::Float64, y::Float64, top::Float64, track_x0::Float64)
  cx0 = time_to_x(v, c.at, track_x0)
  cw = time_to_x(v, Cuts.clip_end(c), track_x0) - cx0
  _has_fade_handles(c, cw, LANE_H - 6.0, false) || return nothing
  (top - 4.0 <= y <= top + FADE_HANDLE_Y + 6.0) || return nothing
  hin, hout = _fade_handle_xs(cx0, cw, _fade_px(c, cw, v.px_per_sec)...)
  abs(x - hin) <= 6.0 && return (:fade_in, c.id)
  abs(x - hout) <= 6.0 && return (:fade_out, c.id)
  nothing
end

"""
Draw the two fade handles of `clip`, in its rectangle `(cx0, cy0, cw, ch)`, at the tops of its
slopes. The one under the mouse or being dragged is bigger, and while a fade is dragged its
length shows beside it.
"""
function _draw_fade_handles!(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                             v::VideoView, clip::Cuts.Clip,
                             cx0::Float64, cy0::Float64, cw::Float64, ch::Float64,
                             fin::Float64, fout::Float64)
  hin, hout = _fade_handle_xs(cx0, cw, fin, fout)
  d = v.drag
  dragged = (d !== nothing && d.kind in (:fade_in, :fade_out) && d.clip_id == clip.id) ? d.kind : nothing
  h = v.hover_hit
  hot = (h isa Tuple && length(h) == 2 && h[1] in (:fade_in, :fade_out) && h[2] == clip.id) ? h[1] : nothing
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
  for (kind, hx) in ((:fade_in, hin), (:fade_out, hout))
    r = (kind == dragged || kind == hot) ? 4.5 : 3.5
    Skia.sk_paint_set_color(paint, 0x99000000)
    Skia.sk_canvas_draw_circle(canvas, Float32(hx), Float32(cy0 + FADE_HANDLE_Y), Float32(r + 1.0), paint)
    Skia.sk_paint_set_color(paint, 0xffffffff)
    Skia.sk_canvas_draw_circle(canvas, Float32(hx), Float32(cy0 + FADE_HANDLE_Y), Float32(r), paint)
  end
  if dragged !== nothing
    font = skia_font("Helvetica Neue", px(10.5), "Medium").raw
    secs = dragged == :fade_in ? clip.fade_in : clip.fade_out
    text = (dragged == :fade_in ? "Fade in " : "Fade out ") * @sprintf("%.2fs", secs)
    tw = Compose._measure_text(font, text)
    tx = dragged == :fade_in ? hin + 10.0 : hout - 10.0 - tw
    _sk_round_rect(canvas, paint, tx - 5.0, cy0 + ch / 2 - 8.0, tw + 10.0, 16.0, 4.0, 0xe6101418)
    _sk_text(canvas, paint, font, text, tx, cy0 + ch / 2 + _half_cap(font), 0xffffffff)
  end
  nothing
end

"Draw the full multi-track timeline onto `canvas` inside `r = (x, y, w, h)`."
function draw_timeline!(canvas::Ptr{Skia.sk_canvas_t}, v::VideoView, r::NTuple{4,Float64})
  rx, ry, rw, rh = r
  (canvas == C_NULL || rw <= 0.0 || rh <= 0.0) && return nothing
  v.timeline_area = r
  # A project opens with the whole video in view, and keeps it in view until a person zooms or scrolls
  _keep_fit!(v, rw - LANE_HEADER_W)

  doc = load!(v)
  cut = _with_placing(v, _preview_cut(v, doc.cut))
  tracks = ordered_tracks(cut)
  track_x0 = rx + LANE_HEADER_W
  track_w = max(1.0, rw - LANE_HEADER_W)

  is_dark = dark(theme(v))
  bg_col = is_dark ? 0xff1b1d22 : 0xfff3f4f6
  gutter_col = is_dark ? 0xff22252c : 0xffe8eaee
  ruler_col = is_dark ? 0xff24272f : 0xffe5e7eb
  lane_even = is_dark ? 0xff1e2026 : 0xfff8f9fb
  lane_odd = is_dark ? 0xff191b20 : 0xfff1f3f6
  line_col = is_dark ? 0xff323640 : 0xffd1d5db
  text_dim = is_dark ? 0xff9ca3af : 0xff4b5563
  text_main = is_dark ? 0xffe5e7eb : 0xff1f2937

  font_sm = skia_font("Helvetica Neue", px(10.5), "").raw
  font_lbl = skia_font("Helvetica Neue", px(11), "Medium").raw

  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  try
    Skia.sk_canvas_save(canvas)
    try
      outer_clip = Ref(Skia.sk_rect_t(Float32(rx), Float32(ry), Float32(rx + rw), Float32(ry + rh)))
      Skia.sk_canvas_clip_rect_with_operation(canvas, outer_clip, Skia.SK_CLIP_OP_INTERSECT, true)

      # Base background
      _sk_fill_rect(canvas, paint, rx, ry, rw, rh, bg_col)

      # Ruler background
      _sk_fill_rect(canvas, paint, rx, ry, rw, RULER_H, ruler_col)
      _sk_fill_rect(canvas, paint, rx, ry, LANE_HEADER_W, rh, gutter_col)

      # Work-range highlight bar along the foot of the ruler
      if cut.work !== nothing
        wx0 = clamp(time_to_x(v, cut.work[1], track_x0), track_x0, rx + rw)
        wx1 = clamp(time_to_x(v, cut.work[2], track_x0), track_x0, rx + rw)
        if wx1 > wx0
          _sk_fill_rect(canvas, paint, wx0, ry + RULER_H - 3.0, wx1 - wx0, 3.0, 0x663b82f6)
          _sk_fill_rect(canvas, paint, wx0, ry + RULER_H - 6.0, 2.0, 6.0, SELECT_BLUE_U32)
          _sk_fill_rect(canvas, paint, max(wx0, wx1 - 2.0), ry + RULER_H - 6.0, 2.0, 6.0, SELECT_BLUE_U32)
        end
      end

      # Ruler ticks and labels (clipped to track area)
      Skia.sk_canvas_save(canvas)
      try
        ruler_clip = Ref(Skia.sk_rect_t(Float32(track_x0), Float32(ry), Float32(rx + rw), Float32(ry + RULER_H)))
        Skia.sk_canvas_clip_rect_with_operation(canvas, ruler_clip, Skia.SK_CLIP_OP_INTERSECT, true)

        step = _ruler_step(v.px_per_sec)
        t_start = max(0.0, floor(v.scroll_x / step) * step)
        t_end = v.scroll_x + track_w / max(v.px_per_sec, 1e-6) + step
        minor_step = step / 4.0

        t_m = max(0.0, floor(v.scroll_x / minor_step) * minor_step)
        while t_m <= t_end
          mx = time_to_x(v, t_m, track_x0)
          if mx >= track_x0 - 1.0 && mx <= rx + rw + 1.0
            _sk_fill_rect(canvas, paint, mx, ry + RULER_H - 5.0, 1.0, 5.0, line_col)
          end
          t_m += minor_step
        end

        t_cur = t_start
        while t_cur <= t_end
          tx = time_to_x(v, t_cur, track_x0)
          if tx >= track_x0 - 40.0 && tx <= rx + rw + 40.0
            _sk_fill_rect(canvas, paint, tx, ry + RULER_H - 10.0, 1.0, 10.0, text_dim)
            _sk_text(canvas, paint, font_sm, Cuts.format_time(t_cur), tx + 3.0, ry + 10.0, text_dim)
          end
          t_cur += step
        end

        # Markers: a label in the marker's colour under the times, whose left edge is the marker's time
        font_mk = skia_font("Helvetica Neue", px(9.5), "Medium").raw
        for chip in marker_chips(v, cut, track_x0, rx + rw, font_mk)
          m = chip.marker
          mc = isempty(m.color) ? DEFAULT_MARKER_U32 : Compose._rgba_to_skcolor(Compose.parse_hex_rgba(m.color, (0xf5, 0x9e, 0x0b, 0xff)))
          top = ry + RULER_H - MARKER_CHIP_H - 1.0
          _sk_round_rect(canvas, paint, chip.x0, top, chip.x1 - chip.x0, MARKER_CHIP_H, 2.5, mc)
          # The square left edge stands on the marker's time
          _sk_fill_rect(canvas, paint, chip.x0, top, 2.5, MARKER_CHIP_H + 1.0, mc)
          if !isempty(chip.text)
            Skia.sk_canvas_save(canvas)
            try
              text_clip = Ref(Skia.sk_rect_t(Float32(chip.x0), Float32(top), Float32(chip.x1 - 3.0), Float32(top + MARKER_CHIP_H)))
              Skia.sk_canvas_clip_rect_with_operation(canvas, text_clip, Skia.SK_CLIP_OP_INTERSECT, true)
              _sk_text(canvas, paint, font_mk, chip.text, chip.x0 + 4.5, top + MARKER_CHIP_H / 2 + _half_cap(font_mk), 0xffffffff)
            finally
              Skia.sk_canvas_restore(canvas)
            end
          end
        end
      finally
        Skia.sk_canvas_restore(canvas)
      end

      # Track lanes & gutter labels
      prev_was_video = false
      for (row, trk) in enumerate(tracks)
        ly = ry + RULER_H + (row - 1) * LANE_H
        ly > ry + rh && break
        is_aud = Cuts.is_audio_track(trk)

        # Lane background
        _sk_fill_rect(canvas, paint, track_x0, ly, track_w, LANE_H, isodd(row) ? lane_even : lane_odd)
        # Gutter track label
        _sk_fill_rect(canvas, paint, rx, ly, LANE_HEADER_W, LANE_H, gutter_col)
        _sk_text(canvas, paint, font_lbl, trk, rx + 12.0, ly + LANE_H * 0.5 + 4.0, text_main)

        # Subtle horizontal divider (stronger between video & audio sections)
        sep_col = (prev_was_video && is_aud) ? (is_dark ? 0xff4b5563 : 0xff9ca3af) : line_col
        _sk_fill_rect(canvas, paint, rx, ly, rw, (prev_was_video && is_aud) ? 1.5 : 1.0, sep_col)
        prev_was_video = !is_aud
      end

      # Ruler bottom border & gutter right border
      _sk_fill_rect(canvas, paint, rx, ry + RULER_H, rw, 1.0, line_col)
      _sk_fill_rect(canvas, paint, track_x0, ry, 1.0, rh, line_col)

      # Draw clips clipped to the track canvas region
      Skia.sk_canvas_save(canvas)
      try
        tracks_clip = Ref(Skia.sk_rect_t(Float32(track_x0 + 1.0), Float32(ry + RULER_H), Float32(rx + rw), Float32(ry + rh)))
        Skia.sk_canvas_clip_rect_with_operation(canvas, tracks_clip, Skia.SK_CLIP_OP_INTERSECT, true)

        track_row = Dict{String,Int}(trk => i for (i, trk) in enumerate(tracks))
        # The clip that a drag from the Media panel would add looks selected
        sel_set = Set([v.selected; _placing_id(v)])
        # While the mouse is over a file in the Media panel, the clips that show it are outlined
        shown_file = hovered_file(v)
        levels = stack_levels(cut)
        open = open_clip(v)
        # The open clip goes last, so that it covers the clips it shares a lane with
        drawn = [filter(c -> c.id != open, cut.clips); filter(c -> c.id == open, cut.clips)]

        for clip in drawn
          row = get(track_row, clip.track, 0)
          row == 0 && continue
          ly = ry + RULER_H + (row - 1) * LANE_H
          level, n = get(levels, clip.id, (1, 1))
          is_open = clip.id == open
          stacked = n > 1 && !is_open
          cy0, ch = clip_band(ly, level, n, is_open)
          rad = min(5.0, ch * 0.5)

          cx0 = time_to_x(v, clip.at, track_x0)
          cx1 = time_to_x(v, Cuts.clip_end(clip), track_x0)
          cw = max(2.0, cx1 - cx0)
          (cx1 < track_x0 || cx0 > rx + rw) && continue

          base_col = _clip_fill_u32(clip.kind)
          fill_col = clip.on ? base_col : _with_alpha(base_col, 0.38)
          is_sel = clip.id in sel_set
          is_hov = (v.hover_hit isa Tuple && length(v.hover_hit) == 2 && v.hover_hit[2] == clip.id)
          # Each fade cuts the clip's top corner on a slope as long as the fade
          fin, fout = _fade_px(clip, cw, v.px_per_sec)
          shape = _clip_shape(cx0, cy0, cw, ch, rad, fin, fout)
          try
            # A shadow shows that an open clip lies over the others in its lane
            if n > 1 && is_open
              shadow = _clip_shape(cx0, cy0 + 1.5, cw, ch, rad, fin, fout)
              _sk_fill_path(canvas, paint, shadow, 0x55000000)
              Skia.sk_path_delete(shadow)
            end
            _sk_fill_path(canvas, paint, shape, fill_col)

            # What the clip holds stays inside its shape: frames, waveform, captions, name and trim bars
            Skia.sk_canvas_save(canvas)
            try
              Skia.sk_canvas_clip_path_with_operation(canvas, shape, Skia.SK_CLIP_OP_INTERSECT, true)

              # A video shows its frames, and its sound along its foot if it has any
              framed = clip.kind == :video && _draw_clip_filmstrip!(canvas, paint, v, clip, cx0, cy0, cw, ch, track_x0, rx + rw)
              waved = false
              if framed && !clip.muted && _audible(v, clip)
                _sk_fill_rect(canvas, paint, cx0, cy0 + ch * 0.5, cw, ch * 0.5, 0x66000000)
                _draw_clip_waveform!(canvas, paint, v, clip, cx0, cy0 + ch * 0.5, cw, ch * 0.5, track_x0, rx + rw)
              elseif (clip.kind == :audio || (clip.kind == :video && !clip.muted)) && !isempty(clip.src)
                _draw_clip_waveform!(canvas, paint, v, clip, cx0, cy0, cw, ch, track_x0, rx + rw)
                waved = true
              end
              lined = clip.kind == :captions && _draw_caption_lines!(canvas, paint, v, clip, cx0, cy0, cw, ch, track_x0, rx + rw)

              # The clip's name sits in the middle of the part of it in view, across and up and down.
              # A stacked clip's row is low, so its name is smaller.
              if cw >= 18.0 && ch >= 11.0 && !lined && _shows_name(v, clip)
                lbl = _clip_display_label(clip)
                if clip.lock
                  lbl = "[locked] " * lbl
                end
                lbl_col = clip.on ? 0xf2ffffff : 0x88ffffff
                font = stacked ? font_sm : font_lbl
                vx0, vx1 = max(cx0, track_x0), min(cx0 + cw, rx + rw)
                text, tx, base, tw = _label_spot(font, lbl, vx0, cy0, vx1 - vx0, ch)
                # Over frames or a waveform, the name has a ground of its own, so it reads
                ground = framed ? 0xb0101418 : waved ? fill_col : nothing
                if ground !== nothing && !isempty(text)
                  _sk_round_rect(canvas, paint, tx - 4.0, cy0 + ch / 2 - 7.5, tw + 8.0, 15.0, 4.0, ground)
                end
                _sk_text(canvas, paint, font, text, tx, base, lbl_col)
              end

              # Trim bars at the two ends, while the mouse is over the clip or it's selected
              if (is_sel || is_hov) && !clip.lock && cw >= 16.0
                inset = min(6.0, ch * 0.2)
                bar_h = max(3.0, ch - 2.0 * inset)
                bar_col = (v.hover_hit isa Tuple && v.hover_hit[1] == :trim_in && v.hover_hit[2] == clip.id) ? 0xe6ffffff : 0x88ffffff
                _sk_round_rect(canvas, paint, cx0 + 2.5, cy0 + inset, 2.5, bar_h, 1.25, bar_col)
                bar_col_r = (v.hover_hit isa Tuple && v.hover_hit[1] == :trim_out && v.hover_hit[2] == clip.id) ? 0xe6ffffff : 0x88ffffff
                _sk_round_rect(canvas, paint, cx0 + cw - 5.0, cy0 + inset, 2.5, bar_h, 1.25, bar_col_r)
              end
            finally
              Skia.sk_canvas_restore(canvas)
            end

            # The outline: bright when selected, faint otherwise
            if shown_file !== nothing && !isempty(clip.src) && _source_path(v, clip.src) == shown_file
              _sk_stroke_path(canvas, paint, shape, SELECT_BLUE_U32, 2.5)
            elseif is_sel
              _sk_stroke_path(canvas, paint, shape, 0xffffffff, 2.0)
            else
              _sk_stroke_path(canvas, paint, shape, 0x33000000, 1.0)
            end

            # Fade handles on the top corners, while the mouse is over the clip or it's selected
            if (is_sel || is_hov || open_clip(v) == clip.id) && _has_fade_handles(clip, cw, ch, stacked)
              _draw_fade_handles!(canvas, paint, v, clip, cx0, cy0, cw, ch, fin, fout)
            end
          finally
            Skia.sk_path_delete(shape)
          end
        end
      finally
        Skia.sk_canvas_restore(canvas)
      end

      # Full-height playhead line + top scrubber triangle
      px_head = time_to_x(v, v.clock.playhead, track_x0)
      if px_head >= track_x0 - 6.0 && px_head <= rx + rw + 6.0
        Skia.sk_canvas_save(canvas)
        try
          ph_clip = Ref(Skia.sk_rect_t(Float32(track_x0), Float32(ry), Float32(rx + rw), Float32(ry + rh)))
          Skia.sk_canvas_clip_rect_with_operation(canvas, ph_clip, Skia.SK_CLIP_OP_INTERSECT, true)

          _sk_fill_rect(canvas, paint, px_head - 0.75, ry + 8.0, 1.5, rh - 8.0, PLAYHEAD_U32)

          tri = Skia.sk_path_new()
          try
            Skia.sk_path_move_to(tri, Float32(px_head - 6.0), Float32(ry + 2.0))
            Skia.sk_path_line_to(tri, Float32(px_head + 6.0), Float32(ry + 2.0))
            Skia.sk_path_line_to(tri, Float32(px_head + 6.0), Float32(ry + 9.0))
            Skia.sk_path_line_to(tri, Float32(px_head), Float32(ry + 15.0))
            Skia.sk_path_line_to(tri, Float32(px_head - 6.0), Float32(ry + 9.0))
            Skia.sk_path_close(tri)
            Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
            Skia.sk_paint_set_color(paint, PLAYHEAD_U32)
            Skia.sk_canvas_draw_path(canvas, tri, paint)
          finally
            Skia.sk_path_delete(tri)
          end
        finally
          Skia.sk_canvas_restore(canvas)
        end
      end
    finally
      Skia.sk_canvas_restore(canvas)
    end
  finally
    Skia.sk_paint_delete(paint)
  end
  nothing
end

draw(ctx, size, ui::ConcreteRect, tl::TimelineCanvas) = begin
  v = tl.of
  v === nothing && return nothing
  # The mouse has left the timeline, so no clip it was over stays open
  v.drag === nothing && v.hover_hit != :none && !ishovered(tl) && (v.hover_hit = :none)
  r = (num(ui.left), num(ui.top), max(num(ui.width), 1.0), max(num(ui.height), 1.0))
  draw_timeline!(ctx, v, r)
end

cursor(tl::TimelineCanvas) = begin
  v = tl.of
  v === nothing && return :arrow
  if v.drag !== nothing
    return v.drag.kind in (:trim_in, :trim_out, :fade_in, :fade_out) ? :resize_x : :hand
  end
  h = v.hover_hit
  if h == :ruler
    return :hand
  elseif h isa Tuple
    h[1] in (:trim_in, :trim_out, :fade_in, :fade_out) && return :resize_x
    h[1] == :clip && return :hand
  end
  :arrow
end

function _compatible_track_at(v::VideoView, my::Float64, orig_clip::Cuts.Clip)::String
  r = v.timeline_area
  tracks = ordered_tracks(load!(v).cut)
  row = floor(Int, (my - (r[2] + RULER_H)) / LANE_H) + 1
  if 1 <= row <= length(tracks)
    cand = tracks[row]
    want_audio = orig_clip.kind == :audio
    if Cuts.is_audio_track(cand) == want_audio
      return cand
    end
  end
  orig_clip.track
end

onkey(tl::TimelineCanvas, e::KeyPress{Keys.mouse_left}) = begin
  v = tl.of
  v === nothing && return nothing
  doc = load!(v)
  focus(v)

  r = v.timeline_area
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])
  hit = hit_timeline(v, mx, my, r)
  track_x0 = r[1] + LANE_HEADER_W
  shft = Keys.shft in e.window.keys
  opt = Keys.opt in e.window.keys

  if hit == :ruler
    t = x_to_time(v, mx, track_x0)
    # A click on a marker's label goes to the marker's own time
    if my >= r[2] + RULER_H - MARKER_CHIP_H - 1.0
      chips = marker_chips(v, doc.cut, track_x0, r[1] + r[3])
      i = findfirst(c -> c.x0 <= mx <= c.x1, chips)
      i === nothing || (t = chips[i].marker.at)
    end
    v.clock.scrubbing = true
    Playback.seek!(v.clock, t, doc.cut)
    v.drag = (kind=:playhead, moved=true)
  elseif hit isa Tuple && hit[1] == :clip
    cid = hit[2]
    if shft && !opt
      if cid in v.selected
        filter!(!=(cid), v.selected)
      else
        push!(v.selected, cid)
      end
    elseif !(cid in v.selected)
      v.selected = [cid]
    end
    c = Commands.find_clip(doc, cid)
    if !v.readonly && c !== nothing && !c.lock
      if opt && shft && (c.kind == :video || c.kind == :audio)
        v.drag = (
          kind=:slip, clip_id=cid, doc_version=doc.version, start_x=mx,
          orig_in=c.in_pt, orig_out=c.out_pt, delta=0.0, moved=false,
        )
      else
        v.drag = (
          kind=:move, clip_id=cid, doc_version=doc.version, start_x=mx, start_y=my,
          orig_at=c.at, orig_track=c.track, cur_at=c.at, cur_track=c.track, moved=false,
        )
      end
    end
  elseif hit isa Tuple && hit[1] in (:fade_in, :fade_out)
    cid = hit[2]
    cid in v.selected || (v.selected = [cid])
    c = Commands.find_clip(doc, cid)
    if !v.readonly && c !== nothing && !c.lock
      orig = hit[1] == :fade_in ? c.fade_in : c.fade_out
      # When the fades fill the clip, its two handles meet: the first move says which one it drags
      cx0 = time_to_x(v, c.at, track_x0)
      cw = time_to_x(v, Cuts.clip_end(c), track_x0) - cx0
      hin, hout = _fade_handle_xs(cx0, cw, _fade_px(c, cw, v.px_per_sec)...)
      v.drag = (kind=hit[1], clip_id=cid, doc_version=doc.version, start_x=mx, orig=orig, cur=orig,
                moved=false, both=abs(hout - hin) < 12.0)
    end
  elseif hit isa Tuple && (hit[1] == :trim_in || hit[1] == :trim_out)
    cid = hit[2]
    if !(cid in v.selected)
      v.selected = [cid]
    end
    c = Commands.find_clip(doc, cid)
    if !v.readonly && c !== nothing && !c.lock
      v.drag = (
        kind=hit[1], clip_id=cid, doc_version=doc.version, start_x=mx,
        orig_at=c.at, orig_dur=c.dur, orig_in=c.in_pt, orig_out=c.out_pt,
        delta=0.0, ripple=opt, moved=false,
      )
    end
  elseif hit isa Tuple && hit[1] == :track_bg
    shft || empty!(v.selected)
  end

  redraw_in!(v, 0)
  handled
end

function _update_timeline_drag!(v::VideoView, mx::Float64, my::Float64, w)::Bool
  d = v.drag
  d === nothing && return false
  doc = load!(v)
  if hasproperty(d, :doc_version) && (d.doc_version != doc.version || v.readonly)
    _cancel_drag!(v)
    return true
  end
  r = v.timeline_area
  track_x0 = r[1] + LANE_HEADER_W
  no_snap = (Sys.isapple() ? Keys.cmd : Keys.ctrl) in w.keys
  opt = Keys.opt in w.keys

  if d.kind == :playhead
    t = x_to_time(v, mx, track_x0)
    Playback.seek!(v.clock, t, doc.cut)
    redraw_in!(v, 0)
    return true
  elseif d.kind == :move
    dt = (mx - d.start_x) / max(v.px_per_sec, 1e-6)
    raw_at = max(0.0, d.orig_at + dt)
    new_at = no_snap ? raw_at : snap_time(v, raw_at; exclude_id=d.clip_id)
    orig_c = Commands.find_clip(doc, d.clip_id)
    new_trk = orig_c === nothing ? d.orig_track : _compatible_track_at(v, my, orig_c)
    moved = d.moved || abs(mx - d.start_x) > 2.0 || new_trk != d.orig_track
    v.drag = (
      kind=:move, clip_id=d.clip_id, doc_version=d.doc_version, start_x=d.start_x, start_y=d.start_y,
      orig_at=d.orig_at, orig_track=d.orig_track, cur_at=new_at, cur_track=new_trk, moved=moved,
    )
    redraw_in!(v, 0)
    return true
  elseif d.kind == :trim_in
    c = Commands.find_clip(doc, d.clip_id)
    c === nothing && return true
    dt = (mx - d.start_x) / max(v.px_per_sec, 1e-6)
    delta = if opt
      # In ripple trim-in, clip.at stays fixed; allow negative dt even at orig_at == 0.0
      dt
    else
      raw_start = max(0.0, d.orig_at + dt)
      snapped_start = no_snap ? raw_start : snap_time(v, raw_start; exclude_id=d.clip_id)
      snapped_start - d.orig_at
    end
    md = Commands.min_dur(doc.cut)
    if c.kind == :video || c.kind == :audio
      delta = max(delta, -d.orig_in / max(c.speed, 1e-6))
    end
    if !opt
      delta = max(delta, -d.orig_at)
    end
    delta = min(delta, d.orig_dur - md)
    v.drag = (
      kind=:trim_in, clip_id=d.clip_id, doc_version=d.doc_version, start_x=d.start_x,
      orig_at=d.orig_at, orig_dur=d.orig_dur, orig_in=d.orig_in, orig_out=d.orig_out,
      delta=delta, ripple=opt, moved=true,
    )
    redraw_in!(v, 0)
    return true
  elseif d.kind == :trim_out
    dt = (mx - d.start_x) / max(v.px_per_sec, 1e-6)
    orig_end = d.orig_at + d.orig_dur
    raw_end = max(d.orig_at, orig_end + dt)
    snapped_end = no_snap ? raw_end : snap_time(v, raw_end; exclude_id=d.clip_id)
    delta = snapped_end - orig_end
    md = Commands.min_dur(doc.cut)
    delta = max(delta, md - d.orig_dur)
    v.drag = (
      kind=:trim_out, clip_id=d.clip_id, doc_version=d.doc_version, start_x=d.start_x,
      orig_at=d.orig_at, orig_dur=d.orig_dur, orig_in=d.orig_in, orig_out=d.orig_out,
      delta=delta, ripple=opt, moved=true,
    )
    redraw_in!(v, 0)
    return true
  elseif d.kind in (:fade_in, :fade_out)
    c = Commands.find_clip(doc, d.clip_id)
    c === nothing && return true
    # Where both handles meet, a move right shortens the fade out, and a move left the fade in
    if d.both && !d.moved && abs(mx - d.start_x) > 1.0
      kind = mx > d.start_x ? :fade_out : :fade_in
      orig = kind == :fade_in ? c.fade_in : c.fade_out
      d = merge(d, (kind=kind, orig=orig, cur=orig))
    end
    # Right lengthens a fade in and shortens a fade out. The two fades together fit in the clip.
    dt = (mx - d.start_x) / max(v.px_per_sec, 1e-6)
    other = d.kind == :fade_in ? c.fade_out : c.fade_in
    raw = d.kind == :fade_in ? d.orig + dt : d.orig - dt
    cur = clamp(round(raw, digits=2), 0.0, max(0.0, c.dur - other))
    v.drag = merge(d, (cur=cur, moved=d.moved || abs(mx - d.start_x) > 1.0))
    redraw_in!(v, 0)
    return true
  elseif d.kind == :slip
    dt = (mx - d.start_x) / max(v.px_per_sec, 1e-6)
    moved = d.moved || abs(mx - d.start_x) > 2.0
    v.drag = (
      kind=:slip, clip_id=d.clip_id, doc_version=d.doc_version, start_x=d.start_x,
      orig_in=d.orig_in, orig_out=d.orig_out, delta=dt, moved=moved,
    )
    redraw_in!(v, 0)
    return true
  end
  false
end

onmouse(tl::TimelineCanvas, e::MouseMove) = begin
  v = tl.of
  v === nothing && return nothing
  mx, my = num(e.position[1]), num(e.position[2])
  if _update_side_drag!(v, mx, e.window)
    return handled
  end
  hit = hit_timeline(v, mx, my, v.timeline_area)
  if hit != v.hover_hit
    # A clip under the mouse fills its lane, so the timeline changes as the mouse moves
    v.hover_hit = hit
    redraw_in!(v, 0)
  end
  v.drag === nothing && return nothing
  if !(Keys.mouse_left in e.window.keys)
    _finish_drag!(v)
    return handled
  end
  _update_timeline_drag!(v, mx, my, e.window) ? handled : nothing
end

"""
What the menu of the clip `c` offers, as pairs of an item's words and what picking it
does. A video or a sound can be transcribed: macOS writes down what is said in its file,
and a toast says what came of it. Once there are words, the item opens the Transcript
panel, which lists them. An item that does nothing is grey. Other clips have no menu.
"""
function _clip_menu(v::VideoView, c::Cuts.Clip)::Vector{Pair{String,Any}}
  (c.kind in (:video, :audio) && !isempty(strip(c.src))) || return Pair{String,Any}[]
  p = _source_path(v, c.src)
  # The file's facts are known once it has been probed. A file that hasn't been is probed now, so a file with no sound says so.
  info = probe_cached!(v, p)
  show_words!() = (v.side_tab = :transcript; _sync_text_inputs!(v))
  if info !== nothing && !info.has_audio
    Pair{String,Any}["No Sound to Transcribe" => nothing]
  elseif haskey(v.transcripts.active, p)
    Pair{String,Any}["Transcribing…" => nothing]
  elseif haskey(v.transcripts.cache, p) || haskey(v.transcripts.cache, c.src)
    Pair{String,Any}["Show Transcript" => show_words!]
  else
    Pair{String,Any}["Transcribe" => () -> transcribe_media!(v, c.src)]
  end
end

"""
A right-click on a clip selects it and shows its menu (see `_clip_menu`). It's a menu of
macOS's own, like the other menus of Ladder. A window that isn't on a screen, like the one
a test makes, gets a menu that UI.jl draws.
"""
onkey(tl::TimelineCanvas, e::KeyPress{Keys.mouse_right}) = begin
  v = tl.of
  v === nothing && return nothing
  doc = load!(v)
  mx, my = num(e.window.mouse[1]), num(e.window.mouse[2])
  hit = hit_timeline(v, mx, my, v.timeline_area)
  (hit isa Tuple && hit[1] in (:clip, :trim_in, :trim_out, :fade_in, :fade_out)) || return handled
  hit[2] in v.selected || (v.selected = [hit[2]])
  c = Commands.find_clip(doc, hit[2])
  items = c === nothing ? Pair{String,Any}[] : _clip_menu(v, c)
  isempty(items) && return handled
  act(i...) = begin
    f = get(items, first(i), "" => nothing)[2]
    f === nothing || f()
    redraw_in!(v, 0)
    nothing
  end
  off = findall(x -> x[2] === nothing, items)
  system_menu(e.window, first.(items), act; off) ||
    show_menu!(e.window, first.(items), px(mx), px(my), 190px, theme=theme(v), item_height=28px, lift=3.0, onselect=act)
  redraw_in!(v, 0)
  handled
end

onkey(tl::TimelineCanvas, ::KeyRelease{Keys.mouse_left}) = begin
  v = tl.of
  v === nothing && return nothing
  _finish_drag!(v)
  handled
end

onscroll(tl::TimelineCanvas, e::MouseScroll) = begin
  v = tl.of
  v === nothing && return nothing
  dx, dy = num(e.delta[1]), num(e.delta[2])
  if (Sys.isapple() ? Keys.cmd : Keys.ctrl) in e.window.keys
    track_x0 = v.timeline_area[1] + LANE_HEADER_W
    mx = max(num(e.window.mouse[1]), track_x0)
    anchor_t = x_to_time(v, mx, track_x0)
    factor = exp(dy * (e.wheel ? 0.15 : 0.02))
    v.fitting = false
    v.px_per_sec = clamp(v.px_per_sec * factor, MIN_PX_PER_SEC, MAX_PX_PER_SEC)
    v.scroll_x = max(0.0, anchor_t - (mx - track_x0) / v.px_per_sec)
  else
    delta_px = abs(dx) > 0.01 ? -dx * 24.0 : -dy * 24.0
    v.fitting = false
    v.scroll_x = max(0.0, v.scroll_x + delta_px / max(v.px_per_sec, 1e-6))
  end
  redraw_in!(v, 0)
  handled
end

# Catch drag continuations & releases even when mouse leaves canvas bounds
onmouse(v::VideoView, e::MouseMove) = begin
  v.drag === nothing && return nothing
  if !(Keys.mouse_left in e.window.keys)
    _finish_drag!(v)
    return handled
  end
  mx, my = num(e.position[1]), num(e.position[2])
  if _update_side_drag!(v, mx, e.window) || _update_timeline_resize!(v, my) || _update_media_drag!(v, mx, my, e.window) ||
     _update_viewer_drag!(v, mx, my) || _update_timeline_drag!(v, mx, my, e.window)
    return handled
  end
  nothing
end

onkey(v::VideoView, ::KeyRelease{Keys.mouse_left}) = begin
  v.drag === nothing && return nothing
  _finish_drag!(v)
  handled
end

# --- keyboard shortcuts --------------------------------------------------------------

onkey(v::VideoView, ev::KeyPress{K}) where K = video_key!(v, ev.window, K)

video_key!(v::VideoView, w, K::Keys) = begin
  # Ignore pure modifier presses & mouse buttons
  K in (Keys.cmd, Keys.shft, Keys.opt, Keys.ctrl, Keys.capslock, Keys.fn,
        Keys.mouse_left, Keys.mouse_right, Keys.mouse_middle,
        Keys.mouse_back, Keys.mouse_forward) && return nothing

  doc = load!(v)
  cmd = (Sys.isapple() ? Keys.cmd : Keys.ctrl) in w.keys
  shft = Keys.shft in w.keys
  opt = Keys.opt in w.keys
  ctrl = (Sys.isapple() ? Keys.ctrl : Keys.cmd) in w.keys
  no_mod = !cmd && !shft && !opt && !ctrl
  only_cmd = cmd && !shft && !opt && !ctrl
  cmd_shft = cmd && shft && !opt && !ctrl
  only_shft = !cmd && shft && !opt && !ctrl
  in_text = editing_text(v, w)

  # Command shortcuts (never swallow unhandled ⌘ keys like ⌘E, ⌘W, ⌘Q, ⌘P)
  if cmd
    if only_cmd && K == Keys.s && !v.readonly
      save!(v)
      redraw_in!(v, 0)
      return handled
    elseif only_cmd && K == Keys.z && !v.readonly && !in_text
      undo!(v)
      return handled
    elseif (cmd_shft && K == Keys.z || !Sys.isapple() && only_cmd && K == Keys.y) && !v.readonly && !in_text
      redo!(v)
      return handled
    elseif only_cmd && K == Keys.b && !v.readonly && !in_text
      split_at_playhead!(v)
      return handled
    elseif (only_cmd || cmd_shft) && K == Keys.equal && !v.readonly
      zoom_timeline!(v, 1.25)
      return handled
    elseif only_cmd && K == Keys.minus && !v.readonly
      zoom_timeline!(v, 1.0 / 1.25)
      return handled
    end
    return nothing
  end

  # Commit or cancel focused inspector / export TextInputs on Enter / Esc
  if in_text && no_mod && !v.readonly
    f = w.focus
    if K == Keys.enter
      if f === get(v.parts, :insp_text, nothing)
        apply_inspector_text!(v) || (v.text_edit_ver = -1)
        v.text_edit_was_focused = false
        focus(v)
        _sync_text_inputs!(v)
        redraw_in!(v, 0)
        return handled
      elseif f === get(v.parts, :insp_bg, nothing)
        apply_project_bg!(v) || (v.bg_edit_ver = -1)
        v.bg_edit_was_focused = false
        focus(v)
        _sync_text_inputs!(v)
        redraw_in!(v, 0)
        return handled
      elseif f === get(v.parts, :export_out_input, nothing)
        v.export_out = f.text
        v.export_out_synced = f.text
        focus(v)
        redraw_in!(v, 0)
        return handled
      elseif (field = _time_field(v, f)) !== nothing
        # A time typed into the Inspector, such as 0:04.5 or 12.25
        t = Cuts.parse_time(strip(f.text))
        t === nothing ? set_status!(v, "\"$(strip(f.text))\" isn't a time") : _set_clip_time!(v, field, t)
        focus(v)
        redraw_in!(v, 0)
        return handled
      end
    elseif K == Keys.escape && _time_field(v, w.focus) !== nothing
      # Leave the typed time: the box shows the clip's own time again
      focus(v)
      redraw_in!(v, 0)
      return handled
    elseif K == Keys.escape
      if f === get(v.parts, :insp_text, nothing)
        v.text_edit_ver = -1
        v.text_edit_was_focused = false
        focus(v)
        _sync_text_inputs!(v)
        redraw_in!(v, 0)
        return handled
      elseif f === get(v.parts, :insp_bg, nothing)
        v.bg_edit_ver = -1
        v.bg_edit_was_focused = false
        focus(v)
        _sync_text_inputs!(v)
        redraw_in!(v, 0)
        return handled
      elseif f === get(v.parts, :export_out_input, nothing)
        v.export_out = f.text
        v.export_out_synced = f.text
        v.export_open = false
        focus(v)
        redraw_in!(v, 0)
        return handled
      end
    end
  end

  # Bare / Shift-only shortcuts are skipped when typing in a text field
  (in_text || opt || ctrl) && return nothing

  if no_mod && K == Keys.space
    Playback.toggle!(v.clock, doc.cut)
    redraw_in!(v, 0)
    return handled
  elseif no_mod && K == Keys.j
    Playback.shuttle!(v.clock, -1, doc.cut)
    redraw_in!(v, 0)
    return handled
  elseif no_mod && K == Keys.k
    Playback.shuttle!(v.clock, 0, doc.cut)
    redraw_in!(v, 0)
    return handled
  elseif no_mod && K == Keys.l
    Playback.shuttle!(v.clock, 1, doc.cut)
    redraw_in!(v, 0)
    return handled
  elseif (no_mod || only_shft) && K == Keys.left
    step = only_shft ? -max(1, round(Int, doc.cut.fps)) : -1
    Playback.step_frames!(v.clock, step, doc.cut)
    redraw_in!(v, 0)
    return handled
  elseif (no_mod || only_shft) && K == Keys.right
    step = only_shft ? max(1, round(Int, doc.cut.fps)) : 1
    Playback.step_frames!(v.clock, step, doc.cut)
    redraw_in!(v, 0)
    return handled
  elseif no_mod && K == Keys.s && !v.readonly
    split_at_playhead!(v)
    return handled
  elseif (no_mod || only_shft) && (K == Keys.backspace || K == Keys.delete) && !v.readonly
    delete_selected!(v; ripple=only_shft)
    return handled
  elseif no_mod && K == Keys.i && !v.readonly
    set_work_in!(v)
    return handled
  elseif no_mod && K == Keys.o && !v.readonly
    set_work_out!(v)
    return handled
  elseif no_mod && K == Keys.m && !v.readonly
    add_marker_at_playhead!(v)
    return handled
  elseif only_shft && K == Keys.z
    fit_timeline!(v)
    return handled
  elseif no_mod && K == Keys.escape && !v.readonly
    if v.export_open
      v.export_open = false
    else
      empty!(v.selected)
    end
    redraw_in!(v, 0)
    return handled
  end

  nothing
end

# --- UI layout helpers & extensible hooks for Task 8 ---------------------------------

function _toolbar_btn(v::VideoView, key, label::AbstractString;
                      act, other=nothing, tip::String="", on::Bool=false,
                      strong::Bool=false, off::Bool=false, h::px=26px, pad_x::px=9px)
  t = theme(v)
  press!(v, key; act=off ? nothing : act, other=off ? nothing : other, tip=tip) do hovered
    bg = if strong
      off ? faded(t.accent, 0.35) : (hovered ? faded(t.accent, 0.88) : t.accent)
    elseif on
      faded(t.accent, 0.22)
    elseif hovered && !off
      t.hover
    else
      CLEAR
    end
    fg = if strong
      off ? faded(t.on_accent, 0.65) : t.on_accent
    elseif off
      faded(t.dim, 0.45)
    elseif on
      t.accent
    else
      t.text
    end
    bd = on ? border(1px, :solid, faded(t.accent, 0.55)) : border(1px, :solid, CLEAR)
    Box(height(h), padding(pad_x, 0px), radius(6px), background(bg), bd,
        Alignment.Center, justify=Alignment.Center,
      words(label, 11.5px; color=fg, weight=(on || strong) ? "Semibold" : "Medium"))
  end
end

function _icon_btn(v::VideoView, key, icon_name::AbstractString;
                   act, other=nothing, tip::String="", on::Bool=false,
                   strong::Bool=false, off::Bool=false, h::px=26px, pad_x::px=7px, icon_size::px=13px)
  t = theme(v)
  press!(v, key; act=off ? nothing : act, other=off ? nothing : other, tip=tip) do hovered
    bg = if strong
      off ? faded(t.accent, 0.35) : (hovered ? faded(t.accent, 0.88) : t.accent)
    elseif on
      faded(t.accent, 0.22)
    elseif hovered && !off
      t.hover
    else
      CLEAR
    end
    fg = if strong
      off ? faded(t.on_accent, 0.65) : t.on_accent
    elseif off
      faded(t.dim, 0.45)
    elseif on
      t.accent
    else
      t.text
    end
    bd = on ? border(1px, :solid, faded(t.accent, 0.55)) : border(1px, :solid, CLEAR)
    Box(height(h), padding(pad_x, 0px), radius(6px), background(bg), bd,
        Alignment.Center, justify=Alignment.Center,
      Icon(icon_name, size=icon_size, color=fg))
  end
end

function describe_topbar(v::VideoView)
  doc = load!(v)
  t = theme(v)
  bar_bg = t.surface
  corner = max(corner_room(v), 0px)

  grip = part!(Grip, v, :grip)
  r = rect(grip)
  room = r === nothing ? 480px : max(r.width - 12px, 40px)
  toast_visible = !isempty(v.status_msg) && time() < v.status_until
  # The file's name is in the middle of its room, as in SolidCraft's toolbar and Ladder's top bar, so a pinned path is
  # in the middle too. A message after a save or an export shows at the room's right end, so the name never moves for it.
  grip.inside = Stack(width(grow=grow), height(28px), Alignment.Start,
    Row(width(grow=grow), height(28px), Alignment.Center, justify=Alignment.Center, file_part(v, room, bar_bg)),
    (toast_visible ? (
      Row(width(grow=grow), height(28px), Alignment.Center, justify=Alignment.End,
        Box(padding(8px, 3px), radius(5px), background(faded(t.accent, 0.16)),
          words(v.status_msg, 11px; color=t.accent, weight="Medium"))),
    ) : ())...)

  tab_btn(sym::Symbol, lbl::String) = _toolbar_btn(
    v, (:side_tab, sym), lbl;
    on=(v.side_tab == sym),
    tip="Toggle $lbl panel",
    act=_ -> (v.side_tab = (v.side_tab == sym ? :none : sym); _sync_text_inputs!(v); redraw_in!(v, 0)),
  )

  Row(width(grow=grow), height(TOPBAR_H), padding(8px, 0px), child_gap=4px, Alignment.Center,
      background(bar_bg), border(1px, :solid, t.line)[:bottom],
    (corner > 0px ? (Box(width(corner), height(28px)),) : ())...,
    grip,
    (media_elsewhere(v) ? () : (tab_btn(:media, "Media"),))...,
    # The Transcript panel has no tab: Show Transcript in a clip's menu or in the toast of a transcription opens it
    tab_btn(:inspector, "Inspector"),
    Box(width(1px), height(18px), background(t.line)),
    # Export, Undo, Redo and Save are symbols, as square as they are tall, with their names in their tips
    _icon_btn(v, :export_btn, "box-arrow-up"; on=v.export_open, tip="Export video / audio / captions",
              pad_x=5px, icon_size=14px,
              act=_ -> begin
                v.export_open = !v.export_open
                if v.export_open && isempty(strip(v.export_out))
                  v.export_out = default_export_path(v)
                end
                _sync_text_inputs!(v)
                redraw_in!(v, 0)
              end),
    _icon_btn(v, :undo_btn, "arrow-counterclockwise"; off=!Commands.can_undo(doc), tip="Undo (⌘Z)",
              pad_x=5px, icon_size=14px, act=_ -> undo!(v)),
    _icon_btn(v, :redo_btn, "arrow-clockwise"; off=!Commands.can_redo(doc), tip="Redo (⌘⇧Z)",
              pad_x=5px, icon_size=14px, act=_ -> redo!(v)),
    _icon_btn(v, :save_btn, "save"; strong=edited(v), off=!edited(v), tip="Save (⌘S)",
              pad_x=5px, icon_size=14px, act=_ -> (save!(v); redraw_in!(v, 0))),
    # It's last, as in the top bar of a page, so its slider opens out to the left and the ladder stays under the mouse
    ((l = levels_button(v)) === nothing ? () : (Box(width(1px), height(18px), background(t.line)), l))...)
end

function describe_warnings(v::VideoView)
  doc = load!(v)
  (isempty(doc.warnings) || v.warnings_dismissed) && return nothing
  t = theme(v)
  n = length(doc.warnings)
  msg = n == 1 ? "1 warning: $(doc.warnings[1])" : "$(n) warnings: $(doc.warnings[1])"
  bg = dark(t) ? colorant"rgb(66,48,20)" : colorant"rgb(254,243,199)"
  fg = dark(t) ? colorant"rgb(253,224,71)" : colorant"rgb(146,64,14)"
  Row(width(grow=grow), padding(10px, 5px), child_gap=8px, Alignment.Center,
      background(bg), border(1px, :solid, faded(fg, 0.35))[:bottom],
    Box(width(grow=grow), Alignment.Start, clip_x=true, words(msg, 11.5px; color=fg)),
    _toolbar_btn(v, :dismiss_warn, "Dismiss"; h=22px, pad_x=7px,
                 act=_ -> (v.warnings_dismissed = true; redraw_in!(v, 0))))
end

function describe_transport(v::VideoView)
  doc = load!(v)
  cut = doc.cut
  t = theme(v)
  tc = format_timecode(v.clock.playhead) * " / " * format_timecode(Cuts.duration(cut))
  has_work = cut.work !== nothing

  Row(width(grow=grow), height(TRANSPORT_H), padding(10px, 0px), child_gap=4px, Alignment.Center,
      background(t.surface), border(1px, :solid, t.line)[:top],
    _icon_btn(v, :t_start, "skip-start-fill"; tip="Jump to start", pad_x=7px, icon_size=13px,
              act=_ -> (Playback.seek!(v.clock, 0.0, cut); redraw_in!(v, 0))),
    _icon_btn(v, :t_prev, "caret-left-fill"; tip="Previous frame (←)", pad_x=7px, icon_size=12px,
              act=_ -> (Playback.step_frames!(v.clock, -1, cut); redraw_in!(v, 0))),
    _icon_btn(v, :t_play, v.clock.playing ? "pause-fill" : "play-fill";
              on=v.clock.playing, tip="Play / Pause (Space)", pad_x=10px, icon_size=14px,
              act=_ -> (Playback.toggle!(v.clock, cut); redraw_in!(v, 0))),
    _icon_btn(v, :t_next, "caret-right-fill"; tip="Next frame (→)", pad_x=7px, icon_size=12px,
              act=_ -> (Playback.step_frames!(v.clock, 1, cut); redraw_in!(v, 0))),
    _icon_btn(v, :t_end, "skip-end-fill"; tip="Jump to end", pad_x=7px, icon_size=13px,
              act=_ -> (Playback.seek!(v.clock, Cuts.duration(cut), cut); redraw_in!(v, 0))),
    Box(width(8px)),
    Box(padding(8px, 3px), radius(5px), background(faded(t.line, 0.45)),
      Text(tc, size=11.5px, family=t.mono, color=t.text, wrap=WrapMode.none)),
    Box(width(grow=grow)),
    _toolbar_btn(v, :t_speed, _format_speed(v.clock.rate); tip="Cycle playback speed",
                 act=_ -> cycle_speed!(v)),
    _toolbar_btn(v, :t_loop, "Loop"; on=v.clock.loop_work, tip="Loop work range",
                 act=_ -> (v.clock.loop_work = !v.clock.loop_work; redraw_in!(v, 0))),
    (v.readonly ? () : (
      # With a work range set, each button shows its end of it
      _toolbar_btn(v, :t_in, has_work ? "In $(Cuts.format_time(cut.work[1]))" : "In"; on=has_work,
                   tip="Set work start (I), right-click to clear",
                   act=_ -> set_work_in!(v), other=_ -> clear_work!(v)),
      _toolbar_btn(v, :t_out, has_work ? "Out $(Cuts.format_time(cut.work[2]))" : "Out"; on=has_work,
                   tip="Set work end (O), right-click to clear",
                   act=_ -> set_work_out!(v), other=_ -> clear_work!(v)),
    ))...)
end

function describe_timeline_toolbar(v::VideoView)
  t = theme(v)
  has_sel = !isempty(v.selected)

  Row(width(grow=grow), height(TIMELINE_BAR_H), padding(8px, 0px), child_gap=4px, Alignment.Center,
      background(t.surface), border(1px, :solid, t.line)[:top],
    _toolbar_btn(v, :tl_add_text, "+ Text"; h=24px, tip="Add text title clip at playhead",
                 act=_ -> add_text_clip!(v)),
    _toolbar_btn(v, :tl_add_cap, "+ Captions"; h=24px, tip="Add captions clip",
                 act=_ -> add_captions_clip!(v)),
    Box(width(1px), height(16px), background(t.line)),
    _toolbar_btn(v, :tl_split, "Split"; h=24px, tip="Split clip at playhead (S / ⌘B)",
                 act=_ -> split_at_playhead!(v)),
    _toolbar_btn(v, :tl_ripple, "Ripple Delete"; h=24px, off=!has_sel, tip="Ripple delete selected (⇧⌫)",
                 act=_ -> delete_selected!(v; ripple=true)),
    _toolbar_btn(v, :tl_marker, "Marker"; h=24px, tip="Add marker at playhead (M)",
                 act=_ -> add_marker_at_playhead!(v)),
    Box(width(grow=grow)),
    _toolbar_btn(v, :tl_zoom_fit, "Fit"; h=24px, tip="Show the whole video (⇧Z)",
                 act=_ -> fit_timeline!(v)),
    _toolbar_btn(v, :tl_zoom_out, "−"; h=24px, pad_x=8px, tip="Zoom out (⌘-)",
                 act=_ -> zoom_timeline!(v, 1.0 / 1.25)),
    _toolbar_btn(v, :tl_zoom_in, "+"; h=24px, pad_x=8px, tip="Zoom in (⌘=)",
                 act=_ -> zoom_timeline!(v, 1.25)))
end

# --- shared side-panel & export-sheet UI helpers -------------------------------------

const SIZE_PRESETS = (
  ("1920×1080", 1920, 1080),
  ("1280×720", 1280, 720),
  ("1080×1920", 1080, 1920),
  ("3840×2160", 3840, 2160),
)
const FPS_PRESETS = (24.0, 30.0, 60.0)
const BG_SWATCHES = ("#000000", "#101418", "#1e293b", "#18181b", "#ffffff")
const TEXT_COLOR_SWATCHES = ("#ffffff", "#000000", "#facc15", "#ef4444", "#3b82f6", "#22c55e")
const TEXT_BG_SWATCHES = ("", "#000000aa", "#000000ff", "#ffffffcc", "#1e3a8acc", "#dc2626cc")
const CLIP_SPEED_PRESETS = (0.5, 0.75, 1.0, 1.25, 1.5, 2.0)
const FADE_PRESETS = (0.0, 0.3, 0.5, 1.0, 2.0)
const OPACITY_PRESETS = (0.25, 0.5, 0.75, 1.0)

const EXPORT_PRESET_UI = (
  ("mp4", "MP4 (H.264)"),
  ("prores", "ProRes (.mov)"),
  ("webm", "WebM"),
  ("audio", "Audio (.m4a)"),
  ("png", "Still (.png)"),
  ("srt", "Captions (.srt)"),
)

function _pill_btn(v::VideoView, key, label::AbstractString;
                   act, tip::String="", on::Bool=false, off::Bool=false,
                   h::px=22px, pad_x::px=6px, grow_w::Bool=false)
  t = theme(v)
  press!(v, key; act=off ? nothing : act, tip=tip) do hovered
    bg = if on
      faded(t.accent, 0.22)
    elseif hovered && !off
      t.hover
    else
      faded(t.line, dark(t) ? 0.45 : 0.55)
    end
    fg = if off
      faded(t.dim, 0.45)
    elseif on
      t.accent
    else
      t.text
    end
    bd = on ? border(1px, :solid, faded(t.accent, 0.6)) : border(1px, :solid, CLEAR)
    Box((grow_w ? (width(grow=grow),) : ())..., height(h), padding(pad_x, 0px), radius(5px),
        background(bg), bd, Alignment.Center, justify=Alignment.Center,
      words(label, 10.5px; color=fg, weight=on ? "Semibold" : "Medium"))
  end
end

"""
A colour in a row of swatches. While the mouse is over it, it widens to the right to show an
eyedropper. A click on the colour calls `act`, and a click on the eyedropper opens a colour
picker beside the panel. Each colour that the picker picks goes to `edit` as a hex code. A
swatch with no `edit`, such as the one for no colour, doesn't widen.
"""
@def mutable struct Swatch <: SemanticUI
  of::Any = nothing        # the VideoView
  hex::String = ""
  on::Bool = false
  off::Bool = false
  act::Any = nothing
  edit::Any = nothing
  tip::String = ""
  quiet::Bool = false      # clicked, so its tip waits until the mouse leaves
  wide::Float64 = 0.0      # how far it has widened: 0 shut, 1 open
  stepped::Float64 = 0.0   # when `wide` last moved, from time()
  dropper::Any = nothing   # the Press of its eyedropper
  popup::Any = nothing     # the popup of its picker, while it shows
  picker::Any = nothing    # the ColorPicker in that popup
  sent::String = ""        # the colour that the picker last gave
end

const SWATCH = 20px
"How much wider a swatch is while it shows its eyedropper"
const DROPPER_W = 18px
"How long a swatch takes to widen or to narrow, in seconds"
const SWATCH_WIDEN_S = 0.14
"How far the arrow of a swatch's picker sticks out toward the swatch"
const PICKER_ARROW = 8px

"The colour that the hex code `hex` gives, which shows at least a little of itself when it's see-through"
swatch_colour(hex::AbstractString) = begin
  r, g, b, a = Compose.parse_hex_rgba(hex, (0x00, 0x00, 0x00, 0xff))
  RGBA(r / 255.0, g / 255.0, b / 255.0, max(0.25, a / 255.0))
end

"The colour that the hex code `hex` gives, as a picker holds it, without its see-through"
hsv_of(hex::AbstractString) = begin
  r, g, b, _ = Compose.parse_hex_rgba(hex, (0x00, 0x00, 0x00, 0xff))
  convert(HSV, RGB(r / 255.0, g / 255.0, b / 255.0))
end

"Black or white, whichever shows better on the colour `c` over the colour `under`"
ink_on(c::RGBA, under) = begin
  a = alpha(c)
  mix(f) = a * f(c) + (1 - a) * f(under)
  0.299mix(red) + 0.587mix(green) + 0.114mix(blue) > 0.6 ? RGBA(0.0, 0.0, 0.0, 0.7) : RGBA(1.0, 1.0, 1.0, 0.95)
end

"True while the picker of `s` shows"
picking(s::Swatch) = begin
  w = window_of(s)
  s.popup !== nothing && w !== nothing && any(p -> p === s.popup, popups(w))
end

describe(s::Swatch) = begin
  v = s.of
  t = theme(v)
  hovered = ishovered(s)
  hovered || (s.quiet = false)
  none = isempty(strip(s.hex))
  can_edit = s.edit !== nothing && !s.off
  # It widens while the mouse is on it, and stays wide while its picker shows
  goal = can_edit && (hovered || picking(s)) ? 1.0 : 0.0
  now = time()
  step = clamp(now - s.stepped, 0.0, 1 / 30) / SWATCH_WIDEN_S
  s.stepped = now
  s.wide = goal > s.wide ? min(goal, s.wide + step) : max(goal, s.wide - step)
  s.wide == goal || redraw_in!(s, 1 / 60)
  # A colour that came from somewhere else, such as an undo, shows in the picker too
  if picking(s) && s.hex != s.sent
    s.picker.color = hsv_of(s.hex)
    s.sent = s.hex
  end
  k = 1 - (1 - s.wide)^3   # eases out
  col = none ? faded(t.line, 0.5) : swatch_colour(s.hex)
  ring = s.on || picking(s) ? t.accent : (hovered && !s.off ? t.text : t.line)
  body = Box(width(SWATCH), height(SWATCH), Alignment.Center, justify=Alignment.Center,
    (none ? (Icon("slash-circle", size=11px, color=t.dim),) : ())...)
  can_edit || k > 0 || return Row(width(SWATCH), height(SWATCH), radius(5px), background(col),
                                  border(s.on ? 2px : 1px, :solid, ring), Alignment.Center, body)
  if s.dropper === nothing
    s.dropper = Press()
    setfield!(s.dropper, :parent, s)
  end
  ink = ink_on(col, t.surface)
  s.dropper.tip = "Change this colour"
  s.dropper.act = e -> open_swatch_picker!(s, e.window)
  s.dropper.look = over -> Box(width(DROPPER_W * k), height(SWATCH), Alignment.Center, justify=Alignment.Center,
                              radius(4px), background(over ? faded(ink, 0.18) : CLEAR),
                              Icon("eyedropper", size=11px, color=faded(ink, k)))
  # The eyedropper grows at the right of the colour as the swatch widens. A narrow swatch has
  # none, so that it's all colour to click.
  Row(width(SWATCH + DROPPER_W * k), height(SWATCH), radius(5px), background(col), clip=true,
      border(s.on || picking(s) ? 2px : 1px, :solid, ring), Alignment.Center,
    body, (k > 0 ? (s.dropper,) : ())...)
end

cursor(::Swatch) = :hand

onkey(s::Swatch, e::KeyPress{Keys.mouse_left}) = begin
  s.quiet = true
  hide_tooltip!(e.window)
  (s.off || s.act === nothing) || s.act(e)
  handled
end
onkey(::Swatch, ::KeyRelease{Keys.mouse_left}) = nothing

onmouse(s::Swatch, e::MouseMove) = begin
  Keys.mouse_left in e.window.keys && return nothing
  (s.quiet || isempty(s.tip) || rect(s) === nothing) ||
    show_tooltip!(e.window, tip_label(s.tip, theme(s.of)), s, placement=:bottom, gap=5px)
  handled
end

"A colour as a hex code: `#rrggbb`, with `aa` after it when it's see-through"
hex_code(c::Colorant) = begin
  byte(x) = round(Int, clamp(Float64(x), 0.0, 1.0) * 255)
  code = @sprintf("#%02x%02x%02x", byte(red(c)), byte(green(c)), byte(blue(c)))
  alpha(c) < 1 ? code * @sprintf("%02x", byte(alpha(c))) : code
end

"""
Open a colour picker for the swatch `s`. It drops down from the swatch, in a card with an
arrow that points up at the middle of the swatch. When there's no room under the swatch, it
goes over it and points down. The picker starts at the swatch's colour, and each colour it
picks goes to the swatch's `edit`. A swatch that's see-through stays as see-through. After
each colour the keyboard goes back to the video, so ⌘Z undoes it while the picker shows.
"""
function open_swatch_picker!(s::Swatch, w)
  v = s.of
  see = Compose.parse_hex_rgba(s.hex, (0x00, 0x00, 0x00, 0xff))[4] / 255.0
  cp = s.picker = ColorPicker(color=hsv_of(s.hex), card=false)
  s.sent = s.hex
  cp.onchange = p -> begin
    c = convert(RGB, p.color)
    s.sent = hex_code(RGBA(red(c), green(c), blue(c), see))
    s.edit === nothing || s.edit(s.sent)
    focus(v)
  end
  t = theme(v)
  # The card has the colour and the edge that the picker's own card has. The picker leaves its own out, so there's one edge.
  card = Bubble(content=cp, target=s, placement=:bottom, fill=t.surface, line=t.line, corner=8px,
                arrow=PICKER_ARROW, shade=shadow(0, 6, 24, RGBA(0, 0, 0, dark(t) ? 0.45 : 0.18)))
  s.popup = popup!(w, card; anchor=s, placement=:bottom, gap=PICKER_ARROW + 3px, key=:swatch_picker, theme=t,
                   onclose=() -> (focus(v); redraw_in!(v, 0)))
  redraw_in!(v, 0)
  s.popup
end

"""
A swatch kept under `key`, for the colour `hex`. A click on it calls `act`. With `edit`, it
shows an eyedropper while the mouse is on it, which opens a colour picker that gives `edit`
each colour it picks.
"""
function _swatch_btn(v::VideoView, key, hex::String;
                     act, edit=nothing, on::Bool=false, off::Bool=false, tip::String="")
  s = part!(Swatch, v, key)
  none = isempty(strip(hex))
  s.of, s.hex, s.on, s.off = v, hex, on, off
  s.act, s.edit = act, none ? nothing : edit
  s.tip = isempty(tip) ? (none ? "No background" : hex) : tip
  s
end

"""
A row of swatches kept under `key`: the colours of the row `name` of the file, which are
`default` until a picker changes one. The swatch whose colour is `current` is lit. A click
on one calls `pick` with its colour. A colour from a swatch's picker changes the swatch, and
`apply(doc, hex)` gives it to what the row colours, as one step of undo (see `set_swatch!`).
"""
function _swatch_row(v::VideoView, key, name::String, default, current::AbstractString;
                     pick, apply, off::Bool=false)
  row = Cuts.swatches(load!(v).cut, name, default)
  Row(width(grow=grow), child_gap=5px, Alignment.Center,
    # Each is kept by its place in the row, so that it stays the same swatch while its colour changes
    (_swatch_btn(v, (key, i), hex; off=off, on=lowercase(strip(current)) == lowercase(hex),
                 act=_ -> pick(hex), edit=h -> set_swatch!(v, name, default, i, h, apply))
     for (i, hex) in enumerate(row))...)
end

"""
Give swatch `i` of the row `name` the colour `hex`, and give the colour to what the row
colours with `apply(doc, hex)`, as one step of undo. The colours of one drag in the picker
make one step.
"""
function set_swatch!(v::VideoView, name::String, default, i::Int, hex::String, apply)::Bool
  _live_edit!(v, (:swatch, name, i)) do
    doc = load!(v)
    try
      Commands.batch!(doc, "Change a colour") do
        Commands.commit!(cut -> Cuts.set_swatch!(cut, name, default, i, hex), doc, "Change a swatch")
        apply(doc, hex)
      end
      Playback.sync!(v.pool, doc.cut, v.clock; base_dir=base_dir(v))
      redraw_in!(v, 0)
      true
    catch e
      set_status!(v, sprint(showerror, e); duration=3.0)
      false
    end
  end
end

function _text_input!(v::VideoView, key; placeholder::String="", font_size=12px)::TextInput
  part!(v, key) do
    TextInput(placeholder=placeholder, font_size=font_size,
              look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
  end
end

function _input_box(v::VideoView, inp::TextInput; h::px=26px)
  t = theme(v)
  w = window_of(v)
  focused = w !== nothing && w.focus === inp
  bg = dark(t) ? RGBA(0.08, 0.09, 0.11, 1.0) : RGBA(1.0, 1.0, 1.0, 1.0)
  Box(width(grow=grow), height(h), padding(7px, 0px), radius(6px), Alignment.Center,
      background(bg), border(1px, :solid, focused ? t.accent : t.line),
    Box(width(grow=grow), height(grow=grow), inp))
end

function _kind_badge(kind::Symbol)
  lbl, col = if kind == :video
    ("VID", RGBA(0.17, 0.36, 0.52, 1.0))
  elseif kind == :audio
    ("AUD", RGBA(0.13, 0.48, 0.34, 1.0))
  elseif kind == :image
    ("IMG", RGBA(0.12, 0.49, 0.52, 1.0))
  elseif kind == :text
    ("TXT", RGBA(0.72, 0.42, 0.11, 1.0))
  elseif kind == :captions
    ("CAP", RGBA(0.36, 0.27, 0.66, 1.0))
  else
    ("FILE", RGBA(0.35, 0.40, 0.48, 1.0))
  end
  Box(padding(5px, 2px), radius(4px), background(col), Alignment.Center, justify=Alignment.Center,
    words(lbl, 9.5px; color=RGBA(1.0, 1.0, 1.0, 0.95), weight="Semibold"))
end

function _card_bg(t)
  dark(t) ? RGBA(1.0, 1.0, 1.0, 0.04) : RGBA(0.0, 0.0, 0.0, 0.03)
end

"""
A part of the Inspector: its name in small capitals, with `tools` at the right of the
name, then its rows. `_insp_sections` puts a line between parts.
"""
function _insp_section(v::VideoView, title::String, children...; tools=())
  t = theme(v)
  Column(width(grow=grow), padding(0px, 0px, 6px, 0px), child_gap=2px, Alignment.Start,
    Row(width(grow=grow), height(24px), child_gap=4px, Alignment.Center,
      Box(width(grow=grow), Alignment.Start, words(uppercase(title), 10px; color=t.dim, weight="Semibold")),
      tools...),
    children...)
end

"The parts of the Inspector, one under another, with a thin line between each two"
function _insp_sections(v::VideoView, sections)
  t = theme(v)
  rows = Any[]
  for (i, sec) in enumerate(sections)
    i > 1 && push!(rows, Box(width(grow=grow), height(1px), background(faded(t.line, 0.8))))
    push!(rows, sec)
  end
  Column(width(grow=grow), child_gap=6px, Alignment.Start, rows...)
end

function _insp_kv(v::VideoView, label::String, val::String)
  t = theme(v)
  Row(width(grow=grow), height(22px), Alignment.Center,
    words(label, 11px; color=t.dim),
    Box(width(grow=grow)),
    Box(Text(val, size=11px, family=t.mono, color=t.text, wrap=WrapMode.none)))
end

"How wide the names at the left of the Inspector's rows are"
const INSP_LABEL_W = 64px

"One row of the Inspector: its name (or a node in its place) at the left, and its controls in the rest"
function _insp_row(v::VideoView, label, controls...)
  t = theme(v)
  name = label isa AbstractString ?
    Box(width(INSP_LABEL_W), Alignment.Start, clip_x=true, words(label, 11px; color=t.dim)) : label
  Row(width(grow=grow), height(28px), child_gap=6px, Alignment.Center, name, controls...)
end

"A value at the right of an Inspector row, as wide as `w` so the controls beside it keep their length"
_insp_value(v::VideoView, text::AbstractString; w=50px) =
  Row(width(w), height(22px), justify=Alignment.End, Alignment.Center,
    Text(String(text), size=11px, family=theme(v).mono, color=theme(v).text, wrap=WrapMode.none))

"""
A small button that puts a value back to its default, shown only while it differs, so that
an unchanged row is quiet. Its room stays when it's hidden, so the rows line up.
"""
function _insp_reset(v::VideoView, key, differs::Bool; act, off::Bool=false, tip::String="Click to put it back")
  differs || return Box(width(20px), height(20px))
  _icon_btn(v, key, "arrow-counterclockwise"; h=20px, pad_x=4px, icon_size=11px, off=off, tip=tip, act=act)
end

"""
Set props of clip `cid` from a control that changes them as the mouse moves, such as a
slider or a dragged label: the changes of one drag make one step of undo (see `_live_edit!`).
`key` names the control.
"""
_live_prop!(v::VideoView, cid::AbstractString, key; kwargs...)::Bool =
  _live_edit!(() -> set_clip_prop!(v, cid; kwargs...), v, key, cid)

"""
Change the project with `change()`, which returns true when it changed it, for a control that
changes it as the mouse moves, such as a slider, a dragged label or a colour picker: the
changes of one drag make one step of undo. `key` names the control, and `cid` the clip that it
changes, if any. Changes that come more than a second apart, or between other changes, stay apart.
"""
function _live_edit!(change, v::VideoView, key, cid::AbstractString="")::Bool
  v.readonly && return false
  doc = load!(v)
  last = v.live_edit
  joins = last !== nothing && last.key == key && last.clip == cid && last.version == doc.version &&
          time() - last.at < 1.0 && doc.batch_depth == 0 && doc.cursor == length(doc.history) && doc.cursor >= 1
  change() || return false
  if joins && doc.cursor >= 2
    new, old = doc.history[doc.cursor], doc.history[doc.cursor - 1]
    doc.history[doc.cursor - 1] = Commands.HistoryEntry(new.label, old.before, new.after)
    deleteat!(doc.history, doc.cursor)
    doc.cursor -= 1
    # A save in the middle of the drag no longer matches a step of the history
    doc.saved_cursor >= doc.cursor && (doc.saved_cursor = -1)
  end
  v.live_edit = (key=key, clip=String(cid), version=doc.version, at=time())
  true
end

"""
A slider in the Inspector, kept under `key`: an elastic one, whose track stretches past its
ends and whose thumb clicks into the `marks`. It shows `value` between `lo` and `hi`, and
calls `set` with each value it moves to. While it moves, a tag over the thumb shows the value
as `format` writes it. Once a drag is let go, the keyboard goes back to the video, so the
arrow keys still step through frames.
"""
function _insp_slider(v::VideoView, key, value::Real, lo::Real, hi::Real; set, format, off::Bool=false,
                      step::Real=0.0, marks=())
  s = part!(ElasticSlider, v, (:insp_slider, key))
  s.min, s.max, s.step = Float64(lo), Float64(hi), Float64(step)
  s.value = clamp(Float64(value), s.min, s.max)
  s.marks = Any[Float64(m) for m in marks]
  s.format, s.show_value, s.disabled = format, false, off
  # The track stretches only 10px past an end. The value beside it moves out as far, and keeps inside its room.
  s.thumb, s.track, s.stretch, s.text_size = 18px, 6px, 10px, 11px
  s.onchange = sl -> set(sl.value)
  s.oncommit = _ -> focus(v)
  Box(width(grow=grow), Alignment.Center, s)
end

"""
A row of the Inspector for a number: its name, a slider, its value as `format` writes it,
and a button that puts back `default`. `set` gets each new value as the slider moves. The
slider clicks into `default` and the other `marks` as it passes them. The value at the right
stays while the slider moves. Pulled past its end, the track pushes the value out with it, as
it pushes the icon at the end of Arc's slider, so the thumb never covers it.
"""
function _insp_slider_row(v::VideoView, label::String, key, value::Real, lo::Real, hi::Real;
                          format, set, default::Real, off::Bool=false, step::Real=0.0, w=50px,
                          marks=(lo < default < hi ? (default,) : ()))
  slider = _insp_slider(v, key, value, lo, hi; set=set, format=format, off=off, step=step, marks=marks)
  pushed = max(0.0, v.parts[(:insp_slider, key)].over.x)
  _insp_row(v, label,
    slider,
    Row(width(w), height(22px), Alignment.Center,
      Box(offset_x=px(pushed), Text(format(value), size=11px, family=theme(v).mono, color=theme(v).text, wrap=WrapMode.none))),
    _insp_reset(v, (:insp_reset, key), abs(Float64(value) - Float64(default)) > 1e-6; off=off,
                act=_ -> set(Float64(default))))
end

"""
Buttons joined in one row, one for each of `options`: pairs of a value and its label, or of
a value and an icon's name with `icons=true`. The one for `current` is lit. A click on one
calls `act` with its value.
"""
function _segmented(v::VideoView, key, options, current; act, off::Bool=false, icons::Bool=false,
                    tips=Dict(), grow_w::Bool=true)
  t = theme(v)
  segs = map(options) do (val, lbl)
    press!(v, (key, val); act=off ? nothing : (_ -> act(val)), tip=get(tips, val, "")) do hovered
      on = val == current
      bg = on ? t.surface : (hovered && !off ? faded(t.surface, 0.55) : CLEAR)
      ink = on ? t.text : (off ? faded(t.dim, 0.5) : t.dim)
      Box((grow_w ? (width(grow=grow),) : ())..., height(20px), padding(7px, 0px), radius(4px), background(bg),
          on ? border(1px, :solid, faded(t.line, 0.9)) : border(1px, :solid, CLEAR),
          Alignment.Center, justify=Alignment.Center,
        # The words are in a Box as wide as they are, so they sit in the middle. A bare Text takes the whole button and starts at its left.
        icons ? Icon(lbl, size=12px, color=ink) : Box(words(lbl, 10.5px; color=ink, weight=on ? "Semibold" : "Medium")))
    end
  end
  Row((grow_w ? (width(grow=grow),) : ())..., height(24px), padding(2px), child_gap=2px, radius(6px),
      background(faded(t.line, 0.55)), Alignment.Center, segs...)
end

"""
The name of a time in the Inspector, which you drag sideways to change the time a frame
for every 3px, as a scrubby label in a design app does. It changes the selected clip's
`field`: `:at` (its start) or `:dur` (its length).
"""
@def mutable struct ScrubLabel <: SemanticUI
  of::Any = nothing        # the VideoView
  label::String = ""
  field::Symbol = :at
  value::Float64 = 0.0
  frame::Float64 = 1 / 30
  off::Bool = false
  from::Any = nothing      # (x, value) where a drag started
end

describe(s::ScrubLabel) = begin
  t = theme(s.of === nothing ? s : s.of)
  hot = !s.off && (s.from !== nothing || ishovered(s))
  Box(width(INSP_LABEL_W), Alignment.Start, words(s.label, 11px; color=hot ? t.text : t.dim))
end

cursor(s::ScrubLabel) = s.off ? nothing : :resize_x

onkey(s::ScrubLabel, e::KeyPress{Keys.mouse_left}) = begin
  s.off || (s.from = (num(e.window.mouse[1]), s.value))
  handled
end

onmouse(s::ScrubLabel, e::MouseMove) = begin
  if s.from === nothing || !(Keys.mouse_left in e.window.keys)
    s.from = nothing
    return nothing
  end
  x0, t0 = s.from
  _set_clip_time!(s.of, s.field, t0 + round((num(e.position[1]) - x0) / 3) * s.frame; live=true)
  handled
end

onkey(s::ScrubLabel, ::KeyRelease{Keys.mouse_left}) = (s.from = nothing; handled)

"""
Set the start (`field` `:at`) or the length (`:dur`) of the one selected clip to `t` seconds,
moved onto a frame of the project. With `live`, the changes of one drag make one step of undo.
"""
function _set_clip_time!(v::VideoView, field::Symbol, t::Real; live::Bool=false)::Bool
  doc = load!(v)
  c = _single_selected_clip(v, doc)
  (c === nothing || c.lock || v.readonly) && return false
  fps = max(doc.cut.fps, 1.0)
  t = round(Float64(t) * fps) / fps
  t = field == :at ? max(0.0, t) : max(Commands.min_dur(doc.cut), t)
  abs(t - getfield(c, field)) < 1e-9 && return false
  kw = field == :at ? (at=t,) : (dur=t,)
  live ? _live_prop!(v, c.id, (:time, field); kw...) : set_clip_prop!(v, c.id; kw...)
end

"The field (`:at` or `:dur`) of the Inspector's time box `f`, or `nothing` when `f` isn't one"
_time_field(v::VideoView, f) = (i = findfirst(fld -> get(v.parts, (:insp_time, fld), nothing) === f, (:at, :dur)); i === nothing ? nothing : (:at, :dur)[i])

"""
A row of the Inspector for a time of the selected clip: a name to drag sideways, a box to
type a time into (Enter sets it, Esc leaves it), and buttons that step it a frame.
"""
function _insp_time_row(v::VideoView, label::String, field::Symbol, value::Float64, fps::Float64; off::Bool=false)
  lab = part!(ScrubLabel, v, (:insp_scrub, field))
  lab.of, lab.label, lab.field, lab.value, lab.frame, lab.off = v, label, field, value, 1 / max(fps, 1.0), off
  inp = _text_input!(v, (:insp_time, field); font_size=11.5px)
  w = window_of(v)
  shown = Cuts.format_time(value)
  if (w === nothing || w.focus !== inp) && inp.text != shown
    inp.text = shown
    inp.cursor = inp.anchor = length(shown)
  end
  _insp_row(v, lab,
    _input_box(v, inp; h=24px),
    _icon_btn(v, (:insp_step, field, -1), "chevron-left"; h=22px, pad_x=4px, icon_size=11px, off=off,
              tip="Click to go a frame earlier", act=_ -> _set_clip_time!(v, field, value - 1 / max(fps, 1.0))),
    _icon_btn(v, (:insp_step, field, 1), "chevron-right"; h=22px, pad_x=4px, icon_size=11px, off=off,
              tip="Click to go a frame later", act=_ -> _set_clip_time!(v, field, value + 1 / max(fps, 1.0))))
end

"""
The part of its file that a video or audio clip plays: a bar as long as the file, with that
part filled, and its times under it.
"""
function _source_bar(v::VideoView, clip::Cuts.Clip)
  t = theme(v)
  info = get(v.media_cache, abspath(Media.resolve_path(clip.src, base_dir(v))), nothing)
  total = info === nothing ? 0.0 : info.dur
  stop = clip.out_pt > clip.in_pt ? clip.out_pt : clip.in_pt + clip.dur * clip.speed
  span = "$(Cuts.format_time(clip.in_pt)) – $(Cuts.format_time(stop))" * (total > 0 ? "  of $(Cuts.format_time(total))" : "")
  bar = if total > 0
    a = clamp(clip.in_pt / total, 0.0, 1.0)
    b = clamp(stop / total, a, 1.0)
    Row(width(grow=grow), height(6px), radius(3px), background(faded(t.line, 0.9)), Alignment.Start,
      Box(width(percent=a), height(6px)),
      Box(width(percent=max(b - a, 0.015)), height(6px), radius(3px), background(t.accent)))
  else
    Box(width(grow=grow), height(6px), radius(3px), background(faded(t.line, 0.9)))
  end
  Column(width(grow=grow), child_gap=4px, padding(0px, 4px), Alignment.Start,
    bar,
    Text(span, size=10.5px, family=t.mono, color=t.dim, wrap=WrapMode.none))
end

"The 9 places a clip can sit in the frame, as the rows of a grid"
const POS_GRID = (("top-left", "top", "top-right"), ("left", "center", "right"), ("bottom-left", "bottom", "bottom-right"))

"""
Where a clip sits in the frame: a small frame of the project's shape with a dot in each of
9 places. A click on a dot puts the clip there. A clip moved by hand in the viewer lights
no dot.
"""
function _pos_grid(v::VideoView, clip::Cuts.Clip, cut::Cuts.Cut; off::Bool=false)
  t = theme(v)
  cur = clip.pos isa AbstractString ? (isempty(strip(clip.pos)) ? "center" : lowercase(strip(clip.pos))) : ""
  gw = 88.0
  gh = clamp(gw * cut.height / max(cut.width, 1), 40.0, 120.0)
  cell(p) = press!(v, (:insp_pos, p); act=off ? nothing : (_ -> set_clip_prop!(v, clip.id; pos=p)),
                   tip="Click to put it at the $(replace(p, "-" => " "))") do hovered
    on = p == cur
    d = on ? 8px : (hovered && !off ? 7px : 4px)
    Box(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.Center,
      Box(width(d), height(d), radius(d / 2), background(on ? t.accent : (hovered && !off ? t.text : faded(t.dim, 0.7)))))
  end
  Column(width(px(gw)), height(px(gh)), padding(2px), radius(5px), border(1px, :solid, t.line),
         background(faded(t.line, 0.35)),
    (Row(width(grow=grow), height(grow=grow), (cell(p) for p in r)...) for r in POS_GRID)...)
end


function _progress_bar(v::VideoView, frac::Real, bar_w::Float64; h::px=6px)
  t = theme(v)
  p = clamp(Float64(frac), 0.0, 1.0)
  fill_w = max(0.0, p * bar_w)
  Box(width(px(bar_w)), height(h), radius(3px), background(faded(t.line, 0.8)), Alignment.Start,
    Box(width(px(fill_w)), height(h), radius(3px), background(t.accent)))
end

function _relative_display_path(v::VideoView, p::AbstractString)::String
  s = String(p)
  b = base_dir(v)
  try
    rel = relpath(abspath(s), abspath(b))
    startswith(rel, "..") ? s : rel
  catch
    s
  end
end

# --- Tab 1: Media Panel ----------------------------------------------------------------

"The file of the Media panel that the mouse is over, as a full path, or `nothing`"
function _hovered_media(v::VideoView)
  (v.side_tab == :media && v.drag === nothing) || return nothing
  for rel in v.media_files
    p = get(v.parts, (:media_card, rel), nothing)
    p !== nothing && ishovered(p) && return _source_path(v, rel)
  end
  nothing
end

"What the Media panel says of a file of `kind`, from its probe `info`: its length, and the size of its picture"
function _media_facts(kind::Symbol, info)::String
  size = info.width > 0 && info.height > 0 ? "$(info.width)×$(info.height)" : ""
  kind == :image && return size
  join(filter(!isempty, [Cuts.format_time(info.dur), kind == :video ? size : ""]), " · ")
end

"How often the video uses a file, in words"
_uses_words(n::Int) = n == 0 ? "Not used yet" : n == 1 ? "Used once" : n == 2 ? "Used twice" : "Used $n times"

"""
A small picture of the file at `abs_path`: a frame of a video, the image itself, or the
shape of a sound. It shows the symbol of its kind until the picture is made.
"""
function _media_thumb(v::VideoView, kind::Symbol, abs_path::String; w::Real=THUMB_W, h::Real=THUMB_H)
  c = _clip_fill_u32(kind)
  ground = RGBA(((c >> 16) & 0xff) / 255, ((c >> 8) & 0xff) / 255, (c & 0xff) / 255, 1.0)
  frame(inside) = Box(width(w * px), height(h * px), radius(4px), clip=true, background(ground),
                      Alignment.Center, justify=Alignment.Center, inside)
  symbol = Icon(kind == :audio ? "music-note-beamed" : kind == :image ? "image" : "film",
                size=14px, color=RGBA(1.0, 1.0, 1.0, 0.85))
  if kind == :audio
    _request_waveform!(v, abs_path)
    peaks = get(v.waveforms, abs_path, nothing)
    (peaks === nothing || isempty(peaks)) && return frame(symbol)
    # A bar for each 4px, as tall as the loudest part of its stretch of the sound
    chunk = cld(length(peaks), max(1, floor(Int, w / 4)))
    tops = [maximum(@view peaks[i:min(i + chunk - 1, end)]) for i in 1:chunk:length(peaks)]
    top = max(maximum(tops), 1e-6)
    return frame(Row(child_gap=2px, Alignment.Center,
      (Box(width(2px), height(max(2.0, 0.72h * x / top) * px), radius(1px), background(RGBA(1.0, 1.0, 1.0, 0.85)))
       for x in tops)...))
  end
  png = _thumbnail(v, abs_path)
  png === nothing ? frame(symbol) : frame(Image(png, width(w * px), height(h * px)))
end

"""
The Media panel: the video, sound and picture files in the project's folder, to put on
the timeline. Each shows a picture, its length, and how often the video uses it. A drag
puts it on the timeline where it lands, + adds it at the end of its lane, and a click
selects the clips that show it. While the mouse is over one, the timeline outlines them.
"""
function describe_media_panel(v::VideoView)
  load!(v)
  t = theme(v)
  files = refresh_media_bin!(v; force=false)
  bdir = base_dir(v)
  say(s) = Text(s, size=11px, color=t.dim, wrap=WrapMode.words)
  isempty(files) && return Column(width(grow=grow), Alignment.Start,
    say("This video's folder has no video, sound or picture files. Drop some on this window to add them to the video."))

  uses = _media_uses(v)
  cards = Any[]
  for rel in files
    full = Media.resolve_path(rel, bdir)
    abs_p = abspath(full)
    kind = Media.media_kind(full)
    info = _probe_nonblocking!(v, full)
    facts = info !== nothing ? _media_facts(kind, info) :
      lock(() -> abs_p in v.probe_pending, v.probe_lock) ? "Reading the file…" : ""
    n = get(uses, abs_p, 0)
    folder = dirname(rel)
    add = _pill_btn(v, (:media_add, rel), "+"; pad_x=7px, off=v.readonly,
                    tip="Add it at the end of $(kind == :audio ? "a1" : "v1")",
                    act=_ -> add_media_to_timeline!(v, rel))
    push!(cards, press!(v, (:media_card, rel); act=e -> _start_media_drag!(v, rel, e), drags=true) do hovered
      Row(width(grow=grow), padding(5px), child_gap=9px, Alignment.Center, radius(7px),
          background(hovered ? t.hover : CLEAR),
        _media_thumb(v, kind, abs_p),
        Column(width(grow=grow), child_gap=6px, Alignment.Start,
          Row(width(grow=grow), Alignment.Center,
            (isempty(folder) ? () : (Box(words(folder * "/", 11.5px; color=t.dim)),))...,
            Box(width(grow=grow), Alignment.Start, clip_x=true,
              words(basename(rel), 11.5px; color=t.text, weight="Medium"))),
          Box(words(isempty(facts) ? " " : facts, 10.5px; color=t.dim)),
          Box(words(_uses_words(n), 10.5px; color=n > 0 ? t.accent : t.dim))),
        add)
    end)
  end
  Column(width(grow=grow), child_gap=8px, Alignment.Start,
    say("The files in this video's folder. Drag one onto the timeline, or click + to add it at the end. A click on one selects where the video uses it."),
    Column(width(grow=grow), child_gap=2px, Alignment.Start, cards...))
end

# --- Tab 2: Live Transcript Rough-Cut Editor Panel -----------------------------------

"Render the Live Transcript rough-cut editor tab."
function describe_transcript_panel(v::VideoView)
  doc = load!(v)
  t = theme(v)
  bdir = base_dir(v)
  phrases = Media.project_transcript(doc.cut, v.transcripts; base_dir=bdir)

  # A right-click on a clip transcribes it (see `_clip_menu`). Once there are words, they can become captions.
  action_row = Row(width(grow=grow), child_gap=5px, Alignment.Center,
    _pill_btn(v, :tr_gen_caps, "Generate Captions"; grow_w=true, off=v.readonly,
              tip="Make a captions clip of these words, in place of the captions clip that isn't locked",
              act=_ -> generate_captions_from_transcript!(v)))

  # How far a transcription has got, and what came of it, is in its toast (see `toast_transcript!`)
  if isempty(phrases)
    return Column(width(grow=grow), child_gap=8px, Alignment.Start,
      Text("No transcript yet. To write out what is said in a video or a sound, right-click its clip in the timeline and choose Transcribe. " *
           "Then a click on × beside a phrase cuts it out.",
           size=11.5px, color=t.dim, wrap=WrapMode.words))
  end

  ph_head = v.clock.playhead
  cards = Any[]
  for (idx, ph) in enumerate(phrases)
    is_active = ph_head >= ph.t_start - 1e-6 && ph_head < ph.t_end
    ts_str = Cuts.format_time(ph.t_start)

    body = press!(v, (:tr_phrase, idx);
                  tip="Seek to $ts_str",
                  act=_ -> begin
                    Playback.seek!(v.clock, ph.t_start, doc.cut)
                    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=bdir)
                    redraw_in!(v, 0)
                  end) do hovered
      bg = is_active ? faded(t.accent, 0.18) : (hovered ? t.hover : CLEAR)
      Column(width(grow=grow), padding(6px, 5px), child_gap=2px, Alignment.Start, radius(5px),
             background(bg),
        Text(ts_str, size=10px, family=t.mono, color=is_active ? t.accent : t.dim, wrap=WrapMode.none),
        Text(ph.text, size=11.5px, color=t.text, wrap=WrapMode.words))
    end

    cut_btn = _pill_btn(v, (:tr_cut, idx), "×"; h=22px, pad_x=6px, off=v.readonly,
                        tip="Cut phrase from timeline (split & ripple delete)",
                        act=_ -> cut_transcript_phrase!(v, ph))

    card_bd = is_active ? border(1px, :solid, faded(t.accent, 0.65)) : border(1px, :solid, faded(t.line, 0.7))
    push!(cards,
      Row(width(grow=grow), padding(3px), child_gap=4px, Alignment.Start, radius(6px),
          background(_card_bg(t)), card_bd,
        body,
        cut_btn))
  end

  Column(width(grow=grow), child_gap=6px, Alignment.Start,
    action_row,
    Column(width(grow=grow), child_gap=5px, Alignment.Start, cards...))
end

# --- Tab 3: Inspector Panel (Project Settings & Selected Clip) -----------------------

"The frame sizes the Inspector offers, with a short name for each"
const SIZE_CHOICES = (("1080p", 1920, 1080), ("720p", 1280, 720), ("Upright", 1080, 1920), ("4K", 3840, 2160))

function _describe_project_inspector(v::VideoView, doc::Commands.Document)
  cut = doc.cut
  t = theme(v)
  ro = v.readonly

  bg_inp = _text_input!(v, :insp_bg; placeholder="#000000", font_size=11.5px)
  if v.bg_edit_ver != doc.version && !v.bg_edit_was_focused
    bg_inp.text = cut.bg
    bg_inp.cursor = bg_inp.anchor = length(bg_inp.text)
    v.bg_edit_ver = doc.version
  end

  size_now = findfirst(c -> cut.width == c[2] && cut.height == c[3], SIZE_CHOICES)
  fps_i = findfirst(f -> abs(cut.fps - f) < 0.05, FPS_PRESETS)
  fps_now = fps_i === nothing ? -1.0 : FPS_PRESETS[fps_i]
  multi_note = length(v.selected) > 1 ? (
    Box(width(grow=grow), padding(7px, 5px), radius(6px), background(faded(t.accent, 0.14)),
      words("$(length(v.selected)) clips are selected. Select one to change it.", 10.5px; color=t.accent)),
  ) : ()

  Column(width(grow=grow), child_gap=8px, Alignment.Start,
    multi_note...,
    _insp_sections(v, [
      _insp_section(v, "Video",
        _insp_row(v, "Size",
          _segmented(v, :proj_sz, [(c[1], c[1]) for c in SIZE_CHOICES], size_now === nothing ? "" : SIZE_CHOICES[size_now][1];
                     off=ro, tips=Dict(c[1] => "$(c[2]) × $(c[3])" for c in SIZE_CHOICES),
                     act=name -> (c = SIZE_CHOICES[findfirst(c -> c[1] == name, SIZE_CHOICES)];
                                  set_project_settings!(v; width=c[2], height=c[3])))),
        _insp_kv(v, "Pixels", "$(cut.width) × $(cut.height)"),
        _insp_row(v, "Frame rate",
          _segmented(v, :proj_fps, [(f, "$(Int(f))") for f in FPS_PRESETS], fps_now;
                     off=ro, act=f -> set_project_settings!(v; fps=f)),
          _insp_value(v, "fps"; w=24px))),
      _insp_section(v, "Background",
        _insp_row(v, "Colour",
          _swatch_row(v, :proj_bg_sw, "bg-colours", BG_SWATCHES, cut.bg; off=ro,
                      pick=hex -> set_project_settings!(v; bg=hex),
                      apply=(doc, hex) -> Commands.set_project!(doc; bg=hex))),
        _insp_row(v, "Hex", _input_box(v, bg_inp; h=24px))),
      _insp_section(v, "Summary",
        _insp_kv(v, "Duration", format_timecode(Cuts.duration(cut))),
        _insp_kv(v, "Clips", "$(length(cut.clips))"),
        _insp_kv(v, "Tracks", "$(length(ordered_tracks(cut)))"),
        _insp_kv(v, "Markers", "$(length(cut.markers))")),
    ]))
end

"A number as a percentage, rounded: 0.5 is \"50%\""
_percent(x::Real) = "$(round(Int, x * 100))%"

"A level in decibels with its sign, and a true minus sign: \"+2 dB\", \"−6 dB\""
_decibels(x::Real) = (r = round(x; digits=1); (r < 0 ? "−" : "+") * Cuts.format_num(abs(r)) * " dB")

"A length of time in seconds, to the hundredth: \"0.25s\""
_seconds(x::Real) = @sprintf("%.2fs", x)

"The speeds the speed slider clicks into when it comes near them: its marks"
const SPEED_STOPS = (0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0)

function _describe_clip_inspector(v::VideoView, doc::Commands.Document, clip::Cuts.Clip)
  t = theme(v)
  cid = clip.id
  locked = v.readonly || clip.lock
  cut = doc.cut
  fps = cut.fps
  media = clip.kind == :video || clip.kind == :audio
  live(key) = kw -> _live_prop!(v, cid, key; kw...)

  sections = Any[]

  # The clip: its kind, name and file, with buttons to hide it, silence it and lock it
  toggles = Any[
    _icon_btn(v, :insp_on, clip.on ? "eye" : "eye-slash"; on=!clip.on, off=locked,
              tip=clip.on ? "Shown. Click to hide the clip." : "Hidden. Click to show the clip.",
              act=_ -> set_clip_prop!(v, cid; on=!clip.on))]
  media && push!(toggles,
    _icon_btn(v, :insp_muted, clip.muted ? "volume-mute-fill" : "volume-up-fill"; on=clip.muted, off=locked,
              tip=clip.muted ? "Silent. Click to hear the clip." : "Heard. Click to silence the clip.",
              act=_ -> set_clip_prop!(v, cid; muted=!clip.muted)))
  push!(toggles,
    _icon_btn(v, :insp_lock, clip.lock ? "lock-fill" : "unlock"; on=clip.lock, off=v.readonly,
              tip=clip.lock ? "Locked. Click to let it change." : "Click to lock the clip against changes.",
              act=_ -> set_clip_prop!(v, cid; lock=!clip.lock)))
  push!(sections,
    Column(width(grow=grow), child_gap=2px, Alignment.Start,
      Row(width(grow=grow), height(28px), child_gap=4px, Alignment.Center,
        _kind_badge(clip.kind),
        Box(width(grow=grow), Alignment.Start, clip_x=true, words(clip.id, 12.5px; color=t.text, weight="Semibold")),
        toggles...),
      (isempty(clip.src) ? () : (Box(width(grow=grow), Alignment.Start, clip_x=true, words(clip.src, 10.5px; color=t.dim)),))...))

  # Time: its track, start and length, and for a video or a sound, the part of its file and its speed
  track_opts = clip.kind == :audio ? ["a1", "a2", "a3"] : ["v1", "v2", "v3"]
  clip.track in track_opts || push!(track_opts, clip.track)
  time_rows = Any[
    _insp_row(v, "Track", _segmented(v, :insp_trk, [(trk, trk) for trk in track_opts], clip.track;
                                     off=locked, act=trk -> set_clip_prop!(v, cid; track=trk))),
    _insp_time_row(v, "Start", :at, clip.at, fps; off=locked),
    _insp_time_row(v, "Length", :dur, clip.dur, fps; off=locked),
  ]
  if media
    push!(time_rows,
      _insp_row(v, "Source", _source_bar(v, clip)),
      # The slider runs over the speed's power of 2, so ½× and 2× are as far from 1× as each other
      _insp_slider_row(v, "Speed", :speed, log2(clip.speed), -2.0, 2.0; off=locked, default=0.0,
        marks=log2.(SPEED_STOPS), format=x -> Cuts.format_num(round(2.0^x; digits=2)) * "×",
        set=x -> live(:speed)((speed=round(2.0^x; digits=2),))))
  end
  push!(sections, _insp_section(v, "Time", time_rows...))

  # Fades: also set by dragging the handles at the top corners of the clip in the timeline.
  # A slider goes to 5 seconds, or less in a short clip, so a short fade has room on it.
  fade_top(cur) = max(min(clip.dur, 5.0), cur, 0.1)
  push!(sections,
    _insp_section(v, "Fades",
      _insp_slider_row(v, "Fade in", :fade_in, clip.fade_in, 0.0, fade_top(clip.fade_in); off=locked, default=0.0,
        format=_seconds, set=x -> live(:fade_in)((fade_in=clamp(round(x; digits=2), 0.0, max(0.0, clip.dur - clip.fade_out)),))),
      _insp_slider_row(v, "Fade out", :fade_out, clip.fade_out, 0.0, fade_top(clip.fade_out); off=locked, default=0.0,
        format=_seconds, set=x -> live(:fade_out)((fade_out=clamp(round(x; digits=2), 0.0, max(0.0, clip.dur - clip.fade_in)),)))))

  # Sound
  if media
    push!(sections,
      _insp_section(v, "Sound",
        _insp_slider_row(v, "Volume", :gain, clip.gain_db, -30.0, 12.0; off=locked, default=0.0,
          format=_decibels, set=x -> live(:gain)((gain_db=abs(x) < 0.4 ? 0.0 : round(x; digits=1),)))))
  end

  # Look: how and where a picture or words show in the frame
  if clip.kind != :audio
    look_rows = Any[
      _insp_slider_row(v, "Opacity", :opacity, clip.opacity, 0.0, 1.0; off=locked, default=1.0,
        format=_percent, set=x -> live(:opacity)((opacity=round(x; digits=2),))),
      _insp_slider_row(v, "Scale", :scale, clip.scale, 0.1, 3.0; off=locked, default=1.0,
        format=_percent, set=x -> live(:scale)((scale=abs(x - 1.0) < 0.02 ? 1.0 : round(x; digits=2),))),
    ]
    if clip.kind == :captions
      push!(look_rows,
        _insp_row(v, "Place",
          _segmented(v, :insp_cap_pos, [(st, uppercasefirst(st)) for st in ("top", "middle", "bottom")],
                     clip.caption_style; off=locked, act=st -> set_clip_prop!(v, cid; caption_style=st))))
    else
      moved = clip.pos isa Tuple{Real,Real}
      push!(look_rows,
        Row(width(grow=grow), child_gap=6px, Alignment.Start, padding(0px, 3px),
          Box(width(INSP_LABEL_W), height(22px), Alignment.Start, words("Position", 11px; color=t.dim)),
          _pos_grid(v, clip, cut; off=locked),
          Column(width(grow=grow), child_gap=7px, Alignment.Start,
            (moved ? (words("Moved by hand", 10.5px; color=t.dim),
                      Text("x $(round(Int, clip.pos[1]))  y $(round(Int, clip.pos[2]))", size=11px, family=t.mono, color=t.text, wrap=WrapMode.none),
                      _pill_btn(v, :insp_pos_reset, "Centre"; off=locked, tip="Click to put it in the middle",
                                act=_ -> set_clip_prop!(v, cid; pos="center"))) :
                     (words(replace(clip.pos isa AbstractString && !isempty(strip(clip.pos)) ? clip.pos : "center", "-" => " "), 10.5px; color=t.dim),))...)))
    end
    if clip.kind == :video || clip.kind == :image
      push!(look_rows,
        _insp_row(v, "Fit",
          _segmented(v, :insp_fit, [("cover", "Fill the frame"), ("contain", "Show it all")], clip.fit;
                     off=locked, act=f -> set_clip_prop!(v, cid; fit=f),
                     tips=Dict("cover" => "Cut the edges so the picture fills the frame",
                               "contain" => "Show the whole picture, with bars at its sides"))))
    end
    push!(sections, _insp_section(v, "Look", look_rows...))
  end

  # Colour: changes to a picture's colours and sharpness
  if clip.kind == :video || clip.kind == :image
    fx_row(name, key, default, lo, hi, format) = begin
      cur = get(clip.fx, key, default)
      _insp_slider_row(v, name, (:fx, key), cur, lo, hi; off=locked, default=default, format=format,
        set=x -> begin
          fx = copy(clip.fx)
          val = round(x; digits=2)
          abs(val - default) < 0.01 ? delete!(fx, key) : (fx[key] = val)
          live((:fx, key))((fx=fx,))
        end)
    end
    signed(x) = (x < 0 ? "−" : "+") * Cuts.format_num(abs(round(x; digits=2)))
    push!(sections,
      _insp_section(v, "Colour",
        fx_row("Brightness", "brightness", 0.0, -1.0, 1.0, signed),
        fx_row("Contrast", "contrast", 1.0, 0.0, 3.0, _percent),
        fx_row("Saturation", "saturation", 1.0, 0.0, 3.0, _percent),
        fx_row("Blur", "blur", 0.0, 0.0, 30.0, x -> "$(round(Int, x)) px");
        tools=isempty(clip.fx) ? () : (_pill_btn(v, :insp_fx_reset, "Reset all"; off=locked,
                                                tip="Click to put every colour change back",
                                                act=_ -> reset_clip_fx!(v, cid)),)))
  end

  # Words: what a title says and how it looks
  if clip.kind == :text
    text_inp = _text_input!(v, :insp_text; placeholder="Title text…", font_size=12px)
    if !v.text_edit_was_focused && (v.text_edit_clip != cid || v.text_edit_ver != doc.version)
      text_inp.text = clip.text
      text_inp.cursor = text_inp.anchor = length(text_inp.text)
      v.text_edit_clip = cid
      v.text_edit_ver = doc.version
    end
    weight_now = clip.font_weight >= 650 ? 700 : clip.font_weight >= 450 ? 500 : 400
    push!(sections,
      _insp_section(v, "Words",
        Row(width(grow=grow), height(30px), Alignment.Center, _input_box(v, text_inp; h=26px)),
        _insp_slider_row(v, "Size", :font_size, clip.font_size, 8.0, 240.0; off=locked, default=48.0,
          format=x -> "$(round(Int, x)) px", set=x -> live(:font_size)((font_size=round(x),))),
        _insp_row(v, "Weight",
          _segmented(v, :insp_weight, [(400, "Regular"), (500, "Medium"), (700, "Bold")], weight_now;
                     off=locked, act=wt -> set_clip_prop!(v, cid; font_weight=wt))),
        _insp_row(v, "Align",
          _segmented(v, :insp_align, [("left", "text-left"), ("center", "text-center"), ("right", "text-right")],
                     clip.align; icons=true, off=locked, act=a -> set_clip_prop!(v, cid; align=a),
                     tips=Dict("left" => "Line the words up at the left", "center" => "Put the words in the middle",
                               "right" => "Line the words up at the right"))),
        _insp_row(v, "Colour",
          _swatch_row(v, :insp_tcol, "text-colours", TEXT_COLOR_SWATCHES, clip.color; off=locked,
                      pick=hex -> set_clip_prop!(v, cid; color=hex),
                      apply=(doc, hex) -> Commands.set_prop!(doc, cid; color=hex))),
        _insp_row(v, "Behind",
          _swatch_row(v, :insp_tbg, "text-behind", TEXT_BG_SWATCHES, clip.bg; off=locked,
                      pick=hex -> set_clip_prop!(v, cid; bg=hex),
                      apply=(doc, hex) -> Commands.set_prop!(doc, cid; bg=hex)))))
  end

  # Captions: their size, and each line, which a click goes to
  if clip.kind == :captions
    cues = Export._clip_cues(clip, base_dir(v))
    cue_rows = Any[]
    for (ci, cue) in enumerate(cues)
      abs_t = clip.at + cue.start
      ts = Cuts.format_time(abs_t)
      is_now = v.clock.playhead >= abs_t - 1e-6 && v.clock.playhead < clip.at + cue.stop
      push!(cue_rows,
        press!(v, (:insp_cue, ci); tip="Seek to $ts",
               act=_ -> begin
                 Playback.seek!(v.clock, abs_t, doc.cut)
                 Playback.sync!(v.pool, doc.cut, v.clock; base_dir=base_dir(v))
                 redraw_in!(v, 0)
               end) do hovered
          bg = is_now ? faded(t.accent, 0.2) : (hovered ? t.hover : CLEAR)
          Row(width(grow=grow), padding(5px, 4px), child_gap=6px, Alignment.Start, radius(4px),
              background(bg),
            # In a Box, so the time is only as wide as its digits: a bare Text in a Row grows
            Box(Text(ts, size=10px, family=t.mono, color=is_now ? t.accent : t.dim, wrap=WrapMode.none)),
            Box(width(grow=grow), Alignment.Start,
              Text(cue.text, size=10.5px, color=t.text, wrap=WrapMode.words)))
        end)
    end
    cue_box = if isempty(cue_rows)
      words("No caption cues.", 10.5px; color=t.dim)
    else
      cue_w = max(140.0, _side_inner_w(v) - 18.0)
      cscroll = get!(() -> Scroll(width(grow=grow), height(max=180px)), v.parts, :insp_cue_scroll)
      reuse!(cscroll, Column(width(px(cue_w)), child_gap=2px, Alignment.Start, cue_rows...))
    end
    push!(sections,
      _insp_section(v, "Captions",
        _insp_slider_row(v, "Size", :cap_size, clip.font_size, 8.0, 160.0; off=locked, default=48.0,
          format=x -> "$(round(Int, x)) px", set=x -> live(:cap_size)((font_size=round(x),))),
        _insp_kv(v, "Lines", "$(length(cues))"),
        cue_box))
  end

  _insp_sections(v, sections)
end

"How wide the panel at the right is, less the edge at its left that makes it wider"
_card_w(v::VideoView) = max(SIDE_MIN_W, v.side_width) - SIDE_EDGE_W

"Usable content width inside the right side panel: the card less its border and the room at the sides of its body"
_side_inner_w(v::VideoView) = max(180.0, _card_w(v) - 2.0 - 24.0)

"Render the Inspector tab (Project Settings when 0 or >1 clips selected; Clip Inspector when 1 clip selected)."
function describe_inspector_panel(v::VideoView)
  doc = load!(v)
  sel = _single_selected_clip(v, doc)
  sel === nothing ? _describe_project_inspector(v, doc) : _describe_clip_inspector(v, doc, sel)
end

# --- Collapsible & resizable right side panel container ------------------------------

"""
The panel at the right (`:media`, `:transcript`, `:inspector`, or nothing for
`:none`): a card with round corners that lies over the right of the stage, as
SolidCraft's panels lie over the design. It's as tall as what it shows, and at
most as tall as the stage less the gaps: past that its body scrolls. Its left
edge makes it wider.
"""
function describe_side_panel(v::VideoView)
  v.side_tab == :none && return nothing
  load!(v)
  t = theme(v)
  tab = v.side_tab
  title, icon = tab == :media ? ("Media", "collection-play") :
                tab == :transcript ? ("Transcript", "card-text") : ("Inspector", "sliders")
  body = tab == :media ? describe_media_panel(v) :
         tab == :transcript ? describe_transcript_panel(v) : describe_inspector_panel(v)

  edge = get!(() -> SideEdge(of=v), v.parts, :side_edge)
  edge.of = v
  card_w = _card_w(v)
  # The stage's height, from its last frame, less the gaps, the heading, its line and the card's border
  room = max(120.0, v.viewer_area[4] - 2PANEL_GAP - PANEL_HEAD_H - 3.0)

  card = part!(OverlayCard, v, :side_card)
  card.look = () -> Column(width(px(card_w)), panel_look(t)..., clip=true, Alignment.Start,
    Row(width(grow=grow), height(px(PANEL_HEAD_H)), padding(0px, 7px, 0px, 12px), child_gap=8px, Alignment.Center,
        border(1px, :solid, faded(t.line, 0.7))[:bottom],
      Icon(icon, size=15px, color=t.text),
      Box(width(grow=grow), Alignment.Start, words(title, 13.5px; color=t.text, weight="Semibold")),
      _icon_btn(v, :side_close, "x-lg"; h=26px, pad_x=7px, icon_size=12px, tip="Close panel",
                act=_ -> (v.side_tab = :none; _sync_text_inputs!(v); redraw_in!(v, 0)))),
    # Each tab keeps how far it was scrolled
    Scroll(width(grow=grow), height(max=px(room)), key=(:side, tab),
      Column(width(px(card_w - 2.0)), padding(12px, 10px), Alignment.Start, body)))

  Row(width(grow=grow), padding(px(PANEL_GAP), px(PANEL_GAP), px(PANEL_GAP), 0px), justify=Alignment.End, Alignment.Start,
    edge, card)
end

# --- Full Export Sheet Overlay -------------------------------------------------------

"Render the floating Export sheet overlay when `v.export_open == true`."
function describe_export_sheet(v::VideoView)
  v.export_open || return nothing
  doc = load!(v)
  t = theme(v)

  out_inp = _text_input!(v, :export_out_input; placeholder="exports/output.mp4", font_size=12px)
  w = window_of(v)
  out_focused = w !== nothing && w.focus === out_inp
  if !out_focused && isempty(strip(v.export_out))
    v.export_out = default_export_path(v, v.export_preset)
  end
  if v.export_out != v.export_out_synced
    out_inp.text = v.export_out
    out_inp.cursor = out_inp.anchor = length(out_inp.text)
    v.export_out_synced = v.export_out
  end

  card = part!(OverlayCard, v, :export_sheet)
  card.look = () -> begin
    job = v.export_job
    running = job !== nothing && !job.done
    has_work = doc.cut.work !== nothing
    use_work = v.export_work_only && has_work

    preset_btn(p::String, lbl::String) = _pill_btn(
      v, (:exp_preset, p), lbl; h=26px, pad_x=8px, grow_w=true,
      on=(v.export_preset == p), off=running,
      act=_ -> set_export_preset!(v, p),
    )

    t0, t1 = Export.export_range(doc.cut; work_only=use_work)
    scope_desc = if v.export_preset == "png"
      "Still frame at $(Cuts.format_time(v.clock.playhead))"
    else
      "$(Cuts.format_time(t0)) .. $(Cuts.format_time(t1)) ($(Cuts.format_dur(max(0.0, t1 - t0))))"
    end

    progress_section = if running
      pct = round(Int, clamp(job.progress, 0.0, 1.0) * 100)
      (Column(width(grow=grow), padding(8px), child_gap=6px, Alignment.Start, radius(6px),
              background(faded(t.accent, 0.1)), border(1px, :solid, faded(t.accent, 0.35)),
         Row(width(grow=grow), Alignment.Center,
           words("Exporting $(uppercase(job.preset))…", 11px; color=t.text, weight="Medium"),
           Box(width(grow=grow)),
           Text("$(pct)%", size=11px, family=t.mono, color=t.accent, wrap=WrapMode.none)),
         _progress_bar(v, job.progress, 344.0; h=7px)),)
    elseif job !== nothing && job.done
      if job.ok
        green_col = dark(t) ? colorant"rgb(74,222,128)" : colorant"rgb(22,163,74)"
        rel_out = _relative_display_path(v, job.out_path)
        (Box(width(grow=grow), padding(8px, 6px), radius(6px),
             background(faded(green_col, 0.14)), border(1px, :solid, faded(green_col, 0.45)),
             Alignment.Start,
           Text("Exported to $rel_out", size=11.5px, color=green_col, wrap=WrapMode.words)),)
      else
        red_col = dark(t) ? colorant"rgb(248,113,113)" : colorant"rgb(220,38,38)"
        (Box(width(grow=grow), padding(8px, 6px), radius(6px),
             background(faded(red_col, 0.14)), border(1px, :solid, faded(red_col, 0.45)),
             Alignment.Start,
           Text("Export failed: $(job.problem)", size=11.5px, color=red_col, wrap=WrapMode.words)),)
      end
    else
      ()
    end

    Column(width(390px), padding(14px), child_gap=10px, Alignment.Start, radius(10px),
           background(t.surface), border(1px, :solid, t.line),
           shadow(0, 8, 24, RGBA(0, 0, 0, dark(t) ? 0.5 : 0.18)),
      Row(width(grow=grow), Alignment.Center,
        Box(width(grow=grow), Alignment.Start, words("Export Project", 13.5px; color=t.text, weight="Semibold")),
        _icon_btn(v, :exp_close_x, "x-lg"; h=22px, pad_x=6px, icon_size=11px, tip="Close (Esc)",
                  act=_ -> (v.export_open = false; _sync_text_inputs!(v); redraw_in!(v, 0)))),
      Box(width(grow=grow), height(1px), background(t.line)),
      words("FORMAT", 10px; color=t.dim, weight="Semibold"),
      Column(width(grow=grow), child_gap=4px, Alignment.Start,
        Row(width(grow=grow), child_gap=4px, (preset_btn(p, l) for (p, l) in EXPORT_PRESET_UI[1:3])...),
        Row(width(grow=grow), child_gap=4px, (preset_btn(p, l) for (p, l) in EXPORT_PRESET_UI[4:6])...)),
      words("RANGE", 10px; color=t.dim, weight="Semibold"),
      Row(width(grow=grow), child_gap=5px, Alignment.Center,
        _pill_btn(v, :exp_scope_full, "Full timeline"; h=25px, grow_w=true,
                  on=!use_work, off=running,
                  act=_ -> (v.export_work_only = false; redraw_in!(v, 0))),
        _pill_btn(v, :exp_scope_work, "Work range"; h=25px, grow_w=true,
                  on=use_work, off=(running || !has_work),
                  tip=has_work ? "Export work range only" : "Set work range with I / O first",
                  act=_ -> (v.export_work_only = true; redraw_in!(v, 0)))),
      words(scope_desc, 11px; color=t.dim),
      words("OUTPUT PATH", 10px; color=t.dim, weight="Semibold"),
      _input_box(v, out_inp; h=28px),
      progress_section...,
      Row(width(grow=grow), child_gap=6px, justify=Alignment.End,
        _toolbar_btn(v, :exp_close_btn, "Close";
                     act=_ -> (v.export_open = false; _sync_text_inputs!(v); redraw_in!(v, 0))),
        (running ? (
          _toolbar_btn(v, :exp_cancel, "Cancel";
                       act=_ -> (Export.cancel!(job); redraw_in!(v, 0))),
        ) : (
          _toolbar_btn(v, :exp_start, "Start Export"; strong=true,
                       act=_ -> start_export_job!(v)),
        ))...))
  end

  Box(width(grow=grow), height(grow=grow), padding(16px), Alignment.Start, justify=Alignment.End, card)
end

function describe_readonly(v::VideoView)
  h_prop = v.fill ? height(grow=grow) : height(v.height)
  Column(width(grow=grow), h_prop, Alignment.Start,
    _viewer_node!(v),
    describe_transport(v))
end

# --- top-level describe --------------------------------------------------------------

describe(v::VideoView) = begin
  load!(v)
  # Where the folder's files show elsewhere, the Media panel has no tab, so it can't stay open
  v.side_tab == :media && media_elsewhere(v) && (v.side_tab = :none)
  needs_tick = tick!(v)
  if needs_tick
    redraw_in!(v, v.clock.playing ? 1.0 / 60.0 : 0.05)
  elseif !isempty(v.status_msg) && time() < v.status_until
    redraw_in!(v, max(0.05, v.status_until - time() + 0.02))
  end

  if !v.readonly && !v.focused_once && window_of(v) !== nothing
    v.focused_once = true
    focus(v)
  end

  v.readonly && return describe_readonly(v)

  t = theme(v)
  h_prop = v.fill ? height(grow=grow) : height(v.height)
  warn_bar = describe_warnings(v)
  side = describe_side_panel(v)
  toasts = describe_toasts(v)
  sheet = describe_export_sheet(v)

  main_col = Column(width(grow=grow), h_prop, Alignment.Start, background(t.surface),
    describe_topbar(v),
    (warn_bar === nothing ? () : (warn_bar,))...,
    # The panel at the right lies over the stage, and the video fits in the room left of it: see `viewer_comp_rect`
    Stack(width(grow=grow), height(grow=grow), Alignment.Start,
      _viewer_node!(v),
      (side === nothing ? () : (side,))...,
      (toasts === nothing ? () : (toasts,))...),
    describe_transport(v),
    part!(() -> TimelineEdge(of=v), v, :timeline_edge),
    describe_timeline_toolbar(v),
    Box(width(grow=grow), height(1px), background(t.line)),
    _timeline_node!(v))

  sheet === nothing ? main_col : Stack(width(grow=grow), h_prop, Alignment.Start, main_col, sheet)
end

export VideoView, ViewerCanvas, TimelineCanvas,
       load!, edited, save!, reload!, tick!, poll_background!, pause!, close!, base_dir,
       file_part, corner_room, button_line, edge_rounds,
       ordered_tracks, time_to_x, x_to_time, snap_time, hit_timeline, stack_levels, clip_band, open_clip, viewer_comp_rect,
       describe_side_panel, describe_media_panel, describe_transcript_panel,
       describe_inspector_panel, describe_export_sheet,
       refresh_media_bin!, add_media_to_timeline!, select_media_uses!, transcribe_media!, transcribe_all!,
       cut_transcript_phrase!, generate_captions_from_transcript!,
       set_project_settings!, set_clip_prop!, set_clip_fx!, reset_clip_fx!,
       apply_inspector_text!, apply_project_bg!,
       default_export_path, set_export_preset!, start_export_job!
