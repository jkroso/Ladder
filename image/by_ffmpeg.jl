# The pictures that Skia doesn't read and FFmpeg does, for Windows and Linux: a
# phone's HEIC photo, an AVIF picture and a Photoshop file. macOS reads them itself.
#
#     needs_ffmpeg(bytes)   # true when the bytes are those of such a file
#     as_png(path)          # the picture in the file, as the bytes of a PNG file
#
# The PNG file has the picture the right way up and keeps its colour profile, as
# a phone's photos have one.

@use "../video/programs" tool

export needs_ffmpeg, as_png

const BRANDS = (b"heic", b"heix", b"heim", b"heis", b"hevc", b"hevx", b"mif1", b"msf1", b"avif", b"avis")
isphotoshop(b) = length(b) > 26 && b[1:4] == b"8BPS"
needs_ffmpeg(b::AbstractVector{UInt8}) = isphotoshop(b) || length(b) > 12 && b[5:8] == b"ftyp" && b[9:12] in BRANDS

as_png(path::AbstractString)::Vector{UInt8} = begin
  file = abspath(path)
  # The name of a file can look like the pattern of many, and a Photoshop file's ending has FFmpeg look for those
  kind = isphotoshop(open(io -> read(io, 32), file)) ? `-f psd_pipe` : ``
  out = IOBuffer()
  # Ladder's own FFmpeg, since the one of many Linux systems is too old for a phone's photos: Debian 12 has 5.1
  done = run(pipeline(ignorestatus(`$(tool("ffmpeg", ours=true)) -nostdin -v error $kind -i file:$file -frames:v 1 -c:v png -compression_level 1 -f image2pipe pipe:1`),
                      stdout=out, stderr=devnull))
  success(done) ? take!(out) : UInt8[]
end
