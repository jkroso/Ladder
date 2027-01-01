# Plays one clip of the video editor's timeline on Windows and Linux, with the
# player of UI.jl that FFmpeg's libraries drive. On a Mac the ClipPlayer of
# playback.jl does it. Every clip at the playhead plays at the same time here,
# where the players of a page take turns.
#
# The timeline has a clock of its own, and each clip follows it. A speaker
# takes a moment to start, up to a tenth of a second on some Linux systems. So
# the timeline waits for the sound when it starts to play, and a clip with
# sound that comes up later starts that much before its time.

@use "github.com/jkroso/UI.jl/Interface/media" => Engine
@use "github.com/jkroso/Prospects.jl" @def
@use Skia

const NO_IMAGE = Ptr{Skia.sk_image_t}(C_NULL)

"A clip's file, as it plays for the timeline. `still` is its picture of now, which the player keeps and frees."
@def mutable struct FilmPlayer
  path::String
  has_video::Bool
  film::Any                      # UI.jl's player
  preview_w::Int = 0             # the pictures are made no bigger than this. 0 is as big as they are.
  preview_h::Int = 0
  turn::Int = 0
  still::Ptr{Skia.sk_image_t} = NO_IMAGE
  still_t::Float64 = NaN         # the time in the file that it's from
  last_used::Float64 = time()
  playing::Bool = false
  asked::Float64 = NaN           # the place in the file that it was last sent to, or NaN once it has played on from there
  asked_at::Float64 = 0.0
  began::Float64 = 0.0           # when it was last told to play
  judged::Bool = false           # has it been compared with the timeline since it began?
  grabbed_seq::Int = -1
end

FilmPlayer(path::AbstractString; has_video::Bool=true, preview_w::Int=0, preview_h::Int=0) =
  finalizer(drop_still!, FilmPlayer(path=abspath(String(path)), has_video=has_video, film=Engine.Playback(path), preview_w=max(0, preview_w), preview_h=max(0, preview_h)))

drop_still!(cp::FilmPlayer) = begin
  cp.still == NO_IMAGE || Skia.sk_image_unref(cp.still)
  cp.still = NO_IMAGE
  cp.still_t = NaN
  nothing
end

ready(cp::FilmPlayer) = Engine.ready(cp.film)
failed(cp::FilmPlayer) = Engine.failed(cp.film)
duration(cp::FilmPlayer) = Engine.duration(cp.film)
Base.position(cp::FilmPlayer) = position(cp.film)
"Does it have a file to open, or a picture that's on its way? The editor draws frames until it's there."
busy(cp::FilmPlayer) = !failed(cp) && (!ready(cp) || Engine.busy(cp.film))
"Has the file sound that plays?"
sounds(cp::FilmPlayer) = ready(cp) && cp.film.film.has_sound
"Has it been told to play, and is its sound not out yet?"
waiting(cp::FilmPlayer) = cp.playing && sounds(cp) && !cp.film.film.running && Engine.playing(cp.film)

"Free all that it has. It can be called again."
close!(cp::FilmPlayer) = begin
  Engine.close!(cp.film)
  drop_still!(cp)
  cp.playing = false
  nothing
end

pause!(cp::FilmPlayer) = begin
  Engine.playing(cp.film) && Engine.pause!(cp.film)
  cp.playing = false
  cp
end

"How loud it is: 1 is as loud as the file, and a clip can be up to 4 times as loud, as it is in the video that the editor writes"
volume!(cp::FilmPlayer, v::Real) = (cp.film.film.volume = isfinite(v) ? clamp(Float64(v), 0.0, 4.0) : 0.0; cp)

seek!(cp::FilmPlayer, t::Real) = begin
  long = duration(cp)
  t = clamp(Float64(t), 0.0, long > 0 ? long : Inf)
  Engine.seek!(cp.film, t)
  cp.asked, cp.asked_at, cp.judged = t, time(), false
  cp
end

"Play `rate` times as fast as the file. The other clips play on, which they wouldn't with UI.jl's `play!`."
rate!(cp::FilmPlayer, rate::Real) = begin
  Engine.rate!(cp.film, rate)
  cp.playing || (cp.began = time(); cp.judged = false)
  cp.playing = true
  cp.asked = NaN
  cp
end

"Ask for pictures that fit in the editor's picture of the whole, once the file is open"
fit!(cp::FilmPlayer) = begin
  cp.has_video && ready(cp) && !Engine.watching(cp.film) || return
  w, h = Engine.picture_size(cp.film)
  w > 0 && h > 0 || return
  k = cp.preview_w > 0 && cp.preview_h > 0 ? min(1.0, cp.preview_w / w, cp.preview_h / h) : 1.0
  Engine.watch!(cp.film, max(2, round(Int, w * k)), max(2, round(Int, h * k)))
  cp.turn = Engine.turned(cp.film)
  nothing
end

"The picture of now, which the player keeps, or a null pointer before the first has come"
grab_frame!(cp::FilmPlayer; target_t=NaN) = begin
  cp.has_video || return cp.still
  fit!(cp)
  image = Engine.picture(cp.film)
  image == NO_IMAGE && return cp.still
  cp.still == NO_IMAGE || Skia.sk_image_unref(cp.still)
  cp.still, cp.still_t = image, cp.film.film.latest
  image
end

"Tell UI.jl that the clip is in use. It stops a file that no page shows."
in_use!(cp::FilmPlayer) = (cp.film.away = false; Engine.shown!(cp.film); nothing)

# How long a speaker took to start, the last times. It's what a clip with sound has to start before its time.
const lag = Ref(0.03)
const FAR = 0.08   # how far a clip can be from the timeline before it's sent to its place. Nobody notices less.

"""
Keep `cp` with the timeline, which wants the time `t` of its file. `rate` is
how fast the file should play. It's 0 while the timeline stands still or is
dragged, and below 0 while it plays backwards, which shows a picture 25 times
a second and no sound. `hold` is true while the timeline waits for the first
sound: a clip with none waits too.
"""
follow!(cp::FilmPlayer, t, rate; dragged::Bool=false, hold::Bool=false) = begin
  in_use!(cp)
  if !ready(cp)
    failed(cp) || seek!(cp, t)     # it opens the file at that place
    return
  end
  fit!(cp)
  cp.playing = cp.playing && Engine.playing(cp.film)
  if rate > 0 && !(hold && !sounds(cp))
    play_along!(cp, t, rate; first=hold)
  else
    cp.playing && pause!(cp)
    step = rate < 0 ? 0.04 : dragged ? 0.02 : 1e-3
    wait = rate < 0 ? 0.04 : dragged ? 0.03 : 0.0
    off = isnan(cp.asked) ? abs(position(cp) - t) : abs(cp.asked - clamp(t, 0.0, duration(cp)))
    off > step && time() - cp.asked_at >= wait && seek!(cp, t)
  end
  grab_frame!(cp)
  nothing
end

play_along!(cp::FilmPlayer, t, rate; first=false) = begin
  p, s, long = cp.film, cp.film.film, duration(cp)
  ahead = first || !sounds(cp) ? 0.0 : lag[] * rate
  if !cp.playing
    if t >= long - 0.01
      # The clip goes on after the end of its file, with the last picture
      (isnan(cp.asked) ? position(cp) : cp.asked) >= long - 1e-3 || seek!(cp, long)
      return
    end
    abs(position(cp) - (t + ahead)) > 0.01 && seek!(cp, t + ahead)
    rate!(cp, rate)
    return
  end
  abs(p.speed - rate) > 1e-3 && (p.speed = rate; Engine.rate!(p, rate))
  # Its clock stands while the speaker starts. It's compared once it goes, and then it's sent to its place if it's far from it.
  s.running && time() - cp.began > 0.1 || return
  behind = t - position(cp)
  if !cp.judged
    cp.judged = true
    sounds(cp) && !first && abs(behind) < 0.5 && (lag[] = clamp(lag[] + 0.5behind / rate, 0.0, 0.4))
  end
  if abs(behind) > FAR && time() - max(cp.began, cp.asked_at) > 0.4
    seek!(cp, t + ahead)
    cp.asked = NaN
    cp.began = time()
  end
  nothing
end

"Make a clip ready that the playhead comes to in `left` seconds, and start it a moment early if it has sound. `t` is where in its file it starts."
get_ready!(cp::FilmPlayer, t, left, rate) = begin
  in_use!(cp)
  if !ready(cp)
    failed(cp) || seek!(cp, t)
    return
  end
  fit!(cp)
  if rate > 0 && sounds(cp) && left <= lag[]
    cp.playing || (abs(position(cp) - t) > 0.01 && seek!(cp, t); rate!(cp, rate))
  else
    cp.playing && pause!(cp)
    abs((isnan(cp.asked) ? position(cp) : cp.asked) - t) > 1e-3 && seek!(cp, t)
  end
  grab_frame!(cp)
  nothing
end

export FilmPlayer, ready, failed, duration, busy, sounds, waiting, close!, pause!, volume!, seek!, rate!, grab_frame!, follow!, get_ready!
