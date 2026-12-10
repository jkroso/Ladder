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
# at its own rate. A file of any other kind than PNG is made by ffmpeg, from
# the frames that Ladder draws.

@use Skia
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/Units.jl" Time s
@use "github.com/jkroso/UI.jl" Box width height Alignment describe draw GeometricUI
@use Colors: RGBA
@use "./video" Video Frame part seconds frame_count looked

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

"""
Draw the frame `f` into `bytes`: four for each pixel, red, green, blue and how
solid it is, a row at a time from the top. `surface` is a Skia surface `w` by
`h` pixels that's used again for each frame.
"""
bytes!(bytes::Vector{UInt8}, surface, f::Frame, w::Int, h::Int) = begin
  ctx = Skia.sk_surface_get_canvas(surface)
  Skia.sk_canvas_clear(ctx, 0xff000000)
  paint(ctx, f, 0, 0, w, h)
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
pixels(f::Frame; scale::Real=1) = begin
  w, h = pixel_size(f, scale)
  raw = with_surface(surface -> bytes!(Vector{UInt8}(undef, 4w * h), surface, f, w, h), w, h)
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
Base.getindex(v::Video, x::px, y::px, t::Time) = colour_at(v[t], x, y)

# --- files -------------------------------------------------------------------------------

"Write the frame `f` to `path` as a PNG picture, with `scale` pixels to a px"
Base.write(path::AbstractString, f::Frame; scale::Real=2) = begin
  endswith(lowercase(path), ".png") || error("A frame is written as a PNG picture, so give the file a name that ends in .png")
  w, h = pixel_size(f, scale)
  with_surface(w, h) do surface
    ctx = Skia.sk_surface_get_canvas(surface)
    Skia.sk_canvas_clear(ctx, 0xff000000)
    paint(ctx, f, 0, 0, w, h)
    image = Skia.sk_surface_make_image_snapshot(surface)
    encoded = Skia.sk_encode_png(C_NULL, image, Int32(6))
    write(path, unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(encoded)), Skia.sk_data_get_size(encoded)))
    Skia.sk_data_unref(encoded)
    Skia.sk_image_unref(image)
  end
  path
end

"What ffmpeg is told for a file with this ending, after it has the frames"
encoding(path) = begin
  ext = lowercase(splitext(path)[2])
  ext in (".mp4", ".m4v", ".mov") ? `-c:v libx264 -preset medium -crf 18 -pix_fmt yuv420p -movflags +faststart` :
  ext == ".webm" ? `-c:v libvpx-vp9 -crf 30 -b:v 0 -pix_fmt yuv420p` :
  ext == ".gif" ? `-filter_complex "split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5"` :
  error("A video is written as an .mp4, .mov, .webm or .gif file. $(basename(path)) is none of those.")
end

"""
Write the video `v` to `path`: an .mp4, .mov, .webm or .gif file, which ffmpeg
makes from the frames that Ladder draws. It has `fps` frames a second, or the
video's own when its frames are at steps, and `scale` pixels to a px. `told`
gets how far it is, from 0 to 1, after each frame.
"""
Base.write(path::AbstractString, v::Video; fps::Real=30, scale::Real=2, told=nothing) = begin
  options = encoding(path)
  fps = v.every > 0 ? 1 / v.every : Float64(fps)
  count = v.every > 0 ? frame_count(v) : max(1, round(Int, v.long * fps))
  first = Frame(part(v, 0.0), v.wide, v.high)
  w, h = pixel_size(first, scale)
  mkpath(dirname(abspath(path)))
  errors = IOBuffer()
  command = pipeline(`$(ffmpeg()) -loglevel error -y -f rawvideo -pix_fmt rgba -s $(w)x$(h) -r $fps -i - $options $(abspath(path))`, stderr=errors)
  with_surface(w, h) do surface
    bytes = Vector{UInt8}(undef, 4w * h)
    feed = open(command, "w")
    try
      for i in 0:count-1
        write(feed, bytes!(bytes, surface, Frame(part(v, i / fps), v.wide, v.high), w, h))
        told === nothing || told((i + 1) / count)
      end
    finally
      close(feed)
    end
    wait(feed)
    success(feed) || error("ffmpeg didn't write $(basename(path)): " * strip(String(take!(errors))))
  end
  path
end
