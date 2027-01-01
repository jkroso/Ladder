# Writes a TIFF or a BMP picture, for Windows and Linux: Skia writes neither.
# macOS writes them itself.
#
#     tiff_file(pixels, wide, tall)   # the bytes of the file. `pixels` are RGBA bytes, row by row
#     bmp_file(pixels, wide, tall)
#
# A picture with no clear pixel is written with no fourth number for each one,
# which every program reads.

@use Zlib_jll

export tiff_file, bmp_file

solid(pixels) = all(i -> pixels[i] == 0xff, 4:4:length(pixels))
"`n` as `T`, with the smallest byte first"
small(T, n) = collect(reinterpret(UInt8, [htol(T(n))]))

const STRIP = 64   # rows that are packed together

tiff_file(pixels::Vector{UInt8}, w::Int, h::Int) = begin
  parts = solid(pixels) ? 3 : 4
  strips = map(0:STRIP:h-1) do top
    rows = min(STRIP, h - top)
    data = Vector{UInt8}(undef, parts * w * rows)
    # Each colour is written as how far it is from the one to its left, which packs smaller
    @inbounds for y in 0:rows-1, x in 0:w-1, p in 1:parts
      from = 4 * ((top + y) * w + x) + p
      data[parts*(y*w+x)+p] = x == 0 ? pixels[from] : pixels[from] - pixels[from-4]
    end
    packed(data)
  end
  n = length(strips)
  entries = [256 => (UInt32, [w]), 257 => (UInt32, [h]), 258 => (UInt16, fill(8, parts)), 259 => (UInt16, [8]), 262 => (UInt16, [2]),
             273 => (UInt32, zeros(Int, n)), 274 => (UInt16, [1]), 277 => (UInt16, [parts]), 278 => (UInt32, [STRIP]), 279 => (UInt32, length.(strips)),
             284 => (UInt16, [1]), 317 => (UInt16, [2])]
  parts == 4 && push!(entries, 338 => (UInt16, [2]))   # the fourth number says how clear a pixel is, and its colours are whole
  # The head, the list of entries, the numbers that don't fit in an entry, and then the strips
  after = 8 + 2 + 12 * length(entries) + 4
  long((_, (T, v))) = sizeof(T) * length(v) > 4 ? sizeof(T) * length(v) : 0
  first_strip = after + sum(long, entries)
  entries[6] = 273 => (UInt32, [first_strip + sum(length, strips[1:i-1], init=0) for i in 1:n])
  out = vcat(b"II*\0", small(UInt32, 8), small(UInt16, length(entries)))
  rest = UInt8[]
  for (tag, (T, v)) in entries
    data = reduce(vcat, small.(T, v))
    append!(out, small(UInt16, tag), small(UInt16, T == UInt16 ? 3 : 4), small(UInt32, length(v)))
    append!(out, length(data) > 4 ? small(UInt32, after + length(rest)) : vcat(data, zeros(UInt8, 4 - length(data))))
    length(data) > 4 && append!(rest, data)
  end
  append!(out, zeros(UInt8, 4), rest)
  foreach(s -> append!(out, s), strips)
  out
end

packed(data) = begin
  room = ccall((:compressBound, Zlib_jll.libz), Culong, (Culong,), length(data))
  out, n = Vector{UInt8}(undef, room), Ref{Culong}(room)
  ccall((:compress2, Zlib_jll.libz), Cint, (Ptr{UInt8}, Ref{Culong}, Ptr{UInt8}, Culong, Cint), out, n, data, length(data), 6) == 0 ||
    error("The picture couldn't be packed")
  resize!(out, n[])
end

bmp_file(pixels::Vector{UInt8}, w::Int, h::Int) = begin
  parts = solid(pixels) ? 3 : 4
  row = 4 * cld(parts * w, 4)   # each row is a whole number of fours
  size = row * h
  head = parts == 3 ? 40 : 124   # the newest kind of head, which is the one that macOS reads of a picture with clear pixels
  out = vcat(b"BM", small(UInt32, 14 + head + size), zeros(UInt8, 4), small(UInt32, 14 + head),
             small(UInt32, head), small(Int32, w), small(Int32, h), small(UInt16, 1), small(UInt16, 8parts), small(UInt32, parts == 3 ? 0 : 3), small(UInt32, size),
             small(Int32, 2835), small(Int32, 2835), zeros(UInt8, 8))   # 72 pixels to the inch
  # Which bits are red, green, blue and how clear a pixel is, and that the colours are sRGB
  parts == 4 && append!(out, small(UInt32, 0x00ff0000), small(UInt32, 0x0000ff00), small(UInt32, 0x000000ff), small(UInt32, 0xff000000), b"BGRs", zeros(UInt8, 64))
  at = length(out)
  append!(out, zeros(UInt8, size))
  @inbounds for y in 0:h-1, x in 0:w-1   # the lowest row comes first
    from, to = 4 * ((h - 1 - y) * w + x), at + y * row + parts * x
    out[to+1], out[to+2], out[to+3] = pixels[from+3], pixels[from+2], pixels[from+1]
    parts == 4 && (out[to+4] = pixels[from+4])
  end
  out
end
