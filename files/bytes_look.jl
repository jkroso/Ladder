# The look of a file's bytes
#
# A file's bytes show as lines of text: a line's bytes as digits, then the
# same bytes as characters. The lines are plain text, with a dot for each byte
# that isn't a character of plain text, so every byte keeps its columns. This file gives those lines their look, which
# says what each byte is:
#
#   - The digits of a byte have the colour of its kind: a letter, a digit, a
#     mark, a space, the end of a line, a byte of a character that takes more
#     than one, and so on. So the ends of the lines stand out, and a run of
#     spaces is faint.
#   - At the right, a character that takes more than one byte shows as itself,
#     once, where its first byte is. The cells of its other bytes are empty.
#   - In a file of text, each character at the right has the colour that it has
#     one level up, where the file shows as its text. So a heading, a string or
#     a comment shows as a block of colour.
#
#     facts = byte_facts(e)        # what the page knows of the bytes that it shows
#     facts.kinds[12]              # the kind of byte 12, counted from 1
#     byte_flow(e, it, f)          # the line of the item `it`, in its colours, to draw
#
# What the mouse and the keys do there is in bytes_view.jl.

@use "github.com/jkroso/Prospects.jl" ["Enum" @Enum]
@use "github.com/jkroso/UI.jl" px
@use "../code/highlight" tokens left_open bytree line_opens
@use "../base" exports...

export ByteKind, ByteFacts, byte_facts, byte_kind, kind_colour, byte_flow, byte_pitch, char_bytes, lines_from, tone_more!, all_toned

"""
What a byte is. `wide` is a byte of a character that takes more than one byte,
like é or −. `high` is a byte over 127 that's part of no character.
"""
@Enum ByteKind null space ending control digit letter mark wide high

"The kind of the byte `x`, when it's a character by itself or part of none"
byte_kind(x::UInt8) =
  x == 0x00 ? ByteKind.null :
  x in (0x20, 0x09) ? ByteKind.space :
  x in (0x0a, 0x0d) ? ByteKind.ending :
  x < 0x20 || x == 0x7f ? ByteKind.control :
  x >= 0x80 ? ByteKind.high :
  UInt8('0') <= x <= UInt8('9') ? ByteKind.digit :
  UInt8('a') <= (x | 0x20) <= UInt8('z') ? ByteKind.letter : ByteKind.mark

"The kind of each of the 256 bytes, by the byte + 1"
const KIND_OF = ByteKind[byte_kind(UInt8(x)) for x in 0:255]

"The colour of the digits of a byte of the kind `k`"
kind_colour(k::ByteKind) =
  k == ByteKind.letter ? colours.ink :
  k == ByteKind.digit ? colours.number :
  k == ByteKind.mark ? colours.call :
  k == ByteKind.ending ? colours.keyword :
  k == ByteKind.wide ? colours.string :
  k == ByteKind.control ? colours.type :
  k == ByteKind.high ? colours.dim : colours.faint

"""
What the page knows of the bytes that it shows, worked out once for each
version of its lines. Bytes are counted from 1 here.
"""
mutable struct ByteFacts
  version::Int
  view::Symbol
  data::Vector{UInt8}
  kinds::Vector{ByteKind}
  starts::Vector{Int}     # the first byte of the character that each byte is part of: itself, for a byte that's alone
  spans::Vector{UInt8}    # how many bytes that character takes
  # The kind of code that each byte is part of where the file shows as its text, like :string, or empty for a file that isn't text
  tones::Vector{Symbol}
  lines::Vector{Int}      # where each line of the file's text starts, for a file of text
  # The runs of bytes that changed since the last commit, and what they were worked out for: see bytes_view.jl
  changed::Vector{UnitRange{Int}}
  changed_for::Any
  flows::Dict{Int,Flow}   # the lines in their colours, by their number
  look::Any               # the face and the colours that `flows` were made in
  toned::Dict{Tuple{String,Char},Tuple{Vector{Symbol},Char}}   # the tones of each line of text, and what it leaves open, by the line and what was open
  # The lines of the file's text, the language that they're written in, how many of them have their tones so far, and
  # what the last of those leaves open: see `tone_more!`
  text::Vector{SubString{String}}
  lang::String
  done::Int
  open::Char
  opens::Vector{Char}     # how each line reads among the others, for a language that tree.jl reads: see `line_opens`
end

"""
What the page of `e` knows of the bytes that it shows. It reads them from the
page's lines, so a byte that you changed is as you changed it.
"""
byte_facts(e) = begin
  b = e.buf
  key = (:bytes, b.path, b.view)
  kept = get(e.flows, key, nothing)
  kept isa ByteFacts && kept.version == b.version && return kept
  e.flows[key] = read_facts(b, kept isa ByteFacts ? kept : nothing)
end

read_facts(b::Buffer, kept::Union{ByteFacts,Nothing}) = begin
  data = UInt8[]
  sizehint!(data, byte_grid(b.view).row * length(b.lines))
  foreach(l -> append!(data, row_bytes(l, b.view)), b.lines)
  n = length(data)
  kinds, starts, spans = ByteKind[KIND_OF[x+1] for x in data], collect(1:n), ones(UInt8, n)
  # A character of more than one byte is read as Julia reads it. Bytes that make no character are each alone.
  s = String(copy(data))
  i = 1
  while i <= n
    c = s[i]
    len = ncodeunits(c)
    if len > 1 && isvalid(c)
      for j in i:i+len-1
        kinds[j], starts[j], spans[j] = ByteKind.wide, i, len
      end
    end
    i += max(len, 1)
  end
  toned = kept === nothing ? Dict{Tuple{String,Char},Tuple{Vector{Symbol},Char}}() : kept.toned
  facts = ByteFacts(b.version, b.view, data, kinds, starts, spans, Symbol[], Int[], UnitRange{Int}[], nothing, Dict{Int,Flow}(), nothing, toned,
                    SubString{String}[], "", 0, '\0', Char[])
  # After a byte changes, each character keeps its colour until its line is read again, so nothing flashes
  tone!(facts, b.path, s, kept !== nothing && length(kept.tones) == n ? kept.tones : nothing)
end

"""
The lines of the text `s`, as the page shows them where the file shows as its
text, and where each starts in `s`, counted from 1. A line that ends as
Windows ends them has no carriage return.
"""
lines_from(s::String) = begin
  lines, from = SubString{String}[], Int[]
  at = 1
  while true
    stop = something(findnext('\n', s, at), ncodeunits(s) + 1)
    last = prevind(s, stop)
    last >= at && s[last] == '\r' && (last = prevind(s, last))
    push!(lines, SubString(s, at, last))
    push!(from, at)
    stop > ncodeunits(s) && break
    at = stop + 1
  end
  lines, from
end

"""
Start to give each byte of `facts` the kind of code that it's part of where
the file shows as its text, when the file at `path` is text: its bytes `s` are
all characters, and none is the byte 0. A file that's cut short can stop part
way through a character, so its last bytes don't count. `before` is what the
bytes had before a change, or nothing.

The lines of a long file take half a second to read, so only the first of
them are read here. `tone_more!` reads the rest, a few in each frame.
"""
tone!(facts::ByteFacts, path, s::String, before) = begin
  data = facts.data
  n = length(data)
  (n > 0 && !(0x00 in data)) || return facts
  sound = something(findlast(k -> k != ByteKind.high, facts.kinds), 0)
  (n - sound <= 3 && !any(==(ByteKind.high), view(facts.kinds, 1:sound))) || return facts
  facts.lang = shared_lang(file_lang(path))
  facts.text, facts.lines = lines_from(s)
  bytree(facts.lang) && (facts.opens = line_opens(facts.text, facts.lang))
  facts.tones = before === nothing ? fill(:plain, n) : before
  # The lines that were read before are kept, so a change costs the reading of one line
  length(facts.toned) > 3length(facts.text) + 1000 && empty!(facts.toned)
  tone_more!(facts, 0.008)
end

"True when every line of the text of `facts` has been read for its colours, or the file isn't text"
all_toned(facts::ByteFacts) = facts.done >= length(facts.text)

"""
Read more of the lines of the text of `facts` for their colours, for about
`seconds`. A line of bytes whose characters get another colour is drawn again.
"""
tone_more!(facts::ByteFacts, seconds::Real) = begin
  stop = time() + seconds
  tones, n, row = facts.tones, length(facts.data), byte_grid(facts.view).row
  while !all_toned(facts)
    i = facts.done + 1
    line, at = facts.text[i], facts.lines[i]
    if !isempty(line)
      key = (String(line), isempty(facts.opens) ? facts.open : facts.opens[i])
      found = get!(() -> line_tones(key[1], facts.lang, key[2]), facts.toned, key)
      len = min(length(found[1]), n - at + 1)
      if view(tones, at:at+len-1) != view(found[1], 1:len)
        copyto!(tones, at, found[1], 1, len)
        foreach(l -> delete!(facts.flows, l), (at-1)÷row+1:(at+len-2)÷row+1)
      end
      facts.open = found[2]
    end
    facts.done = i
    i % 16 == 0 && time() > stop && break
  end
  facts
end

"The kind of code that each byte of the line `text` is part of, in the language `lang`, and what the line leaves open: see `left_open`"
line_tones(text::String, lang, open::Char) = begin
  out = fill(:plain, ncodeunits(text))
  plain = isascii(text)
  for t in try tokens(text, lang, open) catch; () end
    t.kind == :plain && continue
    from = plain ? t.col + 1 : nextind(text, 0, t.col + 1)
    for j in from:min(from + ncodeunits(t.text) - 1, length(out))
      out[j] = t.kind
    end
  end
  out, (try left_open(text, lang, open) catch; open end)
end

"The colour of a character at the right of a line of bytes: the colour of its kind of code where the file shows as its text"
tone_colour(tone::Symbol) = tone == :plain ? colours.ink : getfield(colours, tone)

"The bytes of the character that byte `at` of `facts` is part of, as the places of its first and its last"
char_bytes(facts::ByteFacts, at::Int) = (from = facts.starts[at]; (from, from + facts.spans[from] - 1))

"How wide one character of the line `f` of a file's bytes is, or nothing when its characters differ: see `quick_line`"
byte_pitch(f::Flow) = begin
  (length(f.lines) == 1 && length(f.lines[1].segs) == 1) || return nothing
  seg = f.lines[1].segs[1]
  seg.n > 0 && !seg.atomic ? seg.w / seg.n : nothing
end

"""
The line of the item `it` of a page of bytes, in its colours, to draw. `f` is
the line as `quick_line` laid it out: one run of text in one colour, with each
character as wide as the next. The line that this gives has a run for each
colour, and each run is as wide as its characters are many, so every byte
stays in its columns whatever is drawn in them. `f` is drawn as it is when its
characters differ in width.
"""
byte_flow(e, it::Item, f::Flow) = begin
  wide = byte_pitch(f)
  wide === nothing && return f
  b = e.buf
  facts = byte_facts(e)
  base = f.lines[1].segs[1].face
  look = (base, colours.ink, colours.bg, colours.string, colours.faint)
  facts.look == look || (empty!(facts.flows); facts.look = look)
  get!(() -> byte_colours(facts, b.lines[it.first], it.first, f, base, wide), facts.flows, it.first)
end

byte_colours(facts::ByteFacts, text::String, line::Int, f::Flow, base::Face, wide) = begin
  g = byte_grid(facts.view)
  level = facts.view
  units = ncodeunits(text)
  n = clamp(units - g.chars, 0, g.row)
  before = g.row * (line - 1)   # the bytes before this line
  (n > 0 && before + n <= length(facts.data)) || return f
  faces = Dict{Any,Face}()
  face(colour) = get!(() -> Face(base, color=colour), faces, colour)
  segs = Seg[]
  run(from, to, colour) = push!(segs, Seg(text[from+1:to], from, to - from, face(colour), false, "", wide * from, wide * (to - from), nothing))
  # Bytes of one kind that are side by side are one run, with the spaces after them
  k = 0
  while k < n
    kind = facts.kinds[before+k+1]
    stop = k + 1
    while stop < n && facts.kinds[before+stop+1] == kind
      stop += 1
    end
    run(byte_col(level, k), stop < n ? byte_col(level, stop) : g.chars, kind_colour(kind))
    k = stop
  end
  # At the right, a character of plain text is in the colour of its code, and a byte that isn't one is a faint dot
  toned = !isempty(facts.tones)
  colour(j) = (x = facts.data[j]; 0x20 < x < 0x7f ? (toned ? tone_colour(facts.tones[j]) : kind_colour(facts.kinds[j])) : colours.faint)
  k = 0
  while k < n
    j = before + k + 1
    span = facts.spans[j]
    if span > 1
      # A character of more than one byte shows once, at its first byte. Its other bytes have empty cells, on this line and on the next.
      from = facts.starts[j]
      cells = min(from + span - j, n - k)
      shown = from == j ? String(facts.data[from:from+span-1]) : " "^cells
      push!(segs, Seg(shown, g.chars + k, cells, face(toned ? tone_colour(facts.tones[from]) : colours.string), from == j, "",
                      wide * (g.chars + k), wide * cells, nothing))
      k += cells
      continue
    end
    c = colour(j)
    stop = k + 1
    while stop < n && facts.spans[before+stop+1] == 1 && colour(before + stop + 1) == c
      stop += 1
    end
    run(g.chars + k, g.chars + stop, c)
    k = stop
  end
  vl = f.lines[1]
  Flow([VLine(segs, vl.x, vl.from, vl.to, vl.top, vl.high)], f.lh, f.size, f.above, f.below, f.kind, f.raw)
end
