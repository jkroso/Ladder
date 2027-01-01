# Master timeline clock and macOS AVFoundation multi-track `ClipPlayer` pool
# for Ladder's video editor. On Windows and Linux the pool has the `FilmPlayer`s
# of film_player.jl in place of `ClipPlayer`s.
#
# Drives `AVPlayer` and `AVPlayerItemVideoOutput` directly via Objective-C FFI
# (without UI.jl's global single-sounding-file mutex) so multiple audio/video
# tracks can play simultaneously in sync with `TimelineClock`.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool
@use Skia
@use "./cut" => Cuts
@use "./media" => Media
@use "./compose" => Compose
@use "./film_player" FilmPlayer ready failed duration busy waiting sounds close! pause! volume! seek! rate! grab_frame! follow! get_ready!
@use "github.com/jkroso/UI.jl/Interface/media" by_ffmpeg

import Base: position

# --- master timeline clock -----------------------------------------------------------

"Transport state and master clock for a `.cut` timeline."
@def mutable struct TimelineClock
  playhead::Float64 = 0.0
  playing::Bool = false
  rate::Float64 = 1.0
  last_wall::Float64 = 0.0
  loop_work::Bool = false
  scrubbing::Bool = false
end

@inline function _finite_wall(now::Real)::Float64
  nf = Float64(now)
  isfinite(nf) ? nf : time()
end

function _clock_bounds(clock::TimelineClock, cut::Cuts.Cut)::Tuple{Float64,Float64}
  if clock.loop_work && cut.work !== nothing
    lo, hi = cut.work
    lo_f = isfinite(Float64(lo)) ? max(0.0, Float64(lo)) : 0.0
    hi_f = isfinite(Float64(hi)) ? max(lo_f, Float64(hi)) : lo_f
    return (lo_f, hi_f)
  end
  d = Cuts.duration(cut)
  (0.0, isfinite(d) ? max(d, 0.0) : 0.0)
end

"""
Start playback at `rate` (negative rates shuttle in reverse). If starting forward
at/past the end (or work end when `loop_work && cut.work !== nothing`), wraps to
the start of that range; starting in reverse at/before the start wraps to the end.
"""
function play!(clock::TimelineClock, cut::Cuts.Cut; rate::Real=1.0, now::Float64=time())
  r = Float64(rate)
  (!isfinite(r) || r == 0.0) && (r = 1.0)
  !isfinite(clock.playhead) && (clock.playhead = 0.0)
  clock.rate = r
  clock.playing = true
  clock.scrubbing = false
  clock.last_wall = _finite_wall(now)

  lo, hi = _clock_bounds(clock, cut)
  if clock.rate > 0.0 && hi > lo && clock.playhead >= hi - 1e-6
    clock.playhead = lo
  elseif clock.rate < 0.0 && hi > lo && clock.playhead <= lo + 1e-6
    clock.playhead = hi
  end
  clock
end

"Pause timeline playback."
function pause!(clock::TimelineClock)
  clock.playing = false
  clock
end

"Toggle between playing and paused."
function toggle!(clock::TimelineClock, cut::Cuts.Cut; now::Float64=time())
  if clock.playing
    pause!(clock)
  else
    resume_rate = (isfinite(clock.rate) && clock.rate > 0.0) ? clock.rate : 1.0
    play!(clock, cut; rate=resume_rate, now=now)
  end
end

"Seek playhead to `t`, clamped to `[0, duration(cut)]`, and reset `last_wall`."
function seek!(clock::TimelineClock, t::Real, cut::Cuts.Cut; now::Float64=time())
  d = Cuts.duration(cut)
  dur = isfinite(d) ? max(d, 0.0) : 0.0
  tf = Float64(t)
  clock.playhead = isfinite(tf) ? clamp(tf, 0.0, dur) : 0.0
  clock.last_wall = _finite_wall(now)
  clock
end

"Pause and step the playhead by `n` frames at `cut.fps`."
function step_frames!(clock::TimelineClock, n::Integer, cut::Cuts.Cut; now::Float64=time())
  pause!(clock)
  fps = (isfinite(cut.fps) && cut.fps > 0.0) ? cut.fps : 30.0
  cur = isfinite(clock.playhead) ? clock.playhead : 0.0
  seek!(clock, cur + Float64(n) / max(fps, 1.0), cut; now=now)
end

"""
J/K/L shuttle control:
- `dir == 0`: pause and reset shuttle speed to `1.0`
- `dir > 0`: start at `1.0` or cycle `1.0 -> 1.5 -> 2.0 -> 1.0`
- `dir < 0`: start at `-1.0` or cycle `-1.0 -> -1.5 -> -2.0 -> -1.0`
"""
function shuttle!(clock::TimelineClock, dir::Int, cut::Cuts.Cut; now::Float64=time())
  if dir == 0
    pause!(clock)
    clock.rate = 1.0
    clock.last_wall = _finite_wall(now)
    return clock
  end

  sgn = dir > 0 ? 1.0 : -1.0
  speed = if clock.playing && isfinite(clock.rate) && (clock.rate * sgn > 0.0)
    cur = abs(clock.rate)
    if cur < 1.25
      1.5
    elseif cur < 1.75
      2.0
    else
      1.0
    end
  else
    1.0
  end
  play!(clock, cut; rate=sgn * speed, now=now)
end

"""
Advance `clock` according to elapsed wall time (`dt` clamped to `[0, 0.25]`).
Returns `true` if `clock.playhead` changed.
"""
function tick!(clock::TimelineClock, cut::Cuts.Cut; now::Float64=time())::Bool
  now_f = Float64(now)
  isfinite(now_f) || return false
  !isfinite(clock.playhead) && (clock.playhead = 0.0)
  !isfinite(clock.rate) && (clock.rate = 1.0)
  !isfinite(clock.last_wall) && (clock.last_wall = now_f)

  if !clock.playing || clock.scrubbing
    clock.last_wall = now_f
    return false
  end

  prev = clock.playhead
  dt = clamp(now_f - clock.last_wall, 0.0, 0.25)
  clock.last_wall = now_f
  clock.playhead += dt * clock.rate

  lo, hi = _clock_bounds(clock, cut)
  if !isfinite(clock.playhead)
    clock.playhead = lo
    pause!(clock)
  elseif clock.rate >= 0.0 && clock.playhead >= hi
    if clock.loop_work && hi > lo
      clock.playhead = lo + mod(clock.playhead - lo, hi - lo)
    else
      clock.playhead = hi
      pause!(clock)
    end
  elseif clock.rate < 0.0 && clock.playhead <= lo
    if clock.loop_work && hi > lo
      wrapped = hi - mod(lo - clock.playhead, hi - lo)
      clock.playhead = wrapped <= lo ? hi : wrapped
    else
      clock.playhead = lo
      pause!(clock)
    end
  end

  clock.playhead != prev
end

# --- pure clip mapping helpers -------------------------------------------------------

"""
Map timeline time `t` to source media time for `clip`, or return `nothing` when
`clip` is disabled, has non-positive duration, or does not cover `t`.
"""
function source_time(clip::Cuts.Clip, t::Real)::Union{Nothing,Float64}
  tf = Float64(t)
  (!isfinite(tf) || !clip.on || !isfinite(clip.at) || !isfinite(clip.dur) || clip.dur <= 0.0) && return nothing
  (tf < clip.at || tf >= clip.at + clip.dur) && return nothing
  speed = (isfinite(clip.speed) && clip.speed > 0.0) ? clip.speed : 1.0
  in_pt = isfinite(clip.in_pt) ? clip.in_pt : 0.0
  max(0.0, in_pt + (tf - clip.at) * speed)
end

"""
Compute the linear playback volume for `clip` at timeline time `t`, combining
enabled/muted state, clip kind (`:video` or `:audio`), `gain_db`, and `Compose.fade_alpha`.
"""
function effective_volume(clip::Cuts.Clip, t::Real)::Float64
  (!clip.on || clip.muted) && return 0.0
  (clip.kind == :video || clip.kind == :audio) || return 0.0
  a = Compose.fade_alpha(clip, t)
  a <= 0.0 && return 0.0
  gain_db = isfinite(clip.gain_db) ? clamp(Float64(clip.gain_db), -120.0, 60.0) : 0.0
  gain = 10.0^(gain_db / 20.0)
  clamp(gain * a, 0.0, 4.0)
end

# --- macOS AVFoundation ClipPlayer ---------------------------------------------------

const AVFoundation = "/System/Library/Frameworks/AVFoundation.framework/AVFoundation"
const CoreMedia = "/System/Library/Frameworks/CoreMedia.framework/CoreMedia"
const CoreVideo = "/System/Library/Frameworks/CoreVideo.framework/CoreVideo"
const Object = Ptr{Cvoid}

struct CMTime
  value::Int64
  timescale::Int32
  flags::UInt32
  epoch::Int64
end

const _AV_LOADED = Ref(false)
const _SEL_PAUSE = Ref{Object}(C_NULL)
const _SEL_RELEASE = Ref{Object}(C_NULL)
const _SEL_REMOVE_OUTPUT = Ref{Object}(C_NULL)
const _LIB_HANDLES = Dict{String,Ptr{Cvoid}}()

__init__() = begin
  _AV_LOADED[] = false
  _SEL_PAUSE[] = C_NULL
  _SEL_RELEASE[] = C_NULL
  _SEL_REMOVE_OUTPUT[] = C_NULL
  empty!(_LIB_HANDLES)
  nothing
end

function _lib_handle(lib::AbstractString)::Ptr{Cvoid}
  key = String(lib)
  h = get(_LIB_HANDLES, key, C_NULL)
  if h == C_NULL
    h = Base.Libc.Libdl.dlopen(key)
    _LIB_HANDLES[key] = h
  end
  h
end

function _ensure_avfoundation!()
  Sys.isapple() || return false
  if !_AV_LOADED[]
    _lib_handle(AVFoundation)
    _SEL_PAUSE[] = sel("pause")
    _SEL_RELEASE[] = sel("release")
    _SEL_REMOVE_OUTPUT[] = sel("removeOutput:")
    _AV_LOADED[] = true
  end
  true
end

_seconds_raw(t::CMTime)::Float64 = ccall((:CMTimeGetSeconds, CoreMedia), Float64, (CMTime,), t)
_seconds(t::CMTime)::Float64 = (s = _seconds_raw(t); isfinite(s) ? s : 0.0)
_cmtime(s::Real)::CMTime = ccall((:CMTimeMakeWithSeconds, CoreMedia), CMTime, (Float64, Int32), Float64(s), Int32(600))
_time_of(obj::Object, name::AbstractString)::CMTime = ccall((:objc_msgSend, libobjc), CMTime, (Object, Object), obj, sel(name))
_constant(lib::AbstractString, name::Symbol)::Object =
  unsafe_load(Ptr{Object}(Base.Libc.Libdl.dlsym(_lib_handle(lib), name)))
_nsnumber(n::Integer)::Object =
  ccall((:objc_msgSend, libobjc), Object, (Object, Object, Int), cls("NSNumber"), sel("numberWithInteger:"), Int(n))

"Read clockwise video rotation (0, 90, 180, or 270 degrees) from the video track's `preferredTransform`."
function _turned(item::Object)::Int
  item == C_NULL && return 0
  tracks = msg(item, "tracks")
  tracks == C_NULL && return 0
  count = ccall((:objc_msgSend, libobjc), UInt, (Object, Object), tracks, sel("count"))
  for i in 0:Int(count)-1
    item_track = ccall((:objc_msgSend, libobjc), Object, (Object, Object, UInt), tracks, sel("objectAtIndex:"), UInt(i))
    track = item_track == C_NULL ? C_NULL : msg(item_track, "assetTrack")
    (track == C_NULL || jstring(msg(track, "mediaType")) != "vide") && continue
    a, b = ccall((:objc_msgSend, libobjc), NTuple{6,Float64}, (Object, Object), track, sel("preferredTransform"))
    return mod(90 * round(Int, atand(b, a) / 90), 360)
  end
  0
end

"""
Dedicated macOS `AVPlayer` + `AVPlayerItemVideoOutput` wrapper for a single timeline clip.
Degrades cleanly to a no-op stub on non-Apple platforms.
"""
mutable struct ClipPlayer
  path::String
  has_video::Bool
  player::Ptr{Cvoid}
  item::Ptr{Cvoid}
  output::Ptr{Cvoid}
  turn::Int
  still::Ptr{Skia.sk_image_t}
  still_t::Float64
  last_seek::Float64
  last_used::Float64
  playing::Bool
  last_seek_t::Float64
  play_rate::Float64
  preview_w::Int
  preview_h::Int
  grabbed_seq::Int
end

# Allocation-free native resource cleanup safe to invoke from both `close!` and GC finalizers.
function _release_native!(cp::ClipPlayer)
  if cp.still != C_NULL
    img = cp.still
    cp.still = Ptr{Skia.sk_image_t}(C_NULL)
    cp.still_t = NaN
    Skia.sk_image_unref(img)
  end

  player = cp.player
  item = cp.item
  output = cp.output
  cp.player = C_NULL
  cp.item = C_NULL
  cp.output = C_NULL
  cp.playing = false
  cp.play_rate = 0.0

  if Sys.isapple() && player != C_NULL
    sel_pause = _SEL_PAUSE[]
    sel_release = _SEL_RELEASE[]
    sel_remove = _SEL_REMOVE_OUTPUT[]
    pool = ccall((:objc_autoreleasePoolPush, libobjc), Object, ())
    try
      sel_pause != C_NULL && ccall((:objc_msgSend, libobjc), Object, (Object, Object), player, sel_pause)
      if item != C_NULL && output != C_NULL && sel_remove != C_NULL
        ccall((:objc_msgSend, libobjc), Object, (Object, Object, Object), item, sel_remove, output)
      end
      if output != C_NULL && sel_release != C_NULL
        ccall((:objc_msgSend, libobjc), Object, (Object, Object), output, sel_release)
      end
      sel_release != C_NULL && ccall((:objc_msgSend, libobjc), Object, (Object, Object), player, sel_release)
    finally
      ccall((:objc_autoreleasePoolPop, libobjc), Cvoid, (Object,), pool)
    end
  end
  nothing
end

function _finalize_player!(cp::ClipPlayer)
  try
    _release_native!(cp)
  catch
  end
  nothing
end

function ClipPlayer(path::AbstractString; has_video::Bool=true, preview_w::Int=0, preview_h::Int=0)
  p = abspath(String(path))
  cp = ClipPlayer(
    p, has_video, C_NULL, C_NULL, C_NULL, 0,
    Ptr{Skia.sk_image_t}(C_NULL), NaN,
    0.0, time(), false, NaN, 0.0,
    max(0, Int(preview_w)), max(0, Int(preview_h)), -1,
  )
  finalizer(_finalize_player!, cp)

  if Sys.isapple() && isfile(p) && _ensure_avfoundation!()
    player, item = with_pool() do
      url = msg(cls("NSURL"), "fileURLWithPath:", nsstring(p))
      pl = msg(msg(cls("AVPlayer"), "alloc"), "initWithURL:", url)
      if pl != C_NULL
        # AVPlayerActionAtItemEndNone (2): keep item loaded at end for clean re-seeks
        ccall((:objc_msgSend, libobjc), Cvoid, (Object, Object, Int), pl, sel("setActionAtItemEnd:"), 2)
        (pl, msg(pl, "currentItem"))
      else
        (C_NULL, C_NULL)
      end
    end
    if player != C_NULL
      cp.player = player
      cp.item = item
      _ensure_output!(cp)
    end
  end
  cp
end

"AVPlayerItem status: 0 = unknown/loading, 1 = readyToPlay, 2 = failed."
function status(cp::ClipPlayer)::Int
  (!Sys.isapple() || cp.item == C_NULL) && return 2
  ccall((:objc_msgSend, libobjc), Int, (Object, Object), cp.item, sel("status"))
end

"True when macOS has loaded enough of the clip to play or extract frames."
ready(cp::ClipPlayer)::Bool = Sys.isapple() && status(cp) == 1

"True when the clip cannot be played on this platform or AVFoundation reported failure."
failed(cp::ClipPlayer)::Bool = !Sys.isapple() || cp.player == C_NULL || status(cp) == 2

"True while the editor should draw frames for the clip, since its file is still being opened."
busy(cp::ClipPlayer)::Bool = !failed(cp) && !ready(cp)

"Known source duration in seconds, or 0.0 before `ready(cp)`."
function duration(cp::ClipPlayer)::Float64
  (!Sys.isapple() || cp.item == C_NULL) && return 0.0
  max(0.0, _seconds(_time_of(cp.item, "duration")))
end

"Current playback position of `cp` in seconds."
function position(cp::ClipPlayer)::Float64
  (!Sys.isapple() || cp.player == C_NULL) && return 0.0
  t = _seconds(_time_of(cp.player, "currentTime"))
  d = duration(cp)
  d > 0.0 ? clamp(t, 0.0, d) : max(0.0, t)
end

"Attach sRGB BGRA `AVPlayerItemVideoOutput` once `cp` is ready."
function _ensure_output!(cp::ClipPlayer)
  (!Sys.isapple() || !cp.has_video || cp.item == C_NULL || cp.output != C_NULL) && return cp
  ready(cp) || return cp
  with_pool() do
    cp.turn = _turned(cp.item)
    put(dict, key, value) = ccall((:objc_msgSend, libobjc), Cvoid, (Object, Object, Object, Object), dict, sel("setObject:forKey:"), value, key)
    wants = msg(cls("NSMutableDictionary"), "dictionary")
    set(key, value) = put(wants, _constant(CoreVideo, key), value)
    set(:kCVPixelBufferPixelFormatTypeKey, _nsnumber(0x42475241)) # BGRA

    # Downscale oversized sources (e.g. 4K) proportionally to preview bounds without distorting aspect ratio
    if cp.preview_w > 0 && cp.preview_h > 0
      pres_w, pres_h = ccall((:objc_msgSend, libobjc), NTuple{2,Float64}, (Object, Object), cp.item, sel("presentationSize"))
      if isfinite(pres_w) && isfinite(pres_h) && pres_w > 0.0 && pres_h > 0.0
        sc = min(1.0, cp.preview_w / pres_w, cp.preview_h / pres_h)
        if sc < 0.99
          ow = max(2, round(Int, pres_w * sc))
          oh = max(2, round(Int, pres_h * sc))
          cp.turn in (90, 270) && ((ow, oh) = (oh, ow))
          set(:kCVPixelBufferWidthKey, _nsnumber(ow))
          set(:kCVPixelBufferHeightKey, _nsnumber(oh))
        end
      end
    end

    av(name) = _constant(AVFoundation, name)
    colours = msg(cls("NSMutableDictionary"), "dictionary")
    put(colours, av(:AVVideoColorPrimariesKey), av(:AVVideoColorPrimaries_ITU_R_709_2))
    put(colours, av(:AVVideoTransferFunctionKey), av(:AVVideoTransferFunction_IEC_sRGB))
    put(colours, av(:AVVideoYCbCrMatrixKey), av(:AVVideoYCbCrMatrix_ITU_R_709_2))
    put(wants, av(:AVVideoColorPropertiesKey), colours)

    output = msg(msg(cls("AVPlayerItemVideoOutput"), "alloc"), "initWithOutputSettings:", wants)
    if output != C_NULL
      cp.output = output
      msg(cp.item, "addOutput:", output)
    end
  end
  cp
end

"Set linear audio volume (`0.0` silent, `1.0` nominal)."
function volume!(cp::ClipPlayer, v::Real)
  if Sys.isapple() && cp.player != C_NULL
    vf = isfinite(Float64(v)) ? clamp(Float64(v), 0.0, 4.0) : 0.0
    ccall((:objc_msgSend, libobjc), Cvoid, (Object, Object, Float32), cp.player, sel("setVolume:"), Float32(vf))
  end
  cp
end

"Set `AVPlayer` playback rate (`0.0` pauses)."
function rate!(cp::ClipPlayer, r::Real)
  rf = isfinite(Float64(r)) ? Float64(r) : 0.0
  if Sys.isapple() && cp.player != C_NULL
    ccall((:objc_msgSend, libobjc), Cvoid, (Object, Object, Float32), cp.player, sel("setRate:"), Float32(rf))
    cp.playing = rf != 0.0
    cp.play_rate = rf
  else
    cp.playing = false
    cp.play_rate = 0.0
  end
  cp
end

"Pause this `ClipPlayer`."
function pause!(cp::ClipPlayer)
  if Sys.isapple() && cp.player != C_NULL
    msg(cp.player, "pause")
  end
  cp.playing = false
  cp.play_rate = 0.0
  cp
end

"Seek `cp` to `s` seconds (`exact=true` uses zero tolerance; `exact=false` uses 80ms fast-scrub tolerance)."
function seek!(cp::ClipPlayer, s::Real; exact::Bool=true, now::Float64=time())
  (!Sys.isapple() || cp.player == C_NULL) && return cp
  sf = isfinite(Float64(s)) ? max(0.0, Float64(s)) : 0.0
  d = duration(cp)
  if d > 0.0
    sf = clamp(sf, 0.0, d)
  end
  tol = exact ? _cmtime(0.0) : _cmtime(0.08)
  ccall((:objc_msgSend, libobjc), Cvoid, (Object, Object, CMTime, CMTime, CMTime),
        cp.player, sel("seekToTime:toleranceBefore:toleranceAfter:"),
        _cmtime(sf), tol, tol)
  cp.last_seek = _finite_wall(now)
  cp.last_seek_t = sf
  cp
end

"""
Pull the latest decoded video frame from `AVPlayerItemVideoOutput` into `cp.still`
(owned by `cp`) and return the borrowed `Ptr{Skia.sk_image_t}` (or `C_NULL` if none yet).
"""
function grab_frame!(cp::ClipPlayer; target_t::Float64=NaN)::Ptr{Skia.sk_image_t}
  (!Sys.isapple() || !cp.has_video || cp.player == C_NULL) && return cp.still
  _ensure_output!(cp)
  cp.output == C_NULL && return cp.still

  query_t = _time_of(cp.player, "currentTime")
  has_new = ccall((:objc_msgSend, libobjc), Bool, (Object, Object, CMTime),
                  cp.output, sel("hasNewPixelBufferForItemTime:"), query_t)
  if !has_new && isfinite(target_t)
    tt = _cmtime(max(0.0, target_t))
    if ccall((:objc_msgSend, libobjc), Bool, (Object, Object, CMTime),
             cp.output, sel("hasNewPixelBufferForItemTime:"), tt)
      query_t = tt
      has_new = true
    end
  end
  if !has_new && cp.still != C_NULL
    return cp.still
  end

  display_t = Ref(CMTime(0, 0, 0, 0))
  pixels = GC.@preserve display_t ccall(
    (:objc_msgSend, libobjc), Object, (Object, Object, CMTime, Ptr{CMTime}),
    cp.output, sel("copyPixelBufferForItemTime:itemTimeForDisplay:"),
    query_t, Base.unsafe_convert(Ptr{CMTime}, display_t),
  )
  pixels == C_NULL && return cp.still

  image = Ptr{Skia.sk_image_t}(C_NULL)
  locked = false
  try
    ret = ccall((:CVPixelBufferLockBaseAddress, CoreVideo), Cint, (Object, UInt64), pixels, UInt64(1))
    if ret == 0
      locked = true
      w = Int(ccall((:CVPixelBufferGetWidth, CoreVideo), Csize_t, (Object,), pixels))
      h = Int(ccall((:CVPixelBufferGetHeight, CoreVideo), Csize_t, (Object,), pixels))
      row = ccall((:CVPixelBufferGetBytesPerRow, CoreVideo), Csize_t, (Object,), pixels)
      start = ccall((:CVPixelBufferGetBaseAddress, CoreVideo), Ptr{Cvoid}, (Object,), pixels)
      if w > 0 && h > 0 && row >= Csize_t(4 * w) && start != C_NULL
        info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_OPAQUE, Int32(w), Int32(h)))
        GC.@preserve info begin
          data = Skia.sk_data_new_with_copy(start, UInt64(row * h))
          if data != C_NULL
            try
              image = Skia.sk_image_new_raster_data(info, data, row)
            finally
              Skia.sk_data_unref(data)
            end
          end
        end
      end
    end
  finally
    locked && ccall((:CVPixelBufferUnlockBaseAddress, CoreVideo), Cint, (Object, UInt64), pixels, UInt64(1))
    ccall((:CVPixelBufferRelease, CoreVideo), Cvoid, (Object,), pixels)
  end

  if image != C_NULL
    old = cp.still
    cp.still = image
    # kCMTimeFlags_Valid == 0x1; prefer actual displayed frame PTS over requested target_t
    disp_sec = (display_t[].flags & UInt32(0x1)) != 0 ? _seconds_raw(display_t[]) : NaN
    cp.still_t = isfinite(disp_sec) ? disp_sec : _seconds(query_t)
    old != C_NULL && Skia.sk_image_unref(old)
  end
  cp.still
end

"Stop playback and release all AVFoundation and Skia resources held by `cp` (idempotent)."
close!(cp::ClipPlayer) = _release_native!(cp)

# --- multi-track ClipPool ------------------------------------------------------------

const POOL_LOOKAHEAD = 1.5
const POOL_LOOKBEHIND = 0.1
const POOL_MAX_PLAYERS = 12
const POOL_DRIFT_TOL = 0.08
const POOL_SEEK_THROTTLE = 0.08
const POOL_SEEK_COOLDOWN = 0.30

const AnyPlayer = Union{ClipPlayer,FilmPlayer}

"The player of a clip's file: macOS plays it on a Mac, and FFmpeg's libraries on Windows and Linux"
new_player(path; options...)::AnyPlayer = by_ffmpeg() ? FilmPlayer(path; options...) : ClipPlayer(path; options...)

"Pool of per-clip players synced against a `Cut` and `TimelineClock`."
@def mutable struct ClipPool
  players::Dict{String,AnyPlayer} = Dict{String,AnyPlayer}()
  preview_w::Int = 1280
  preview_h::Int = 720
  sync_seq::Int = 0
  # For `FilmPlayer`s, whose timeline waits for the first sound
  was_going::Bool = false
  hold::Bool = false
  start::Float64 = 0.0       # where the timeline was when it began to play
  since::Float64 = 0.0       # and when that was
end

_clip_key(clip::Cuts.Clip)::String = isempty(clip.id) ? "__obj_$(objectid(clip))" : clip.id

"""
Synchronize `pool` with `cut` and `clock`:
- Opens `ClipPlayer`s for active and lookahead (`[playhead - 0.1, playhead + 1.5]`) `:video`/`:audio` clips
- Updates per-clip volume, rate, seeks, and decoded video stills
- Pauses inactive clips and evicts stale players beyond `POOL_MAX_PLAYERS`
"""
function sync!(pool::ClipPool, cut::Cuts.Cut, clock::TimelineClock;
               base_dir::AbstractString="",
               preview_w::Int=pool.preview_w,
               preview_h::Int=pool.preview_h,
               now::Float64=time())
  pool.preview_w = max(0, preview_w)
  pool.preview_h = max(0, preview_h)
  pool.sync_seq += 1
  seq = pool.sync_seq

  now_f = _finite_wall(now)
  t = isfinite(clock.playhead) ? clock.playhead : 0.0
  rate = isfinite(clock.rate) ? clock.rate : 1.0
  win_lo = rate < 0.0 ? t - POOL_LOOKAHEAD : t - POOL_LOOKBEHIND
  win_hi = rate < 0.0 ? t + POOL_LOOKBEHIND : t + POOL_LOOKAHEAD

  cut_keys = Set{String}()
  needed_keys = Set{String}()
  needed_clips = Tuple{String,Cuts.Clip,String}[]

  for clip in cut.clips
    key = _clip_key(clip)
    push!(cut_keys, key)
    (clip.kind == :video || clip.kind == :audio) || continue
    (!clip.on || !isfinite(clip.at) || !isfinite(clip.dur) || clip.dur <= 0.0 || isempty(clip.src)) && continue
    if clip.at <= win_hi && clip.at + clip.dur >= win_lo
      resolved = abspath(Media.resolve_path(clip.src, base_dir))
      isfile(resolved) || continue
      push!(needed_keys, key)
      push!(needed_clips, (key, clip, resolved))
    end
  end

  # Release players whose clips were removed from `cut`
  for key in collect(keys(pool.players))
    if !(key in cut_keys)
      close!(pool.players[key])
      delete!(pool.players, key)
    end
  end

  # Pause players currently outside the active/lookahead window (or disabled)
  for (key, cp) in pool.players
    if !(key in needed_keys) && cp.playing
      pause!(cp)
    end
  end

  going = clock.playing && !clock.scrubbing
  going && !pool.was_going && ((pool.start, pool.since) = (t, time()))
  pool.hold = going && by_ffmpeg() && (pool.hold || !pool.was_going) && holds_up(pool, needed_clips, t)
  pool.was_going = going

  # Ensure and synchronize each needed clip
  for (key, clip, resolved) in needed_clips
    has_video = clip.kind == :video
    cp = get(pool.players, key, nothing)
    if cp === nothing || cp.path != resolved || cp.has_video != has_video
      cp !== nothing && close!(cp)
      cp = new_player(resolved; has_video=has_video, preview_w=pool.preview_w, preview_h=pool.preview_h)
      pool.players[key] = cp
    end
    cp.last_used = now_f

    if failed(cp)
      cp.playing && pause!(cp)
      continue
    end

    if cp isa FilmPlayer
      play_clip!(cp, clip, t, going ? rate : 0.0; dragged=clock.scrubbing, hold=pool.hold)
      cp.grabbed_seq = seq
      continue
    end

    _ensure_output!(cp)

    src_t = source_time(clip, t)
    if src_t !== nothing
      volume!(cp, effective_volume(clip, t))
      if clock.playing && !clock.scrubbing
        speed = (isfinite(clip.speed) && clip.speed > 0.0) ? clip.speed : 1.0
        desired_rate = rate * speed
        if desired_rate > 0.0
          pos = position(cp)
          drift = abs(pos - src_t)
          seek_elapsed = now_f - cp.last_seek
          expected_from_seek = isfinite(cp.last_seek_t) ? cp.last_seek_t + max(0.0, seek_elapsed) * desired_rate : NaN
          target_matches_inflight = isfinite(expected_from_seek) && abs(expected_from_seek - src_t) <= POOL_DRIFT_TOL
          in_cooldown = seek_elapsed < POOL_SEEK_COOLDOWN && target_matches_inflight

          if !in_cooldown && (seek_elapsed >= POOL_SEEK_THROTTLE || isnan(cp.last_seek_t))
            if (!cp.playing && (drift > 0.05 || isnan(cp.last_seek_t))) ||
               (cp.playing && ready(cp) && drift > POOL_DRIFT_TOL)
              seek!(cp, src_t; exact=true, now=now_f)
            end
          end
          if !cp.playing || abs(cp.play_rate - desired_rate) > 1e-3
            rate!(cp, desired_rate)
          end
          if has_video
            grab_frame!(cp; target_t=src_t)
            cp.grabbed_seq = seq
          end
        else
          # Reverse shuttle: mute/pause AVPlayer audio and step video frames periodically
          cp.playing && pause!(cp)
          if has_video
            if (now_f - cp.last_seek) >= 0.04 && (isnan(cp.last_seek_t) || abs(cp.last_seek_t - src_t) > 0.03)
              seek!(cp, src_t; exact=false, now=now_f)
            end
            grab_frame!(cp; target_t=src_t)
            cp.grabbed_seq = seq
          end
        end
      else
        # Paused or scrubbing
        cp.playing && pause!(cp)
        tol_t = clock.scrubbing ? 0.04 : 0.005
        throttled = clock.scrubbing && (now_f - cp.last_seek) < 0.03
        target_changed = isnan(cp.last_seek_t) || abs(cp.last_seek_t - src_t) > tol_t
        if has_video
          still_stale = isnan(cp.still_t) || abs(cp.still_t - src_t) > tol_t
          if still_stale && !throttled && (target_changed || (ready(cp) && (now_f - cp.last_seek) > 0.25))
            seek!(cp, src_t; exact=!clock.scrubbing, now=now_f)
          end
          grab_frame!(cp; target_t=src_t)
          cp.grabbed_seq = seq
        else
          pos_stale = ready(cp) && abs(position(cp) - src_t) > tol_t && (now_f - cp.last_seek) > 0.25
          if !throttled && (target_changed || pos_stale)
            seek!(cp, src_t; exact=!clock.scrubbing, now=now_f)
          end
        end
      end
    else
      # Lookahead / lookbehind clip (not currently active)
      cp.playing && pause!(cp)
      if clip.at >= t
        target_in = max(0.0, isfinite(clip.in_pt) ? clip.in_pt : 0.0)
        if isnan(cp.last_seek_t) || abs(cp.last_seek_t - target_in) > 0.05
          seek!(cp, target_in; exact=true, now=now_f)
        end
        has_video && cp.still == C_NULL && grab_frame!(cp; target_t=target_in)
      end
    end
  end

  # The playhead waits where it began, for a moment at the most
  if pool.hold && time() - pool.since < LONGEST_HOLD && holds_up(pool, needed_clips, t)
    clock.playhead, clock.last_wall = pool.start, now_f
  else
    pool.hold = false
  end

  # Evict least-recently-used inactive players when pool exceeds POOL_MAX_PLAYERS
  if length(pool.players) > POOL_MAX_PLAYERS
    inactive = Tuple{Float64,String}[]
    for (key, cp) in pool.players
      !(key in needed_keys) && push!(inactive, (cp.last_used, key))
    end
    sort!(inactive; by=first)
    for (_, key) in inactive
      length(pool.players) <= POOL_MAX_PLAYERS && break
      close!(pool.players[key])
      delete!(pool.players, key)
    end
  end

  pool
end

const LONGEST_HOLD = 0.6

"Is a clip at the time `t` still being opened, or about to make its first sound?"
holds_up(pool::ClipPool, needed, t) = any(needed) do (key, clip, _)
  source_time(clip, t) === nothing && return false
  cp = get(pool.players, key, nothing)
  cp === nothing || cp isa FilmPlayer && !failed(cp) && (!ready(cp) || sounds(cp) && (!cp.playing || waiting(cp)))
end

"Keep the player of `clip` with the timeline, which is at `t` and goes `rate` times as fast as a clock, or stands still when that's 0"
play_clip!(cp::FilmPlayer, clip::Cuts.Clip, t, rate; dragged=false, hold=false) = begin
  speed = (isfinite(clip.speed) && clip.speed > 0.0) ? clip.speed : 1.0
  at = source_time(clip, t)
  volume!(cp, effective_volume(clip, at === nothing ? clip.at : t))
  if at !== nothing
    follow!(cp, at, rate * speed; dragged, hold)
  elseif clip.at >= t
    get_ready!(cp, max(0.0, isfinite(clip.in_pt) ? clip.in_pt : 0.0), rate > 0 ? (clip.at - t) / rate : Inf, rate * speed)
  else
    cp.playing && pause!(cp)
  end
  nothing
end

struct PoolFrameProvider
  pool::ClipPool
end

function (fp::PoolFrameProvider)(clip::Cuts.Clip, src_t::Real)::Ptr{Skia.sk_image_t}
  clip.kind == :video || return Ptr{Skia.sk_image_t}(C_NULL)
  cp = get(fp.pool.players, _clip_key(clip), nothing)
  cp === nothing && return Ptr{Skia.sk_image_t}(C_NULL)
  tf = isfinite(Float64(src_t)) ? Float64(src_t) : NaN
  # Avoid redundant ObjC/CoreVideo frame grab when `sync!` already grabbed for this frame
  if cp.grabbed_seq == fp.pool.sync_seq && cp.still != C_NULL &&
     (!isfinite(tf) || isnan(cp.still_t) || abs(cp.still_t - tf) <= 0.05)
    return cp.still
  end
  grab_frame!(cp; target_t=tf)
end

function Compose.frame_turn(fp::PoolFrameProvider, clip::Cuts.Clip)
  clip.kind == :video || return 0
  cp = get(fp.pool.players, _clip_key(clip), nothing)
  cp === nothing ? 0 : cp.turn
end

"""
Build a `frame_provider(clip, src_t) -> Ptr{Skia.sk_image_t}` callable for
`Compose.draw_composition!`. Returned pointers are borrowed from `pool` and MUST NOT
be unref'd by callers.
"""
frame_provider(pool::ClipPool, cut::Cuts.Cut, clock::TimelineClock; base_dir::AbstractString="") =
  PoolFrameProvider(pool)

"Pause every `ClipPlayer` currently in `pool`."
function pause_all!(pool::ClipPool)
  for cp in values(pool.players)
    pause!(cp)
  end
  pool
end

"Close and release every `ClipPlayer` in `pool`."
function close!(pool::ClipPool)
  for cp in values(pool.players)
    close!(cp)
  end
  empty!(pool.players)
  pool
end
