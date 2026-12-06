# Media probing, waveform peak extraction, silence detection, contact sheets,
# project media discovery, on-device transcription bridge, and timeline
# transcript projection for Ladder's video editor.

@use SHA: sha256
@use "github.com/jkroso/JSON.jl" => JSON
@use "./cut" => Cuts
@use "../files/transcribe" => Transcribe

# --- constants & path helpers --------------------------------------------------------

const VIDEO_EXTS = (".mp4", ".mov", ".m4v", ".mkv", ".webm")
const AUDIO_EXTS = (".mp3", ".m4a", ".wav", ".aif", ".aiff", ".aac", ".flac", ".caf", ".ogg")
const IMAGE_EXTS = (".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif")
const SKIP_MEDIA_DIRS = Set([".cut-cache", ".git", "exports"])

const FALLBACK_BIN_DIRS = ("/opt/homebrew/bin", "/usr/local/bin")

"""
Locate an external CLI binary (such as `ffmpeg` or `ffprobe`), checking `PATH`
first and falling back to Homebrew / `/usr/local/bin` for bundled app launches.
"""
function find_bin(name::AbstractString)::String
  n = strip(String(name))
  isempty(n) && error("Binary name cannot be empty")
  found = Sys.which(n)
  found !== nothing && return found
  for dir in FALLBACK_BIN_DIRS
    cand = joinpath(dir, n)
    isfile(cand) && return cand
  end
  error("Required tool '$n' not found in PATH, /opt/homebrew/bin, or /usr/local/bin. Please install it (e.g. `brew install ffmpeg`).")
end

"Cache folder sitting alongside a `.cut` file"
cache_dir(cut_path::AbstractString)::String = joinpath(dirname(abspath(cut_path)), ".cut-cache")

"""
Deterministic short hex key derived from `(abspath, filesize, mtime)` so cached
probes, waveforms, and transcripts automatically invalidate when a source file changes.
"""
function source_key(path::AbstractString)::String
  p = abspath(String(path))
  st = ispath(p) ? stat(p) : nothing
  sz = st === nothing ? Int64(0) : Int64(st.size)
  mt = st === nothing ? 0.0 : Float64(st.mtime)
  bytes2hex(sha256("$(p)|$(sz)|$(repr(mt))"))[1:16]
end

"Resolve `src` relative to `base_dir` unless `src` is already an absolute path"
function resolve_path(src::AbstractString, base_dir::AbstractString)::String
  s = String(src)
  isabspath(s) ? s : normpath(joinpath(String(base_dir), s))
end

"Classify a file path by extension into `:video`, `:audio`, `:image`, or `:other`"
function media_kind(path::AbstractString)::Symbol
  ext = lowercase(splitext(path)[2])
  ext in VIDEO_EXTS && return :video
  ext in AUDIO_EXTS && return :audio
  ext in IMAGE_EXTS && return :image
  :other
end

"""
List non-hidden video, audio, and image files in `dir` and its immediate
non-hidden subfolders (skipping `.cut-cache`, `.git`, and `exports`),
returning relative paths sorted by name.
"""
function list_project_media(dir::AbstractString)::Vector{String}
  isdir(dir) || return String[]
  out = String[]
  entries = try readdir(dir) catch; return out end
  for name in entries
    startswith(name, '.') && continue
    full = joinpath(dir, name)
    if isfile(full)
      media_kind(name) != :other && push!(out, name)
    elseif isdir(full) && !(lowercase(name) in SKIP_MEDIA_DIRS)
      subentries = try readdir(full) catch; String[] end
      for sub in subentries
        startswith(sub, '.') && continue
        subfull = joinpath(full, sub)
        if isfile(subfull) && media_kind(sub) != :other
          push!(out, joinpath(name, sub))
        end
      end
    end
  end
  sort!(out)
end

"Write `content` atomically to `path`, creating parent directories as needed"
function _write_atomic(path::AbstractString, content::AbstractString)
  parent = dirname(abspath(path))
  !isdir(parent) && mkpath(parent)
  tmp_path, tmp_io = mktemp(parent)
  try
    write(tmp_io, content)
    close(tmp_io)
    mv(tmp_path, path; force=true)
  catch
    try isopen(tmp_io) && close(tmp_io) catch end
    isfile(tmp_path) && rm(tmp_path; force=true)
    rethrow()
  end
  path
end

# --- media probing -------------------------------------------------------------------

"Probed metadata for a video, audio, or image source file"
struct MediaInfo
  path::String
  kind::Symbol
  width::Int
  height::Int
  fps::Float64
  dur::Float64
  has_video::Bool
  has_audio::Bool
  mtime::Float64
end

"Parse an ffprobe rational or decimal frame rate (e.g. `\"30000/1001\"`, `\"30/1\"`, `\"24\"`), returning 0.0 if invalid"
function parse_fps(val)::Float64
  (val === nothing || val isa Bool) && return 0.0
  if val isa Real
    f = Float64(val)
    return (isfinite(f) && f > 0.0) ? f : 0.0
  end
  val isa AbstractString || return 0.0
  s = strip(String(val))
  isempty(s) && return 0.0
  slash = findfirst('/', s)
  if slash !== nothing
    num = tryparse(Float64, strip(@view s[1:prevind(s, slash)]))
    den = tryparse(Float64, strip(@view s[nextind(s, slash):end]))
    (num === nothing || den === nothing || den == 0.0) && return 0.0
    f = num / den
    return (isfinite(f) && f > 0.0) ? f : 0.0
  end
  f = tryparse(Float64, s)
  (f === nothing || !isfinite(f) || f <= 0.0) ? 0.0 : f
end

function _to_float(val, default::Float64=0.0)::Float64
  (val === nothing || val isa Bool) && return default
  if val isa Real
    f = Float64(val)
    return isfinite(f) ? f : default
  end
  if val isa AbstractString
    f = tryparse(Float64, strip(val))
    return (f !== nothing && isfinite(f)) ? f : default
  end
  default
end

function _to_int(val, default::Int=0)::Int
  (val === nothing || val isa Bool) && return default
  if val isa Integer
    return Int(val)
  elseif val isa Real
    f = Float64(val)
    return isfinite(f) ? round(Int, f) : default
  elseif val isa AbstractString
    i = tryparse(Int, strip(val))
    i !== nothing && return i
    f = tryparse(Float64, strip(val))
    return (f !== nothing && isfinite(f)) ? round(Int, f) : default
  end
  default
end

function _media_info_to_json(info::MediaInfo)::String
  JSON.json(JSON.Object(
    "path" => info.path,
    "kind" => String(info.kind),
    "width" => info.width,
    "height" => info.height,
    "fps" => info.fps,
    "dur" => info.dur,
    "has_video" => info.has_video,
    "has_audio" => info.has_audio,
    "mtime" => info.mtime,
  ))
end

function _media_info_from_json(text::AbstractString, p::String, mt::Float64)::Union{Nothing,MediaInfo}
  obj = try JSON.parse_json(text, JSON.Object) catch; return nothing end
  obj isa JSON.Object || return nothing
  (haskey(obj, "kind") && haskey(obj, "has_video") && haskey(obj, "has_audio") && haskey(obj, "dur")) || return nothing
  kind_raw = obj["kind"]
  (kind_raw isa AbstractString && !isempty(kind_raw)) || return nothing
  hv = obj["has_video"]
  ha = obj["has_audio"]
  (hv isa Bool && ha isa Bool) || return nothing
  dur = _to_float(obj["dur"], NaN)
  (isfinite(dur) && dur >= 0.0) || return nothing
  MediaInfo(
    p,
    Symbol(kind_raw),
    _to_int(get(obj, "width", 0)),
    _to_int(get(obj, "height", 0)),
    _to_float(get(obj, "fps", 0.0)),
    dur,
    hv,
    ha,
    mt,
  )
end

"""
Probe media dimensions, frame rate, duration, and stream presence using `ffprobe`.
Optionally reads/writes a disk cache entry in `cache_dir/<key>.probe.json`.
"""
function probe(path::AbstractString; cache_dir=nothing)::MediaInfo
  p = abspath(String(path))
  isfile(p) || error("Media file not found: $p")
  mt = Float64(mtime(p))

  cache_file = nothing
  if cache_dir !== nothing
    cache_file = joinpath(String(cache_dir), "$(source_key(p)).probe.json")
    if isfile(cache_file)
      raw_cache = try read(cache_file, String) catch; nothing end
      if raw_cache !== nothing
        cached = _media_info_from_json(raw_cache, p, mt)
        cached !== nothing && return cached
      end
    end
  end

  ffprobe = find_bin("ffprobe")
  out = IOBuffer()
  err = IOBuffer()
  proc = run(pipeline(ignorestatus(`$ffprobe -v error -print_format json -show_format -show_streams $p`),
                      stdout=out, stderr=err))
  if !success(proc)
    msg = strip(String(take!(err)))
    error("ffprobe failed for '$p'" * (isempty(msg) ? "" : ": $msg"))
  end

  raw = String(take!(out))
  data = try JSON.parse_json(raw, JSON.Object) catch e
    error("Failed to parse ffprobe JSON for '$p': $(sprint(showerror, e))")
  end

  streams = get(data, "streams", Any[])
  fmt = get(data, "format", JSON.Object())

  vstream = nothing
  astream = nothing
  if streams isa AbstractVector
    for s in streams
      s isa JSON.Object || continue
      ctype = get(s, "codec_type", "")
      if ctype == "video" && vstream === nothing
        disp = get(s, "disposition", nothing)
        attached = disp isa JSON.Object && _to_int(get(disp, "attached_pic", 0)) == 1
        if !attached
          vstream = s
        end
      elseif ctype == "audio" && astream === nothing
        astream = s
      end
    end
  end

  ext_kind = media_kind(p)
  dur = fmt isa JSON.Object ? _to_float(get(fmt, "duration", nothing), 0.0) : 0.0
  if dur <= 0.0 && vstream !== nothing
    dur = _to_float(get(vstream, "duration", nothing), 0.0)
  end
  if dur <= 0.0 && astream !== nothing
    dur = _to_float(get(astream, "duration", nothing), 0.0)
  end
  dur = max(0.0, dur)

  local info::MediaInfo
  if ext_kind == :image
    w = vstream === nothing ? 0 : _to_int(get(vstream, "width", 0))
    h = vstream === nothing ? 0 : _to_int(get(vstream, "height", 0))
    info = MediaInfo(p, :image, w, h, 0.0, 0.0, false, false, mt)
  elseif vstream !== nothing && ext_kind != :audio
    w = _to_int(get(vstream, "width", 0))
    h = _to_int(get(vstream, "height", 0))
    fps = parse_fps(get(vstream, "avg_frame_rate", nothing))
    if fps <= 0.0
      fps = parse_fps(get(vstream, "r_frame_rate", nothing))
    end
    info = MediaInfo(p, :video, w, h, fps, dur, true, astream !== nothing, mt)
  elseif astream !== nothing
    info = MediaInfo(p, :audio, 0, 0, 0.0, dur, false, true, mt)
  else
    info = MediaInfo(p, ext_kind, 0, 0, 0.0, dur, false, false, mt)
  end

  if cache_file !== nothing
    _write_atomic(cache_file, _media_info_to_json(info))
  end
  info
end

# --- waveform peaks ------------------------------------------------------------------

"Detect ffmpeg stderr messages indicating an input has no audio stream"
function _is_no_audio_stream_err(msg::AbstractString)::Bool
  low = lowercase(msg)
  occursin("does not contain any stream", low) ||
    occursin("matches no streams", low)
end

function _has_no_audio_stream(p::AbstractString, err_msg::AbstractString; cache_dir=nothing)::Bool
  _is_no_audio_stream_err(err_msg) && return true
  try !probe(p; cache_dir=cache_dir).has_audio catch; false end
end

"""
Compute normalized `[0, 1]` peak amplitude bins for the audio in `path` by decoding
mono 8kHz Float32 PCM via `ffmpeg`. Returns `zeros(Float32, bins)` if the file is
silent or has no audio stream. Throws on decode/corrupt-file errors without caching.
Optionally caches to `cache_dir/<key>.peaks-<bins>.json`.
"""
function waveform(path::AbstractString; bins::Int=200, cache_dir=nothing)::Vector{Float32}
  bins >= 1 || error("waveform bins must be >= 1")
  p = abspath(String(path))
  isfile(p) || error("Media file not found: $p")

  cache_file = nothing
  if cache_dir !== nothing
    cache_file = joinpath(String(cache_dir), "$(source_key(p)).peaks-$(bins).json")
    if isfile(cache_file)
      cached = _load_waveform_cache(cache_file, bins)
      cached !== nothing && return cached
    end
  end

  ffmpeg = find_bin("ffmpeg")
  err = IOBuffer()
  cmd = pipeline(ignorestatus(`$ffmpeg -v error -i $p -vn -ac 1 -ar 8000 -f f32le pipe:1`), stderr=err)
  peaks = zeros(Float32, bins)

  # Stream PCM in fixed 64 KB chunks into a bounded hierarchical peak array (< 100 KB RAM even for hours-long audio)
  max_blocks = max(8192, 4 * bins)
  block_peaks = Float32[]
  sizehint!(block_peaks, max_blocks)
  block_size = 1
  cur_max = 0.0f0
  cur_count = 0
  total_samples = 0
  chunk = Vector{UInt8}(undef, 65536)
  carry = 0

  proc = open(cmd, "r")
  try
    while !eof(proc)
      nread = readbytes!(proc, @view(chunk[carry+1:end]))
      total_b = carry + nread
      total_b == 0 && break
      usable = (total_b ÷ 4) * 4
      if usable >= 4
        samples = reinterpret(Float32, @view chunk[1:usable])
        ns = length(samples)
        total_samples += ns
        @inbounds for i in 1:ns
          v = abs(samples[i])
          (isfinite(v) && v > cur_max) && (cur_max = v)
          cur_count += 1
          if cur_count == block_size
            push!(block_peaks, cur_max)
            cur_max = 0.0f0
            cur_count = 0
            if length(block_peaks) == max_blocks
              half = max_blocks ÷ 2
              for k in 1:half
                block_peaks[k] = max(block_peaks[2k - 1], block_peaks[2k])
              end
              resize!(block_peaks, half)
              block_size *= 2
            end
          end
        end
      end
      rem = total_b - usable
      @inbounds for j in 1:rem
        chunk[j] = chunk[usable + j]
      end
      carry = rem
    end
  finally
    close(proc)
  end
  cur_count > 0 && push!(block_peaks, cur_max)

  err_msg = strip(String(take!(err)))
  if !success(proc)
    if !_has_no_audio_stream(p, err_msg; cache_dir=cache_dir)
      error("ffmpeg failed to decode waveform for '$p'" * (isempty(err_msg) ? "" : ": $err_msg"))
    end
  elseif !isempty(block_peaks)
    nb = length(block_peaks)
    gmax = 0.0f0
    @inbounds for b in 1:bins
      i1 = clamp(floor(Int, (b - 1) * nb / bins) + 1, 1, nb)
      i2 = clamp(max(floor(Int, b * nb / bins), i1), 1, nb)
      mx = 0.0f0
      for i in i1:i2
        v = block_peaks[i]
        v > mx && (mx = v)
      end
      peaks[b] = mx
      mx > gmax && (gmax = mx)
    end
    if gmax > 1.0f-6
      inv_gmax = 1.0f0 / gmax
      @inbounds for b in 1:bins
        peaks[b] = clamp(peaks[b] * inv_gmax, 0.0f0, 1.0f0)
      end
    else
      fill!(peaks, 0.0f0)
    end
  end

  if cache_file !== nothing
    payload = JSON.json(JSON.Object("bins" => bins, "peaks" => Float64[Float64(x) for x in peaks]))
    _write_atomic(cache_file, payload)
  end
  peaks
end

function _load_waveform_cache(path::AbstractString, bins::Int)::Union{Nothing,Vector{Float32}}
  obj = try JSON.parse_json(read(path, String), JSON.Object) catch; return nothing end
  obj isa JSON.Object || return nothing
  arr = get(obj, "peaks", nothing)
  arr isa AbstractVector && length(arr) == bins || return nothing
  out = Vector{Float32}(undef, bins)
  for i in 1:bins
    v = _to_float(arr[i], NaN)
    isfinite(v) || return nothing
    out[i] = clamp(Float32(v), 0.0f0, 1.0f0)
  end
  out
end

# --- silence detection ---------------------------------------------------------------

const RE_SILENCE_START = r"silence_start:\s*([-+]?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)"
const RE_SILENCE_END   = r"silence_end:\s*([-+]?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)"

"""
Detect silent intervals `(start_sec, end_sec)` in `path` using ffmpeg's
`silencedetect` filter. Any trailing open `silence_start` is closed at `probe(path).dur`.
Returns an empty vector if `path` has no audio stream; throws on corrupt/unreadable media.
"""
function detect_silences(path::AbstractString; threshold_db::Real=-35.0, min_dur::Real=0.5)::Vector{Tuple{Float64,Float64}}
  tdb = Float64(threshold_db)
  md = Float64(min_dur)
  isfinite(tdb) || error("threshold_db must be finite")
  (isfinite(md) && md > 0.0) || error("min_dur must be > 0")
  p = abspath(String(path))
  isfile(p) || error("Media file not found: $p")

  ffmpeg = find_bin("ffmpeg")
  err = IOBuffer()
  filter = "silencedetect=noise=$(tdb)dB:d=$(md)"
  proc = run(pipeline(ignorestatus(`$ffmpeg -hide_banner -nostats -i $p -vn -af $filter -f null -`),
                      stdout=devnull, stderr=err))

  err_text = String(take!(err))
  if !success(proc)
    _has_no_audio_stream(p, err_text) && return Tuple{Float64,Float64}[]
    msg = strip(err_text)
    error("ffmpeg silence detection failed for '$p'" * (isempty(msg) ? "" : ": $msg"))
  end

  out = Tuple{Float64,Float64}[]
  open_start::Union{Nothing,Float64} = nothing

  for line in eachline(IOBuffer(err_text))
    ms = match(RE_SILENCE_START, line)
    if ms !== nothing
      v = tryparse(Float64, ms.captures[1])
      if v !== nothing && isfinite(v)
        open_start = max(0.0, v)
      end
      continue
    end
    me = match(RE_SILENCE_END, line)
    if me !== nothing
      v = tryparse(Float64, me.captures[1])
      if v !== nothing && isfinite(v)
        e = max(0.0, v)
        s = open_start === nothing ? 0.0 : open_start
        e > s && push!(out, (s, e))
        open_start = nothing
      end
    end
  end

  if open_start !== nothing
    d = probe(p).dur
    d > open_start && push!(out, (open_start, d))
  end

  out
end

# --- contact sheet -------------------------------------------------------------------

"""
Render a `cols × rows` contact sheet PNG of `path` with each thumbnail scaled to
`thumb_w` pixels wide, returning `out_png`.
"""
function contact_sheet(path::AbstractString, out_png::AbstractString;
                       cols::Int=4, rows::Int=3, thumb_w::Int=320)::String
  cols >= 1 && rows >= 1 && thumb_w >= 1 || error("cols, rows, and thumb_w must be >= 1")
  p = abspath(String(path))
  isfile(p) || error("Media file not found: $p")
  target = abspath(String(out_png))
  parent = dirname(target)
  !isdir(parent) && mkpath(parent)

  info = probe(p)
  n = cols * rows
  rate = n / max(info.dur, 0.1)
  ffmpeg = find_bin("ffmpeg")

  vf = "fps=$(rate),scale=$(thumb_w):-1,tile=$(cols)x$(rows)"
  err = IOBuffer()
  proc = run(pipeline(ignorestatus(`$ffmpeg -v error -y -i $p -vf $vf -frames:v 1 -update 1 $target`),
                      stdout=devnull, stderr=err))

  if !success(proc) || !isfile(target) || filesize(target) == 0
    isfile(target) && rm(target; force=true)
    # Fallback for ultra-short or single-frame clips where fps sampling emits no frame
    vf_fallback = "scale=$(thumb_w):-1,tile=$(cols)x$(rows)"
    err2 = IOBuffer()
    proc2 = run(pipeline(ignorestatus(`$ffmpeg -v error -y -i $p -vf $vf_fallback -frames:v 1 -update 1 $target`),
                         stdout=devnull, stderr=err2))
    if !success(proc2) || !isfile(target) || filesize(target) == 0
      isfile(target) && rm(target; force=true)
      msg = strip(String(take!(err2)))
      isempty(msg) && (msg = strip(String(take!(err))))
      error("Failed to generate contact sheet for '$p'" * (isempty(msg) ? "" : ": $msg"))
    end
  end

  target
end

# --- filmstrip -----------------------------------------------------------------------

"""
Frames of the video at `path` for a timeline to show, as `(png, every, count, cols)`:
`count` frames, one for each `every` seconds of the video from its start, each
`height` pixels tall. The PNG holds them left to right in rows of `cols`. A long
video gets at most `most` frames, spread over its length. With `cache_dir`, the
PNG is kept there, and a later call for the same file gives it back at once.
"""
function filmstrip(path::AbstractString; height::Int=72, most::Int=300, cols::Int=12,
                   cache_dir=nothing)::Tuple{String,Float64,Int,Int}
  p = abspath(String(path))
  isfile(p) || error("Media file not found: $p")
  info = probe(p; cache_dir=cache_dir)
  dur = max(info.dur, 0.04)
  every = max(1.0, dur / most)
  count = max(1, ceil(Int, dur / every))
  rows = cld(count, cols)
  dir = cache_dir === nothing ? joinpath(tempdir(), "ladder-filmstrips") : String(cache_dir)
  isdir(dir) || mkpath(dir)
  target = joinpath(dir, "$(source_key(p)).strip-$(height)-$(count).png")
  isfile(target) && filesize(target) > 0 && return (target, every, count, cols)

  ffmpeg = find_bin("ffmpeg")
  part = target * ".part.png"
  vf = "fps=1/$(every),scale=-2:$(height),tile=$(cols)x$(rows)"
  err = IOBuffer()
  # For long videos where frames are >= 2s apart, skip non-keyframes to avoid decoding every frame
  cmd = every >= 2.0 && dur >= 30.0 ?
    `$ffmpeg -v error -y -skip_frame nokey -i $p -vf $vf -frames:v 1 -update 1 $part` :
    `$ffmpeg -v error -y -i $p -vf $vf -frames:v 1 -update 1 $part`
  proc = run(pipeline(ignorestatus(cmd), stdout=devnull, stderr=err))
  if !success(proc) || !isfile(part) || filesize(part) == 0
    isfile(part) && rm(part; force=true)
    msg = strip(String(take!(err)))
    error("Failed to make a filmstrip of '$p'" * (isempty(msg) ? "" : ": $msg"))
  end
  mv(part, target; force=true)
  (target, every, count, cols)
end

"""
A picture of the video or image file at `path` as a PNG file, `w`×`h` pixels and cut
to fill that shape. A video shows its frame a tenth of the way in, and no more than 2
seconds in. With `cache_dir`, the PNG is kept there, and a later call for the same
file gives it back at once.
"""
function thumbnail(path::AbstractString; w::Int=128, h::Int=72, cache_dir=nothing)::String
  p = abspath(String(path))
  isfile(p) || error("Media file not found: $p")
  dir = cache_dir === nothing ? joinpath(tempdir(), "ladder-filmstrips") : String(cache_dir)
  isdir(dir) || mkpath(dir)
  target = joinpath(dir, "$(source_key(p)).thumb-$(w)x$(h).png")
  isfile(target) && filesize(target) > 0 && return target

  at = media_kind(p) == :video ? round(min(2.0, probe(p; cache_dir=cache_dir).dur / 10), digits=3) : 0.0
  ffmpeg = find_bin("ffmpeg")
  part = target * ".part.png"
  vf = "scale=$(w):$(h):force_original_aspect_ratio=increase,crop=$(w):$(h)"
  err = IOBuffer()
  proc = run(pipeline(ignorestatus(`$ffmpeg -v error -y -ss $at -i $p -vf $vf -frames:v 1 -update 1 $part`),
                      stdout=devnull, stderr=err))
  if !success(proc) || !isfile(part) || filesize(part) == 0
    isfile(part) && rm(part; force=true)
    msg = strip(String(take!(err)))
    error("Failed to make a picture of '$p'" * (isempty(msg) ? "" : ": $msg"))
  end
  mv(part, target; force=true)
  target
end

# --- transcription bridge & timeline projection --------------------------------------

"One timestamped spoken phrase in a source media file"
struct Phrase
  start::Float64
  stop::Float64
  text::String
end

"A source phrase projected onto a `.cut` timeline through a specific clip"
struct TimelinePhrase
  clip_id::String
  src::String
  src_start::Float64
  src_end::Float64
  t_start::Float64
  t_end::Float64
  text::String
end

"Tracks cached, in-flight, and failed on-device transcriptions for a project"
mutable struct TranscriptStore
  cache::Dict{String,Vector{Phrase}}
  active::Dict{String,Any}
  errors::Dict{String,String}
  cache_dir::String
end

TranscriptStore(cache_dir::AbstractString="") =
  TranscriptStore(Dict{String,Vector{Phrase}}(), Dict{String,Any}(), Dict{String,String}(), String(cache_dir))

function _transcript_cache_path(store::TranscriptStore, path::AbstractString)::Union{Nothing,String}
  isempty(store.cache_dir) && return nothing
  joinpath(store.cache_dir, "$(source_key(path)).transcript.json")
end

"Load cached source phrases for `path` from `.cut-cache/<key>.transcript.json`, or `nothing`"
function load_cached_transcript(store::TranscriptStore, path::AbstractString)::Union{Nothing,Vector{Phrase}}
  cpath = _transcript_cache_path(store, path)
  (cpath === nothing || !isfile(cpath)) && return nothing
  obj = try JSON.parse_json(read(cpath, String), JSON.Object) catch; return nothing end
  obj isa JSON.Object || return nothing
  arr = get(obj, "phrases", nothing)
  arr isa AbstractVector || return nothing
  out = Phrase[]
  for item in arr
    item isa JSON.Object || continue
    s = _to_float(get(item, "start", nothing), NaN)
    e = _to_float(get(item, "stop", nothing), NaN)
    txt = get(item, "text", nothing)
    (isfinite(s) && isfinite(e) && txt isa AbstractString) || continue
    push!(out, Phrase(s, e, String(txt)))
  end
  out
end

"Persist source phrases for `path` to `.cut-cache/<key>.transcript.json`"
function save_cached_transcript(store::TranscriptStore, path::AbstractString, phrases::AbstractVector{Phrase})
  cpath = _transcript_cache_path(store, path)
  cpath === nothing && return nothing
  payload = JSON.json(JSON.Object(
    "phrases" => Any[JSON.Object("start" => ph.start, "stop" => ph.stop, "text" => ph.text) for ph in phrases]
  ))
  _write_atomic(cpath, payload)
end

"""
Ensure `path` is transcribed: loads from memory or `.cut-cache` if available,
otherwise kicks off an asynchronous `Transcribe.Transcription(path; times=true)` job.
"""
function start_transcription!(store::TranscriptStore, path::AbstractString)::Symbol
  p = abspath(String(path))
  haskey(store.cache, p) && return :cached
  haskey(store.active, p) && return :running
  delete!(store.errors, p)

  if !isfile(p)
    store.errors[p] = "Media file not found: $p"
    return :error
  end

  cached = load_cached_transcript(store, p)
  if cached !== nothing
    store.cache[p] = cached
    return :cached
  end

  t = Transcribe.Transcription(p; times=true)
  if !isempty(t.problem)
    tmpdir = dirname(t.out)
    !isempty(tmpdir) && isdir(tmpdir) && rm(tmpdir; recursive=true, force=true)
    store.errors[p] = t.problem
    return :error
  end
  store.active[p] = t
  :started
end

"""
Poll all in-flight transcription jobs. Moves completed jobs into `store.cache`
(and persists them to disk) or `store.errors`. Returns `true` if any job finished.
"""
function poll_transcriptions!(store::TranscriptStore)::Bool
  isempty(store.active) && return false
  changed = false
  for (p, t) in collect(store.active)
    Transcribe.check!(t) || continue
    changed = true
    delete!(store.active, p)
    if !isempty(t.problem)
      store.errors[p] = t.problem
    else
      ps = Phrase[Phrase(s, e, w) for (s, e, w) in Transcribe.phrases(t)]
      store.cache[p] = ps
      delete!(store.errors, p)
      save_cached_transcript(store, p, ps)
    end
  end
  changed
end

function _lookup_transcript(transcripts::AbstractDict{<:AbstractString,<:AbstractVector{Phrase}},
                            src::AbstractString, base_dir::AbstractString)
  haskey(transcripts, src) && return transcripts[src]
  if !isempty(base_dir)
    resolved = resolve_path(src, base_dir)
    haskey(transcripts, resolved) && return transcripts[resolved]
    abs_resolved = abspath(resolved)
    haskey(transcripts, abs_resolved) && return transcripts[abs_resolved]
  end
  abs_src = abspath(src)
  haskey(transcripts, abs_src) && return transcripts[abs_src]
  nothing
end

"""
Project source-level transcripts onto the timeline of `cut`, respecting each
enabled, unmuted `:video` and `:audio` clip's `in_pt`, `dur`, `speed`, and `at`.
"""
function project_transcript(cut::Cuts.Cut,
                            transcripts::AbstractDict{<:AbstractString,<:AbstractVector{Phrase}};
                            base_dir::AbstractString="")::Vector{TimelinePhrase}
  out = TimelinePhrase[]
  audible = [c for c in cut.clips if (c.kind == :video || c.kind == :audio) &&
                                      c.on && !c.muted && c.dur > 0.0 && c.speed > 0.0 && !isempty(c.src)]
  sort!(audible; by=c -> c.at)

  for clip in audible
    src_phrases = _lookup_transcript(transcripts, clip.src, base_dir)
    src_phrases === nothing && continue
    span_start = clip.in_pt
    span_end = clip.in_pt + clip.dur * clip.speed
    for ph in src_phrases
      isempty(strip(ph.text)) && continue
      ov_start = max(ph.start, span_start)
      ov_end = min(ph.stop, span_end)
      ov_end <= ov_start + 1e-4 && continue
      t_start = clip.at + (ov_start - clip.in_pt) / clip.speed
      t_end = clip.at + (ov_end - clip.in_pt) / clip.speed
      push!(out, TimelinePhrase(clip.id, clip.src, ov_start, ov_end, t_start, t_end, ph.text))
    end
  end

  sort!(out; by=p -> (p.t_start, p.t_end))
end

project_transcript(cut::Cuts.Cut, store::TranscriptStore; base_dir::AbstractString="")::Vector{TimelinePhrase} =
  project_transcript(cut, store.cache; base_dir=base_dir)

"""
Convert projected `TimelinePhrase`s into clean `CaptionCue`s, splitting overly
long phrases on word boundaries with timestamps proportional to character length.
"""
function cues_from_transcript(phrases::AbstractVector{TimelinePhrase};
                              max_chars::Int=48, max_dur::Float64=4.5)::Vector{Cuts.CaptionCue}
  max_chars >= 1 || error("max_chars must be >= 1")
  (isfinite(max_dur) && max_dur > 0.0) || error("max_dur must be finite and > 0")
  cues = Cuts.CaptionCue[]

  for ph in phrases
    txt = strip(replace(ph.text, r"\s+" => " "))
    isempty(txt) && continue
    (isfinite(ph.t_start) && isfinite(ph.t_end)) || continue
    dur = ph.t_end - ph.t_start
    (!isfinite(dur) || dur <= 1e-4) && continue

    if length(txt) <= max_chars && dur <= max_dur
      push!(cues, Cuts.CaptionCue(ph.t_start, ph.t_end, String(txt)))
      continue
    end

    words = split(txt)
    if length(words) <= 1
      push!(cues, Cuts.CaptionCue(ph.t_start, ph.t_end, String(txt)))
      continue
    end

    char_limit = max_chars
    if dur > max_dur
      dur_char_limit = max(1, floor(Int, length(txt) * (max_dur / dur)))
      char_limit = min(char_limit, dur_char_limit)
    end

    chunks = String[]
    cur = String(words[1])
    for w in @view words[2:end]
      ws = String(w)
      if length(cur) + 1 + length(ws) <= char_limit
        cur = cur * " " * ws
      else
        push!(chunks, cur)
        cur = ws
      end
    end
    push!(chunks, cur)

    weights = Float64[Float64(max(1, length(ch))) for ch in chunks]
    total_w = sum(weights)
    t_cur = ph.t_start
    n = length(chunks)
    for i in 1:n
      t_next = i == n ? ph.t_end : t_cur + dur * (weights[i] / total_w)
      push!(cues, Cuts.CaptionCue(t_cur, t_next, chunks[i]))
      t_cur = t_next
    end
  end

  cues
end
