# The words in a picture, which the system finds. Windows has this itself, and
# on Linux the program tesseract does it, when it's installed.
#
#     words_in(pixels, wide, tall)   # each line of words in the picture, and where it is
#     can_read()                     # true when this computer can find words in a picture
#     finder()                       # `words_in`, or nothing when it can't
#
# It takes from a tenth of a second to some seconds, so call it from a thread
# of its own. On a Mac this finds nothing: Ladder asks the Mac with the file of
# the picture, in `image/vision.jl` and `files/picture_words.jl`.

@use "./windows_words" => Windows
@use "./linux_words" => Linux

export words_in, can_read, finder

"""
Each line of words in a picture that's `wide` and `tall` in pixels, from the
top: `(text, x, y, w, h, words)`. `x` and `y` are its left and top, and all of
them are in pixels. `words` has the same of each word. `pixels` go from left to
right and from the top down. Each is a `UInt32`, or 4 bytes, with its alpha
last, so it doesn't matter if red or blue comes first.
"""
words_in(pixels::AbstractVector{UInt32}, wide::Integer, tall::Integer) = words_in(reinterpret(UInt8, pixels), wide, tall)
words_in(pixels::AbstractVector{UInt8}, wide::Integer, tall::Integer) = begin
  (Sys.isapple() || wide < 8 || tall < 8) && return []
  length(pixels) >= 4 * wide * tall || error("A picture of $wide by $tall has $(4 * wide * tall) bytes, and there are $(length(pixels))")
  find, most = Sys.iswindows() ? (Windows.lines, Windows.most()) : (Linux.lines, 8000)
  grey, w, h = fitted(shades(pixels, wide, tall), wide, tall, most)
  across, down = wide / w, tall / h
  place(t, x, y, w, h) = (text=t, x=x * across, y=y * down, w=w * across, h=h * down)
  map(find(grey, w, h)) do words
    left, top = minimum(w -> w[2], words), minimum(w -> w[3], words)
    right, bottom = maximum(w -> w[2] + w[4], words), maximum(w -> w[3] + w[5], words)
    (; place(join((w[1] for w in words), ' '), left, top, right - left, bottom - top)..., words=[place(w...) for w in words])
  end
end

"True when this computer can find words in a picture. The first time isn't for the window's thread: Windows takes a moment."
can_read() = Sys.iswindows() ? Windows.able() : Sys.islinux() && !isempty(Linux.program())

"`words_in`, or nothing when this computer can't find words in a picture"
finder() = can_read() ? words_in : nothing

"How light each pixel is, from 0 to 255, on white paper"
shades(pixels, wide, tall) = begin
  out = Vector{UInt8}(undef, wide * tall)
  @inbounds for i in eachindex(out)
    a, b, c, alpha = (Int(pixels[4i - 3 + k]) for k in 0:3)
    out[i] = (((a + 2b + c) >> 2) * alpha + 255 * (255 - alpha)) ÷ 255
  end
  out
end

# Letters as small as a screen's are hard to find words in, so a small picture is made twice as big first
const SMALL = 2000

"The picture as big as it's best to look in: a small one is twice as big, and no side is over `most`"
fitted(grey, wide, tall, most) = begin
  side = max(wide, tall)
  side > most && return shrunk(grey, wide, tall, cld(side, most))
  side <= SMALL && 2side <= most ? doubled(grey, wide, tall) : (grey, wide, tall)
end

"The picture with each square of `n` by `n` pixels as one"
shrunk(grey, wide, tall, n) = begin
  w, h = wide ÷ n, tall ÷ n
  out = Vector{UInt8}(undef, w * h)
  @inbounds for y in 0:h-1, x in 0:w-1
    sum = 0
    for j in 0:n-1, i in 0:n-1
      sum += grey[(y * n + j) * wide + x * n + i + 1]
    end
    out[y * w + x + 1] = sum ÷ n^2
  end
  out, w, h
end

"The picture twice as wide and tall, with each new pixel between the ones beside it"
doubled(grey, wide, tall) = begin
  w, h = 2wide, 2tall
  out = Vector{UInt8}(undef, w * h)
  @inbounds for y in 0:h-1
    row = y >> 1
    other = clamp(isodd(y) ? row + 1 : row - 1, 0, tall - 1)
    for x in 0:w-1
      col = x >> 1
      beside = clamp(isodd(x) ? col + 1 : col - 1, 0, wide - 1)
      at(c, r) = Int(grey[r * wide + c + 1])
      out[y * w + x + 1] = (9at(col, row) + 3at(beside, row) + 3at(col, other) + at(beside, other) + 8) >> 4
    end
  end
  out, w, h
end
