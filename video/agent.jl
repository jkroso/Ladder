# What Ladder's video editor says to an agent, and the functions that it gives
# the agent's code: see agent/for_agents.jl.
#
# In agent mode `shown` is the active `VideoView`. Every function here runs
# state reads and edits on the main thread via `Offer.on_main` (sharing the
# editor's live undo stack so ⌘Z takes any agent edit back), offloads heavy
# FFmpeg/Skia work off the main thread, enforces canonical path confinement
# inside the project folder, and returns plain Julia values (`Dict`, `Vector`,
# `String`, numbers, booleans, file paths) — never live UI nodes or mutable
# `Cut`/`Clip` structs.
#
# This file holds ONLY what an agent may call. Ladder's sandbox treats this
# module as trusted host code for the functions offered in `Offer.tools`.

@use "../agent/for_agents" => Offer
@use "../agent/for_agents" Tool on_main
@use "github.com/jkroso/UI.jl" window_of redraw_in!
@use "./view" => Videos
@use "./view" VideoView
@use "./cut" => Cuts
@use "./commands" => Commands
@use "./media" => Media
@use "./compose" => Compose
@use "./export" => Export
@use "./playback" => Playback

const _FRAME_SEQ = Threads.Atomic{Int}(0)

# --- internal helpers (never leak live UI or Cut/Clip structs) -----------------------

function _redraw!(v::VideoView)
  window_of(v) === nothing || redraw_in!(v, 0)
  nothing
end

function _require_writable(v::VideoView)
  v.readonly && error("This video project is read-only.")
  nothing
end

function _require_timeout(timeout::Real)::Float64
  tf = Float64(timeout)
  (isfinite(tf) && tf >= 0.0) || error("Timeout must be finite and >= 0 (got $timeout).")
  tf
end

function _cache_dir_for(v::VideoView)::String
  if !isempty(v.transcripts.cache_dir)
    return v.transcripts.cache_dir
  end
  isempty(v.path) ? "" : Media.cache_dir(v.path)
end

"Resolve `path` canonically, expanding symlinks on the longest existing ancestor (including dangling symlinks)."
function _canonical_path(path::AbstractString, depth::Int=0)::String
  depth > 40 && error("Too many symbolic link levels while resolving path.")
  p = abspath(String(path))
  if ispath(p)
    return realpath(p)
  end

  tail = String[]
  cur = p
  while !ispath(cur) && !islink(cur)
    parent = dirname(cur)
    parent == cur && break
    base = basename(cur)
    !isempty(base) && pushfirst!(tail, base)
    cur = parent
  end

  resolved_base = if islink(cur)
    pdir = dirname(cur)
    canon_pdir = ispath(pdir) ? realpath(pdir) : _canonical_path(pdir, depth + 1)
    link_target = readlink(cur)
    next_p = isabspath(link_target) ? link_target : joinpath(canon_pdir, link_target)
    _canonical_path(next_p, depth + 1)
  elseif ispath(cur)
    realpath(cur)
  else
    abspath(cur)
  end

  out = resolved_base
  for comp in tail
    if comp == ".."
      out = dirname(out)
    elseif comp != "." && !isempty(comp)
      out = joinpath(out, comp)
    end
  end
  normpath(out)
end

function _is_inside_dir(canon_path::String, canon_dir::String)::Bool
  # Each with a slash at its end, as the top of a disk has already
  startswith(joinpath(canon_path, ""), joinpath(canon_dir, ""))
end

"""
Resolve `raw_path` relative to `bdir` and verify its canonical real path stays
within `bdir` (when `allow_base=true`) and/or `tempdir()` (when `allow_temp=true`).
Rejects `../` traversals and symlinks that escape the allowed root(s).
"""
function _confined_path(raw_path::AbstractString, bdir::AbstractString;
                        allow_temp::Bool=false, allow_base::Bool=true)::String
  s = strip(String(raw_path))
  isempty(s) && error("Path cannot be empty.")
  occursin('\0', s) && error("Path cannot contain NUL bytes.")
  joined = isabspath(s) ? s : joinpath(String(bdir), s)
  canon = _canonical_path(joined)

  canon_base = _canonical_path(bdir)
  if !allow_base && _is_inside_dir(canon, canon_base)
    error("Cannot write to '$(raw_path)' inside the project folder while the project is read-only.")
  end
  if allow_base && _is_inside_dir(canon, canon_base)
    return canon
  end
  if allow_temp
    canon_tmp = _canonical_path(tempdir())
    _is_inside_dir(canon, canon_tmp) && return canon
  end

  if allow_temp && !allow_base
    error("Path '$(raw_path)' is outside the allowed temporary directory (project is read-only).")
  elseif allow_temp
    error("Path '$(raw_path)' escapes the project folder and temporary directory.")
  else
    error("Path '$(raw_path)' escapes the project folder.")
  end
end

function _serialize_pos(pos)
  if pos isa Tuple{Real,Real}
    return (Float64(pos[1]), Float64(pos[2]))
  elseif pos isa AbstractString
    return String(pos)
  end
  ""
end

function _serialize_crop(crop)
  crop === nothing && return nothing
  (Float64(crop[1]), Float64(crop[2]), Float64(crop[3]), Float64(crop[4]))
end

function _serialize_cue(cue::Cuts.CaptionCue)::Dict{String,Any}
  Dict{String,Any}(
    "start" => Float64(cue.start),
    "stop" => Float64(cue.stop),
    "text" => String(cue.text),
  )
end

function _serialize_marker(m::Cuts.Marker)::Dict{String,Any}
  Dict{String,Any}(
    "at" => Float64(m.at),
    "label" => String(m.label),
    "color" => String(m.color),
  )
end

function _serialize_clip(c::Cuts.Clip)::Dict{String,Any}
  Dict{String,Any}(
    "id" => String(c.id),
    "kind" => String(c.kind),
    "track" => String(c.track),
    "at" => Float64(c.at),
    "dur" => Float64(c.dur),
    "end" => Float64(Cuts.clip_end(c)),
    "on" => Bool(c.on),
    "lock" => Bool(c.lock),
    "src" => String(c.src),
    "in_pt" => Float64(c.in_pt),
    "out_pt" => Float64(c.out_pt),
    "speed" => Float64(c.speed),
    "fit" => String(c.fit),
    "gain_db" => Float64(c.gain_db),
    "muted" => Bool(c.muted),
    "opacity" => Float64(c.opacity),
    "scale" => Float64(c.scale),
    "pos" => _serialize_pos(c.pos),
    "crop" => _serialize_crop(c.crop),
    "fade_in" => Float64(c.fade_in),
    "fade_out" => Float64(c.fade_out),
    "fx" => Dict{String,Float64}(String(k) => Float64(val) for (k, val) in c.fx),
    "text" => String(c.text),
    "font" => String(c.font),
    "font_size" => Float64(c.font_size),
    "font_weight" => Int(c.font_weight),
    "color" => String(c.color),
    "bg" => String(c.bg),
    "align" => String(c.align),
    "caption_style" => String(c.caption_style),
    "cues" => Dict{String,Any}[_serialize_cue(q) for q in c.cues],
  )
end

function _serialize_timeline(v::VideoView)::Dict{String,Any}
  doc = Videos.load!(v)
  cut = doc.cut
  Dict{String,Any}(
    "path" => String(v.path),
    "width" => Int(cut.width),
    "height" => Int(cut.height),
    "fps" => Float64(cut.fps),
    "bg" => String(cut.bg),
    "duration" => Float64(Cuts.duration(cut)),
    "work" => cut.work === nothing ? nothing : (Float64(cut.work[1]), Float64(cut.work[2])),
    "playhead" => Float64(v.clock.playhead),
    "selected" => String[String(s) for s in v.selected],
    "edited" => Bool(Videos.edited(v)),
    "warnings" => String[String(w) for w in doc.warnings],
    "markers" => Dict{String,Any}[_serialize_marker(m) for m in cut.markers],
    "clips" => Dict{String,Any}[_serialize_clip(c) for c in cut.clips],
  )
end

function _serialize_source_phrase(p::Media.Phrase)::Dict{String,Any}
  Dict{String,Any}(
    "start" => Float64(p.start),
    "stop" => Float64(p.stop),
    "text" => String(p.text),
  )
end

function _serialize_timeline_phrase(p::Media.TimelinePhrase)::Dict{String,Any}
  Dict{String,Any}(
    "clip_id" => String(p.clip_id),
    "src" => String(p.src),
    "src_start" => Float64(p.src_start),
    "src_end" => Float64(p.src_end),
    "t_start" => Float64(p.t_start),
    "t_end" => Float64(p.t_end),
    "text" => String(p.text),
  )
end

function _normalize_cues(val)
  val isa AbstractVector || return val
  out = Cuts.CaptionCue[]
  for item in val
    if item isa Cuts.CaptionCue
      push!(out, item)
    elseif item isa AbstractDict
      s = haskey(item, "start") ? item["start"] : get(item, :start, nothing)
      e = haskey(item, "stop") ? item["stop"] : get(item, :stop, nothing)
      t = haskey(item, "text") ? item["text"] : get(item, :text, "")
      (s === nothing || e === nothing) && error("Each caption cue dict must have 'start' and 'stop' keys")
      push!(out, Cuts.CaptionCue(Float64(s), Float64(e), String(t)))
    elseif item isa Tuple && length(item) == 3
      push!(out, Cuts.CaptionCue(Float64(item[1]), Float64(item[2]), String(item[3])))
    else
      error("Invalid caption cue $(repr(item)) (expected Dict(\"start\", \"stop\", \"text\") or (start, stop, text) tuple)")
    end
  end
  out
end

function _normalize_kwargs(kwargs)::Dict{Symbol,Any}
  kw = Dict{Symbol,Any}()
  for (k, val) in kwargs
    if k == :pos && val isa AbstractVector
      length(val) == 2 || error("Clip 'pos' vector must have 2 numbers [x, y]")
      kw[k] = (Float64(val[1]), Float64(val[2]))
    elseif k == :crop && val isa AbstractVector
      length(val) == 4 || error("Clip 'crop' vector must have 4 numbers [left, top, right, bottom]")
      kw[k] = (Float64(val[1]), Float64(val[2]), Float64(val[3]), Float64(val[4]))
    elseif k == :cues
      kw[k] = _normalize_cues(val)
    elseif k == :fx && val isa AbstractDict
      kw[k] = Dict{String,Float64}(String(fk) => Float64(fv) for (fk, fv) in val)
    else
      kw[k] = val
    end
  end
  kw
end

function _load_disk_transcripts_for_cut!(v::VideoView)
  doc = Videos.load!(v)
  bdir = Videos.base_dir(v)
  for c in doc.cut.clips
    (c.kind == :video || c.kind == :audio) || continue
    isempty(strip(c.src)) && continue
    abs_p = try _confined_path(c.src, bdir) catch; continue end
    if !haskey(v.transcripts.cache, abs_p) && !haskey(v.transcripts.cache, c.src) && !haskey(v.transcripts.active, abs_p)
      cached = Media.load_cached_transcript(v.transcripts, abs_p)
      cached !== nothing && (v.transcripts.cache[abs_p] = cached)
    end
  end
  nothing
end

function _wait_transcriptions!(v::VideoView, path::Union{Nothing,String}, timeout::Real)::Bool
  t_sec = _require_timeout(timeout)
  deadline = time() + t_sec
  while true
    still_running = on_main() do
      Media.poll_transcriptions!(v.transcripts)
      path === nothing ? !isempty(v.transcripts.active) : haskey(v.transcripts.active, path)
    end
    still_running || return true
    time() >= deadline && return false
    sleep(0.1)
  end
end

function _count_words(n::Integer, one::AbstractString, many::AbstractString)::String
  "$(n) $(n == 1 ? one : many)"
end

# --- inspect & perceive tools --------------------------------------------------------

"Return the current project header, markers, playhead, selection, and all clips as plain Dicts."
timeline(v::VideoView)::Dict{String,Any} = on_main(() -> _serialize_timeline(v))

"Scan the project folder for video, audio, and image files and return probed metadata as plain Dicts."
function media(v::VideoView)::Vector{Dict{String,Any}}
  bdir, cdir = on_main() do
    Videos.load!(v)
    cd = v.readonly ? "" : _cache_dir_for(v)
    (Videos.base_dir(v), isempty(cd) ? nothing : cd)
  end
  files = Media.list_project_media(bdir)
  out = Dict{String,Any}[]
  for f in files
    full = try _confined_path(f, bdir) catch; continue end
    info = try
      Media.probe(full; cache_dir=cdir)
    catch
      nothing
    end
    if info !== nothing
      push!(out, Dict{String,Any}(
        "file" => String(f),
        "kind" => String(info.kind),
        "width" => Int(info.width),
        "height" => Int(info.height),
        "fps" => Float64(info.fps),
        "dur" => Float64(info.dur),
        "has_video" => Bool(info.has_video),
        "has_audio" => Bool(info.has_audio),
      ))
    else
      push!(out, Dict{String,Any}(
        "file" => String(f),
        "kind" => String(Media.media_kind(full)),
        "width" => 0,
        "height" => 0,
        "fps" => 0.0,
        "dur" => 0.0,
        "has_video" => false,
        "has_audio" => false,
      ))
    end
  end
  out
end

"""
Read timestamped speech transcripts.
- `transcript(shown)`: projected timeline phrases across all transcribed clips.
- `transcript(shown, clip_id)`: ensures the clip's source is transcribed and returns projected phrases for that clip.
- `transcript(shown, file)`: ensures `file` is transcribed and returns source phrases `(start, stop, text)`.
"""
function transcript(v::VideoView, target::Union{Nothing,AbstractString}=nothing;
                    wait::Bool=true, timeout::Real=60.0)::Vector{Dict{String,Any}}
  t_sec = _require_timeout(timeout)

  if target === nothing
    has_active = on_main() do
      _load_disk_transcripts_for_cut!(v)
      Media.poll_transcriptions!(v.transcripts)
      !isempty(v.transcripts.active)
    end
    if wait && has_active
      _wait_transcriptions!(v, nothing, t_sec)
    end
    return on_main() do
      doc = Videos.load!(v)
      phrases = Media.project_transcript(doc.cut, v.transcripts; base_dir=Videos.base_dir(v))
      Dict{String,Any}[_serialize_timeline_phrase(p) for p in phrases]
    end
  end

  mode, clip_id, src_key, abs_p = on_main() do
    doc = Videos.load!(v)
    bdir = Videos.base_dir(v)
    clip = Commands.find_clip(doc, target)
    if clip !== nothing
      if (clip.kind == :video || clip.kind == :audio) && !isempty(strip(clip.src))
        ap = _confined_path(clip.src, bdir)
        if !haskey(v.transcripts.cache, ap) && !haskey(v.transcripts.cache, clip.src)
          Media.start_transcription!(v.transcripts, ap)
        end
        return (:clip, String(clip.id), String(clip.src), ap)
      else
        return (:clip_no_audio, String(clip.id), "", "")
      end
    end

    ap = _confined_path(target, bdir)
    if !haskey(v.transcripts.cache, ap) && !haskey(v.transcripts.cache, String(target))
      isfile(ap) || error("Clip or media file '$(target)' not found.")
      Media.start_transcription!(v.transcripts, ap)
    end
    (:file, "", String(target), ap)
  end

  mode == :clip_no_audio && return Dict{String,Any}[]
  wait && _wait_transcriptions!(v, abs_p, t_sec)

  on_main() do
    Media.poll_transcriptions!(v.transcripts)
    bdir = Videos.base_dir(v)
    if Media._lookup_transcript(v.transcripts.cache, src_key, bdir) === nothing &&
       !haskey(v.transcripts.cache, abs_p) && haskey(v.transcripts.errors, abs_p)
      error(v.transcripts.errors[abs_p])
    end
    if mode == :clip
      doc = Videos.load!(v)
      phrases = Media.project_transcript(doc.cut, v.transcripts; base_dir=bdir)
      return Dict{String,Any}[_serialize_timeline_phrase(p) for p in phrases if p.clip_id == clip_id]
    end
    phrases = Media._lookup_transcript(v.transcripts.cache, src_key, bdir)
    if phrases === nothing && haskey(v.transcripts.cache, abs_p)
      phrases = v.transcripts.cache[abs_p]
    end
    phrases === nothing && return Dict{String,Any}[]
    Dict{String,Any}[_serialize_source_phrase(p) for p in phrases]
  end
end

"Detect silent intervals in `file` (relative to project folder), returning `[Dict(\"start\", \"stop\", \"dur\") ...]`."
function silences(v::VideoView, file::AbstractString;
                  threshold_db::Real=-35.0, min_dur::Real=0.5)::Vector{Dict{String,Float64}}
  bdir = on_main() do
    Videos.load!(v)
    Videos.base_dir(v)
  end
  full = _confined_path(file, bdir)
  spans = Media.detect_silences(full; threshold_db=threshold_db, min_dur=min_dur)
  Dict{String,Float64}[
    Dict{String,Float64}("start" => Float64(s), "stop" => Float64(e), "dur" => Float64(e - s))
    for (s, e) in spans
  ]
end

"Generate a `cols × rows` contact sheet PNG for `file` and return the PNG path."
function contact_sheet(v::VideoView, file::AbstractString;
                       cols::Int=4, rows::Int=3, thumb_w::Int=320)::String
  bdir, cdir, ro = on_main() do
    Videos.load!(v)
    (Videos.base_dir(v), _cache_dir_for(v), Bool(v.readonly))
  end
  full = _confined_path(file, bdir)
  isfile(full) || error("Media file not found: $full")
  out_png = if !ro && !isempty(cdir)
    joinpath(cdir, "$(Media.source_key(full)).sheet-$(cols)x$(rows)-$(thumb_w).png")
  else
    joinpath(mktempdir(), "contact_sheet_$(cols)x$(rows).png")
  end
  Media.contact_sheet(full, out_png; cols=cols, rows=rows, thumb_w=thumb_w)
end

"Render the composition at timeline time `at` (default: current playhead) to a PNG file and return its path."
function render_frame(v::VideoView, at::Real=NaN; out::AbstractString="")::String
  cut_snap, bdir, cdir, ro, t = on_main() do
    doc = Videos.load!(v)
    tf = isnan(Float64(at)) ? Float64(v.clock.playhead) : Float64(at)
    (Cuts.deep_copy(doc.cut), Videos.base_dir(v), _cache_dir_for(v), Bool(v.readonly), tf)
  end
  isfinite(t) || error("Frame time 'at' must be finite.")
  t_clamped = max(0.0, t)
  out_png = if !isempty(strip(out))
    _confined_path(out, bdir; allow_temp=true, allow_base=!ro)
  else
    ms = round(Int, t_clamped * 1000.0)
    seq = Threads.atomic_add!(_FRAME_SEQ, 1) + 1
    if !ro && !isempty(cdir)
      joinpath(cdir, "frame_$(ms)ms_$(seq).png")
    else
      joinpath(mktempdir(), "frame_$(ms)ms_$(seq).png")
    end
  end
  Compose.render_frame(cut_snap, t_clamped, out_png; base_dir=bdir)
end

# --- undoable edit tools -------------------------------------------------------------

"Add a clip (`kind` = `:video`, `:audio`, `:image`, `:text`, or `:captions`) and return its serialized Dict."
function add_clip!(v::VideoView; kind=:video, kwargs...)::Dict{String,Any}
  k_sym = kind isa Symbol ? kind : Symbol(lowercase(strip(String(kind))))
  kw = _normalize_kwargs(kwargs)

  bdir, cdir = on_main() do
    _require_writable(v)
    Videos.load!(v)
    cd = _cache_dir_for(v)
    (Videos.base_dir(v), isempty(cd) ? nothing : cd)
  end

  if haskey(kw, :src) && !isempty(strip(String(kw[:src])))
    full = _confined_path(String(kw[:src]), bdir)
    # Auto-probe duration off the main thread when adding video/audio media without explicit dur/out_pt
    if (k_sym == :video || k_sym == :audio) && !haskey(kw, :dur) && !haskey(kw, :out_pt) && isfile(full)
      info = try Media.probe(full; cache_dir=cdir) catch; nothing end
      if info !== nothing && info.dur > 0.0
        in_pt = haskey(kw, :in_pt) ? Float64(kw[:in_pt]) : 0.0
        speed = haskey(kw, :speed) ? Float64(kw[:speed]) : 1.0
        if isfinite(in_pt) && in_pt >= 0.0 && isfinite(speed) && speed > 0.0 && info.dur > in_pt
          kw[:in_pt] = in_pt
          kw[:out_pt] = info.dur
          kw[:dur] = (info.dur - in_pt) / speed
        end
      end
    end
  end

  on_main() do
    _require_writable(v)
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    if haskey(kw, :src) && !isempty(strip(String(kw[:src])))
      _confined_path(String(kw[:src]), Videos.base_dir(v))
    end
    clip = Commands.add_clip!(doc; kind=k_sym, kw...)
    v.selected = [clip.id]
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    _serialize_clip(clip)
  end
end

"Move clip `id` to a new timeline start `at` and/or `track`, returning the updated clip Dict."
function move!(v::VideoView, id::AbstractString; at=nothing, track=nothing)::Dict{String,Any}
  on_main() do
    _require_writable(v)
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    clip = Commands.move_clip!(doc, id; at=at, track=track)
    Playback.seek!(v.clock, v.clock.playhead, doc.cut)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    _serialize_clip(clip)
  end
end

"Trim clip `id`'s left (`in_delta`) and/or right (`out_delta`) edge in seconds, returning the updated clip Dict."
function trim!(v::VideoView, id::AbstractString;
               in_delta::Real=0.0, out_delta::Real=0.0, ripple::Bool=false)::Dict{String,Any}
  on_main() do
    _require_writable(v)
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    clip = Commands.trim_clip!(doc, id; in_delta=in_delta, out_delta=out_delta, ripple=ripple)
    Playback.seek!(v.clock, v.clock.playhead, doc.cut)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    _serialize_clip(clip)
  end
end

"Split clip `id` at timeline time `at`, returning `Dict(\"head\" => ..., \"tail\" => ...)`."
function split!(v::VideoView, id::AbstractString, at::Real; tail_id::AbstractString="")::Dict{String,Any}
  on_main() do
    _require_writable(v)
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    head, tail = Commands.split_clip!(doc, id, at; tail_id=tail_id)
    v.selected = [tail.id]
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    Dict{String,Any}("head" => _serialize_clip(head), "tail" => _serialize_clip(tail))
  end
end

"Slip a video/audio clip's source window by `delta` seconds without changing its timeline `at` or `dur`."
function slip!(v::VideoView, id::AbstractString, delta::Real)::Dict{String,Any}
  on_main() do
    _require_writable(v)
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    clip = Commands.slip_clip!(doc, id, delta)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    _serialize_clip(clip)
  end
end

"Delete one clip ID or a list of clip IDs (optionally ripple-closing gaps), returning the number deleted."
function delete!(v::VideoView, ids; ripple::Bool=false)::Int
  id_list = if ids isa AbstractString
    String[String(ids)]
  elseif ids isa AbstractVector
    String[String(x) for x in ids]
  else
    error("delete! expects a clip ID string or a vector of clip ID strings.")
  end
  on_main() do
    _require_writable(v)
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    n = Commands.delete_clips!(doc, id_list; ripple=ripple)
    Videos._prune_selection!(v, doc.cut)
    Playback.seek!(v.clock, v.clock.playhead, doc.cut)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    n
  end
end

"Update validated properties on clip `id` (e.g. `opacity`, `scale`, `pos`, `fx`, `text`, `speed`, `fade_in`, `fade_out`, `gain_db`, `muted`, `on`, `lock`)."
function set!(v::VideoView, id::AbstractString; kwargs...)::Dict{String,Any}
  kw = _normalize_kwargs(kwargs)
  on_main() do
    _require_writable(v)
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    if haskey(kw, :src) && !isempty(strip(String(kw[:src])))
      _confined_path(String(kw[:src]), Videos.base_dir(v))
    end
    clip = Commands.set_prop!(doc, id; kw...)
    Playback.seek!(v.clock, v.clock.playhead, doc.cut)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    _serialize_clip(clip)
  end
end

"Rough-cut timeline `ranges` (pairs `(start, stop)`) on `track` in one undoable batch; `keep=false` removes them, `keep=true` keeps only them."
function cut_ranges!(v::VideoView, ranges; keep::Bool=false, track::AbstractString="v1")::Dict{String,Any}
  norm_ranges = Tuple{Float64,Float64}[]
  for r in ranges
    if r isa Tuple{Real,Real}
      push!(norm_ranges, (Float64(r[1]), Float64(r[2])))
    elseif (r isa AbstractVector || r isa Tuple) && length(r) == 2
      push!(norm_ranges, (Float64(r[1]), Float64(r[2])))
    else
      error("Each range in cut_ranges! must be a (start, stop) pair, got $(repr(r))")
    end
  end
  on_main() do
    _require_writable(v)
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    Commands.cut_ranges!(doc, norm_ranges; keep=keep, track=track)
    Videos._prune_selection!(v, doc.cut)
    Playback.seek!(v.clock, v.clock.playhead, doc.cut)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    _serialize_timeline(v)
  end
end

"Generate a `:captions` clip from the current timeline transcript with `style` (`\"bottom\"`, `\"middle\"`, or `\"top\"`)."
function generate_captions!(v::VideoView; style::AbstractString="bottom")::Dict{String,Any}
  s = lowercase(strip(String(style)))
  s in ("bottom", "middle", "top") ||
    error("Invalid caption style '$style' (expected \"bottom\", \"middle\", or \"top\").")
  on_main() do
    _require_writable(v)
    doc = Videos.load!(v)
    _load_disk_transcripts_for_cut!(v)
    phrases = Media.project_transcript(doc.cut, v.transcripts; base_dir=Videos.base_dir(v))
    isempty(phrases) && error("No transcript phrases available for the current timeline. Call transcript(shown, file) first.")

    clip = if s == "bottom"
      Videos.generate_captions_from_transcript!(v)
    else
      Commands.batch!(doc, "Generate captions from transcript") do
        c = Videos.generate_captions_from_transcript!(v)
        c === nothing && error("Could not generate captions from transcript.")
        Commands.set_prop!(doc, c.id; caption_style=s)
      end
    end
    clip === nothing && error("Could not generate captions from transcript.")
    _redraw!(v)
    _serialize_clip(clip)
  end
end

"Add a timeline marker at `at` seconds with `label` and optional hex `color`."
function add_marker!(v::VideoView, at::Real, label::AbstractString; color::AbstractString="")::Dict{String,Any}
  on_main() do
    _require_writable(v)
    doc = Videos.load!(v)
    m = Commands.add_marker!(doc, at, label; color=color)
    _redraw!(v)
    _serialize_marker(m)
  end
end

"Set the work/export range to `(from, to)`, or clear it when `from === nothing`."
function set_work!(v::VideoView, from::Union{Nothing,Real}=nothing, to::Union{Nothing,Real}=nothing)
  on_main() do
    _require_writable(v)
    doc = Videos.load!(v)
    if from === nothing
      Commands.set_work!(doc, nothing)
      _redraw!(v)
      return nothing
    end
    to === nothing && error("set_work! requires both `from` and `to` (or `nothing` to clear).")
    res = Commands.set_work!(doc, (Float64(from), Float64(to)))
    _redraw!(v)
    (Float64(res[1]), Float64(res[2]))
  end
end

"Pause playback, seek the playhead to `at` seconds, sync preview players, and return the new playhead."
function seek!(v::VideoView, at::Real)::Float64
  t = Float64(at)
  isfinite(t) || error("Seek time 'at' must be finite (got $at).")
  on_main() do
    Videos._cancel_drag!(v)
    doc = Videos.load!(v)
    Videos.pause!(v)
    Playback.seek!(v.clock, t, doc.cut)
    Playback.sync!(v.pool, doc.cut, v.clock; base_dir=Videos.base_dir(v))
    _redraw!(v)
    Float64(v.clock.playhead)
  end
end

"Take back the last edit, as ⌘Z does. Returns `true` if the timeline changed."
function undo!(v::VideoView)::Bool
  on_main() do
    _require_writable(v)
    ok = Videos.undo!(v)
    if ok
      Playback.sync!(v.pool, Videos.load!(v).cut, v.clock; base_dir=Videos.base_dir(v))
      _redraw!(v)
    end
    ok
  end
end

"Do again the edit that was last taken back, as ⇧⌘Z does. Returns `true` if the timeline changed."
function redo!(v::VideoView)::Bool
  on_main() do
    _require_writable(v)
    ok = Videos.redo!(v)
    if ok
      Playback.sync!(v.pool, Videos.load!(v).cut, v.clock; base_dir=Videos.base_dir(v))
      _redraw!(v)
    end
    ok
  end
end

"Write the `.cut` project to disk and return its file path. Call only when the user asks."
function save!(v::VideoView)::String
  on_main() do
    _require_writable(v)
    ok = Videos.save!(v)
    ok || error("Could not save video project (no file path is set).")
    _redraw!(v)
    String(v.path)
  end
end

"What an agent is told of a file that some players don't play"
file_note(job) = isempty(job.note) ? () : ("note" => String(job.note),)

"Export the project using `preset` (`\"mp4\"`, `\"prores\"`, `\"webm\"`, `\"audio\"`, `\"png\"`, or `\"srt\"`)."
function export_video!(v::VideoView, out::AbstractString="";
                       preset::AbstractString="mp4", work_only::Bool=false,
                       wait::Bool=true, timeout::Real=180.0)::Dict{String,Any}
  t_sec = _require_timeout(timeout)

  cut_snap, bdir, playhead, target, p_norm = on_main() do
    _require_writable(v)
    doc = Videos.load!(v)
    p = lowercase(strip(String(preset)))
    p in Export.PRESETS || error("Unsupported export preset '$preset' (expected one of $(join(Export.PRESETS, ", "))).")
    bd = Videos.base_dir(v)
    rel_or_abs = isempty(strip(out)) ? Videos.default_export_path(v, p) : String(strip(out))
    confined = _confined_path(rel_or_abs, bd; allow_temp=false, allow_base=true)
    (Cuts.deep_copy(doc.cut), bd, Float64(v.clock.playhead), confined, p)
  end

  job = Export.start_export(cut_snap, target; base_dir=bdir, preset=p_norm, work_only=work_only, at=playhead)

  if !wait
    return on_main() do
      prev = v.export_job
      if prev !== nothing && !prev.done
        Export.cancel!(prev)
      end
      v.export_job = job
      Videos.set_status!(v, job.done ? (job.ok ? "Exported $(basename(job.out_path))" : "Export failed") : "Exporting $(p_norm)…")
      _redraw!(v)
      Dict{String,Any}(
        "ok" => Bool(job.ok),
        "done" => Bool(job.done),
        "path" => String(job.out_path),
        "preset" => String(job.preset),
        "problem" => String(job.problem), file_note(job)...,
      )
    end
  end

  Export.wait_export!(job; timeout=t_sec)
  res = Dict{String,Any}(
    "ok" => Bool(job.ok),
    "done" => Bool(job.done),
    "path" => String(job.out_path),
    "preset" => String(job.preset),
    "problem" => String(job.problem), file_note(job)...,
  )
  on_main() do
    if res["ok"]
      Videos.set_status!(v, "Exported $(basename(res["path"]))"; duration=4.0)
    else
      Videos.set_status!(v, "Export failed: $(res["problem"])"; duration=5.0)
    end
    _redraw!(v)
  end
  res
end

# --- what the editor says of itself (Offer protocol) ---------------------------------

Offer.about(v::VideoView) =
  "The window shows Ladder's non-destructive video editor on $(isempty(v.path) ? "an unsaved .cut project" : v.path). " *
  "Read and edit the live project through the functions below rather than editing the `.cut` file on disk directly: " *
  "every edit appears in the user's window immediately and shares their undo stack so ⌘Z takes any change back. " *
  "Only call `save!(shown)` when the user asks. Start by calling `timeline(shown)` and `media(shown)` to inspect the project, " *
  "and use `transcript(shown)`, `silences(shown, file)`, and `contact_sheet(shown, file)` to understand footage. " *
  "Use `cut_ranges!(shown, ranges; keep=false)` for single-step undoable rough cuts, and call `render_frame(shown, at)` or `look()` to verify the result visually."

Offer.status(v::VideoView) = on_main() do
  doc = Videos.load!(v)
  cut = doc.cut
  dur = Cuts.duration(cut)
  tracks = Videos.ordered_tracks(cut)
  sel = isempty(v.selected) ? "Nothing is selected." : "Selected: " * join(v.selected, ", ") * "."
  save_str = Videos.edited(v) ? "Unsaved changes." : "Saved."
  parts = String[
    "The window shows Ladder's video editor ($(cut.width)×$(cut.height) @ $(Cuts.format_num(cut.fps)) fps, " *
    "duration $(Cuts.format_time(dur)), $(_count_words(length(cut.clips), "clip", "clips")), " *
    "$(_count_words(length(tracks), "track", "tracks")), playhead $(Cuts.format_time(v.clock.playhead))).",
    sel,
    save_str,
  ]
  if !isempty(doc.warnings)
    push!(parts, "$(_count_words(length(doc.warnings), "parse warning", "parse warnings")).")
  end
  job = v.export_job
  if job !== nothing
    if !job.done
      push!(parts, "Exporting $(job.preset) ($(round(Int, job.progress * 100))%).")
    elseif !job.ok && !isempty(job.problem)
      push!(parts, "Last export failed: $(job.problem).")
    end
  end
  join(parts, " ")
end

Offer.tools(v::VideoView) = Tool[
  Tool(timeline, "timeline(shown)", "Return project header, playhead, selection, markers, and all clips as plain Dicts."),
  Tool(media, "media(shown)", "List and probe video, audio, and image files in the project folder."),
  Tool(transcript, "transcript(shown, target=nothing; wait=true, timeout=60.0)", "Return timeline transcript phrases, or transcribe/read a specific clip ID or media file."),
  Tool(silences, "silences(shown, file; threshold_db=-35.0, min_dur=0.5)", "Detect silent intervals (start, stop, dur) in a media file."),
  Tool(contact_sheet, "contact_sheet(shown, file; cols=4, rows=3, thumb_w=320)", "Generate a thumbnail grid PNG of a media file and return its path."),
  Tool(render_frame, "render_frame(shown, at=NaN; out=\"\")", "Render the composition at `at` seconds (default: playhead) to a PNG file and return its path."),
  Tool(add_clip!, "add_clip!(shown; kind=:video, ...)", "Add a video, audio, image, text, or captions clip (auto-probing media duration) and return its Dict."),
  Tool(move!, "move!(shown, id; at=nothing, track=nothing)", "Move a clip to a new timeline start time and/or track."),
  Tool(trim!, "trim!(shown, id; in_delta=0.0, out_delta=0.0, ripple=false)", "Trim a clip's left and/or right edge in timeline seconds, optionally rippling downstream clips."),
  Tool(split!, "split!(shown, id, at; tail_id=\"\")", "Split a clip at timeline time `at`, returning Dict(\"head\", \"tail\")."),
  Tool(slip!, "slip!(shown, id, delta)", "Slip a video/audio clip's source in/out window by `delta` seconds without moving it on the timeline."),
  Tool(delete!, "delete!(shown, ids; ripple=false)", "Delete one clip ID or a list of clip IDs, optionally ripple-closing gaps."),
  Tool(set!, "set!(shown, id; ...)", "Update clip properties (opacity, scale, pos, crop, fx, speed, gain_db, muted, on, lock, fade_in, fade_out, text, color, etc.)."),
  Tool(cut_ranges!, "cut_ranges!(shown, ranges; keep=false, track=\"v1\")", "Remove (keep=false) or keep only (keep=true) timeline `(start, stop)` ranges on `track` in one undoable batch."),
  Tool(generate_captions!, "generate_captions!(shown; style=\"bottom\")", "Create a captions clip from the current timeline transcript (`style`: \"bottom\", \"middle\", or \"top\")."),
  Tool(add_marker!, "add_marker!(shown, at, label; color=\"\")", "Add a timeline marker at `at` seconds."),
  Tool(set_work!, "set_work!(shown, from=nothing, to=nothing)", "Set the work/export range to `(from, to)`, or pass `nothing` to clear it."),
  Tool(seek!, "seek!(shown, at)", "Pause playback, seek the playhead to `at` seconds, and return the new playhead."),
  Tool(undo!, "undo!(shown)", "Take back the last edit (same as ⌘Z)."),
  Tool(redo!, "redo!(shown)", "Redo the edit that was last taken back (same as ⇧⌘Z)."),
  Tool(save!, "save!(shown)", "Save the `.cut` file to disk. Call only when the user asks."),
  Tool(export_video!, "export_video!(shown, out=\"\"; preset=\"mp4\", work_only=false, wait=true, timeout=180.0)", "Export the project to mp4, prores, webm, audio, png, or srt and return status Dict."),
]
