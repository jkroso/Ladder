# Core interactive UI for Ladder's `.cut` non-destructive video editor:
# top bar, aspect-preserving Skia composition viewer, transport bar,
# interactive multi-track Skia timeline, keyboard shortcuts, and file drop.
#
#     VideoView(path="demo.cut")
#
# Task 8 expands `describe_side_panel(v)` and `describe_export_sheet(v)` with
# full Media, Transcript, Inspector, and Export controls; Task 9 wires the
# chrome hooks (`file_part`, `corner_room`, `button_line`, `edge_rounds`) into
# Ladder's main window.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Window Keys KeyPress KeyRelease MouseMove Typed onkey onmouse onscroll onfiledrop flt
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode Image Text TextAlign width height GrowType Alignment radius ConcreteRect SemanticUI WrapMode describe window_of focus theme handled draw rect cursor redraw_in! MouseScroll with_clip ishovered show_tooltip! hide_tooltip! drag_window! skia_font TextInput
@use Colors: Colorant, RGBA, RGB, @colorant_str, red, green, blue, alpha
@use Printf: @sprintf
@use Skia
@use "./cut" => Cuts
@use "./commands" => Commands
@use "./media" => Media
@use "./compose" => Compose
@use "./export" => Export
@use "./playback" => Playback

# --- layout & colour constants -------------------------------------------------------

const grow = GrowType.Grow
const CLEAR = RGBA(0.0, 0.0, 0.0, 0.0)

const TOPBAR_H = 40px
const TRANSPORT_H = 36px
const TIMELINE_BAR_H = 32px

const LANE_HEADER_W = 54.0
const RULER_H = 24.0
const LANE_H = 34.0
const TRIM_EDGE_PX = 6.0
const MIN_PX_PER_SEC = 10.0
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
end

describe(p::Press) = (ishovered(p) || (p.quiet = false); p.look(ishovered(p)))
cursor(::Press) = :hand

onkey(p::Press, e::KeyPress{Keys.mouse_left}) = begin
  p.quiet = true
  hide_tooltip!(e.window)
  p.act === nothing || p.act(e)
  handled
end
onkey(p::Press, e::KeyPress{Keys.mouse_right}) = begin
  hide_tooltip!(e.window)
  p.other === nothing || p.other(e)
  handled
end
onkey(::Press, ::KeyRelease{Keys.mouse_left}) = nothing

const TIP_INK = colorant"rgb(236,236,238)"
tip_label(s, t=theme()) = Box(padding(8px, 5px), Text(String(s), size=11.5px, family=t.family, color=TIP_INK, wrap=WrapMode.none))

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

describe(g::Grip) = Box(width(grow=grow), height(28px), Alignment.Start, g.inside)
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
  h = v === nothing ? 220.0 : clamp(Float64(v.timeline_h), 110.0, 520.0)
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
  side_width::Float64 = 240.0
  px_per_sec::Float64 = 60.0
  scroll_x::Float64 = 0.0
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
function press!(look, v::VideoView, key; act=nothing, other=nothing, tip="")
  p = part!(Press, v, key)
  p.look, p.act, p.other, p.tip = look, act, other, tip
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

base_dir(v::VideoView)::String = isempty(v.path) ? pwd() : dirname(abspath(v.path))

function file_part(v::VideoView, room, ground)
  t = theme(v)
  name = isempty(v.path) ? "Untitled.cut" : basename(v.path)
  label = edited(v) ? "$name — edited" : name
  words(label, 12.5px; color=t.text, weight="Medium")
end

corner_room(::VideoView) = 0px
button_line(::VideoView) = nothing
edge_rounds(::VideoView) = nothing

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

"Save the document to disk, updating `disk_mtime` and showing a brief toast."
function save!(v::VideoView)::Bool
  v.readonly && return false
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

"Cached media probe helper keyed by absolute file path."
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
  info !== nothing && (v.media_cache[p] = info)
  info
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
      Media.waveform(abs_path; bins=200, cache_dir=cdir)
    catch
      zeros(Float32, 200)
    end
    lock(v.waveform_lock) do
      push!(v.waveform_inbox, abs_path => peaks)
    end
  end
  redraw_in!(v, 0.05)
  nothing
end

"""
Advance playback clock, synchronize the `ClipPool`, poll transcriptions,
waveforms, and export jobs. Returns `true` when another frame should be scheduled.
"""
function tick!(v::VideoView)::Bool
  doc = load!(v)
  _drain_waveforms!(v)
  Playback.tick!(v.clock, doc.cut)
  Playback.sync!(v.pool, doc.cut, v.clock; base_dir=base_dir(v))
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

  playing = v.clock.playing
  transcribing = !isempty(v.transcripts.active)
  exporting = v.export_job !== nothing && !v.export_job.done
  buffering = any(cp -> !Playback.failed(cp) && !Playback.ready(cp), values(v.pool.players))
  pending_wf = _has_pending_waveforms(v)

  playing || transcribing || exporting || buffering || pending_wf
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
Hit-test window point `(px_x, px_y)` against timeline rectangle `r = (x, y, w, h)`.
Returns `:ruler`, `(:trim_in, clip_id)`, `(:trim_out, clip_id)`, `(:clip, clip_id)`,
`(:track_bg, track_name)`, or `:none`.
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

  # Iterate in reverse so later/topmost overlapping clip wins hit-testing
  for i in length(doc.cut.clips):-1:1
    c = doc.cut.clips[i]
    c.track == trk || continue
    cx0 = time_to_x(v, c.at, track_x0)
    cx1 = time_to_x(v, Cuts.clip_end(c), track_x0)
    cw = cx1 - cx0
    if x >= cx0 - 2.0 && x <= cx1 + 2.0
      edge = min(TRIM_EDGE_PX, max(2.0, cw * 0.25))
      if cw >= 6.0 && x <= cx0 + edge
        return (:trim_in, c.id)
      elseif cw >= 6.0 && x >= cx1 - edge
        return (:trim_out, c.id)
      elseif x >= cx0 && x <= cx1
        return (:clip, c.id)
      end
    end
  end

  (:track_bg, trk)
end

"Compute aspect-preserving letterboxed composition rect inside viewer rect `r`."
function viewer_comp_rect(v::VideoView, r::NTuple{4,Float64})::NTuple{4,Float64}
  rx, ry, rw, rh = r
  pad = VIEWER_PAD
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
  kind in (:viewer_pos, :move, :trim_in, :trim_out, :slip) || return cut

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
  v.px_per_sec = clamp(v.px_per_sec * Float64(factor), MIN_PX_PER_SEC, MAX_PX_PER_SEC)
  redraw_in!(v, 0)
  v.px_per_sec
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
    set_status!(v, "Added $(length(added)) clip(s)")
    redraw_in!(v, 0)
  end
  nothing
end

onfiledrop(v::VideoView, w::Window, paths) = drop_files!(v, paths)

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
  blob = Skia.sk_textblob_make_from_string(s, font_raw, Skia.SK_TEXT_ENCODING_UTF8)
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

"Draw the video preview stage and composition into rectangle `r = (x, y, w, h)`."
function draw_viewer!(canvas::Ptr{Skia.sk_canvas_t}, v::VideoView, r::NTuple{4,Float64})
  rx, ry, rw, rh = r
  (canvas == C_NULL || rw <= 0.0 || rh <= 0.0) && return nothing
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
      if sel_clip !== nothing
        _sk_stroke_rect(canvas, paint, cx + 1.0, cy + 1.0, max(0.0, cw - 2.0), max(0.0, ch - 2.0), SELECT_BLUE_U32, 2.0)
        # Corner handles
        hs = 6.0
        for (hx, hy) in ((cx, cy), (cx + cw - hs, cy), (cx, cy + ch - hs), (cx + cw - hs, cy + ch - hs))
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
  _update_viewer_drag!(v, num(e.position[1]), num(e.position[2])) ? handled : nothing
end

onkey(c::ViewerCanvas, ::KeyRelease{Keys.mouse_left}) = begin
  v = c.of
  v === nothing && return nothing
  _finish_drag!(v)
  handled
end

# --- TimelineCanvas Skia draw & interaction ------------------------------------------

const RULER_STEPS = (0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0)

function _ruler_step(px_per_sec::Float64)::Float64
  for s in RULER_STEPS
    s * px_per_sec >= 56.0 && return s
  end
  300.0
end

function _clip_display_label(c::Cuts.Clip)::String
  if c.kind == :text && !isempty(strip(c.text))
    s = replace(strip(c.text), r"\s+" => " ")
    return length(s) > 28 ? first(s, 27) * "…" : s
  elseif !isempty(strip(c.src))
    return basename(c.src)
  elseif !isempty(strip(c.id))
    return c.id
  end
  String(c.kind)
end

"Draw waveform peak bars inside clip rectangle `(x0, y0, w, h)` using cached peaks."
function _draw_clip_waveform!(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                              v::VideoView, clip::Cuts.Clip,
                              x0::Float64, y0::Float64, w::Float64, h::Float64)
  (w < 4.0 || h < 8.0 || isempty(clip.src)) && return nothing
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
  mid_y = y0 + h * 0.62
  max_amp = h * 0.34
  wf_col = clip.on ? 0x55ffffff : 0x28ffffff

  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
  Skia.sk_paint_set_color(paint, wf_col)

  for i in 0:(n_bars - 1)
    frac = n_bars == 1 ? 0.5 : i / (n_bars - 1)
    u = u0 + frac * (u1 - u0)
    b = clamp(round(Int, u * (nbins - 1)) + 1, 1, nbins)
    amp = Float64(peaks[b])
    bar_h = max(1.0, amp * max_amp * 2.0)
    bx = x0 + i * step_px
    by = mid_y - bar_h * 0.5
    r = Ref(Skia.sk_rect_t(Float32(bx), Float32(by), Float32(bx + 1.8), Float32(by + bar_h)))
    Skia.sk_canvas_draw_rect(canvas, r, paint)
  end
  nothing
end

"Draw fade-in and fade-out translucent diagonal ramps inside a clip rect."
function _draw_clip_fades!(canvas::Ptr{Skia.sk_canvas_t}, paint::Ptr{Skia.sk_paint_t},
                           v::VideoView, clip::Cuts.Clip,
                           cx0::Float64, cy0::Float64, cw::Float64, ch::Float64)
  if clip.fade_in > 1e-4
    fw = min(cw, clip.fade_in * v.px_per_sec)
    if fw >= 2.0
      path = Skia.sk_path_new()
      try
        Skia.sk_path_move_to(path, Float32(cx0), Float32(cy0))
        Skia.sk_path_line_to(path, Float32(cx0 + fw), Float32(cy0))
        Skia.sk_path_line_to(path, Float32(cx0), Float32(cy0 + ch))
        Skia.sk_path_close(path)
        Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
        Skia.sk_paint_set_color(paint, 0x38000000)
        Skia.sk_canvas_draw_path(canvas, path, paint)
      finally
        Skia.sk_path_delete(path)
      end
    end
  end
  if clip.fade_out > 1e-4
    fw = min(cw, clip.fade_out * v.px_per_sec)
    if fw >= 2.0
      cx1 = cx0 + cw
      path = Skia.sk_path_new()
      try
        Skia.sk_path_move_to(path, Float32(cx1 - fw), Float32(cy0))
        Skia.sk_path_line_to(path, Float32(cx1), Float32(cy0))
        Skia.sk_path_line_to(path, Float32(cx1), Float32(cy0 + ch))
        Skia.sk_path_close(path)
        Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
        Skia.sk_paint_set_color(paint, 0x38000000)
        Skia.sk_canvas_draw_path(canvas, path, paint)
      finally
        Skia.sk_path_delete(path)
      end
    end
  end
  nothing
end

"Draw the full multi-track timeline onto `canvas` inside `r = (x, y, w, h)`."
function draw_timeline!(canvas::Ptr{Skia.sk_canvas_t}, v::VideoView, r::NTuple{4,Float64})
  rx, ry, rw, rh = r
  (canvas == C_NULL || rw <= 0.0 || rh <= 0.0) && return nothing
  v.timeline_area = r

  doc = load!(v)
  cut = _preview_cut(v, doc.cut)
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

      # Work-range highlight bar on ruler
      if cut.work !== nothing
        wx0 = clamp(time_to_x(v, cut.work[1], track_x0), track_x0, rx + rw)
        wx1 = clamp(time_to_x(v, cut.work[2], track_x0), track_x0, rx + rw)
        if wx1 > wx0
          _sk_fill_rect(canvas, paint, wx0, ry + RULER_H - 6.0, wx1 - wx0, 6.0, 0x663b82f6)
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
            _sk_text(canvas, paint, font_sm, Cuts.format_time(t_cur), tx + 3.0, ry + 12.0, text_dim)
          end
          t_cur += step
        end

        # Markers on ruler
        for m in cut.markers
          mx = time_to_x(v, m.at, track_x0)
          (mx < track_x0 - 60.0 || mx > rx + rw + 20.0) && continue
          mc = isempty(m.color) ? DEFAULT_MARKER_U32 : Compose._rgba_to_skcolor(Compose.parse_hex_rgba(m.color, (0xf5, 0x9e, 0x0b, 0xff)))
          # Small flag diamond/triangle
          flag = Skia.sk_path_new()
          try
            Skia.sk_path_move_to(flag, Float32(mx), Float32(ry + RULER_H - 1.0))
            Skia.sk_path_line_to(flag, Float32(mx - 4.0), Float32(ry + RULER_H - 8.0))
            Skia.sk_path_line_to(flag, Float32(mx + 4.0), Float32(ry + RULER_H - 8.0))
            Skia.sk_path_close(flag)
            Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
            Skia.sk_paint_set_color(paint, mc)
            Skia.sk_canvas_draw_path(canvas, flag, paint)
          finally
            Skia.sk_path_delete(flag)
          end
          !isempty(m.label) && _sk_text(canvas, paint, font_sm, m.label, mx + 6.0, ry + RULER_H - 3.0, mc)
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
        sel_set = Set(v.selected)

        for clip in cut.clips
          row = get(track_row, clip.track, 0)
          row == 0 && continue
          ly = ry + RULER_H + (row - 1) * LANE_H
          cy0 = ly + 3.0
          ch = LANE_H - 6.0

          cx0 = time_to_x(v, clip.at, track_x0)
          cx1 = time_to_x(v, Cuts.clip_end(clip), track_x0)
          cw = max(2.0, cx1 - cx0)
          (cx1 < track_x0 || cx0 > rx + rw) && continue

          base_col = _clip_fill_u32(clip.kind)
          fill_col = clip.on ? base_col : _with_alpha(base_col, 0.38)
          _sk_round_rect(canvas, paint, cx0, cy0, cw, ch, 5.0, fill_col)

          # Clip inner details (waveform, fades, label) clipped to clip rect
          Skia.sk_canvas_save(canvas)
          try
            c_clip = Ref(Skia.sk_rect_t(Float32(cx0 + 1.0), Float32(cy0), Float32(cx0 + cw - 1.0), Float32(cy0 + ch)))
            Skia.sk_canvas_clip_rect_with_operation(canvas, c_clip, Skia.SK_CLIP_OP_INTERSECT, true)

            if (clip.kind == :audio || (clip.kind == :video && !clip.muted)) && !isempty(clip.src)
              _draw_clip_waveform!(canvas, paint, v, clip, cx0, cy0, cw, ch)
            end

            _draw_clip_fades!(canvas, paint, v, clip, cx0, cy0, cw, ch)

            if cw >= 18.0
              lbl = _clip_display_label(clip)
              if clip.lock
                lbl = "🔒 " * lbl
              end
              lbl_col = clip.on ? 0xf2ffffff : 0x88ffffff
              _sk_text(canvas, paint, font_lbl, lbl, cx0 + 6.0, cy0 + 13.0, lbl_col)
            end
          finally
            Skia.sk_canvas_restore(canvas)
          end

          # Border (bright crisp outline when selected, subtle edge otherwise)
          is_sel = clip.id in sel_set
          is_hov = (v.hover_hit isa Tuple && length(v.hover_hit) == 2 && v.hover_hit[2] == clip.id)
          if (is_sel || is_hov) && !clip.lock && cw >= 16.0
            bar_col = (v.hover_hit isa Tuple && v.hover_hit[1] == :trim_in && v.hover_hit[2] == clip.id) ? 0xe6ffffff : 0x88ffffff
            _sk_round_rect(canvas, paint, cx0 + 2.5, cy0 + 6.0, 2.5, max(4.0, ch - 12.0), 1.25, bar_col)
            bar_col_r = (v.hover_hit isa Tuple && v.hover_hit[1] == :trim_out && v.hover_hit[2] == clip.id) ? 0xe6ffffff : 0x88ffffff
            _sk_round_rect(canvas, paint, cx0 + cw - 5.0, cy0 + 6.0, 2.5, max(4.0, ch - 12.0), 1.25, bar_col_r)
          end
          if is_sel
            _sk_round_rect(canvas, paint, cx0 + 0.5, cy0 + 0.5, max(1.0, cw - 1.0), ch - 1.0, 5.0, 0xffffffff; stroke_w=2.0)
          else
            _sk_round_rect(canvas, paint, cx0 + 0.5, cy0 + 0.5, max(1.0, cw - 1.0), ch - 1.0, 5.0, 0x33000000; stroke_w=1.0)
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
  r = (num(ui.left), num(ui.top), max(num(ui.width), 1.0), max(num(ui.height), 1.0))
  draw_timeline!(ctx, v, r)
end

cursor(tl::TimelineCanvas) = begin
  v = tl.of
  v === nothing && return :arrow
  if v.drag !== nothing
    return v.drag.kind in (:trim_in, :trim_out) ? :resize_x : :hand
  end
  h = v.hover_hit
  if h == :ruler
    return :hand
  elseif h isa Tuple
    h[1] in (:trim_in, :trim_out) && return :resize_x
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
  no_snap = Keys.cmd in w.keys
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
  v.hover_hit = hit_timeline(v, mx, my, v.timeline_area)
  v.drag === nothing && return nothing
  if !(Keys.mouse_left in e.window.keys)
    _finish_drag!(v)
    return handled
  end
  _update_timeline_drag!(v, mx, my, e.window) ? handled : nothing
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
  if Keys.cmd in e.window.keys
    track_x0 = v.timeline_area[1] + LANE_HEADER_W
    mx = max(num(e.window.mouse[1]), track_x0)
    anchor_t = x_to_time(v, mx, track_x0)
    factor = exp(dy * (e.wheel ? 0.15 : 0.02))
    v.px_per_sec = clamp(v.px_per_sec * factor, MIN_PX_PER_SEC, MAX_PX_PER_SEC)
    v.scroll_x = max(0.0, anchor_t - (mx - track_x0) / v.px_per_sec)
  else
    delta_px = abs(dx) > 0.01 ? -dx * 24.0 : -dy * 24.0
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
  if _update_viewer_drag!(v, mx, my) || _update_timeline_drag!(v, mx, my, e.window)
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

onkey(v::VideoView, ev::KeyPress{K}) where K = begin
  # Ignore pure modifier presses & mouse buttons
  K in (Keys.cmd, Keys.shft, Keys.opt, Keys.ctrl, Keys.capslock, Keys.fn,
        Keys.mouse_left, Keys.mouse_right, Keys.mouse_middle,
        Keys.mouse_back, Keys.mouse_forward) && return nothing

  w = ev.window
  doc = load!(v)
  cmd = Keys.cmd in w.keys
  shft = Keys.shft in w.keys
  opt = Keys.opt in w.keys
  ctrl = Keys.ctrl in w.keys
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
    elseif cmd_shft && K == Keys.z && !v.readonly && !in_text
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

function describe_topbar(v::VideoView)
  doc = load!(v)
  t = theme(v)
  bar_bg = t.surface
  corner = max(corner_room(v), 0px)

  grip = part!(Grip, v, :grip)
  r = rect(grip)
  room = r === nothing ? 480px : max(r.width - 12px, 40px)
  toast_visible = !isempty(v.status_msg) && time() < v.status_until
  grip.inside = Row(Alignment.Center, child_gap=10px,
    file_part(v, room, bar_bg),
    (toast_visible ? (
      Box(padding(8px, 3px), radius(5px), background(faded(t.accent, 0.16)),
        words(v.status_msg, 11px; color=t.accent, weight="Medium")),
    ) : ())...)

  tab_btn(sym::Symbol, lbl::String) = _toolbar_btn(
    v, (:side_tab, sym), lbl;
    on=(v.side_tab == sym),
    tip="Toggle $lbl panel",
    act=_ -> (v.side_tab = (v.side_tab == sym ? :none : sym); redraw_in!(v, 0)),
  )

  Row(width(grow=grow), height(TOPBAR_H), padding(8px, 0px), child_gap=4px, Alignment.Center,
      background(bar_bg), border(1px, :solid, t.line)[:bottom],
    (corner > 0px ? (Box(width(corner), height(28px)),) : ())...,
    grip,
    tab_btn(:media, "Media"),
    tab_btn(:transcript, "Transcript"),
    tab_btn(:inspector, "Inspector"),
    Box(width(1px), height(18px), background(t.line)),
    _toolbar_btn(v, :export_btn, "Export"; on=v.export_open, tip="Export video / audio / captions",
                 act=_ -> (v.export_open = !v.export_open; redraw_in!(v, 0))),
    _toolbar_btn(v, :undo_btn, "Undo"; off=!Commands.can_undo(doc), tip="Undo (⌘Z)",
                 act=_ -> undo!(v)),
    _toolbar_btn(v, :redo_btn, "Redo"; off=!Commands.can_redo(doc), tip="Redo (⌘⇧Z)",
                 act=_ -> redo!(v)),
    _toolbar_btn(v, :save_btn, "Save"; strong=edited(v), off=!edited(v), tip="Save (⌘S)",
                 act=_ -> (save!(v); redraw_in!(v, 0))))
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
    _toolbar_btn(v, :t_start, "⏮"; tip="Jump to start", pad_x=7px,
                 act=_ -> (Playback.seek!(v.clock, 0.0, cut); redraw_in!(v, 0))),
    _toolbar_btn(v, :t_prev, "◀"; tip="Previous frame (←)", pad_x=7px,
                 act=_ -> (Playback.step_frames!(v.clock, -1, cut); redraw_in!(v, 0))),
    _toolbar_btn(v, :t_play, v.clock.playing ? "⏸" : "▶";
                 on=v.clock.playing, tip="Play / Pause (Space)", pad_x=10px,
                 act=_ -> (Playback.toggle!(v.clock, cut); redraw_in!(v, 0))),
    _toolbar_btn(v, :t_next, "▶"; tip="Next frame (→)", pad_x=7px,
                 act=_ -> (Playback.step_frames!(v.clock, 1, cut); redraw_in!(v, 0))),
    _toolbar_btn(v, :t_end, "⏭"; tip="Jump to end", pad_x=7px,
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
      _toolbar_btn(v, :t_in, "In"; on=has_work, tip="Set work start (I), right-click to clear",
                   act=_ -> set_work_in!(v), other=_ -> clear_work!(v)),
      _toolbar_btn(v, :t_out, "Out"; on=has_work, tip="Set work end (O), right-click to clear",
                   act=_ -> set_work_out!(v), other=_ -> clear_work!(v)),
    ))...)
end

function describe_timeline_toolbar(v::VideoView)
  t = theme(v)
  has_sel = !isempty(v.selected)
  zoom_lbl = "$(round(Int, v.px_per_sec))px/s"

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
    words(zoom_lbl, 11px; color=t.dim),
    _toolbar_btn(v, :tl_zoom_out, "−"; h=24px, pad_x=8px, tip="Zoom out (⌘-)",
                 act=_ -> zoom_timeline!(v, 1.0 / 1.25)),
    _toolbar_btn(v, :tl_zoom_in, "+"; h=24px, pad_x=8px, tip="Zoom in (⌘=)",
                 act=_ -> zoom_timeline!(v, 1.25)))
end

"""
Hook for the collapsible right side panel (`:media`, `:transcript`, `:inspector`, or `:none`).
Task 8 expands this with interactive Media browser, Transcript editor, and Clip Inspector.
"""
function describe_side_panel(v::VideoView)
  v.side_tab == :none && return nothing
  doc = load!(v)
  t = theme(v)
  title = v.side_tab == :media ? "Media" : v.side_tab == :transcript ? "Transcript" : "Inspector"

  summary = if v.side_tab == :media
    files = Media.list_project_media(base_dir(v))
    isempty(files) ? "Drop video, audio, or image files onto the editor." : "$(length(files)) project media file(s)"
  elseif v.side_tab == :transcript
    phrases = Media.project_transcript(doc.cut, v.transcripts; base_dir=base_dir(v))
    isempty(phrases) ? "No transcript yet." : "$(length(phrases)) phrase(s) on timeline"
  else
    if isempty(v.selected)
      "Select a clip to inspect its properties."
    else
      c = Commands.find_clip(doc, v.selected[1])
      c === nothing ? "No clip selected." : "$(c.id) ($(c.kind)) on $(c.track)"
    end
  end

  Column(width(px(v.side_width)), height(grow=grow), padding(10px), child_gap=8px, Alignment.Start,
         background(t.surface), border(1px, :solid, t.line)[:left],
    Row(width(grow=grow), Alignment.Center,
      Box(width(grow=grow), Alignment.Start, words(title, 12.5px; color=t.text, weight="Semibold")),
      _toolbar_btn(v, :side_close, "✕"; h=22px, pad_x=6px, tip="Close panel",
                   act=_ -> (v.side_tab = :none; redraw_in!(v, 0)))),
    Box(width(grow=grow), height(1px), background(t.line)),
    Text(summary, size=11.5px, color=t.dim))
end

"""
Hook for the floating Export sheet overlay when `v.export_open == true`.
Task 8 expands this with full output path editing, preset options, and progress controls.
"""
function describe_export_sheet(v::VideoView)
  v.export_open || return nothing
  doc = load!(v)
  t = theme(v)

  card = part!(OverlayCard, v, :export_sheet)
  card.look = () -> begin
    preset_btn(p::String) = _toolbar_btn(
      v, (:exp_preset, p), uppercase(p); h=24px, pad_x=8px,
      on=(v.export_preset == p),
      act=_ -> (v.export_preset = p; redraw_in!(v, 0)),
    )

    job = v.export_job
    running = job !== nothing && !job.done
    status_line = if job === nothing
      "Ready to export $(uppercase(v.export_preset))"
    elseif !job.done
      "Exporting… $(round(Int, job.progress * 100))%"
    elseif job.ok
      "Exported: $(basename(job.out_path))"
    else
      "Error: $(job.problem)"
    end

    Column(width(340px), padding(14px), child_gap=10px, Alignment.Start, radius(10px),
           background(t.surface), border(1px, :solid, t.line),
           shadow(0, 8, 24, RGBA(0, 0, 0, dark(t) ? 0.5 : 0.18)),
      Row(width(grow=grow), Alignment.Center,
        Box(width(grow=grow), Alignment.Start, words("Export Project", 13px; color=t.text, weight="Semibold")),
        _toolbar_btn(v, :exp_close, "✕"; h=22px, pad_x=6px,
                     act=_ -> (v.export_open = false; redraw_in!(v, 0)))),
      Row(width(grow=grow), child_gap=4px, (preset_btn(p) for p in Export.PRESETS)...),
      Row(width(grow=grow), child_gap=8px, Alignment.Center,
        _toolbar_btn(v, :exp_work, v.export_work_only ? "✓ Work range only" : "Full timeline";
                     h=24px, on=v.export_work_only, off=(doc.cut.work === nothing),
                     act=_ -> (v.export_work_only = !v.export_work_only; redraw_in!(v, 0)))),
      Text(status_line, size=11.5px, color=t.dim),
      Row(width(grow=grow), child_gap=6px, justify=Alignment.End,
        (running ? (
          _toolbar_btn(v, :exp_cancel, "Cancel"; act=_ -> (Export.cancel!(job); redraw_in!(v, 0))),
        ) : (
          _toolbar_btn(v, :exp_start, "Export"; strong=true, act=_ -> begin
            stem = isempty(v.path) ? "export" : splitext(basename(v.path))[1]
            out_path = isempty(strip(v.export_out)) ?
              joinpath(base_dir(v), "exports", stem * Export.preset_ext(v.export_preset)) :
              Media.resolve_path(v.export_out, base_dir(v))
            try
              v.export_job = Export.start_export(doc.cut, out_path;
                base_dir=base_dir(v), preset=v.export_preset,
                work_only=v.export_work_only, at=v.clock.playhead)
              set_status!(v, v.export_job.done ? "Exported $(basename(out_path))" : "Exporting…")
            catch e
              set_status!(v, sprint(showerror, e); duration=4.0)
            end
            redraw_in!(v, 0)
          end),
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
  sheet = describe_export_sheet(v)

  main_col = Column(width(grow=grow), h_prop, Alignment.Start, background(t.surface),
    describe_topbar(v),
    (warn_bar === nothing ? () : (warn_bar,))...,
    Row(width(grow=grow), height(grow=grow), Alignment.Start,
      Column(width(grow=grow), height(grow=grow), Alignment.Start,
        _viewer_node!(v),
        describe_transport(v)),
      (side === nothing ? () : (side,))...),
    describe_timeline_toolbar(v),
    Box(width(grow=grow), height(1px), background(t.line)),
    _timeline_node!(v))

  sheet === nothing ? main_col : Stack(width(grow=grow), h_prop, Alignment.Start, main_col, sheet)
end

export VideoView, ViewerCanvas, TimelineCanvas,
       load!, edited, save!, reload!, tick!, close!, base_dir,
       file_part, corner_room, button_line, edge_rounds,
       ordered_tracks, time_to_x, x_to_time, snap_time, hit_timeline, viewer_comp_rect,
       describe_side_panel, describe_export_sheet
