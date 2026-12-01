# A `.cut` file describes a non-destructive video project in plain text:
# composition settings at the top, timeline markers, and indented `clip` blocks
# for video, audio, images, text titles, and captions.
#
#     size: 1920x1080
#     fps: 30
#     bg: #000000
#     work: 0:00..0:24
#
#     marker 0:00 "Hook"
#
#     clip intro
#       video: talk.mp4
#       at: 0:00
#       cut: 0:04.2..0:16.2
#       fade-in: 0.3s
#
# This file holds the data model (`Cut`, `Clip`, `Marker`, `CaptionCue`),
# timecode parsing and formatting, the resilient `.cut` parser and canonical
# formatter, SRT caption I/O, and small timeline helpers. It draws nothing.

@use "github.com/jkroso/Prospects.jl" @def

# --- data model ----------------------------------------------------------------------

"A named point on the timeline, with an optional hex colour"
@def struct Marker
  at::Float64 = 0.0
  label::String = ""
  color::String = ""
end

Marker(at::Real, label::AbstractString) = Marker(Float64(at), String(label), "")

"One timed caption line inside a `:captions` clip or `.srt` file"
@def struct CaptionCue
  start::Float64 = 0.0
  stop::Float64 = 0.0
  text::String = ""
end

"One item placed on a track: video, audio, image, text title, or captions"
@def mutable struct Clip
  id::String = ""
  kind::Symbol = :video              # :video, :audio, :image, :text, or :captions
  track::String = "v1"               # v1, v2, ... for video/overlays; a1, a2, ... for audio
  at::Float64 = 0.0                  # timeline start in seconds
  dur::Float64 = 0.0                 # timeline duration in seconds
  on::Bool = true
  lock::Bool = false
  src::String = ""                   # media path relative to the .cut file, or .srt path
  in_pt::Float64 = 0.0               # source trim start in seconds
  out_pt::Float64 = 0.0              # source trim end in seconds
  speed::Float64 = 1.0
  fit::String = "cover"              # "cover" or "contain"
  gain_db::Float64 = 0.0
  muted::Bool = false
  opacity::Float64 = 1.0
  scale::Float64 = 1.0
  pos::Any = ""                      # preset name (e.g. "bottom-left") or (x, y) tuple
  crop::Union{Nothing,NTuple{4,Float64}} = nothing   # (left, top, right, bottom)
  fade_in::Float64 = 0.0
  fade_out::Float64 = 0.0
  fx::Dict{String,Float64} = Dict{String,Float64}()  # e.g. brightness, contrast, saturation, blur
  text::String = ""
  font::String = ""
  font_size::Float64 = 48.0
  font_weight::Int = 700
  color::String = "#ffffff"
  bg::String = ""
  align::String = "center"           # "left", "center", or "right"
  caption_style::String = "bottom"   # "bottom", "middle", or "top"
  cues::Vector{CaptionCue} = CaptionCue[]
  extra::Vector{Pair{String,String}} = Pair{String,String}[]  # unrecognized keys kept in order
end

"A full video project parsed from a `.cut` file"
@def mutable struct Cut
  width::Int = 1920
  height::Int = 1080
  fps::Float64 = 30.0
  bg::String = "#000000"
  work::Union{Nothing,Tuple{Float64,Float64}} = nothing
  markers::Vector{Marker} = Marker[]
  clips::Vector{Clip} = Clip[]
  extra::Vector{Pair{String,String}} = Pair{String,String}[]
end

"An empty 1080p 30fps project"
default_cut()::Cut = Cut()

# --- swatches ------------------------------------------------------------------------

"""
The colours of the row of swatches called `name` in the editor, such as `text-colours`.
`default` is the row of a file that doesn't change it. A file that changes a row keeps the
whole row as one line of its header, such as `text-colours: #ffffff #000000 #f97316`, where
`none` stands for no colour, which shows as "" here.
"""
function swatches(cut::Cut, name::AbstractString, default)::Vector{String}
  i = findfirst(p -> lowercase(p.first) == name, cut.extra)
  i === nothing && return collect(String, default)
  row = [c == "none" ? "" : String(c) for c in split(cut.extra[i].second)]
  isempty(row) ? collect(String, default) : row
end

"Give swatch `i` of the row `name` the colour `hex`. A row that's back to `default` leaves the header."
function set_swatch!(cut::Cut, name::AbstractString, default, i::Integer, hex::AbstractString)
  row = swatches(cut, name, default)
  1 <= i <= length(row) || error("No swatch $i in the row '$name'")
  row[i] = String(hex)
  at = findfirst(p -> lowercase(p.first) == name, cut.extra)
  if row == collect(String, default)
    at === nothing || deleteat!(cut.extra, at)
  else
    line = String(name) => join((isempty(c) ? "none" : c for c in row), " ")
    at === nothing ? push!(cut.extra, line) : (cut.extra[at] = line)
  end
  row
end

# --- timecodes -----------------------------------------------------------------------

const RE_MS = r"^(?:\d+(?:\.\d+)?|\.\d+)ms$"i
const RE_SEC = r"^(?:\d+(?:\.\d+)?|\.\d+)s$"i
const RE_NUM = r"^(?:\d+(?:\.\d+)?|\.\d+)$"
const RE_MMSS = r"^(\d+):(\d{1,2}(?:\.\d+)?)$"
const RE_HHMMSS = r"^(\d+):(\d{1,2}):(\d{1,2}(?:\.\d+)?)$"

"""
Parse a non-negative timecode in seconds, or return `nothing` if invalid.
Accepts `SS`, `SS.ms`, `MM:SS`, `MM:SS.ms`, `HH:MM:SS`, `HH:MM:SS.ms`,
`3s`, `0.3s`, and `500ms`.
"""
function parse_time(s::AbstractString)::Union{Nothing,Float64}
  t = strip(s)
  isempty(t) && return nothing

  if occursin(RE_MS, t)
    v = tryparse(Float64, @view t[1:end-2])
    return v === nothing || !isfinite(v) || v < 0 ? nothing : v / 1000.0
  elseif occursin(RE_SEC, t)
    v = tryparse(Float64, @view t[1:end-1])
    return v === nothing || !isfinite(v) || v < 0 ? nothing : v
  elseif occursin(RE_NUM, t)
    v = tryparse(Float64, t)
    return v === nothing || !isfinite(v) || v < 0 ? nothing : v
  end

  m = match(RE_MMSS, t)
  if m !== nothing
    mins = tryparse(Int, m.captures[1])
    secs = tryparse(Float64, m.captures[2])
    (mins === nothing || secs === nothing || secs >= 60.0) && return nothing
    return mins * 60.0 + secs
  end

  m = match(RE_HHMMSS, t)
  if m !== nothing
    hrs = tryparse(Int, m.captures[1])
    mins = tryparse(Int, m.captures[2])
    secs = tryparse(Float64, m.captures[3])
    (hrs === nothing || mins === nothing || secs === nothing || mins >= 60 || secs >= 60.0) && return nothing
    return hrs * 3600.0 + mins * 60.0 + secs
  end

  nothing
end

"Parse a `T1..T2` time range where `T1 <= T2`, or return `nothing` if invalid."
function parse_time_range(s::AbstractString)::Union{Nothing,Tuple{Float64,Float64}}
  parts = split(s, "..")
  length(parts) == 2 || return nothing
  a = parse_time(parts[1])
  b = parse_time(parts[2])
  (a === nothing || b === nothing || b < a) && return nothing
  (a, b)
end

"""
Format a time in seconds cleanly as `M:SS`, `M:SS.cc`, `H:MM:SS`, or `H:MM:SS.cc`.
Whole seconds omit `.00`; fractional seconds round to centiseconds with carry-over.
"""
function format_time(s::Real)::String
  f = Float64(s)
  (!isfinite(f) || f <= 0.0) && return "0:00"
  total_cs = round(Int, f * 100.0)
  cs = total_cs % 100
  total_s = total_cs ÷ 100
  sec = total_s % 60
  total_m = total_s ÷ 60
  min = total_m % 60
  hr = total_m ÷ 60
  base = hr > 0 ?
    "$(hr):$(lpad(min, 2, '0')):$(lpad(sec, 2, '0'))" :
    "$(min):$(lpad(sec, 2, '0'))"
  cs > 0 ? "$(base).$(lpad(cs, 2, '0'))" : base
end

"Format a float concisely without trailing `.0` noise"
function format_num(x::Real)::String
  f = Float64(x)
  f == 0.0 && return "0"
  r = round(f; digits=6)
  r == 0.0 && return "0"
  if isinteger(r) && abs(r) < 1e15
    return string(Int(r))
  end
  string(r)
end

"Format a duration cleanly (`3s`, `0.3s`, or `1:15` for a minute or longer)"
function format_dur(s::Real)::String
  f = Float64(s)
  (!isfinite(f) || f <= 0.0) && return "0s"
  round(Int, f * 100.0) >= 6000 && return format_time(f)
  "$(format_num(round(f; digits=3)))s"
end

# --- string and comment helpers ------------------------------------------------------

const POS_PRESETS = Set([
  "center", "bottom-left", "bottom-right", "top-left", "top-right",
  "bottom", "top", "left", "right"
])

const RE_HEX_COLOR = r"^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})(?:\s|$)"

"""
Strip `#` comments outside double quotes while preserving hex colour tokens
such as `#111111` or `#00000099`. A `#` at the start of a line is always a comment.
"""
function strip_comment(line::AbstractString)::String
  in_quote = false
  escaped = false
  seen_non_ws = false
  prev_ws = true
  i = firstindex(line)
  last_i = lastindex(line)

  while i <= last_i
    c = line[i]
    if in_quote
      if escaped
        escaped = false
      elseif c == '\\'
        escaped = true
      elseif c == '"'
        in_quote = false
      end
      seen_non_ws = true
      prev_ws = false
    else
      if c == '"'
        in_quote = true
        seen_non_ws = true
        prev_ws = false
      elseif c == '#'
        if !seen_non_ws
          return i == firstindex(line) ? "" : String(line[1:prevind(line, i)])
        elseif prev_ws && !occursin(RE_HEX_COLOR, @view line[i:end])
          return String(line[1:prevind(line, i)])
        end
        seen_non_ws = true
        prev_ws = false
      elseif isspace(c)
        prev_ws = true
      else
        seen_non_ws = true
        prev_ws = false
      end
    end
    i = nextind(line, i)
  end
  String(line)
end

"Unquote a double-quoted string with `\\n`, `\\t`, `\\r`, `\\\"`, `\\\\` escapes"
function unquote_string(s::AbstractString)::String
  t = strip(s)
  if ncodeunits(t) >= 2 && first(t) == '"' && last(t) == '"'
    inner = @view t[nextind(t, firstindex(t)):prevind(t, lastindex(t))]
    buf = IOBuffer()
    escaped = false
    for c in inner
      if escaped
        if c == 'n'
          write(buf, '\n')
        elseif c == 't'
          write(buf, '\t')
        elseif c == 'r'
          write(buf, '\r')
        elseif c == '"'
          write(buf, '"')
        elseif c == '\\'
          write(buf, '\\')
        else
          write(buf, '\\', c)
        end
        escaped = false
      elseif c == '\\'
        escaped = true
      else
        write(buf, c)
      end
    end
    escaped && write(buf, '\\')
    return String(take!(buf))
  end
  String(t)
end

"Quote a string with escapes suitable for `.cut` files"
function quote_string(s::AbstractString)::String
  buf = IOBuffer()
  write(buf, '"')
  for c in s
    if c == '\\'
      write(buf, "\\\\")
    elseif c == '"'
      write(buf, "\\\"")
    elseif c == '\n'
      write(buf, "\\n")
    elseif c == '\t'
      write(buf, "\\t")
    elseif c == '\r'
      write(buf, "\\r")
    else
      write(buf, c)
    end
  end
  write(buf, '"')
  String(take!(buf))
end

"Escape newlines and backslashes so a multiline caption cue stays on one `.cut` line"
function escape_cue_text(s::AbstractString)::String
  buf = IOBuffer()
  for c in s
    if c == '\\'
      write(buf, "\\\\")
    elseif c == '\n'
      write(buf, "\\n")
    elseif c == '\r'
      write(buf, "\\r")
    else
      write(buf, c)
    end
  end
  String(take!(buf))
end

"Unescape `\\n`, `\\r`, and `\\\\` in an inline caption cue"
function unescape_cue_text(s::AbstractString)::String
  buf = IOBuffer()
  escaped = false
  for c in s
    if escaped
      if c == 'n'
        write(buf, '\n')
      elseif c == 'r'
        write(buf, '\r')
      elseif c == '\\'
        write(buf, '\\')
      else
        write(buf, '\\', c)
      end
      escaped = false
    elseif c == '\\'
      escaped = true
    else
      write(buf, c)
    end
  end
  escaped && write(buf, '\\')
  String(take!(buf))
end

# --- parser --------------------------------------------------------------------------

const DEFAULT_STILL_DUR = 3.0

"Finalize inferred duration on a clip once all of its lines have been read"
function finalize_clip!(c::Clip, has_dur::Bool, has_cut::Bool)
  has_dur && return c
  if c.kind == :video || c.kind == :audio
    if has_cut || c.out_pt > c.in_pt
      c.dur = max(0.0, (c.out_pt - c.in_pt) / c.speed)
    end
  elseif c.kind == :captions
    if !isempty(c.cues)
      c.dur = maximum(cue.stop for cue in c.cues)
    end
  elseif c.kind == :text || c.kind == :image
    c.dur = DEFAULT_STILL_DUR
  end
  c
end

"Parse a `marker <time> [#color] <label>` line"
function parse_marker!(cut::Cut, rest::AbstractString, lineno::Int, warnings::Vector{String})
  s = strip(rest)
  if isempty(s)
    push!(warnings, "Line $lineno: marker is missing a timecode")
    return
  end

  # First whitespace-delimited token is the timecode
  m = match(r"^(\S+)(?:\s+(.*))?$", s)
  t_str = m.captures[1]
  tail = m.captures[2] === nothing ? "" : strip(m.captures[2])
  t = parse_time(t_str)
  if t === nothing
    push!(warnings, "Line $lineno: invalid marker timecode '$t_str'")
    return
  end

  color = ""
  cm = match(r"^(#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8}))(?:\s+(.*))?$", tail)
  if cm !== nothing
    color = String(cm.captures[1])
    tail = cm.captures[2] === nothing ? "" : strip(cm.captures[2])
  end

  label = unquote_string(tail)
  push!(cut.markers, Marker(t, label, color))
end

"Parse a single indented field inside a `clip` block"
function parse_clip_field!(c::Clip, key_raw::AbstractString, val_raw::AbstractString,
                           has_track::Ref{Bool}, has_dur::Ref{Bool}, has_cut::Ref{Bool},
                           lineno::Int, warnings::Vector{String})
  key = lowercase(strip(key_raw))
  val = strip(val_raw)

  if key == "video"
    c.kind = :video
    c.src = unquote_string(val)
  elseif key == "audio"
    c.kind = :audio
    c.src = unquote_string(val)
    if !has_track[]
      c.track = "a1"
    end
  elseif key == "image"
    c.kind = :image
    c.src = unquote_string(val)
  elseif key == "text"
    c.kind = :text
    c.text = unquote_string(val)
  elseif key == "captions"
    c.kind = :captions
    v = unquote_string(val)
    lv = lowercase(v)
    if lv in ("bottom", "middle", "top")
      c.caption_style = lv
      c.src = ""
    else
      c.src = v
    end
  elseif key == "track"
    if isempty(val)
      push!(warnings, "Line $lineno: empty 'track' value")
    else
      c.track = String(val)
      has_track[] = true
    end
  elseif key == "at"
    m = match(r"^(.+?)\s+for\s+(.+)$"i, val)
    if m !== nothing
      t = parse_time(m.captures[1])
      d = parse_time(m.captures[2])
      if t === nothing
        push!(warnings, "Line $lineno: invalid 'at' timecode '$(strip(m.captures[1]))'")
      else
        c.at = t
      end
      if d === nothing
        push!(warnings, "Line $lineno: invalid 'for' duration '$(strip(m.captures[2]))'")
      else
        c.dur = d
        has_dur[] = true
      end
    else
      t = parse_time(val)
      if t === nothing
        push!(warnings, "Line $lineno: invalid 'at' timecode '$val'")
      else
        c.at = t
      end
    end
  elseif key == "for"
    d = parse_time(val)
    if d === nothing
      push!(warnings, "Line $lineno: invalid 'for' duration '$val'")
    else
      c.dur = d
      has_dur[] = true
    end
  elseif key == "cut"
    parts = split(val, "..")
    if length(parts) != 2
      push!(warnings, "Line $lineno: invalid 'cut' range '$val' (expected in..out)")
    else
      a = parse_time(parts[1])
      b = parse_time(parts[2])
      if a === nothing || b === nothing
        push!(warnings, "Line $lineno: invalid timecode in 'cut: $val'")
      elseif b < a
        push!(warnings, "Line $lineno: 'cut' out-point is before in-point in '$val'")
      else
        c.in_pt = a
        c.out_pt = b
        has_cut[] = true
      end
    end
  elseif key == "speed"
    v_str = strip(replace(val, r"x$"i => ""))
    v = tryparse(Float64, v_str)
    if v === nothing || !isfinite(v) || v <= 0.0
      push!(warnings, "Line $lineno: invalid 'speed' value '$val' (must be > 0)")
    else
      c.speed = v
    end
  elseif key == "fit"
    lv = lowercase(val)
    if lv in ("cover", "contain")
      c.fit = lv
    else
      push!(warnings, "Line $lineno: invalid 'fit' value '$val' (expected cover or contain)")
    end
  elseif key == "gain"
    v_str = replace(val, r"db$"i => "") |> strip
    v = tryparse(Float64, v_str)
    if v === nothing || !isfinite(v)
      push!(warnings, "Line $lineno: invalid 'gain' value '$val'")
    else
      c.gain_db = v
    end
  elseif key == "muted" || key == "on" || key == "lock"
    lv = lowercase(val)
    if lv == "true" || lv == "false"
      b = lv == "true"
      if key == "muted"
        c.muted = b
      elseif key == "on"
        c.on = b
      else
        c.lock = b
      end
    else
      push!(warnings, "Line $lineno: invalid boolean for '$key': '$val'")
    end
  elseif key == "opacity"
    v = tryparse(Float64, val)
    if v === nothing || !isfinite(v) || v < 0.0 || v > 1.0
      push!(warnings, "Line $lineno: invalid 'opacity' value '$val' (expected 0..1)")
    else
      c.opacity = v
    end
  elseif key == "scale"
    v = tryparse(Float64, val)
    if v === nothing || !isfinite(v) || v <= 0.0
      push!(warnings, "Line $lineno: invalid 'scale' value '$val' (must be > 0)")
    else
      c.scale = v
    end
  elseif key == "pos"
    lv = lowercase(val)
    if lv in POS_PRESETS
      c.pos = lv
    else
      cleaned = strip(val, [' ', '\t', '(', ')'])
      parts = split(cleaned, ',')
      if length(parts) == 2
        x = tryparse(Float64, strip(parts[1]))
        y = tryparse(Float64, strip(parts[2]))
        if x !== nothing && y !== nothing && isfinite(x) && isfinite(y)
          c.pos = (x, y)
        else
          push!(warnings, "Line $lineno: invalid 'pos' coordinates '$val'")
        end
      else
        push!(warnings, "Line $lineno: invalid 'pos' value '$val'")
      end
    end
  elseif key == "crop"
    cleaned = strip(val, [' ', '\t', '(', ')'])
    parts = split(cleaned, ',')
    if length(parts) == 4
      nums = [tryparse(Float64, strip(p)) for p in parts]
      if all(v -> v !== nothing && isfinite(v) && v >= 0.0, nums)
        c.crop = (nums[1], nums[2], nums[3], nums[4])
      else
        push!(warnings, "Line $lineno: invalid 'crop' values '$val'")
      end
    else
      push!(warnings, "Line $lineno: invalid 'crop' value '$val' (expected l, t, r, b)")
    end
  elseif key == "fade-in"
    d = parse_time(val)
    if d === nothing
      push!(warnings, "Line $lineno: invalid 'fade-in' duration '$val'")
    else
      c.fade_in = d
    end
  elseif key == "fade-out"
    d = parse_time(val)
    if d === nothing
      push!(warnings, "Line $lineno: invalid 'fade-out' duration '$val'")
    else
      c.fade_out = d
    end
  elseif key == "fx"
    for entry in split(val, ',')
      e = strip(entry)
      isempty(e) && continue
      toks = split(e)
      if length(toks) == 2
        v = tryparse(Float64, toks[2])
        if v !== nothing && isfinite(v)
          c.fx[lowercase(toks[1])] = v
          continue
        end
      end
      push!(warnings, "Line $lineno: invalid 'fx' entry '$e'")
    end
  elseif key == "font"
    c.font = unquote_string(val)
  elseif key == "size"
    v_str = strip(replace(val, r"px$"i => ""))
    v = tryparse(Float64, v_str)
    if v === nothing || !isfinite(v) || v <= 0.0
      push!(warnings, "Line $lineno: invalid 'size' value '$val'")
    else
      c.font_size = v
    end
  elseif key == "weight"
    lv = lowercase(val)
    if lv == "normal"
      c.font_weight = 400
    elseif lv == "bold"
      c.font_weight = 700
    else
      v = tryparse(Int, val)
      if v === nothing || v <= 0
        push!(warnings, "Line $lineno: invalid 'weight' value '$val'")
      else
        c.font_weight = v
      end
    end
  elseif key == "color"
    if isempty(val)
      push!(warnings, "Line $lineno: empty 'color' value")
    else
      c.color = String(val)
    end
  elseif key == "bg"
    c.bg = String(val)
  elseif key == "align"
    lv = lowercase(val)
    if lv in ("left", "center", "right")
      c.align = lv
    else
      push!(warnings, "Line $lineno: invalid 'align' value '$val' (expected left, center, or right)")
    end
  else
    push!(c.extra, String(strip(key_raw)) => String(val))
  end
end

"""
Parse a plain-text `.cut` document into `(cut, warnings)`.
Never throws on syntax mistakes; malformed lines emit line-numbered warnings
and leave sensible defaults intact, while unknown keys are preserved in `extra`.
"""
function parse_cut(text::AbstractString)::Tuple{Cut,Vector{String}}
  cut = Cut()
  warnings = String[]

  current::Union{Nothing,Clip} = nothing
  has_track = Ref(false)
  has_dur = Ref(false)
  has_cut = Ref(false)

  normalized = replace(text, "\r\n" => "\n", "\r" => "\n")
  lines = split(normalized, '\n')

  for (lineno, raw_line) in enumerate(lines)
    raw_trimmed = strip(raw_line)
    isempty(raw_trimmed) && continue
    startswith(raw_trimmed, '#') && continue

    indented = startswith(raw_line, ' ') || startswith(raw_line, '\t')

    if indented
      if current === nothing
        push!(warnings, "Line $lineno: indented line outside of a clip block")
        continue
      end

      # Caption cues (`start..end | text`) are matched before stripping `#` or splitting on `:`,
      # skipping lines that look like `key: value` fields whose values happen to contain `..` and `|`.
      if current.kind == :captions && occursin('|', raw_trimmed)
        bar = findfirst('|', raw_trimmed)
        lhs = strip(@view raw_trimmed[1:prevind(raw_trimmed, bar)])
        if occursin("..", lhs) && !occursin(r"^[A-Za-z_][A-Za-z0-9_-]*:", lhs)
          rhs = strip(@view raw_trimmed[nextind(raw_trimmed, bar):end])
          rng = parse_time_range(lhs)
          if rng === nothing
            push!(warnings, "Line $lineno: invalid caption cue time range '$lhs'")
          else
            push!(current.cues, CaptionCue(rng[1], rng[2], unescape_cue_text(rhs)))
          end
          continue
        end
      end

      cleaned = strip(strip_comment(raw_line))
      isempty(cleaned) && continue

      colon = findfirst(':', cleaned)
      if colon === nothing
        push!(warnings, "Line $lineno: expected 'key: value' inside clip '$(current.id)'")
        continue
      end
      k = strip(@view cleaned[1:prevind(cleaned, colon)])
      if isempty(k)
        push!(warnings, "Line $lineno: empty key in '$cleaned'")
        continue
      end
      v = @view cleaned[nextind(cleaned, colon):end]
      parse_clip_field!(current, k, v, has_track, has_dur, has_cut, lineno, warnings)
      continue
    end

    # Top-level line closes any open clip block
    if current !== nothing
      finalize_clip!(current, has_dur[], has_cut[])
      current = nothing
    end

    cleaned = strip(strip_comment(raw_line))
    isempty(cleaned) && continue

    # `clip` or `clip <id>`
    cm = match(r"^clip(?:\s+(.*))?$", cleaned)
    if cm !== nothing
      raw_id = cm.captures[1] === nothing ? "" : strip(cm.captures[1])
      id = isempty(raw_id) ? unique_clip_id(cut, "clip") : unquote_string(raw_id)
      c = Clip(id=id)
      push!(cut.clips, c)
      current = c
      has_track[] = false
      has_dur[] = false
      has_cut[] = false
      continue
    end

    # `marker <time> [#color] <label>`
    mm = match(r"^marker(?:\s+(.*))?$", cleaned)
    if mm !== nothing
      parse_marker!(cut, mm.captures[1] === nothing ? "" : mm.captures[1], lineno, warnings)
      continue
    end

    # Top-level `key: value` header field
    colon = findfirst(':', cleaned)
    if colon === nothing
      push!(warnings, "Line $lineno: unrecognized line '$cleaned'")
      continue
    end

    orig_key = strip(@view cleaned[1:prevind(cleaned, colon)])
    if isempty(orig_key)
      push!(warnings, "Line $lineno: empty key in '$cleaned'")
      continue
    end
    key = lowercase(orig_key)
    val = strip(@view cleaned[nextind(cleaned, colon):end])

    if key == "size"
      sm = match(r"^(\d+)\s*[xX]\s*(\d+)$", val)
      if sm === nothing
        push!(warnings, "Line $lineno: invalid 'size' value '$val' (expected WxH)")
      else
        w = tryparse(Int, sm.captures[1])
        h = tryparse(Int, sm.captures[2])
        if w === nothing || h === nothing || w <= 0 || h <= 0
          push!(warnings, "Line $lineno: invalid 'size' dimensions '$val'")
        else
          cut.width = w
          cut.height = h
        end
      end
    elseif key == "fps"
      v = tryparse(Float64, val)
      if v === nothing || !isfinite(v) || v <= 0.0
        push!(warnings, "Line $lineno: invalid 'fps' value '$val' (must be > 0)")
      else
        cut.fps = v
      end
    elseif key == "bg"
      if isempty(val)
        push!(warnings, "Line $lineno: empty 'bg' value")
      else
        cut.bg = String(val)
      end
    elseif key == "work"
      rng = parse_time_range(val)
      if rng === nothing
        push!(warnings, "Line $lineno: invalid 'work' time range '$val'")
      else
        cut.work = rng
      end
    else
      push!(cut.extra, String(orig_key) => String(val))
    end
  end

  if current !== nothing
    finalize_clip!(current, has_dur[], has_cut[])
  end

  (cut, warnings)
end

# --- canonical formatter -------------------------------------------------------------

"Quote a path or bare value only when it contains characters that need quoting"
function format_bare_or_quoted(s::AbstractString)::String
  if !isempty(s) && (any(ch -> ch in ('"', '\n', '\r', '\t', '#'), s) || isspace(first(s)) || isspace(last(s)))
    return quote_string(s)
  end
  String(s)
end

"True when `c.dur` cannot be inferred from its source range or caption cues"
function needs_explicit_dur(c::Clip)::Bool
  if c.kind == :video || c.kind == :audio
    inferred = c.out_pt > c.in_pt ? (c.out_pt - c.in_pt) / c.speed : 0.0
    return abs(c.dur - inferred) > 1e-4
  elseif c.kind == :captions
    inferred = isempty(c.cues) ? 0.0 : maximum(cue.stop for cue in c.cues)
    return abs(c.dur - inferred) > 1e-4
  else
    # :text and :image always emit explicit duration so zero or custom durations round-trip
    return true
  end
end

"Format a `Cut` as canonical, minimal `.cut` text that round-trips cleanly"
function format_cut(cut::Cut)::String
  lines = String[]

  # Header
  push!(lines, "size: $(cut.width)x$(cut.height)")
  push!(lines, "fps: $(format_num(cut.fps))")
  cut.bg != "#000000" && push!(lines, "bg: $(cut.bg)")
  cut.work !== nothing && push!(lines, "work: $(format_time(cut.work[1]))..$(format_time(cut.work[2]))")
  for (k, v) in cut.extra
    push!(lines, "$(k): $(v)")
  end

  # Markers
  if !isempty(cut.markers)
    push!(lines, "")
    for m in cut.markers
      if !isempty(m.color)
        push!(lines, "marker $(format_time(m.at)) $(m.color) $(quote_string(m.label))")
      else
        push!(lines, "marker $(format_time(m.at)) $(quote_string(m.label))")
      end
    end
  end

  # Clips
  for c in cut.clips
    push!(lines, "")
    push!(lines, isempty(c.id) ? "clip" : "clip $(format_bare_or_quoted(c.id))")

    if c.kind == :video
      push!(lines, "  video: $(format_bare_or_quoted(c.src))")
    elseif c.kind == :audio
      push!(lines, "  audio: $(format_bare_or_quoted(c.src))")
    elseif c.kind == :image
      push!(lines, "  image: $(format_bare_or_quoted(c.src))")
    elseif c.kind == :text
      push!(lines, "  text: $(quote_string(c.text))")
    elseif c.kind == :captions
      val = isempty(c.src) ? c.caption_style : format_bare_or_quoted(c.src)
      push!(lines, "  captions: $(val)")
    end

    default_track = c.kind == :audio ? "a1" : "v1"
    c.track != default_track && push!(lines, "  track: $(c.track)")

    if needs_explicit_dur(c)
      push!(lines, "  at: $(format_time(c.at)) for $(format_dur(c.dur))")
    else
      push!(lines, "  at: $(format_time(c.at))")
    end

    if c.in_pt != 0.0 || c.out_pt != 0.0
      push!(lines, "  cut: $(format_time(c.in_pt))..$(format_time(c.out_pt))")
    end

    c.speed != 1.0 && push!(lines, "  speed: $(format_num(c.speed))")
    c.fit != "cover" && push!(lines, "  fit: $(c.fit)")
    c.gain_db != 0.0 && push!(lines, "  gain: $(format_num(c.gain_db))dB")
    c.muted && push!(lines, "  muted: true")
    !c.on && push!(lines, "  on: false")
    c.lock && push!(lines, "  lock: true")
    c.opacity != 1.0 && push!(lines, "  opacity: $(format_num(c.opacity))")
    c.scale != 1.0 && push!(lines, "  scale: $(format_num(c.scale))")

    if c.pos isa Tuple{Real,Real}
      push!(lines, "  pos: $(format_num(c.pos[1])), $(format_num(c.pos[2]))")
    elseif c.pos isa AbstractString && !isempty(c.pos)
      push!(lines, "  pos: $(c.pos)")
    end

    if c.crop !== nothing
      l, t, r, b = c.crop
      push!(lines, "  crop: $(format_num(l)), $(format_num(t)), $(format_num(r)), $(format_num(b))")
    end

    c.fade_in != 0.0 && push!(lines, "  fade-in: $(format_dur(c.fade_in))")
    c.fade_out != 0.0 && push!(lines, "  fade-out: $(format_dur(c.fade_out))")

    if !isempty(c.fx)
      entries = ["$(k) $(format_num(c.fx[k]))" for k in sort(collect(keys(c.fx)))]
      push!(lines, "  fx: $(join(entries, ", "))")
    end

    !isempty(c.font) && push!(lines, "  font: $(format_bare_or_quoted(c.font))")
    c.font_size != 48.0 && push!(lines, "  size: $(format_num(c.font_size))")
    c.font_weight != 700 && push!(lines, "  weight: $(c.font_weight)")
    c.color != "#ffffff" && push!(lines, "  color: $(c.color)")
    !isempty(c.bg) && push!(lines, "  bg: $(c.bg)")
    c.align != "center" && push!(lines, "  align: $(c.align)")

    for (k, v) in c.extra
      push!(lines, "  $(k): $(v)")
    end

    if c.kind == :captions && !isempty(c.cues)
      for cue in c.cues
        push!(lines, "    $(format_time(cue.start))..$(format_time(cue.stop)) | $(escape_cue_text(cue.text))")
      end
    end
  end

  join(lines, '\n') * '\n'
end

# --- SRT captions --------------------------------------------------------------------

"Format a time in seconds as SubRip `HH:MM:SS,mmm`"
function format_srt_time(s::Real)::String
  f = Float64(s)
  (!isfinite(f) || f <= 0.0) && return "00:00:00,000"
  total_ms = round(Int, f * 1000.0)
  ms = total_ms % 1000
  total_s = total_ms ÷ 1000
  sec = total_s % 60
  total_m = total_s ÷ 60
  min = total_m % 60
  hr = total_m ÷ 60
  "$(lpad(hr, 2, '0')):$(lpad(min, 2, '0')):$(lpad(sec, 2, '0')),$(lpad(ms, 3, '0'))"
end

"Parse SubRip (`.srt`) text into a vector of `CaptionCue`s"
function parse_srt(text::AbstractString)::Vector{CaptionCue}
  cues = CaptionCue[]
  clean = replace(text, "\ufeff" => "", "\r\n" => "\n", "\r" => "\n")
  blocks = split(strip(clean), r"\n\s*\n")

  for block in blocks
    blines = split(block, '\n')
    isempty(blines) && continue

    # Find the `start --> stop` line (skipping optional sequence number)
    arrow_idx = findfirst(l -> occursin("-->", l), blines)
    arrow_idx === nothing && continue

    tline = strip(blines[arrow_idx])
    parts = split(tline, "-->"; limit=2)
    length(parts) == 2 || continue

    # Ignore optional positioning tags after the end timestamp
    start_tok = replace(strip(parts[1]), ',' => '.')
    stop_parts = split(strip(parts[2]))
    isempty(stop_parts) && continue
    stop_tok = replace(stop_parts[1], ',' => '.')
    a = parse_time(start_tok)
    b = parse_time(stop_tok)
    (a === nothing || b === nothing || b < a) && continue

    body = arrow_idx < length(blines) ? strip(join(blines[arrow_idx+1:end], '\n')) : ""
    push!(cues, CaptionCue(a, b, String(body)))
  end

  cues
end

"Format `CaptionCue`s as SubRip (`.srt`) text"
function format_srt(cues::Vector{CaptionCue})::String
  isempty(cues) && return ""
  blocks = String[]
  for (i, cue) in enumerate(cues)
    push!(blocks, "$(i)\n$(format_srt_time(cue.start)) --> $(format_srt_time(cue.stop))\n$(cue.text)")
  end
  join(blocks, "\n\n") * "\n"
end

# --- timeline helpers ----------------------------------------------------------------

"Timeline end position of `c` in seconds"
clip_end(c::Clip)::Float64 = c.at + c.dur

"Total project duration in seconds (max clip end or work-range end)"
function duration(cut::Cut)::Float64
  d = 0.0
  for c in cut.clips
    d = max(d, clip_end(c))
  end
  if cut.work !== nothing
    d = max(d, cut.work[2])
  end
  d
end

"True when `name` names an audio track (`a1`, `a2`, ...)"
is_audio_track(name::AbstractString)::Bool = startswith(lowercase(strip(name)), "a")

"Sort key for tracks so audio lanes sit below video lanes and lanes sort numerically (`a1 < a2 < v1 < v2`)"
function track_order(name::AbstractString)::Tuple{Int,Int}
  s = lowercase(strip(name))
  group = startswith(s, "a") ? 0 : 1
  m = match(r"(\d+)$", s)
  num = m === nothing ? 0 : something(tryparse(Int, m.captures[1]), 0)
  (group, num)
end

"Generate a clip id not yet used in `cut`"
function unique_clip_id(cut::Cut, base::AbstractString="clip")::String
  existing = Set(c.id for c in cut.clips)
  b = isempty(base) ? "clip" : String(base)
  if b != "clip" && !(b in existing)
    return b
  end
  n = b == "clip" ? 1 : 2
  while true
    cand = "$(b)-$(n)"
    cand in existing || return cand
    n += 1
  end
end

"Independent copy of a `Clip` for snapshots and undo history"
function deep_copy(c::Clip)::Clip
  Clip(
    id = c.id,
    kind = c.kind,
    track = c.track,
    at = c.at,
    dur = c.dur,
    on = c.on,
    lock = c.lock,
    src = c.src,
    in_pt = c.in_pt,
    out_pt = c.out_pt,
    speed = c.speed,
    fit = c.fit,
    gain_db = c.gain_db,
    muted = c.muted,
    opacity = c.opacity,
    scale = c.scale,
    pos = c.pos,
    crop = c.crop,
    fade_in = c.fade_in,
    fade_out = c.fade_out,
    fx = copy(c.fx),
    text = c.text,
    font = c.font,
    font_size = c.font_size,
    font_weight = c.font_weight,
    color = c.color,
    bg = c.bg,
    align = c.align,
    caption_style = c.caption_style,
    cues = copy(c.cues),
    extra = copy(c.extra),
  )
end

"Independent copy of a `Cut` for snapshots and undo history"
function deep_copy(cut::Cut)::Cut
  Cut(
    width = cut.width,
    height = cut.height,
    fps = cut.fps,
    bg = cut.bg,
    work = cut.work,
    markers = copy(cut.markers),
    clips = Clip[deep_copy(c) for c in cut.clips],
    extra = copy(cut.extra),
  )
end
