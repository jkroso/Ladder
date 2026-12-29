# A line of the page laid out: the runs of its text, where each one goes, and
# where a long line wraps. The text, the caret and the selection are placed
# with the same numbers, so a click can be turned back into a column.
#
#     f = wrap(pieces, 600px, lh=24px, size=17px)   # a Flow
#     spot(f, 12)                  # where column 12 is drawn in it

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe
@use "github.com/jkroso/Units.jl" => Units
@use "./markdown" Kind words
@use "./look" exports...

export Inline, Piece, Seg, VLine, Flow, tall, line_top, line_at, INLINE_GAP, wrap, inset,
       later_word, words_end, xcol, col_edges, spot, colat, flow_row, rows, unbreakable

# --- a line laid out ---------------------------------------------------------------
#
# A line of the document can wrap into several lines on screen. A Flow says
# where each run of its text goes, so the same numbers place the text, the
# caret and the selection, and turn a click back into a column.

"The node that a piece of inline code made, with the room it takes in its line"
struct Inline
  node::Any      # a Shown
  w::px
  h::px
end

"A run of a line's text before it's wrapped"
struct Piece
  text::String
  col::Int       # the column of its first character
  n::Int         # how many characters of the line it stands for
  face::Face
  atomic::Bool   # true when `text` isn't the line's own text, like a • for a -
  link::String
  node::Union{Nothing,Inline}   # what's drawn in place of the text, for inline code that made a node
  words::Bool    # true for the text that inline code made, whose words can go onto different lines
end

"A run of text placed on one line of the screen"
struct Seg
  text::String
  col::Int
  n::Int
  face::Face
  atomic::Bool
  link::String
  x::px          # from the left edge of the page's text
  w::px
  node::Union{Nothing,Inline}
end

"One line on screen"
struct VLine
  segs::Vector{Seg}
  x::px          # where its text starts
  from::Int      # the columns it covers
  to::Int
  top::px        # how far it is under the first line
  high::px       # a line with a tall node in it is taller than the others
end

struct Flow
  lines::Vector{VLine}
  lh::px         # the height of a line on screen that has only text
  size::px       # the font size, which sets the caret's height
  above::px
  below::px
  kind::Kind
  raw::Bool      # true when the markup characters are showing
end

tall(f::Flow) = f.above + sum(vl -> vl.high, f.lines, init=0px) + f.below

"How far screen line `k` of `f` is under the top of `f`"
line_top(f::Flow, k::Int) = isempty(f.lines) ? f.above : f.above + f.lines[k].top

"The screen line of `f` that's `dy` under the top of `f`"
line_at(f::Flow, dy::px) = something(findlast(vl -> f.above + vl.top <= dy, f.lines), 1)

const INLINE_GAP = 4px   # the least room above and below a node in a line of text, in all

# --- where a line can break --------------------------------------------------------
#
# A line breaks at a space, but not at a no-break space, and not at the space
# between a number and its unit: "58,880 m²" stays on one line.

"A word, with the spaces after it that a line can break at, or those spaces alone. A no-break, figure or narrow no-break space is part of its word."
const WORD = r"[\S\u00a0\u2007\u202f]+[^\S\u00a0\u2007\u202f]*|[^\S\u00a0\u2007\u202f]+"
"A space that a line can break at"
const BREAK = r"[^\S\u00a0\u2007\u202f]"

"True when Units.jl's name `n` is a unit's short name, like m² or kWh, and not a type's name, like Meter or Area"
unit_name(n::Symbol) = begin
  isdefined(Units, n) || return false
  v = getfield(Units, n)
  s = string(n)
  v isa Type && v <: Units.Unit && !isabstracttype(v) && nameof(Base.unwrap_unionall(v)) != n &&
    !(length(s) > 3 && isuppercase(s[1]) && islowercase(s[nextind(s, 1)]))
end

"The units that stay on a line with the number before them: those a sum can use, like m², km, kWh and °C"
const UNIT_NAMES = Set{String}(string(n) for n in names(Units, all=true) if unit_name(n))

"True when `text` is a number and the spaces after it, like `58,880 `"
number_gap(text::AbstractString) = begin
  s = rstrip(text)
  ncodeunits(s) < ncodeunits(text) && !isempty(s) && isdigit(last(s))
end

"True when `text` is a unit, with any spaces and punctuation after it: `m²`, `m²,`, `km)` or `kWh/yr`"
unit_word(text::AbstractString) = begin
  s = rstrip(c -> isspace(c) || c in ",.;:!?)]}…'’\"”", text)
  cut = findfirst(in("/·"), s)
  cut === nothing ? s in UNIT_NAMES : SubString(s, 1, prevind(s, cut)) in UNIT_NAMES
end

"True when a line can't break between the words `a` and `b`, because `a` is a number and `b` its unit"
number_unit(a::AbstractString, b::AbstractString) = number_gap(a) && unit_word(b)

"True when `c` is a space that lines can break at (matching `BREAK` without PCRE)"
is_break_space(c::Char) = isspace(c) && c != '\u00a0' && c != '\u2007' && c != '\u202f'
is_ascii_break(b::UInt8) = b == 0x20 || (0x09 <= b <= 0x0d)

"Scan the next word (matching `WORD`) starting at byte index `pos` in `text`, returning `(SubString, char_count, next_pos)`"
next_word(text::String, pos::Int) = begin
  nb = ncodeunits(text)
  if isascii(text)
    cu = codeunits(text)
    i = pos
    @inbounds if !is_ascii_break(cu[i])
      while i <= nb && !is_ascii_break(cu[i]); i += 1 end
    end
    @inbounds while i <= nb && is_ascii_break(cu[i]); i += 1 end
    return (SubString(text, pos, i - 1), i - pos, i)
  end
  i = pos
  n = 0
  @inbounds c = text[i]
  if !is_break_space(c)
    while i <= nb
      @inbounds c = text[i]
      is_break_space(c) && break
      i = nextind(text, i)
      n += 1
    end
  end
  while i <= nb
    @inbounds c = text[i]
    is_break_space(c) || break
    i = nextind(text, i)
    n += 1
  end
  (SubString(text, pos, prevind(text, i)), n, i)
end

"""
The parts of `text` that a line can't break inside, each with the spaces after
it: its words, and a number with its unit as one part.

    unbreakable("about 58,880 m² of floor")   # ["about ", "58,880 m² ", "of ", "floor"]
"""
unbreakable(text::AbstractString) = begin
  s = text isa String ? text : String(text)
  parts = String[]
  pos, nb = 1, ncodeunits(s)
  while pos <= nb
    w, _, pos = next_word(s, pos)
    !isempty(parts) && number_unit(parts[end], w) ? (parts[end] *= w) : push!(parts, String(w))
  end
  parts
end

"""
Wrap `pieces` to `limit`. Lines start at `left`, and all but the first at
`hang`. `limit` is where the lines end, measured from the same place as
`left`, so text with 14px at each side of a cell w wide is
`wrap(pieces, w - 14px; left=14px)`. The last line leaves `tail` free at its right end, for a button that
lies there: its last words go onto a line of their own when they'd reach it.
"""
wrap(pieces, limit::px; lh, size, left=0px, hang=left, above=0px, below=0px, kind=Kind.paragraph, raw=false, tail=0px) = begin
  # Words fit when they reach no more than half a pixel past `limit`. The widths of words measured one at a time can
  # add up to a hair more than the width of the same text measured whole, which is how a table's column gets its width.
  edge = limit + 0.5px
  # Fast path: single non-atomic, non-words, non-node piece that fits on one line with no tail reservation
  if length(pieces) == 1 && tail == 0px
    p = pieces[1]
    if !p.words && !p.atomic && p.node === nothing
      if isempty(p.text)
        return Flow([VLine(Seg[], left, 0, 0, 0px, lh)], lh, size, above, below, kind, raw)
      end
      pad = p.face.chip ? 2(CHIP_X + 1px) : 0px
      w = measure(p.face, p.text) + pad
      if left + w <= edge
        seg = Seg(p.text, p.col, p.n, p.face, false, p.link, left, w, nothing)
        return Flow([VLine([seg], left, p.col, p.col + p.n, 0px, lh)], lh, size, above, below, kind, raw)
      end
    end
  end
  lines = VLine[]
  segs = Seg[]
  # `flush!` and `add!` change these. A variable that a closure assigns to is
  # boxed, and Julia looks at its type again each time it's used: that was a
  # sixth of the time a page took to describe. A `Ref` keeps its type.
  x, start, top = Ref(left), Ref(left), Ref(0px)
  # Accumulate contiguous same-face, same-link non-atomic words before joining and measuring once per run
  # instead of O(W^2) string concatenation and prefix measurement on every word.
  x_est = Ref(left)
  run_parts = SubString{String}[]
  run_col, run_n = Ref(0), Ref(0)
  run_x, run_pad = Ref(left), Ref(0px)
  run_face = Ref{Union{Nothing,Face}}(nothing)
  run_link = Ref("")
  synced_n = Ref(0)
  synced_str = Ref("")
  synced_w = Ref(0px)
  sync_x!() = begin
    isempty(run_parts) && return x[]
    if synced_n[] != length(run_parts)
      joined = length(run_parts) == 1 ? String(run_parts[1]) : join(run_parts)
      synced_str[] = joined
      synced_w[] = measure(run_face[]::Face, joined) + run_pad[]
      synced_n[] = length(run_parts)
    end
    x[] = x_est[] = run_x[] + synced_w[]
  end
  close_run!() = begin
    isempty(run_parts) && return
    rf = run_face[]::Face
    if synced_n[] == length(run_parts)
      joined, w = synced_str[], synced_w[]
    else
      joined = length(run_parts) == 1 ? String(run_parts[1]) : join(run_parts)
      w = measure(rf, joined) + run_pad[]
    end
    push!(segs, Seg(joined, run_col[], run_n[], rf, false, run_link[], run_x[], w, nothing))
    x[] = x_est[] = run_x[] + w
    empty!(run_parts)
    run_face[] = nothing
    synced_n[] = 0
  end
  has_content() = !isempty(segs) || !isempty(run_parts)
  fits(w) = x_est[] + w <= edge - 2px || sync_x!() + w <= edge
  # The words on the line that's being built, by their number in `words`
  here = Int[]
  flush!() = begin
    close_run!()
    empty!(here)
    from = isempty(segs) ? (isempty(lines) ? 0 : last(lines).to) : first(segs).col
    to = isempty(segs) ? from : last(segs).col + last(segs).n
    high = max(lh, maximum(s -> s.node === nothing ? 0px : s.node.h + INLINE_GAP, segs, init=0px))
    # The line keeps a copy, and `segs` starts the next line empty
    push!(lines, VLine(copy(segs), start[], from, to, top[], high))
    top[] += high
    empty!(segs)
    x[] = x_est[] = start[] = hang
  end
  # Add `text`, which is `n` characters from `col`, to the line being built
  add!(p::Piece, text, col, n) = begin
    pad = p.face.chip ? 2(CHIP_X + 1px) : 0px
    if !p.atomic && p.node === nothing
      if !isempty(run_parts) && run_col[] + run_n[] == col && run_face[] === p.face && run_link[] == p.link
        push!(run_parts, text)
        run_n[] += n
        x_est[] += measure(p.face, text)
      else
        close_run!()
        push!(run_parts, text)
        run_col[] = col
        run_n[] = n
        run_x[] = x[]
        run_pad[] = pad
        run_face[] = p.face
        run_link[] = p.link
        x_est[] = x[] + measure(p.face, text) + pad
      end
    else
      close_run!()
      w = p.node === nothing ? measure(p.face, text) + pad : p.node.w
      push!(segs, Seg(String(text), col, n, p.face, p.atomic, p.link, x[], w, p.node))
      x[] += w
      x_est[] = x[]
    end
  end
  # Cut the pieces into words, each with the spaces after it. A node that inline code made is one word. The text that
  # it made is cut into words too, and its first word stands for all of the code, so that a click on it finds the code.
  words = Tuple{Piece,SubString{String},Int,Int}[]
  for p in pieces
    if p.words
      pos, nb, k = 1, ncodeunits(p.text), 0
      while pos <= nb
        w, _, pos = next_word(p.text, pos)
        k += 1
        push!(words, (p, w, k == 1 ? p.col : p.col + p.n, k == 1 ? p.n : 0))
      end
      continue
    elseif p.atomic
      push!(words, (p, SubString(p.text), p.col, p.n))
      continue
    end
    col = p.col
    pos, nb = 1, ncodeunits(p.text)
    while pos <= nb
      w, n, pos = next_word(p.text, pos)
      push!(words, (p, w, col, n))
      col += n
    end
  end
  # How far a word reaches past where it starts. A `code` chip has room inside it on each side.
  # Spaces at the end of a line may hang past the edge, but the spaces in a chip are inside it.
  reach((p, text, col, n), last) =
    p.node !== nothing ? p.node.w :
    p.words ? measure(p.face, last ? rstrip(text) : text) :
    p.atomic ? measure(p.face, text) :
    p.face.chip ? measure(p.face, text) + (col == p.col ? 2(CHIP_X + 1px) : 0px) :
    measure(p.face, last ? rstrip(text) : text)
  place!(k) = (push!(here, k); add!(words[k][1], words[k][2:4]...))
  i = 1
  group = 1   # where the last words that go onto a line together start
  while i <= length(words)
    # Words with no space between them go onto a line together, like a `code` chip and the comma after it.
    # So do a number and its unit, like 58,880 m².
    j = i
    while j < length(words)
      a, b = words[j][2], words[j+1][2]
      ((!isempty(a) && is_break_space(last(a))) || (!isempty(b) && is_break_space(first(b)))) &&
        !number_unit(a, b) && break
      j += 1
    end
    stop = j   # the closure below sees this, which is never assigned again, so it isn't boxed as `j` would be
    group = i
    w = sum(k -> reach(words[k], k == stop), i:stop)
    if w <= edge - hang
      !fits(w) && has_content() && flush!()
      foreach(place!, i:stop)
    else
      # Words that are too wide for a whole line together break where they must
      for k in i:stop
        !fits(reach(words[k], k == stop)) && has_content() && flush!()
        place!(k)
      end
    end
    i = stop + 1
  end
  # The last words go onto a line of their own when they'd reach the room that `tail` keeps free, and fit before it there.
  # The words before them stay on their line, which is no longer the last.
  if tail > 0px && sync_x!() + tail > limit && !isempty(here) && first(here) < group &&
     sum(k -> reach(words[k], k == length(words)), group:length(words)) <= edge - hang - tail
    before = filter(<(group), here)
    empty!(segs)
    empty!(run_parts)
    run_face[] = nothing
    synced_n[] = 0
    x[] = x_est[] = start[]
    foreach(place!, before)
    flush!()
    foreach(place!, group:length(words))
  end
  flush!()
  Flow(lines, lh, size, above, below, kind, raw)
end

"""
How far into `seg` the gap after its first `k` characters is. In a `code` chip the text
is inside the chip's padding, so even the gaps at its two ends are inside the chip.
"""
inset(seg::Seg, k::Int) = begin
  seg.atomic && return k <= 0 ? 0px : seg.w
  places = letter_places(seg.face, seg.text)
  chip_pad(seg) + px(places[clamp(k + 1, 1, length(places))])
end

"How far the text of `seg` is from the edge of the chip that it's in, when it's in one"
chip_pad(seg::Seg) = seg.face.chip ? CHIP_X + 1px : 0px

"""
True when `seg` is one of the words after the first of the text that inline
code made. Those take none of the line's columns: the first word stands for
all of the code. See `wrap`.
"""
later_word(seg::Seg) = seg.atomic && seg.n == 0

"Where segment `i` of `vl` ends, with the words of the same inline code that come after it"
words_end(vl::VLine, i::Int) = begin
  at = vl.segs[i].col + vl.segs[i].n
  while i < length(vl.segs) && later_word(vl.segs[i+1]) && vl.segs[i+1].col == at
    i += 1
  end
  vl.segs[i].x + vl.segs[i].w
end

"Where column `col` is on the screen line `vl`"
xcol(vl::VLine, col::Int) = begin
  for (i, seg) in enumerate(vl.segs)
    col < seg.col && return seg.x
    # The end of inline code is after the last word of its text. A line can start with the last of them.
    later_word(seg) && col == seg.col && return words_end(vl, i)
    col == seg.col && return seg.x + inset(seg, 0)
    if col <= seg.col + seg.n
      # The gap before a `code` chip is the start of its code, so the caret shows inside the chip
      i < length(vl.segs) && col == seg.col + seg.n && (next = vl.segs[i+1]).face.chip && next.col == col &&
        return next.x + inset(next, 0)
      seg.atomic && col == seg.col + seg.n && return words_end(vl, i)
      return seg.x + inset(seg, col - seg.col)
    end
  end
  isempty(vl.segs) ? vl.x : last(vl.segs).x + last(vl.segs).w
end

"""
The left and the right edge of columns `from` to `to` on the screen line `vl`.
Arabic reads from right to left, so the last of its columns is at its left.
"""
col_edges(vl::VLine, from::Int, to::Int) = begin
  left, right = xcol(vl, from), xcol(vl, to)
  for seg in vl.segs
    a, z = max(from - seg.col, 0), min(to - seg.col, seg.n)
    (a < z && !seg.atomic && !isascii(seg.text)) || continue
    pad = chip_pad(seg)
    near, far = if a == 0 && z == seg.n
      (0px, seg.w - 2pad)
    else
      places = letter_places(seg.face, seg.text)
      px.(extrema(@view places[a+1:min(z + 1, end)]))
    end
    left, right = min(left, seg.x + pad + near), max(right, seg.x + pad + far)
  end
  (left, right)
end

"The screen line that column `col` is on, and where it is on that line"
spot(f::Flow, col::Int) = begin
  isempty(f.lines) && return (0, 0px)
  for (k, vl) in enumerate(f.lines), seg in vl.segs
    col < seg.col + seg.n && return (k, xcol(vl, col))
  end
  (length(f.lines), xcol(last(f.lines), col))
end

"The column nearest to `x` on screen line `k`"
colat(f::Flow, k::Int, x::px) = begin
  (isempty(f.lines) || k < 1 || k > length(f.lines)) && return 0
  vl = f.lines[k]
  isempty(vl.segs) && return vl.from
  col = vl.to
  for (i, seg) in enumerate(vl.segs)
    (x < seg.x + seg.w || i == length(vl.segs)) || continue
    if seg.atomic
      col = x < seg.x + seg.w/2 ? seg.col : seg.col + seg.n
    else
      away = abs.(letter_places(seg.face, seg.text) .- num(x - seg.x - chip_pad(seg)))
      # The characters of one emoji have their gaps in one place, and the last of them is after it
      col = seg.col + min(seg.n, findlast(==(minimum(away)), away) - 1)
    end
    break
  end
  # The end of a wrapped line is the start of the next one, so stop a character short
  k < length(f.lines) && col >= vl.to ? max(vl.from, vl.to - 1) : col
end

"One visual line of a Flow, as a Row of described segments without intermediate vector allocation for common 0/1/2-seg lines."
flow_row(vl::VLine, edge=0px) = begin
  segs = vl.segs
  n = length(segs)
  pad = padding(0px, 0px, 0px, vl.x - edge)
  n == 0 && return Row(width(grow=grow), height(vl.high), pad, clip=true)
  n == 1 && return Row(width(grow=grow), height(vl.high), pad, clip=true, describe(segs[1]))
  n == 2 && return Row(width(grow=grow), height(vl.high), pad, clip=true, describe(segs[1]), describe(segs[2]))
  Row(width(grow=grow), height(vl.high), pad, clip=true, map(describe, segs)...)
end

"The lines of a Flow, as rows of text. `edge` is the width of a border on its left."
rows(f::Flow, edge=0px) = [flow_row(vl, edge) for vl in f.lines]
