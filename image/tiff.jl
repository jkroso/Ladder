# The pixels of a TIFF picture, for Windows and Linux: Skia reads no TIFF file.
# macOS reads them itself.
#
#     istiff(bytes)        # true when the bytes are those of a TIFF file
#     tiff_pixels(bytes)   # (RGBA bytes, wide, tall) of its first picture, or nothing when it's of a kind that this can't read
#     tiff_pages(bytes)    # how many pictures the file has, one after another
#     held(facts)          # how a camera was held, from the facts that a photo keeps, from 1 to 8
#     turned(pixels, wide, tall, way)   # the picture the right way up
#
# It reads what scanners, cameras and picture editors write: black and white,
# grey, a palette, RGB and CMYK, with 1 to 16 bits for each colour, in strips or
# tiles, packed with LZW, Deflate or PackBits or not at all. It doesn't read the
# fax and JPEG kinds of packing.

@use Zlib_jll

export istiff, tiff_pixels, tiff_pages, held, turned

const MOST = 400_000_000   # pixels. A file that says more is broken.

istiff(b::AbstractVector{UInt8}) = length(b) > 8 && (b[1:4] == b"II*\0" || b[1:4] == b"MM\0*")

"The number of `n` bytes at `at`, which counts from 0"
number(b, at, n, little) = begin
  out = UInt32(0)
  for k in 1:n
    out = out << 8 | b[at + (little ? n + 1 - k : k)]
  end
  out
end

"What a picture of the file says of itself: a list of numbers for each tag. The first picture is the one that the file's head leads to."
tags(b, little, at=Int(number(b, 4, 4, little))) = begin
  out = Dict{Int,Vector{Int}}()
  for k in 0:Int(number(b, at, 2, little))-1
    e = at + 2 + 12k
    kind, count = Int(number(b, e + 2, 2, little)), Int(number(b, e + 4, 4, little))
    size = kind in (1, 7) ? 1 : kind == 3 ? 2 : kind == 4 ? 4 : continue
    from = count * size <= 4 ? e + 8 : Int(number(b, e + 8, 4, little))
    from + count * size <= length(b) || continue
    out[Int(number(b, e, 2, little))] = [Int(number(b, from + size * (i - 1), size, little)) for i in 1:count]
  end
  out
end

"How many pages the file has, as a scanner makes one of each sheet of paper. The small pictures that a camera adds aren't pages."
tiff_pages(b::AbstractVector{UInt8}) = begin
  little, seen, n = b[1] == UInt8('I'), Set{Int}(), 0
  try
    at = Int(number(b, 4, 4, little))
    while at != 0 && !(at in seen)
      push!(seen, at)
      n += first(get(tags(b, little, at), 254, 0)) & 1 == 0
      at = Int(number(b, at + 2 + 12 * Int(number(b, at, 2, little)), 4, little))
    end
  catch err
    err isa BoundsError || rethrow()   # the file is cut short
  end
  n
end

tiff_pixels(b::AbstractVector{UInt8}) = try
  istiff(b) ? read_tiff(b, b[1] == UInt8('I')) : nothing
catch err
  err isa InterruptException && rethrow()
  nothing   # the file is cut short or broken
end

read_tiff(b, little) = begin
  t = tags(b, little)
  one(tag, usual) = haskey(t, tag) && !isempty(t[tag]) ? t[tag][1] : usual
  wide, tall = one(256, 0), one(257, 0)
  (wide > 0 && tall > 0 && wide * tall <= MOST) || return nothing
  bits, parts, packing, inks = one(258, 1), one(277, 1), one(259, 1), one(262, 1)
  (bits in (1, 2, 4, 8, 16) && packing in (1, 5, 8, 32946, 32773) && inks in (0, 1, 2, 3, 5) && one(339, 1) == 1) || return nothing
  apart = one(284, 1) == 2           # each colour has strips of its own
  tiled = haskey(t, 322)
  w, h = tiled ? (one(322, 0), one(323, 0)) : (wide, min(one(278, tall), tall))
  starts, sizes = tiled ? (t[324], t[325]) : (t[273], get(t, 279, [length(b) - t[273][1]]))
  together = apart ? 1 : parts       # colours side by side in a strip
  row = cld(w * bits * together, 8)
  across, down = cld(wide, w), cld(tall, h)
  # No kind of packing makes a byte into this many. A file that says it holds more is broken, and could take all the memory.
  (w > 0 && h > 0 && max(row * h * across * down, cld(wide * bits, 8) * tall) <= 4000 * length(b)) || return nothing
  # Every colour of every pixel, as a byte
  all = zeros(UInt8, parts, wide, tall)
  for k in 1:min(length(starts), across * down * (apart ? parts : 1))
    plane, i = apart ? divrem(k - 1, across * down) : (0, k - 1)
    y0, x0 = divrem(i, across) .* (h, w)
    rows = tiled ? h : min(h, tall - y0)
    data = unpack(b[starts[k]+1:min(end, starts[k] + sizes[k])], packing, row * rows)
    one(317, 1) == 2 && undo_steps!(data, row, rows, w, together, bits, little)
    fill_in!(all, data, row, x0, y0, min(w, wide - x0), min(rows, tall - y0), together, plane, bits, little, inks == 3)
  end
  turned(colours(all, inks, bits, get(t, 320, Int[]), one(338, 0)), wide, tall, one(274, 1))
end

"""
How the camera was held for a photo, from 1, which is the right way up, to 8.
`facts` is what a JPEG or a HEIC file keeps of it (its EXIF data), which are
written as the head of a TIFF file is.
"""
held(facts::AbstractVector{UInt8}) = begin
  way = istiff(facts) ? (try get(tags(facts, facts[1] == UInt8('I')), 274, [1]) catch; [1] end) : [1]
  length(way) == 1 && way[1] in 1:8 ? way[1] : 1
end

"The bytes of a strip, `size` of them"
unpack(data, packing, size) = packing == 1 ? resized(data, size) : packing == 5 ? lzw(data, size) : packing == 32773 ? packbits(data, size) : deflated(data, size)
resized(data, size) = length(data) < size ? append!(data, zeros(UInt8, size - length(data))) : data

deflated(data, size) = begin
  out, n = zeros(UInt8, size), Ref{Culong}(size)
  ccall((:uncompress, Zlib_jll.libz), Cint, (Ptr{UInt8}, Ref{Culong}, Ptr{UInt8}, Culong), out, n, data, length(data))
  out   # what's there of a strip that's cut short still shows
end

packbits(data, size) = begin
  out = sizehint!(UInt8[], size)
  i = 1
  while i < length(data) && length(out) < size
    n = reinterpret(Int8, data[i])
    if n >= 0
      append!(out, view(data, i+1:min(i + 1 + n, length(data))))
      i += 2 + n
    else
      n == -128 ? (i += 1; continue) : append!(out, fill(data[i+1], 1 - Int(n)))
      i += 2
    end
  end
  resized(out, size)
end

# LZW, with the longest code first in each byte. Each code names bytes that came before: where they start in what's
# unpacked, and how many they are.
lzw(data, size) = begin
  out = sizehint!(UInt8[], size + 4096)
  from, long = zeros(Int, 4097), zeros(Int, 4097)
  next, width, last, held, have = 258, 9, -1, UInt32(0), 0
  for byte in data
    held = held << 8 | byte
    have += 8
    have < width && continue
    have -= width
    code = Int(held >> have & (UInt32(1) << width - 1))
    held &= UInt32(1) << have - 1
    code == 257 && break
    if code == 256
      next, width, last = 258, 9, -1
      continue
    end
    at = length(out) + 1
    if code < 256
      push!(out, code)
    elseif code < next
      for k in 0:long[code+1]-1 push!(out, out[from[code+1]+k]) end
    elseif last >= 0
      n = length(out) - last + 1          # the bytes of the code before, and the first of them again
      for k in 0:n-1 push!(out, out[last+k]) end
      push!(out, out[last])
    else
      break
    end
    if last >= 0 && next < 4096
      from[next+1], long[next+1] = last, at - last + 1
      next += 1
    end
    last = at
    width = next >= 2047 ? 12 : next >= 1023 ? 11 : next >= 511 ? 10 : 9
    length(out) >= size && break
  end
  resized(out, size)
end

"Each colour was written as how far it is from the one to its left: make them whole again"
undo_steps!(data, row, rows, w, parts, bits, little) = begin
  bits in (8, 16) || return data
  for y in 0:rows-1
    base = y * row
    if bits == 8
      for i in parts+1:w*parts data[base+i] += data[base+i-parts] end
    else
      for i in parts:w*parts-1
        sum = (number(data, base + 2i, 2, little) + number(data, base + 2 * (i - parts), 2, little)) % UInt16
        hi, lo = (sum >> 8) % UInt8, sum % UInt8
        data[base+2i+1], data[base+2i+2] = little ? (lo, hi) : (hi, lo)
      end
    end
  end
  data
end

"Put the colours of a strip or a tile where they go in the picture"
fill_in!(all, data, row, x0, y0, w, h, parts, plane, bits, little, palette) = begin
  top = (1 << bits) - 1
  for y in 0:h-1, x in 0:w-1, p in 0:parts-1
    i = x * parts + p
    v = if bits == 8
      data[y*row+i+1]
    elseif bits == 16
      data[y*row+2i+(little ? 2 : 1)]     # the half that counts for more
    else
      place = i * bits
      small = Int(data[y*row+place÷8+1]) >> (8 - bits - place % 8) & top
      (palette ? small : small * 255 ÷ top) % UInt8
    end
    all[plane+p+1, x0+x+1, y0+y+1] = v
  end
  all
end

"The colours as RGBA bytes. `inks` says what they are: 0 and 1 are grey, 2 is RGB, 3 is a palette and 5 is CMYK."
colours(all, inks, bits, palette, extra) = begin
  parts, wide, tall = size(all)
  own = inks == 2 ? 3 : inks == 5 ? 4 : 1
  parts >= own || error("A picture with $parts colours")
  clear = parts > own && extra in (1, 2)
  n = length(palette) ÷ 3
  inks == 3 && n == 0 && error("A picture with no palette")
  out = Vector{UInt8}(undef, 4 * wide * tall)
  @inbounds for (k, j) in enumerate(CartesianIndices((wide, tall)))
    c(p) = all[p, j]
    a = clear ? Int(c(own + 1)) : 255
    r, g, b = if inks == 2
      c(1), c(2), c(3)
    elseif inks == 3
      i = min(Int(c(1)) + 1, n)
      (palette[i] >> 8) % UInt8, (palette[n+i] >> 8) % UInt8, (palette[2n+i] >> 8) % UInt8
    elseif inks == 5
      ink(p) = ((255 - Int(c(p))) * (255 - Int(c(4))) ÷ 255) % UInt8
      ink(1), ink(2), ink(3)
    else
      v = inks == 0 ? ~c(1) : c(1)
      v, v, v
    end
    # With an extra colour of kind 1, each colour was made weaker by how clear it is
    whole(v) = extra == 1 && clear && 0 < a < 255 ? min(255, Int(v) * 255 ÷ a) % UInt8 : v
    out[4k-3], out[4k-2], out[4k-1], out[4k] = whole(r), whole(g), whole(b), a % UInt8
  end
  out
end

"The picture the right way up. `way` is how the file says that it was held, from 1 to 8."
turned(pixels, wide, tall, way) = begin
  way in 2:8 || return pixels, wide, tall
  w, h = way >= 5 ? (tall, wide) : (wide, tall)
  from, to = reinterpret(UInt32, pixels), Vector{UInt32}(undef, wide * tall)
  for y in 0:h-1, x in 0:w-1
    a, b = way == 2 ? (wide - 1 - x, y) : way == 3 ? (wide - 1 - x, tall - 1 - y) : way == 4 ? (x, tall - 1 - y) : way == 5 ? (y, x) :
           way == 6 ? (y, tall - 1 - x) : way == 7 ? (wide - 1 - y, tall - 1 - x) : (wide - 1 - y, x)
    to[y*w+x+1] = from[b*wide+a+1]
  end
  Vector{UInt8}(reinterpret(UInt8, to)), w, h
end
