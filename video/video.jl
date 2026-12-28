# A video as a thing that code works with
#
# A Video has a width, a height and a length of time, and a frame at each
# time. Code makes one from a function of the time:
#
#     v = Video((960px, 540px, 12s)) do t
#       Text("$(round(t / 1s, digits=1)) seconds in")
#     end
#
# The function gives what shows at the time `t`: a part made with UI.jl, like
# a Row, a Text or a chart. Ladder draws each frame itself, so the page plays
# the video with no wait, and a number of the page that the function reads
# changes the video at once. A Video is indexed as a block of width, height
# and time:
#
#     size(v)              (960px, 540px, 12s)
#     v[1.2s]              the frame 1.2 seconds in
#     v[1s:5s]             a video 4 seconds long
#     v[end-1s:end]        its last second
#     v[0px:480px, :, :]   its left half, which `v[0px:480px, :]` is too
#     v[0s:1s/30:end]      a video with a frame each 30th of a second
#
# The first frame is at 0s. A video from a function has a frame at every time.
# One that was asked for by a range with a step has its frames at those steps,
# as a file has, and such a video is counted too: `v[30]` is its 30th frame,
# and a loop over it gives each frame. Videos join as arrays do:
#
#     [a b]       side by side
#     [a; b]      one over the other
#     [a;;; b]    one after the other, since time is the third dimension
#
# `reverse(v)` plays it backwards, `repeat(v, 3)` plays it three times and
# `map(f, v)` gives each frame's part to `f`.
#
# A scene is easier to write in steps than in times. Name the steps and say how
# long each is:
#
#     Video((960px, 540px), axes=1s, circle=1.2s, turn=6.5s, out=0.7s) do at
#       ...
#     end
#
# Each step starts when the step before it ends, and the video is as long as
# them all. `at.turn` is 0 before its step, goes to 1 during it with a smooth
# start and end, and stays 1. `at.time` is the time. A step can start before
# the one before it ends: `circle=early(1.2s, 0.4s)` starts 0.4s early.
#
# video_draw.jl draws a frame and writes a video to a file. video_show.jl shows
# them in a page.

@use "github.com/jkroso/Units.jl" Time QuantityRange written_stop s
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" Box Row Column width height GrowType Alignment with_theme
@use "github.com/jkroso/UI.jl/Interface/abstract" dark

export Video, Frame, Beats, early, smooth, bezier, over, mix, seconds, frame_count, LOOK, looked, reach

"""
The colours that a part of a frame has when it names none: light text, as on a
dark stage. A frame has black behind it unless its own part draws a
background.
"""
const LOOK = Ref{Any}(dark)

"What `f()` makes, with the colours of `LOOK` for the parts that name none"
looked(f) = with_theme(f, LOOK[])

"The picture of a video at one time: the part that shows, and how big the video is"
struct Frame
  part::Any
  wide::px
  high::px
end

Base.size(f::Frame) = (f.wide, f.high)
Base.show(io::IO, f::Frame) = print(io, "Frame ", f.wide, " × ", f.high)

"A width, a height and a length of time, with a frame at each time: see the top of this file"
struct Video
  at::Any          # from a time in seconds, a plain number, to the part that shows then
  wide::px
  high::px
  long::Float64    # in seconds
  every::Float64   # the seconds from one frame to the next, or 0 for a video with a frame at every time
end

"A length of time as a plain number of seconds"
seconds(t::Time) = Float64(t / 1s)
seconds(t::Real) = Float64(t)

len(x::Real) = px(x)
len(x) = convert(px, x)

"""
A video `width` by `height` that's `length` long. `f` gives the part that
shows at a time, which it gets as an amount of time, like 1.2s.
"""
Video(f, size::Tuple{Any,Any,Time}) = Video(t -> looked(() -> f(t * s)), len(size[1]), len(size[2]), seconds(size[3]), 0.0)

"A video of steps with names. Each is a length of time, or what `early` gives. `f` gets a Beats: see the top of this file."
Video(f, size::Tuple{Any,Any}; steps...) = begin
  isempty(steps) && error("Give the video a length, as in (960px, 540px, 12s), or steps like axes=1s")
  names, starts, longs = Symbol[], Float64[], Float64[]
  now = 0.0
  for (name, step) in steps
    name === :time && error("A step can't be called time: at.time is the time")
    long, back = step isa Early ? (step.long, step.by) : (seconds(step), 0.0)
    push!(names, name); push!(starts, max(0.0, now - back)); push!(longs, long)
    now = max(now, last(starts) + long)
  end
  Video(t -> looked(() -> f(Beats(names, starts, longs, t))), len(size[1]), len(size[2]), now, 0.0)
end

"A step of a video that starts `by` before the step before it ends"
struct Early
  long::Float64
  by::Float64
end
early(long::Time, by::Time) = Early(seconds(long), seconds(by))

"How far through each step of a video a time is: see the top of this file"
struct Beats
  names::Vector{Symbol}
  starts::Vector{Float64}
  longs::Vector{Float64}
  now::Float64
end

Base.propertynames(b::Beats) = (:time, getfield(b, :names)...)
Base.getproperty(b::Beats, name::Symbol) = begin
  now = getfield(b, :now)
  name === :time && return now * s
  i = findfirst(==(name), getfield(b, :names))
  i === nothing && error("The video has no step called $name. Its steps are $(join(getfield(b, :names), ", ")).")
  long = getfield(b, :longs)[i]
  smooth(long > 0 ? (now - getfield(b, :starts)[i]) / long : Float64(now >= getfield(b, :starts)[i]))
end

"0 up to 0, 1 from 1 on, and between them a rise that starts and ends gently"
smooth(x::Real) = x <= 0 ? 0.0 : x >= 1 ? 1.0 : x^3 * (x * (6x - 15) + 10)

"A cubic Bézier easing for over. The two handles control how fast a move starts and ends."
function bezier(x1, y1, x2, y2)
  0 <= x1 <= 1 && 0 <= x2 <= 1 || throw(ArgumentError("Time handles must be between 0 and 1"))
  curve(t, a, b) = 3t*(1-t)^2*a + 3t^2*(1-t)*b + t^3
  function ease(x)
    0 < x < 1 || return clamp(x, 0, 1)
    lo, hi = 0.0, 1.0
    for _ in 1:30
      t = (lo+hi)/2
      curve(t, x1, x2) < x ? (lo = t) : (hi = t)
    end
    curve((lo+hi)/2, y1, y2)
  end
end

"How far the time `t` is through the part that starts at `start` and is `long`: from 0 to 1, with a gentle start and end unless `ease` says otherwise"
over(t::Time, start::Time, long::Time=1s; ease=smooth) = ease(clamp((seconds(t) - seconds(start)) / seconds(long), 0.0, 1.0))

"The part `t` of the way from `a` to `b`: numbers, or points with as many numbers each"
mix(a::Real, b::Real, t::Real) = a + (b - a) * t
mix(a, b, t::Real) = map((x, y) -> mix(x, y, t), a, b)

# --- its size ----------------------------------------------------------------------------

Base.size(v::Video) = (v.wide, v.high, v.long * s)
Base.size(v::Video, d::Integer) = size(v)[d]
Base.length(v::Video) = v.long * s
Base.firstindex(v::Video) = 0.0s
Base.lastindex(v::Video) = v.long * s
Base.firstindex(v::Video, d::Integer) = d == 3 ? 0.0s : 0px
Base.lastindex(v::Video, d::Integer) = size(v, d)
Base.eltype(::Type{Video}) = Frame
Base.show(io::IO, v::Video) =
  print(io, "Video ", v.wide, " × ", v.high, ", ", v.long * s, v.every > 0 ? ", $(frame_count(v)) frames" : "")

"How many frames a video with its frames at steps has. A video with a frame at every time has no count."
frame_count(v::Video) = v.every > 0 ? max(1, round(Int, v.long / v.every)) :
  error("This video has a frame at every time, so its frames have no count. Say how far apart they are: video[0s:1s/30:end].")

"The time of the frame that a video shows at the time `t`, both in seconds: `t` itself, or the step at or before it"
frame_time(v::Video, t::Float64) = v.every > 0 ? min(floor(t / v.every + 1e-9), frame_count(v) - 1) * v.every : t

"The part that `v` shows `t` seconds in. Past its end it shows its last frame."
part(v::Video, t::Real) = v.at(frame_time(v, clamp(Float64(t), 0.0, v.long)))

inside(v::Video, t::Float64) = -1e-9 <= t <= v.long + 1e-9 || throw(BoundsError(v, t * s))

# --- a time, a piece of its time, a piece of its picture ----------------------------------

Base.getindex(v::Video, t::Time) = (inside(v, seconds(t)); Frame(part(v, seconds(t)), v.wide, v.high))

Base.getindex(v::Video, i::Integer) = begin
  v.every > 0 || error("This video has a frame at every time, so a frame has no number. Ask for a time, like video[1.2s].")
  1 <= i <= frame_count(v) || throw(BoundsError(v, i))
  Frame(v.at((i - 1) * v.every), v.wide, v.high)
end

Base.getindex(v::Video, r::QuantityRange{<:Time}) = begin
  isempty(r) && throw(BoundsError(v, r))
  from, stop = seconds(first(r)), written_stop(r)
  inside(v, from)
  if stop !== nothing
    # A range with no step is a piece of the video, from its first time to the end that was written
    to = seconds(stop)
    inside(v, to)
    return Video(t -> part(v, from + t), v.wide, v.high, max(0.0, to - from), v.every)
  end
  # A range with a step is the frames at those times
  inside(v, seconds(last(r)))
  every = seconds(step(r))
  every > 0 || error("The frames of a video go on in time, so the step of $r must be more than nothing")
  Video(t -> part(v, from + t), v.wide, v.high, length(r) * every, every)
end

Base.getindex(v::Video, ::Colon) = v

"From where and how far a range of lengths, or `:` for all of `whole`, goes: both in pixels"
reach(::Colon, whole::px) = (0px, whole)
reach(r::QuantityRange, whole::px) = begin
  from, to = len(first(r)), len(something(written_stop(r), last(r)))
  (0px <= from <= to && to <= whole + 0.001px) || throw(BoundsError(whole, r))
  (from, to - from)
end

"The piece of `part`, which is `wide` by `high`, that starts at (`x`, `y`) and is `w` by `h`"
cropped(part, x, y, w, h, wide, high) =
  Row(width(w), height(h), align=Alignment.Start, justify=Alignment.Start, clip=true,
      # With no least size, a box that doesn't fit in its row gets narrower, and the part would be laid out anew
      Box(width(preferred=wide, min=wide), height(preferred=high, min=high), offset_x=-x, offset_y=-y, part))

Base.getindex(v::Video, xs, ys, ts) = begin
  (x, w), (y, h) = reach(xs, v.wide), reach(ys, v.high)
  piece = (x, y, w, h) == (0px, 0px, v.wide, v.high) ? v :
          Video(t -> cropped(v.at(t), x, y, w, h, v.wide, v.high), w, h, v.long, v.every)
  piece[ts]
end

# With no time, a video gives all of its time, so `v[0px:480px, :]` is its left half for as long as it goes on
Base.getindex(v::Video, xs, ys) = v[xs, ys, :]

Base.getindex(f::Frame, xs::Union{Colon,QuantityRange}, ys::Union{Colon,QuantityRange}) = begin
  (x, w), (y, h) = reach(xs, f.wide), reach(ys, f.high)
  Frame(cropped(f.part, x, y, w, h, f.wide, f.high), w, h)
end

# --- each frame of a video with its frames at steps ---------------------------------------

Base.iterate(v::Video, i::Int=1) = i > frame_count(v) ? nothing : (v[i], i + 1)
Base.IteratorSize(::Type{Video}) = Base.SizeUnknown()

# --- videos joined, turned round, played again --------------------------------------------

"The step of every one of `vs` if they all have the same, or 0"
shared_step(vs) = all(v -> v.every == vs[1].every, vs) ? vs[1].every : 0.0

held(v::Video, t) = Box(width(v.wide), height(v.high), part(v, t))

"Side by side. A shorter video shows its last frame until the longest ends."
Base.hcat(vs::Video...) =
  Video(t -> Row(align=Alignment.Start, justify=Alignment.Start, (held(v, t) for v in vs)...),
        sum(v -> v.wide, vs), maximum(v -> v.high, vs), maximum(v -> v.long, vs), shared_step(vs))

"One over the other"
Base.vcat(vs::Video...) =
  Video(t -> Column(align=Alignment.Start, justify=Alignment.Start, (held(v, t) for v in vs)...),
        maximum(v -> v.wide, vs), sum(v -> v.high, vs), maximum(v -> v.long, vs), shared_step(vs))

"One after the other. The frame at a join comes from the later video."
after(vs::Video...) = begin
  ends = cumsum([v.long for v in vs])
  wide, high = maximum(v -> v.wide, vs), maximum(v -> v.high, vs)
  at(t) = begin
    i = min(searchsortedlast(ends, t) + 1, length(vs))
    Box(width(wide), height(high), part(vs[i], t - (i == 1 ? 0.0 : ends[i - 1])))
  end
  Video(at, wide, high, last(ends), shared_step(vs))
end

Base.hvncat(dim::Int, vs::Video...) = dim == 1 ? vcat(vs...) : dim == 2 ? hcat(vs...) : dim == 3 ? after(vs...) :
  error("A video has three dimensions: width, height and time")
Base.cat(vs::Video...; dims) = Base.hvncat(Int(dims), vs...)

"`v` played backwards"
Base.reverse(v::Video; dims=3) = dims == 3 ? Video(t -> part(v, v.long - t), v.wide, v.high, v.long, v.every) :
  error("reverse plays a video backwards, which is dims=3. It can't turn the picture over yet.")

"`v` played `n` times"
Base.repeat(v::Video, n::Integer) =
  Video(t -> part(v, t >= n * v.long ? v.long : mod(t, v.long)), v.wide, v.high, n * v.long, v.every)

"A video that shows what `f` makes of the part of each frame of `v`"
Base.map(f, v::Video) = Video(t -> f(v.at(t)), v.wide, v.high, v.long, v.every)
