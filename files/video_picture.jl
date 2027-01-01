# The small picture of a video file, for a gallery, a folder and the preview of a
# file on Windows and Linux. On a Mac, macOS makes it. See files/pictures.jl.
@use "github.com/jkroso/UI.jl/Interface/media_stills" stills still
@use Skia

# The kinds of file that FFmpeg's libraries show a picture of here
const VIDEO_EXTS = (".mp4", ".mov", ".m4v", ".webm", ".mkv", ".avi")

"Does this make the small picture of the file at `path`? It makes a video's, except on a Mac. It goes by the file's name, so it's quick."
pictures_video(path::AbstractString) = !Sys.isapple() && lowercase(splitext(path)[2]) in VIDEO_EXTS

"""
A picture from the video at `path`, no more than `side` pixels wide or tall, as
its pixels, how wide and tall it is, and nothing. Each pixel is its blue,
green, red and how solid it is, a byte each. It's nothing when the video can't
be read. It takes about 50 ms, so call it on a thread that isn't the window's.

The picture is from a little after the start, since many videos start black.
When that one is nearly one colour too, it's from further on.
"""
video_picture(path::AbstractString, side::Integer) = begin
  s = stills(path; most=max(side, 16))
  s === nothing && return nothing
  found = nothing
  try
    for t in (min(1.0, s.duration / 4), s.duration / 3, 2s.duration / 3)
      got = still(s, t)
      got === nothing && continue
      image, w, h = got
      pixels = Vector{UInt8}(undef, 4w * h)
      info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, w, h))
      read = GC.@preserve info pixels Skia.sk_image_read_pixels(image, pointer_from_objref(info), pointer(pixels), Csize_t(4w), Cint(0), Cint(0), Skia.sk_image_caching_hint_t(0))
      Skia.sk_image_unref(image)
      read || continue
      found === nothing && (found = (pixels, w, h, nothing))
      plain(pixels) || return (pixels, w, h, nothing)
    end
  finally
    close(s)
  end
  found
end

"Is the picture nearly one colour, as a black one is? It looks at a few hundred of its pixels."
plain(pixels) = begin
  step = 4max(1, length(pixels) ÷ 4 ÷ 400)
  greens = view(pixels, 2:step:length(pixels))
  low, high = extrema(greens)
  high - low < 24
end

export video_picture, pictures_video
