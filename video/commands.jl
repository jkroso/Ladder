# Transactional document state, undo/redo history, batching, and pro timeline
# editing commands for Ladder's non-destructive `.cut` video editor.
#
# All mutations flow through `commit!` or `batch!` so every user or agent action
# validates invariants, rejects edits on locked clips, rolls back cleanly on
# failure, and records an undoable history entry.

@use "github.com/jkroso/Prospects.jl" @def
@use "./cut" => Cuts

const MAX_HISTORY = 500
const EPS = 1e-6

# --- document & history types --------------------------------------------------------

"One undoable state transition with independent before/after snapshots"
struct HistoryEntry
  label::String
  before::Cuts.Cut
  after::Cuts.Cut
end

"Mutable editor document wrapping a `Cut`, its undo/redo stack, and batch state"
@def mutable struct Document
  path::String = ""
  cut::Cuts.Cut = Cuts.default_cut()
  history::Vector{HistoryEntry} = HistoryEntry[]
  cursor::Int = 0
  saved_cursor::Int = 0
  version::Int = 0
  batch_depth::Int = 0
  batch_before::Union{Nothing,Cuts.Cut} = nothing
  batch_label::String = ""
  warnings::Vector{String} = String[]
end

Document(cut::Cuts.Cut; path::AbstractString="", warnings::Vector{String}=String[]) =
  Document(path=String(path), cut=cut, warnings=copy(warnings))

"Open an existing `.cut` file or create a fresh default document bound to `path`"
function open_document(path::AbstractString)::Document
  p = String(path)
  if isfile(p)
    text = read(p, String)
    cut, warnings = Cuts.parse_cut(text)
    return Document(cut; path=p, warnings=warnings)
  end
  Document(Cuts.default_cut(); path=p)
end

# --- transactional undo/redo & batching ----------------------------------------------

"Append a history entry, truncating any discarded redo branch and enforcing `MAX_HISTORY`"
function _record_entry!(doc::Document, label::AbstractString, before::Cuts.Cut, after::Cuts.Cut)
  if doc.cursor < length(doc.history)
    resize!(doc.history, doc.cursor)
    if doc.saved_cursor > doc.cursor
      doc.saved_cursor = -1
    end
  end
  # Share previous immutable `after` snapshot as this entry's `before` to halve history RAM
  shared_before = (doc.cursor > 0 && doc.cursor == length(doc.history)) ? doc.history[doc.cursor].after : before
  push!(doc.history, HistoryEntry(String(label), shared_before, after))
  doc.cursor = length(doc.history)
  if length(doc.history) > MAX_HISTORY
    excess = length(doc.history) - MAX_HISTORY
    deleteat!(doc.history, 1:excess)
    doc.cursor -= excess
    if doc.saved_cursor >= 0
      doc.saved_cursor -= excess
      if doc.saved_cursor < 0
        doc.saved_cursor = -1
      end
    end
  end
  doc.version += 1
  nothing
end

"""
Run `f(doc.cut)` transactionally. Outside a `batch!`, snapshots `doc.cut` before
running `f`, restores the snapshot and rethrows on error, or commits a single
`HistoryEntry` on success. Inside an active `batch!`, delegates rollback and
commit to the outermost `batch!`.
"""
function commit!(f::Function, doc::Document, label::AbstractString)
  before = Cuts.deep_copy(doc.cut)
  local res
  try
    res = f(doc.cut)
  catch
    doc.cut = before
    rethrow()
  end
  if doc.batch_depth == 0
    _record_entry!(doc, label, before, Cuts.deep_copy(doc.cut))
  end
  res
end

"""
Group multiple commands into a single atomic, undoable `HistoryEntry`.
Supports nesting: only the outermost `batch!` records the combined history entry,
while every level rolls back cleanly if an exception is thrown.
"""
function batch!(f::Function, doc::Document, label::AbstractString)
  if doc.batch_depth > 0
    inner_before = Cuts.deep_copy(doc.cut)
    doc.batch_depth += 1
    try
      return f()
    catch
      doc.cut = inner_before
      rethrow()
    finally
      doc.batch_depth -= 1
    end
  end
  before = Cuts.deep_copy(doc.cut)
  doc.batch_before = before
  doc.batch_label = String(label)
  doc.batch_depth = 1
  local res
  try
    res = f()
  catch
    doc.cut = before
    doc.batch_depth = 0
    doc.batch_before = nothing
    doc.batch_label = ""
    rethrow()
  end
  doc.batch_depth = 0
  doc.batch_before = nothing
  doc.batch_label = ""
  _record_entry!(doc, label, before, Cuts.deep_copy(doc.cut))
  res
end

can_undo(doc::Document)::Bool = doc.cursor > 0
can_redo(doc::Document)::Bool = doc.cursor < length(doc.history)
undo_label(doc::Document)::String = can_undo(doc) ? doc.history[doc.cursor].label : ""
redo_label(doc::Document)::String = can_redo(doc) ? doc.history[doc.cursor + 1].label : ""

"Step backward one history entry, returning `true` if the document changed"
function undo!(doc::Document)::Bool
  doc.batch_depth > 0 && error("Cannot undo while a batch is active")
  can_undo(doc) || return false
  entry = doc.history[doc.cursor]
  doc.cut = Cuts.deep_copy(entry.before)
  doc.cursor -= 1
  doc.version += 1
  true
end

"Step forward one history entry, returning `true` if the document changed"
function redo!(doc::Document)::Bool
  doc.batch_depth > 0 && error("Cannot redo while a batch is active")
  can_redo(doc) || return false
  doc.cursor += 1
  entry = doc.history[doc.cursor]
  doc.cut = Cuts.deep_copy(entry.after)
  doc.version += 1
  true
end

edited(doc::Document)::Bool = doc.cursor != doc.saved_cursor

function mark_saved!(doc::Document)::Document
  doc.saved_cursor = doc.cursor
  doc
end

"Atomically format `doc.cut` to disk at `path` and mark the current cursor as saved"
function save!(doc::Document, path::AbstractString=doc.path)::Document
  target = String(path)
  isempty(target) && error("Cannot save document without a file path")
  dir = dirname(target)
  parent_dir = isempty(dir) ? "." : dir
  !isdir(parent_dir) && mkpath(parent_dir)
  content = Cuts.format_cut(doc.cut)
  tmp_path, tmp_io = mktemp(parent_dir)
  try
    write(tmp_io, content)
    close(tmp_io)
    mv(tmp_path, target; force=true)
  catch
    try isopen(tmp_io) && close(tmp_io) catch end
    isfile(tmp_path) && rm(tmp_path; force=true)
    rethrow()
  end
  doc.path = target
  mark_saved!(doc)
end

"Replace `doc.cut` by parsing raw `.cut` text (e.g. after an external text edit)"
function reload_text!(doc::Document, text::AbstractString)::Document
  cut, warnings = Cuts.parse_cut(text)
  doc.cut = cut
  doc.warnings = warnings
  empty!(doc.history)
  doc.cursor = 0
  doc.saved_cursor = 0
  doc.batch_depth = 0
  doc.batch_before = nothing
  doc.batch_label = ""
  doc.version += 1
  doc
end

# --- lookup & validation helpers -----------------------------------------------------

"Minimum non-empty clip duration (one frame)"
min_dur(cut::Cuts.Cut)::Float64 = 1.0 / max(cut.fps, 1.0)

"Find a clip by id in `cut`, or return `nothing`"
function find_clip(cut::Cuts.Cut, id::AbstractString)::Union{Nothing,Cuts.Clip}
  for c in cut.clips
    c.id == id && return c
  end
  nothing
end

find_clip(doc::Document, id::AbstractString)::Union{Nothing,Cuts.Clip} = find_clip(doc.cut, id)

function _require_clip(cut::Cuts.Cut, id::AbstractString)::Cuts.Clip
  c = find_clip(cut, id)
  c === nothing && error("Clip '$id' not found")
  c
end

function _require_unlocked(c::Cuts.Clip)
  c.lock && error("Clip '$(c.id)' is locked")
  nothing
end

function _is_empty_clip(c::Cuts.Clip)::Bool
  if c.kind == :video || c.kind == :audio || c.kind == :image
    return isempty(c.src)
  elseif c.kind == :text
    return isempty(c.text)
  elseif c.kind == :captions
    return isempty(c.cues) && isempty(c.src)
  end
  false
end

"Sort and merge overlapping or adjacent `(start, stop)` intervals"
function _merge_ranges(raw::AbstractVector{<:Tuple{Real,Real}})::Vector{Tuple{Float64,Float64}}
  cleaned = Tuple{Float64,Float64}[]
  for (a_raw, b_raw) in raw
    a = Float64(a_raw)
    b = Float64(b_raw)
    b > a + EPS && push!(cleaned, (a, b))
  end
  isempty(cleaned) && return cleaned
  sort!(cleaned; by = r -> (r[1], r[2]))
  merged = Tuple{Float64,Float64}[cleaned[1]]
  for i in 2:length(cleaned)
    a, b = cleaned[i]
    la, lb = merged[end]
    if a <= lb + EPS
      merged[end] = (la, max(lb, b))
    else
      push!(merged, (a, b))
    end
  end
  merged
end

function _validate_pos(val)
  if val isa AbstractString
    s = lowercase(strip(String(val)))
    (isempty(s) || s in Cuts.POS_PRESETS) ||
      error("Invalid 'pos' preset '$val'")
    return s
  elseif val isa Tuple{Real,Real}
    x, y = Float64(val[1]), Float64(val[2])
    (isfinite(x) && isfinite(y)) || error("Clip 'pos' coordinates must be finite")
    return (x, y)
  else
    error("Invalid 'pos' value '$val' (expected preset string or (x, y) tuple)")
  end
end

function _validate_crop(val)::Union{Nothing,NTuple{4,Float64}}
  val === nothing && return nothing
  if val isa Tuple{Real,Real,Real,Real}
    nums = (Float64(val[1]), Float64(val[2]), Float64(val[3]), Float64(val[4]))
    all(v -> isfinite(v) && v >= 0.0, nums) ||
      error("Clip 'crop' values must be finite and >= 0")
    return nums
  end
  error("Invalid 'crop' value (expected nothing or 4-tuple)")
end

function _validate_fx(val)::Dict{String,Float64}
  val isa AbstractDict || error("Clip 'fx' must be a Dict")
  d = Dict{String,Float64}()
  for (fk, fv) in val
    k = lowercase(strip(String(fk)))
    isempty(k) && error("Effect name in 'fx' cannot be empty")
    fvf = Float64(fv)
    isfinite(fvf) || error("Effect '$k' value must be finite")
    d[k] = fvf
  end
  d
end

function _validate_cues(val)::Vector{Cuts.CaptionCue}
  out = Cuts.CaptionCue[]
  for cue in val
    cue isa Cuts.CaptionCue || error("Clip 'cues' elements must be CaptionCue")
    (isfinite(cue.start) && isfinite(cue.stop) && cue.start >= 0.0 && cue.stop >= cue.start) ||
      error("Invalid caption cue range ($(cue.start), $(cue.stop)): must have finite 0 <= start <= stop")
    push!(out, cue)
  end
  out
end

# --- pro editing operations ----------------------------------------------------------

"Add a clip to `doc`, assigning a unique id if needed and validating invariants"
function add_clip!(doc::Document, clip::Cuts.Clip)::Cuts.Clip
  commit!(doc, "Add clip") do cut
    c = Cuts.deep_copy(clip)
    c.kind in (:video, :audio, :image, :text, :captions) ||
      error("Invalid clip kind ':$(c.kind)'")
    (isfinite(c.at) && c.at >= 0.0) ||
      error("Clip start 'at' must be >= 0 (got $(c.at))")
    (isfinite(c.speed) && c.speed > 0.0) ||
      error("Clip 'speed' must be > 0 (got $(c.speed))")
    (isfinite(c.in_pt) && c.in_pt >= 0.0) ||
      error("Clip 'in_pt' must be >= 0 (got $(c.in_pt))")
    (isfinite(c.out_pt) && c.out_pt >= 0.0) ||
      error("Clip 'out_pt' must be >= 0 (got $(c.out_pt))")
    c.out_pt >= c.in_pt ||
      error("Clip 'out_pt' ($(c.out_pt)) cannot be before 'in_pt' ($(c.in_pt))")
    (isfinite(c.dur) && c.dur >= 0.0) ||
      error("Clip duration 'dur' must be >= 0 (got $(c.dur))")
    isfinite(c.gain_db) ||
      error("Clip 'gain_db' must be finite (got $(c.gain_db))")
    (isfinite(c.opacity) && 0.0 <= c.opacity <= 1.0) ||
      error("Clip 'opacity' must be within 0..1 (got $(c.opacity))")
    (isfinite(c.scale) && c.scale > 0.0) ||
      error("Clip 'scale' must be > 0 (got $(c.scale))")
    (isfinite(c.fade_in) && c.fade_in >= 0.0 && isfinite(c.fade_out) && c.fade_out >= 0.0) ||
      error("Clip fades must be >= 0")
    (isfinite(c.font_size) && c.font_size > 0.0) ||
      error("Clip 'font_size' must be > 0 (got $(c.font_size))")
    c.font_weight > 0 ||
      error("Clip 'font_weight' must be > 0 (got $(c.font_weight))")

    fit = lowercase(strip(c.fit))
    fit in ("cover", "contain") ||
      error("Invalid 'fit' value '$(c.fit)' (expected cover or contain)")
    c.fit = fit

    align = lowercase(strip(c.align))
    align in ("left", "center", "right") ||
      error("Invalid 'align' value '$(c.align)' (expected left, center, or right)")
    c.align = align

    cap_style = lowercase(strip(c.caption_style))
    cap_style in ("bottom", "middle", "top") ||
      error("Invalid 'caption_style' value '$(c.caption_style)' (expected bottom, middle, or top)")
    c.caption_style = cap_style

    c.pos = _validate_pos(c.pos)
    c.crop = _validate_crop(c.crop)
    c.fx = _validate_fx(c.fx)
    c.cues = _validate_cues(c.cues)

    trk = strip(c.track)
    isempty(trk) && error("Clip 'track' cannot be empty")
    c.track = String(trk)

    if c.kind == :video || c.kind == :audio
      if c.dur == 0.0 && c.out_pt > c.in_pt
        c.dur = (c.out_pt - c.in_pt) / c.speed
      elseif c.dur > 0.0 && c.out_pt <= c.in_pt
        c.out_pt = c.in_pt + c.dur * c.speed
      end
    elseif c.kind == :captions && c.dur == 0.0 && !isempty(c.cues)
      c.dur = maximum(cue.stop for cue in c.cues)
    end

    md = min_dur(cut)
    if c.dur > 0.0 || !_is_empty_clip(c)
      c.dur >= md - 1e-9 ||
        error("Clip duration ($(round(c.dur; digits=4))s) is shorter than one frame ($(round(md; digits=4))s)")
    end

    c.fade_in = min(c.fade_in, c.dur)
    c.fade_out = min(c.fade_out, c.dur)

    c.id = String(strip(c.id))
    if isempty(c.id) || find_clip(cut, c.id) !== nothing
      c.id = Cuts.unique_clip_id(cut, isempty(c.id) ? "clip" : c.id)
    end

    push!(cut.clips, c)
    c
  end
end

"Convenience constructor for `add_clip!` with keyword fields and sensible track/duration defaults"
function add_clip!(doc::Document; kind::Symbol=:video, kwargs...)::Cuts.Clip
  kw = Dict{Symbol,Any}(kwargs)
  kw[:kind] = kind
  if !haskey(kw, :track)
    kw[:track] = kind == :audio ? "a1" : "v1"
  end
  if !haskey(kw, :dur) && (kind == :text || kind == :image)
    kw[:dur] = Cuts.DEFAULT_STILL_DUR
  end
  add_clip!(doc, Cuts.Clip(; kw...))
end

"""
Delete all clips whose id is in `ids`. Rejects if any target clip is locked.
When `ripple == true`, closes each removed span per affected track (latest to
earliest) by shifting downstream surviving clips left, rejecting if any
surviving clip crosses a removed span or is locked when it would move.
"""
function delete_clips!(doc::Document, ids::AbstractVector{<:AbstractString}; ripple::Bool=false)::Int
  target_ids = Set{String}(String(id) for id in ids)
  isempty(target_ids) && return 0
  any(c -> c.id in target_ids, doc.cut.clips) || return 0

  commit!(doc, ripple ? "Ripple delete clips" : "Delete clips") do cut
    deleted_by_track = Dict{String,Vector{Tuple{Float64,Float64}}}()
    deleted_count = 0
    for c in cut.clips
      if c.id in target_ids
        _require_unlocked(c)
        deleted_count += 1
        if ripple
          spans = get!(deleted_by_track, c.track, Tuple{Float64,Float64}[])
          push!(spans, (c.at, Cuts.clip_end(c)))
        end
      end
    end

    filter!(c -> !(c.id in target_ids), cut.clips)

    if ripple
      for (trk, raw_spans) in deleted_by_track
        spans = _merge_ranges(raw_spans)
        for (lo, hi) in reverse(spans)
          span_len = hi - lo
          span_len <= EPS && continue
          for s in cut.clips
            s.track == trk || continue
            if s.at < hi - EPS && Cuts.clip_end(s) > lo + EPS
              error("Cannot ripple delete [$(lo), $(hi)] on track '$trk': clip '$(s.id)' crosses the removed interval")
            end
          end
          for s in cut.clips
            s.track == trk || continue
            if s.at >= hi - EPS
              _require_unlocked(s)
              s.at = max(0.0, s.at - span_len)
              abs(s.at) < 1e-12 && (s.at = 0.0)
            end
          end
        end
      end
    end

    deleted_count
  end
end

"Move a clip's timeline start `at` and/or `track`"
function move_clip!(doc::Document, id::AbstractString; at=nothing, track=nothing)::Cuts.Clip
  if at === nothing && track === nothing
    c = _require_clip(doc.cut, id)
    _require_unlocked(c)
    return c
  end
  commit!(doc, "Move clip $id") do cut
    c = _require_clip(cut, id)
    _require_unlocked(c)
    if at !== nothing
      new_at = Float64(at)
      (isfinite(new_at) && new_at >= 0.0) ||
        error("Clip start 'at' must be >= 0 (got $at)")
      c.at = new_at
    end
    if track !== nothing
      trk = strip(String(track))
      isempty(trk) && error("Track name cannot be empty")
      c.track = String(trk)
    end
    c
  end
end

"""
Trim a clip's left (`in_delta`) and/or right (`out_delta`) edge in timeline seconds.
- Positive `in_delta` trims inward (shortens clip); negative `in_delta` extends
  outward (clamped so `in_pt >= 0` for video/audio, and `at >= 0` when `!ripple`).
- For `:captions`, shifts cues by `-actual_in_delta` and clips/drops cues outside `[0, new_dur]`.
- When `ripple == true`, `at` stays fixed and downstream clips on the same track
  shift by `out_delta - actual_in_delta` (rejecting if any downstream clip is locked).
"""
function trim_clip!(doc::Document, id::AbstractString;
                    in_delta::Real=0.0, out_delta::Real=0.0, ripple::Bool=false)::Cuts.Clip
  id_f = Float64(in_delta)
  od_f = Float64(out_delta)
  (isfinite(id_f) && isfinite(od_f)) || error("Trim deltas must be finite")
  if id_f == 0.0 && od_f == 0.0
    c = _require_clip(doc.cut, id)
    _require_unlocked(c)
    return c
  end

  commit!(doc, ripple ? "Ripple trim clip $id" : "Trim clip $id") do cut
    c = _require_clip(cut, id)
    _require_unlocked(c)

    md = min_dur(cut)
    orig_end = Cuts.clip_end(c)
    is_av = c.kind == :video || c.kind == :audio

    actual_in = id_f
    if is_av
      actual_in = max(actual_in, -c.in_pt / c.speed)
    end
    if !ripple
      actual_in = max(actual_in, -c.at)
    end

    new_dur = c.dur - actual_in + od_f
    new_dur >= md - 1e-9 ||
      error("Trimmed duration ($(round(new_dur; digits=4))s) would be shorter than one frame ($(round(md; digits=4))s)")

    if is_av
      base_out = c.out_pt > c.in_pt ? c.out_pt : c.in_pt + c.dur * c.speed
      new_in_pt = max(0.0, c.in_pt + actual_in * c.speed)
      abs(new_in_pt) < 1e-12 && (new_in_pt = 0.0)
      new_out_pt = base_out + od_f * c.speed
      new_out_pt >= new_in_pt - 1e-9 ||
        error("Trimmed source out_pt ($(new_out_pt)) would precede in_pt ($(new_in_pt))")
      c.in_pt = new_in_pt
      c.out_pt = max(new_in_pt, new_out_pt)
    elseif c.kind == :captions && !isempty(c.cues)
      new_cues = Cuts.CaptionCue[]
      for cue in c.cues
        cs = clamp(cue.start - actual_in, 0.0, new_dur)
        ce = clamp(cue.stop - actual_in, 0.0, new_dur)
        if ce > cs + 1e-9
          push!(new_cues, Cuts.CaptionCue(cs, ce, cue.text))
        end
      end
      c.cues = new_cues
    end

    if !ripple
      c.at = max(0.0, c.at + actual_in)
      abs(c.at) < 1e-12 && (c.at = 0.0)
    end
    c.dur = new_dur
    c.fade_in = min(c.fade_in, c.dur)
    c.fade_out = min(c.fade_out, c.dur)

    if ripple
      shift = od_f - actual_in
      if abs(shift) > 1e-12
        for other in cut.clips
          other === c && continue
          other.track == c.track || continue
          if other.at >= orig_end - EPS
            _require_unlocked(other)
            other.at = max(0.0, other.at + shift)
            abs(other.at) < 1e-12 && (other.at = 0.0)
          end
        end
      end
    end

    c
  end
end

"""
Split clip `id` at timeline position `at` into `(head, tail)`.
Requires both halves to be at least one frame (`min_dur`). Clears interior fades,
advances source `in_pt`/`out_pt` for video/audio, and splits `:captions` cues
cleanly across the boundary.
"""
function split_clip!(doc::Document, id::AbstractString, at::Real;
                     tail_id::AbstractString="")::Tuple{Cuts.Clip,Cuts.Clip}
  split_at = Float64(at)
  isfinite(split_at) || error("Split position must be finite")

  commit!(doc, "Split clip $id") do cut
    idx = findfirst(c -> c.id == id, cut.clips)
    idx === nothing && error("Clip '$id' not found")
    head = cut.clips[idx]
    _require_unlocked(head)

    md = min_dur(cut)
    c_end = Cuts.clip_end(head)
    (split_at >= head.at + md - 1e-9 && split_at <= c_end - md + 1e-9) ||
      error("Split time $(split_at)s must leave at least one frame ($(round(md; digits=4))s) on each side of [$(head.at), $(c_end)]")

    left_dur = split_at - head.at
    right_dur = c_end - split_at

    tail = Cuts.deep_copy(head)
    base_id = isempty(tail_id) ? head.id : String(tail_id)
    tail.id = Cuts.unique_clip_id(cut, base_id)
    tail.at = split_at
    tail.dur = right_dur

    if head.kind == :video || head.kind == :audio
      orig_out = head.out_pt > head.in_pt ? head.out_pt : head.in_pt + head.dur * head.speed
      split_src = head.in_pt + left_dur * head.speed
      head.out_pt = split_src
      tail.in_pt = split_src
      tail.out_pt = max(split_src, orig_out)
    elseif head.kind == :captions
      head_cues = Cuts.CaptionCue[]
      tail_cues = Cuts.CaptionCue[]
      for cue in head.cues
        if cue.stop <= left_dur + 1e-9
          push!(head_cues, cue)
        elseif cue.start >= left_dur - 1e-9
          s = max(0.0, cue.start - left_dur)
          e = max(s, cue.stop - left_dur)
          push!(tail_cues, Cuts.CaptionCue(s, e, cue.text))
        else
          push!(head_cues, Cuts.CaptionCue(cue.start, left_dur, cue.text))
          push!(tail_cues, Cuts.CaptionCue(0.0, cue.stop - left_dur, cue.text))
        end
      end
      head.cues = head_cues
      tail.cues = tail_cues
    end

    head.dur = left_dur
    head.fade_out = 0.0
    head.fade_in = min(head.fade_in, head.dur)
    tail.fade_in = 0.0
    tail.fade_out = min(tail.fade_out, tail.dur)

    insert!(cut.clips, idx + 1, tail)
    (head, tail)
  end
end

"Slip a `:video` or `:audio` clip's source window by `delta` timeline seconds without moving `at` or `dur`"
function slip_clip!(doc::Document, id::AbstractString, delta::Real)::Cuts.Clip
  d = Float64(delta)
  isfinite(d) || error("Slip delta must be finite")
  if d == 0.0
    c = _require_clip(doc.cut, id)
    _require_unlocked(c)
    (c.kind == :video || c.kind == :audio) ||
      error("Cannot slip :$(c.kind) clip '$(c.id)' (only video and audio clips can be slipped)")
    return c
  end

  commit!(doc, "Slip clip $id") do cut
    c = _require_clip(cut, id)
    _require_unlocked(c)
    (c.kind == :video || c.kind == :audio) ||
      error("Cannot slip :$(c.kind) clip '$(c.id)' (only video and audio clips can be slipped)")

    src_dur = c.out_pt > c.in_pt ? (c.out_pt - c.in_pt) : c.dur * c.speed
    new_in = max(0.0, c.in_pt + d * c.speed)
    abs(new_in) < 1e-12 && (new_in = 0.0)
    c.in_pt = new_in
    c.out_pt = new_in + src_dur
    c
  end
end

const _ALLOWED_PROPS = Set([
  :speed, :gain_db, :muted, :on, :lock, :opacity, :scale, :pos, :crop,
  :fade_in, :fade_out, :fx, :text, :font, :font_size, :font_weight,
  :color, :bg, :align, :caption_style, :cues, :fit, :track,
  :at, :dur, :in_pt, :out_pt, :src
])

"""
Update one or more validated properties on clip `id`.
`lock` can always be toggled on its own so a locked clip can be unlocked; any
other property edit rejects a locked clip. Updating `speed` on a `:video` or
`:audio` clip with `out_pt > in_pt` recalculates `dur` unless `dur` is also passed.
"""
function set_prop!(doc::Document, id::AbstractString; kwargs...)::Cuts.Clip
  isempty(kwargs) && return _require_clip(doc.cut, id)

  commit!(doc, "Update clip $id") do cut
    c = _require_clip(cut, id)
    keys_set = Set(keys(kwargs))

    for k in keys_set
      k in _ALLOWED_PROPS || error("Unknown clip property '$k'")
    end

    if c.lock && !(length(keys_set) == 1 && :lock in keys_set)
      error("Clip '$(c.id)' is locked")
    end

    md = min_dur(cut)

    for (k, val) in kwargs
      if k == :speed
        v = Float64(val)
        (isfinite(v) && v > 0.0) || error("Clip 'speed' must be > 0 (got $val)")
        c.speed = v
      elseif k == :gain_db
        v = Float64(val)
        isfinite(v) || error("Clip 'gain_db' must be finite (got $val)")
        c.gain_db = v
      elseif k == :muted
        c.muted = Bool(val)
      elseif k == :on
        c.on = Bool(val)
      elseif k == :lock
        c.lock = Bool(val)
      elseif k == :opacity
        v = Float64(val)
        (isfinite(v) && 0.0 <= v <= 1.0) || error("Clip 'opacity' must be within 0..1 (got $val)")
        c.opacity = v
      elseif k == :scale
        v = Float64(val)
        (isfinite(v) && v > 0.0) || error("Clip 'scale' must be > 0 (got $val)")
        c.scale = v
      elseif k == :pos
        c.pos = _validate_pos(val)
      elseif k == :crop
        c.crop = _validate_crop(val)
      elseif k == :fade_in
        v = Float64(val)
        (isfinite(v) && v >= 0.0) || error("Clip 'fade_in' must be >= 0 (got $val)")
        c.fade_in = v
      elseif k == :fade_out
        v = Float64(val)
        (isfinite(v) && v >= 0.0) || error("Clip 'fade_out' must be >= 0 (got $val)")
        c.fade_out = v
      elseif k == :fx
        c.fx = _validate_fx(val)
      elseif k == :text
        c.text = String(val)
      elseif k == :font
        c.font = String(val)
      elseif k == :font_size
        v = Float64(val)
        (isfinite(v) && v > 0.0) || error("Clip 'font_size' must be > 0 (got $val)")
        c.font_size = v
      elseif k == :font_weight
        v = Int(val)
        v > 0 || error("Clip 'font_weight' must be > 0 (got $val)")
        c.font_weight = v
      elseif k == :color
        s = strip(String(val))
        isempty(s) && error("Clip 'color' cannot be empty")
        c.color = String(s)
      elseif k == :bg
        c.bg = String(val)
      elseif k == :align
        s = lowercase(strip(String(val)))
        s in ("left", "center", "right") ||
          error("Invalid 'align' value '$val' (expected left, center, or right)")
        c.align = s
      elseif k == :caption_style
        s = lowercase(strip(String(val)))
        s in ("bottom", "middle", "top") ||
          error("Invalid 'caption_style' value '$val' (expected bottom, middle, or top)")
        c.caption_style = s
      elseif k == :cues
        c.cues = _validate_cues(val)
      elseif k == :fit
        s = lowercase(strip(String(val)))
        s in ("cover", "contain") ||
          error("Invalid 'fit' value '$val' (expected cover or contain)")
        c.fit = s
      elseif k == :track
        s = strip(String(val))
        isempty(s) && error("Clip 'track' cannot be empty")
        c.track = String(s)
      elseif k == :at
        v = Float64(val)
        (isfinite(v) && v >= 0.0) || error("Clip 'at' must be >= 0 (got $val)")
        c.at = v
      elseif k == :dur
        v = Float64(val)
        (isfinite(v) && v >= md - 1e-9) ||
          error("Clip 'dur' ($(val)s) must be >= one frame ($(round(md; digits=4))s)")
        c.dur = v
      elseif k == :in_pt
        v = Float64(val)
        (isfinite(v) && v >= 0.0) || error("Clip 'in_pt' must be >= 0 (got $val)")
        c.in_pt = v
      elseif k == :out_pt
        v = Float64(val)
        (isfinite(v) && v >= 0.0) || error("Clip 'out_pt' must be >= 0 (got $val)")
        c.out_pt = v
      elseif k == :src
        c.src = String(val)
      end
    end

    c.out_pt >= c.in_pt ||
      error("Clip 'out_pt' ($(c.out_pt)) cannot be before 'in_pt' ($(c.in_pt))")

    if (:speed in keys_set) && !(:dur in keys_set) &&
       (c.kind == :video || c.kind == :audio) && c.out_pt > c.in_pt
      new_dur = (c.out_pt - c.in_pt) / c.speed
      new_dur >= md - 1e-9 ||
        error("Resulting duration ($(round(new_dur; digits=4))s) at speed $(c.speed)x is shorter than one frame")
      c.dur = new_dur
    end

    if (:dur in keys_set) || (:speed in keys_set)
      c.fade_in = min(c.fade_in, c.dur)
      c.fade_out = min(c.fade_out, c.dur)
    end

    c
  end
end

"""
High-level rough-cut command executed inside a single undoable `batch!`.
- When `keep == false`: removes all timeline intervals in `ranges` on `track`
  (merging overlaps, splitting straddling clips, and ripple-closing gaps from
  latest to earliest so earlier timestamps remain valid).
- When `keep == true`: computes the complement of `ranges` within `[0, track_end]`
  and removes those intervals, joining only the kept ranges tightly together.
"""
function cut_ranges!(doc::Document, ranges::AbstractVector{<:Tuple{Real,Real}};
                     keep::Bool=false, track::AbstractString="v1")::Document
  trk = String(track)
  for (a_raw, b_raw) in ranges
    a, b = Float64(a_raw), Float64(b_raw)
    (isfinite(a) && isfinite(b) && a >= 0.0 && b >= a) ||
      error("Invalid cut range ($a_raw, $b_raw): must have 0 <= start <= stop")
  end

  has_track_clips = false
  track_end = 0.0
  for c in doc.cut.clips
    if c.track == trk
      has_track_clips = true
      track_end = max(track_end, Cuts.clip_end(c))
    end
  end
  has_track_clips || return doc

  remove_ranges = if !keep
    _merge_ranges(ranges)
  else
    clamped = Tuple{Float64,Float64}[
      (clamp(Float64(a), 0.0, track_end), clamp(Float64(b), 0.0, track_end))
      for (a, b) in ranges
    ]
    kept = _merge_ranges(clamped)
    comp = Tuple{Float64,Float64}[]
    pos = 0.0
    for (a, b) in kept
      if a > pos + EPS
        push!(comp, (pos, a))
      end
      pos = max(pos, b)
    end
    if track_end > pos + EPS
      push!(comp, (pos, track_end))
    end
    comp
  end

  effective_ranges = Tuple{Float64,Float64}[
    r for r in remove_ranges
    if any(c -> c.track == trk && (Cuts.clip_end(c) > r[1] + EPS || c.at > r[1] + EPS), doc.cut.clips)
  ]
  isempty(effective_ranges) && return doc

  batch!(doc, keep ? "Keep ranges on $trk" : "Cut ranges on $trk") do
    md = min_dur(doc.cut)
    for (lo, hi) in reverse(effective_ranges)
      span_len = hi - lo
      span_len <= EPS && continue

      # 1. Split any clip on `trk` strictly straddling `hi`
      hi_ids = String[
        c.id for c in doc.cut.clips
        if c.track == trk && hi >= c.at + md - 1e-9 && hi <= Cuts.clip_end(c) - md + 1e-9
      ]
      for cid in hi_ids
        split_clip!(doc, cid, hi)
      end

      # 2. Split any clip on `trk` strictly straddling `lo`
      lo_ids = String[
        c.id for c in doc.cut.clips
        if c.track == trk && lo >= c.at + md - 1e-9 && lo <= Cuts.clip_end(c) - md + 1e-9
      ]
      for cid in lo_ids
        split_clip!(doc, cid, lo)
      end

      # 3. Delete enclosed clips (never deleting 0-duration clips sitting strictly on `lo` or `hi`)
      #    and trim any sub-frame boundary overhangs
      to_delete = String[]
      for c in copy(doc.cut.clips)
        c.track == trk || continue
        ce = Cuts.clip_end(c)
        enclosed = c.dur <= EPS ?
          (c.at > lo + EPS && c.at < hi - EPS) :
          (c.at >= lo - EPS && ce <= hi + EPS)
        if enclosed
          _require_unlocked(c)
          push!(to_delete, c.id)
        elseif c.at < hi - EPS && ce > lo + EPS
          _require_unlocked(c)
          left_rem = lo - c.at
          right_rem = ce - hi
          if left_rem < md - 1e-9 && right_rem >= md - 1e-9
            trim_clip!(doc, c.id; in_delta = hi - c.at, ripple = false)
          elseif right_rem < md - 1e-9 && left_rem >= md - 1e-9
            trim_clip!(doc, c.id; out_delta = lo - ce, ripple = false)
          else
            push!(to_delete, c.id)
          end
        end
      end

      if !isempty(to_delete)
        delete_clips!(doc, to_delete; ripple=false)
      end

      # 4. Shift downstream surviving clips on `trk` left by `span_len`
      commit!(doc, "Ripple shift") do cut
        for c in cut.clips
          c.track == trk || continue
          if c.at >= hi - EPS
            _require_unlocked(c)
            c.at = max(0.0, c.at - span_len)
            abs(c.at) < 1e-12 && (c.at = 0.0)
          end
        end
      end
    end
  end
  doc
end

# --- markers, work range & project settings ------------------------------------------

"Add a timeline marker at `at` seconds"
function add_marker!(doc::Document, at::Real, label::AbstractString;
                     color::AbstractString="")::Cuts.Marker
  t = Float64(at)
  (isfinite(t) && t >= 0.0) || error("Marker time 'at' must be >= 0 (got $at)")
  commit!(doc, "Add marker") do cut
    m = Cuts.Marker(t, String(label), String(color))
    push!(cut.markers, m)
    m
  end
end

"Delete a timeline marker by 1-based index"
function delete_marker!(doc::Document, idx::Int)::Cuts.Marker
  commit!(doc, "Delete marker") do cut
    (1 <= idx <= length(cut.markers)) ||
      error("Marker index $idx out of range (1:$(length(cut.markers)))")
    m = cut.markers[idx]
    deleteat!(cut.markers, idx)
    m
  end
end

"Delete the timeline marker closest to `at` within `tol` seconds"
function delete_marker!(doc::Document; at::Real, tol::Real=1e-3)::Cuts.Marker
  t = Float64(at)
  tol_f = Float64(tol)
  (isfinite(t) && t >= 0.0 && isfinite(tol_f) && tol_f >= 0.0) ||
    error("Invalid marker lookup time or tolerance")
  commit!(doc, "Delete marker") do cut
    best_idx = 0
    best_dist = Inf
    for (i, m) in enumerate(cut.markers)
      d = abs(m.at - t)
      if d <= tol_f && d < best_dist
        best_dist = d
        best_idx = i
      end
    end
    best_idx == 0 && error("No marker found within $(tol_f)s of $(t)s")
    m = cut.markers[best_idx]
    deleteat!(cut.markers, best_idx)
    m
  end
end

delete_marker!(doc::Document, at::AbstractFloat; tol::Real=1e-3)::Cuts.Marker =
  delete_marker!(doc; at=at, tol=tol)

"Set or clear (`nothing`) the project work/export range"
function set_work!(doc::Document, work::Union{Nothing,Tuple{Real,Real}})
  commit!(doc, work === nothing ? "Clear work range" : "Set work range") do cut
    if work === nothing
      cut.work = nothing
    else
      a, b = Float64(work[1]), Float64(work[2])
      (isfinite(a) && isfinite(b) && a >= 0.0 && b >= a) ||
        error("Invalid work range ($a, $b): must have 0 <= start <= stop")
      cut.work = (a, b)
    end
    cut.work
  end
end

"Update project composition settings (`width`, `height`, `fps`, `bg`)"
function set_project!(doc::Document; width=nothing, height=nothing, fps=nothing, bg=nothing)::Cuts.Cut
  if width === nothing && height === nothing && fps === nothing && bg === nothing
    return doc.cut
  end
  commit!(doc, "Update project settings") do cut
    if width !== nothing
      w = Int(width)
      w > 0 || error("Project width must be > 0 (got $width)")
      cut.width = w
    end
    if height !== nothing
      h = Int(height)
      h > 0 || error("Project height must be > 0 (got $height)")
      cut.height = h
    end
    if fps !== nothing
      f = Float64(fps)
      (isfinite(f) && f > 0.0) || error("Project fps must be > 0 (got $fps)")
      cut.fps = f
    end
    if bg !== nothing
      s = strip(String(bg))
      isempty(s) && error("Project bg cannot be empty")
      cut.bg = String(s)
    end
    cut
  end
end
