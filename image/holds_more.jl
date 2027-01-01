# What a picture file holds besides the one picture that the editor shows. To
# save over such a file would take the rest away, so the editor asks for
# another file first.
#
#     holds_more(path)   # "5 pages", "24 frames" or "layers", or "" when there's only the picture

@use "./tiff" istiff tiff_pages

export holds_more

holds_more(path::AbstractString) = begin
  lowercase(splitext(path)[2]) == ".psd" && return "layers"
  b = try read(path) catch; return "" end
  n = istiff(b) ? tiff_pages(b) : gif_frames(b)
  n > 1 && return "$n $(istiff(b) ? "pages" : "frames")"
  moves(b) ? "frames" : ""
end

"Does a WebP or a PNG file move?"
moves(b) = begin
  starts(words, at=1) = length(b) >= at + length(words) - 1 && view(b, at:at+length(words)-1) == words
  # The head of a WebP file of the longer kind has a bit for it. A PNG that moves has a part that says so before its first pixels.
  starts(b"RIFF") && starts(b"WEBPVP8X", 9) && length(b) > 20 && return b[21] & 0x02 != 0
  starts(b"\x89PNG") || return false
  head = b[1:min(end, 100_000)]
  pixels = findfirst(codeunits("IDAT"), head)
  found = findfirst(codeunits("acTL"), head)
  found !== nothing && (pixels === nothing || first(found) < first(pixels))
end

"How many pictures a GIF file has, one after another. It's 0 for another kind of file."
gif_frames(b) = begin
  length(b) > 13 && view(b, 1:3) == b"GIF" || return 0
  table(flags) = flags & 0x80 == 0 ? 0 : 3 << (flags & 7 + 1)
  at, n = 14 + table(b[11]), 0
  # A part comes in pieces. Each says how long it is, and the last is empty.
  past(i) = (while i <= length(b) && b[i] != 0; i += b[i] + 1 end; i + 1)
  while at <= length(b)
    if b[at] == 0x21
      at = past(at + 2)
    elseif b[at] == 0x2c && at + 9 <= length(b)
      n += 1
      at = past(at + 11 + table(b[at+9]))
    else
      break
    end
  end
  n
end
