# Drawing a frame of a Video, and writing a video to a file
#
# A frame keeps the part that it shows, so it's sharp at any size. `paint`
# draws it on a Skia canvas. A frame becomes pixels only when code asks:
#
#     frame[10px, 20px]                 the colour at a point
#     pixels(frame, scale=2)            all of them, two pixels to each px of the video
#     write("still.png", video[1.2s])   a picture
#     write("sine.mp4", video)          the video, at 30 frames a second
#
# `write` takes `fps` and `scale`. A video with its frames at steps is written
# at its own rate. Metal can draw straight into AVFoundation video buffers.

@use Skia
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/Units.jl" Time s QuantityRange
@use "github.com/jkroso/UI.jl" Box width height Alignment describe draw GeometricUI
@use "github.com/jkroso/UI.jl/Interface/objc" with_pool
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use Colors: RGBA
@use "./video" Video Frame part seconds frame_count looked reach
@use "./metal_surface" => MetalSurface

"Where ffmpeg is: on the PATH, or where Homebrew puts it, which an app that the Finder started doesn't have on its PATH"
ffmpeg() = begin
  found = Sys.which("ffmpeg")
  found === nothing || return found
  i = findfirst(dir -> isfile(joinpath(dir, "ffmpeg")), ("/opt/homebrew/bin", "/usr/local/bin"))
  i === nothing && error("Writing a video needs ffmpeg, and this Mac has none. Install it with: brew install ffmpeg")
  joinpath(("/opt/homebrew/bin", "/usr/local/bin")[i], "ffmpeg")
end

export paint, pixels, colour_at

num(x) = Float64(x isa Real ? x : x.value)

"The parts of `f` with their places, in a box as big as the frame. A part that's smaller than the frame is in the middle."
laid(f::Frame) = looked() do
  root = Box(width(f.wide), height(f.high), align=Alignment.Center, justify=Alignment.Center, clip=true, f.part)
  describe(convert(GeometricUI, root), (f.wide, f.high))
end

"Draw the frame `f` on the Skia canvas `ctx`, in the rectangle that's `wide` by `high` at (`left`, `top`)"
paint(ctx, f::Frame, left::Real, top::Real, wide::Real, high::Real) = begin
  Skia.sk_canvas_save(ctx)
  try
    Skia.sk_canvas_translate(ctx, Float32(left), Float32(top))
    Skia.sk_canvas_scale(ctx, Float32(wide / num(f.wide)), Float32(high / num(f.high)))
    Skia.sk_canvas_clip_rect_with_operation(ctx, Ref(Skia.sk_rect_t(0f0, 0f0, Float32(num(f.wide)), Float32(num(f.high)))), Skia.SK_CLIP_OP_INTERSECT, true)
    looked() do
      draw(ctx, (f.wide, f.high), laid(f))
    end
  finally
    Skia.sk_canvas_restore(ctx)
  end
  nothing
end

"How many pixels across and down the frame `f` is at `scale` pixels to a px: both even, as a video file needs"
pixel_size(f::Frame, scale::Real) = (2round(Int, num(f.wide) * scale / 2), 2round(Int, num(f.high) * scale / 2))

function paint_frame(ctx, f, w, h)
  Skia.sk_canvas_clear(ctx, 0xff000000)
  paint(ctx, f, 0, 0, w, h)
end

"""
Draw the frame `f` into `bytes`: four for each pixel, red, green, blue and how
solid it is, a row at a time from the top. `surface` is a Skia surface `w` by
`h` pixels that's used again for each frame.
"""
bytes!(bytes::Vector{UInt8}, surface, f::Frame, w::Int, h::Int) = begin
  draw_frame!(surface, bytes, w, h) do ctx
    paint_frame(ctx, f, w, h)
  end
end

draw_frame!(draw, surface::MetalSurface.Surface, bytes, w, h) = MetalSurface.draw!(draw, surface, bytes)

draw_frame!(draw, surface, bytes, w, h) = begin
  draw(Skia.sk_surface_get_canvas(surface))
  image = Skia.sk_surface_make_image_snapshot(surface)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL, Int32(w), Int32(h)))
  GC.@preserve info bytes Skia.sk_image_read_pixels(image, pointer_from_objref(info), pointer(bytes), Csize_t(4w), Cint(0), Cint(0), Skia.sk_image_caching_hint_t(0))
  Skia.sk_image_unref(image)
  bytes
end

"Run `f(surface)` with a Skia surface `w` by `h` pixels that draws in memory"
with_surface(f, w::Int, h::Int) = begin
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(w), Int32(h)))
  GC.@preserve info begin
    surface = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
    surface == C_NULL && error("Skia made no surface of $w by $h pixels")
    try
      f(surface)
    finally
      Skia.sk_surface_unref(surface)
    end
  end
end

"The pixels of the frame `f`, a row of the matrix for each row of the picture, with `scale` pixels to a px"
pixels(f::Frame; scale::Real=1, backend::Symbol=:auto) = begin
  w, h = pixel_size(f, scale)
  raw = MetalSurface.with_surface(with_surface, w, h, backend) do surface
    bytes!(Vector{UInt8}(undef, 4w * h), surface, f, w, h)
  end
  [RGBA{Float32}(raw[4((r - 1) * w + c) - 3] / 255, raw[4((r - 1) * w + c) - 2] / 255, raw[4((r - 1) * w + c) - 1] / 255, raw[4((r - 1) * w + c)] / 255) for r in 1:h, c in 1:w]
end

"The colour of the frame `f` at the point `x` across and `y` down from its top left corner"
colour_at(f::Frame, x, y) = begin
  x, y = convert(px, x), convert(px, y)
  (0px <= x <= f.wide && 0px <= y <= f.high) || throw(BoundsError(f, (x, y)))
  shot = pixels(f)
  shot[clamp(floor(Int, num(y)) + 1, 1, size(shot, 1)), clamp(floor(Int, num(x)) + 1, 1, size(shot, 2))]
end

Base.getindex(f::Frame, x::px, y::px) = colour_at(f, x, y)

# --- a row or a column of a frame's colours -------------------------------------------------
#
# A frame takes an index as a matrix does. One place across and one down give
# a colour, and two ranges give a smaller frame. One place with a range, or
# with `:`, gives the colours along that line, as `A[:, 3]` gives a column:
#
#     f[:, 15px]            the colours across the frame, 15px down from its top
#     f[100px, :]           the colours down the frame, 100px in from its left
#     f[0px:480px, 15px]    those of the left half of the line 15px down
#
# There's a colour for each px. A video takes a time as its third index, so
# `v[:, 15px, 2s]` is `v[2s][:, 15px]`. Over a range of times with a step, one
# place gives a colour for each frame: `v[10px, 20px, 0s:0.1s:2s]`.

"A range of places, or `:` for all of them"
const Places = Union{Colon,QuantityRange}

"Which of `n` rows or columns of pixels the place `at` is in, where all of them are `whole` across"
cell(at, whole::px, n::Int) = begin
  at = convert(px, at)
  0px <= at <= whole || throw(BoundsError(whole, at))
  clamp(floor(Int, num(at) * n / num(whole)) + 1, 1, n)
end

"The rows or columns of pixels, of `n`, that the places `r` take, where all of them are `whole` across"
cells(::Colon, whole::px, n::Int) = 1:n
cells(r::QuantityRange, whole::px, n::Int) = begin
  from, long = reach(r, whole)
  lo = clamp(floor(Int, num(from) * n / num(whole)) + 1, 1, n)
  lo:clamp(ceil(Int, num(from + long) * n / num(whole)), lo, n)
end

Base.getindex(f::Frame, xs::Places, y::px) = (shot = pixels(f); shot[cell(y, f.high, size(shot, 1)), cells(xs, f.wide, size(shot, 2))])
Base.getindex(f::Frame, x::px, ys::Places) = (shot = pixels(f); shot[cells(ys, f.high, size(shot, 1)), cell(x, f.wide, size(shot, 2))])

# A video at one time is a frame, which takes the two places
Base.getindex(v::Video, x::px, y::px, t::Time) = colour_at(v[t], x, y)
Base.getindex(v::Video, xs::Places, y::px, t::Time) = v[t][xs, y]
Base.getindex(v::Video, x::px, ys::Places, t::Time) = v[t][x, ys]

# Over a time, one place has a colour for each frame. So the video must have its frames at steps.
along(v::Video, x, y, ts) = begin
  frames = v[ts]
  frames.every > 0 || error("A video has a frame at every time, so one place in it has no list of colours. Give one time, as in v[10px, 20px, 1.2s], or a step, as in v[10px, 20px, 0s:0.1s:2s]")
  [f[x, y] for f in frames]
end
Base.getindex(v::Video, x::px, y::Union{px,Places}, ts::Places) = along(v, x, y, ts)
Base.getindex(v::Video, xs::Places, y::px, ts::Places) = along(v, xs, y, ts)

# --- files -------------------------------------------------------------------------------

function surface_png_bytes(surface::Ptr{Skia.sk_surface_t},
                           gpu_ctx::Ptr{Skia.gr_direct_context_t}=Ptr{Skia.gr_direct_context_t}(C_NULL))::Vector{UInt8}
  image = Skia.sk_surface_make_image_snapshot(surface)
  image == C_NULL && error("Skia couldn't snapshot the frame")
  encoded = Ptr{Skia.sk_data_t}(C_NULL)
  try
    encoded = Skia.sk_encode_png(gpu_ctx, image, Int32(6))
    encoded == C_NULL && error("Skia couldn't encode the frame as PNG")
    return copy(unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(encoded)), Skia.sk_data_get_size(encoded)))
  finally
    encoded != C_NULL && Skia.sk_data_unref(encoded)
    Skia.sk_image_unref(image)
  end
end

function encode_frame_png(f::Frame, w::Int, h::Int; backend::Symbol=:auto)::Vector{UInt8}
  backend in (:auto, :metal, :cpu) || throw(ArgumentError("Use backend=:auto, :metal or :cpu"))
  if backend != :cpu && MiniFBSkia.metal_available()
    ran = Ref(false)
    res = MiniFBSkia.with_metal_surface(w, h; srgb=false) do off
      ran[] = true
      ctx = MiniFBSkia.metal_offscreen_context()
      with_pool() do
        paint_frame(off.canvas, f, w, h)
        surface_png_bytes(off.surface, ctx)
      end
    end
    ran[] && return res
    backend == :metal && error("Skia couldn't make a Metal surface of $w by $h pixels")
  elseif backend == :metal
    error("Metal offscreen surface is unavailable")
  end
  with_surface(w, h) do surface
    paint_frame(Skia.sk_surface_get_canvas(surface), f, w, h)
    surface_png_bytes(surface)
  end
end

"Write the frame `f` to `path` as a PNG picture, with `scale` pixels to a px"
Base.write(path::AbstractString, f::Frame; scale::Real=2, backend::Symbol=:auto) = begin
  endswith(lowercase(path), ".png") || error("A frame is written as a PNG picture, so give the file a name that ends in .png")
  w, h = pixel_size(f, scale)
  write(path, encode_frame_png(f, w, h; backend))
  path
end

h264_output(path) = lowercase(splitext(path)[2]) in (".mp4", ".m4v", ".mov")

"What ffmpeg is told for a file with this ending, after it has the frames"
encoding(path; preserve_grain=false) = begin
  ext = lowercase(splitext(path)[2])
  if h264_output(path)
    quality = preserve_grain ? `-crf 11 -tune grain` : `-crf 18`
    return `-c:v libx264 -preset medium $quality -pix_fmt yuv420p -movflags +faststart`
  end
  ext == ".webm" ? `-c:v libvpx-vp9 -crf 30 -b:v 0 -pix_fmt yuv420p` :
  ext == ".gif" ? `-filter_complex "split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5"` :
  error("A video is written as an .mp4, .mov, .webm or .gif file. $(basename(path)) is none of those.")
end

"""
Write the video `v` to `path` as an .mp4, .m4v, .mov, .webm or .gif file.
Stepped videos keep their frame rate. Otherwise `fps` sets the frame rate.
The file has `scale` pixels to a px. The callback `told`
gets how far it is, from 0 to 1, after each frame. For H.264 output,
`preserve_grain=true` keeps fine dithering in smooth gradients at the cost of a larger file.
`backend=:auto` draws frames (both 2D and 3D `Scene`) with Metal when available,
otherwise on the CPU. Use `:metal` to require Metal or `:cpu` to select raster drawing.
For H.264 on Metal, `encoder=:auto` draws into AVFoundation buffers when
available. Use `:avfoundation` to require this path or `:ffmpeg` for raw frames.
"""
function Base.write(path::AbstractString, v::Video; fps::Real=30, scale::Real=2, told=nothing,
    preserve_grain=false, backend=:auto, encoder=:auto)
  backend in (:auto,:metal,:cpu) || throw(ArgumentError("Use backend=:auto, :metal or :cpu"))
  encoder in (:auto,:avfoundation,:ffmpeg) || throw(ArgumentError("Use encoder=:auto, :avfoundation or :ffmpeg"))
  h264 = h264_output(path)
  required = encoder == :avfoundation
  required && (!h264 || backend == :cpu) &&
    throw(ArgumentError("AVFoundation requires Metal and .mp4, .m4v or .mov output"))
  options = encoding(path; preserve_grain)
  fps = v.every > 0 ? 1 / v.every : Float64(fps)
  isfinite(fps) && fps > 0 || throw(ArgumentError("fps must be positive and finite"))
  count = v.every > 0 ? frame_count(v) : max(1, round(Int, v.long * fps))
  first = Frame(part(v, 0.0), v.wide, v.high)
  w, h = pixel_size(first, scale)
  mkpath(dirname(abspath(path)))
  target = backend
  frame(i) = i == 0 ? first : Frame(part(v, i / fps), v.wide, v.high)
  if h264 && target != :cpu && encoder != :ffmpeg
    written = MetalSurface.write_movie(path,w,h,fps,count,preserve_grain,told,required) do ctx,i
      paint_frame(ctx,frame(i),w,h)
    end
    written && return path
  end
  write_ffmpeg(path,frame,w,h,fps,count,options,target,told)
end

function write_ffmpeg(path,frame,w,h,fps,count,options,target,told)
  errors = IOBuffer()
  command = pipeline(`$(ffmpeg()) -loglevel error -y -f rawvideo -pix_fmt rgba -s $(w)x$(h) -r $fps -i - $options $(abspath(path))`, stderr=errors)
  MetalSurface.with_surface(with_surface, w, h, target) do surface
    feed = open(command, "w")
    try
      send_frames(feed,surface,frame,w,h,count,told)
    finally
      close(feed)
    end
    wait(feed)
    success(feed) || error("ffmpeg didn't write $(basename(path)): " * strip(String(take!(errors))))
  end
  path
end


function send_frames(feed,surface,frame,w,h,count,told)
  bytes = Vector{UInt8}(undef, 4w * h)
  for i in 0:count-1
    write(feed, bytes!(bytes, surface, frame(i), w, h))
    told === nothing || told((i + 1) / count)
  end
end
