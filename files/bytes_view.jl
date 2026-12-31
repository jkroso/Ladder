# The mouse and the keys on a file's bytes
#
# A file's bytes show twice in each line: as digits, and at the right as
# characters. bytes_look.jl gives the lines their colours. This file is what
# the page does there with the mouse and the keys:
#
#   - The byte under the mouse is marked in both places, so the mouse on a
#     byte's digits shows its character, and the mouse on a character shows
#     its bytes. A character that takes more than one byte is marked with all
#     of its bytes, and a line under those bytes says that they're one character.
#   - Bytes that are selected in one place are marked in the other.
#   - A click on a byte puts the page's mark on it: a bar under one digit, or
#     under its character. What you type goes there. A digit takes the place
#     of the digit over the bar, and a character of plain text takes the place
#     of the byte. The arrow keys move the bar, ⌘Z takes a change back, and ⌘S
#     writes the bytes that changed to the file. A step to another level
#     writes them first, so the file is the same at every level.
#   - While the top bar's diff button shows the file's changes, the bytes of
#     each line of text that's new or changed since the last commit are green.
#   - A strip at the right is a picture of all the bytes: a small square for
#     each, in the colour of its kind. A box on it shows the part that's in
#     the window. A click or a drag on the strip goes to that part of the file.
#   - The top bar says where the marked byte is in the file and what it is,
#     and what the selected bytes come to as a whole number.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl/skia" rectangle rounded_rectangle
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border radius px Box Stack Column Row Alignment width height ConcreteRect SemanticUI describe window_of draw handled cursor redraw_in! show_tooltip!
@use Colors: RGBA, RGB
@use "../merge" changes
@use "../base" exports...
@use "../additions" each_frame!
@use "../blocks/columns_view" item_under
@use "../folders/git_marks" git_top watch_git!
@use "../folders/git_page" diffing committed_lines
@use "./file_view" byte_line hex_about bits_about
@use "./bytes_look" exports...

export BytesState, ByteMap, MAP_W, MAP_GAP, byte_under, byte_cell, cell_place, caret_cell, byte_caret, byte_hover!,
       set_byte!, byte_typed!, byte_key!, draw_bytes, changed_bytes!, picked_bytes, byte_words, byte_map_shows,
       byte_map_room, byte_map_over, map_grid, map_go!, shown_bytes, map_tip, map_byte

"What a window keeps of the bytes that it shows: the byte under the mouse, counted from 1, or 0, and what the top bar's words were last worked out for"
@def mutable struct BytesState
  hover::Int = 0
  said::Any = nothing
end

# --- where a byte is --------------------------------------------------------------------

"""
The byte that column `col` of line `line` of `b` is on, or nothing when the
column is on no byte: the byte's place in the file, counted from 1, whether the
column is in its `:digits` or its `:chars`, and which of its digits, counted
from 0. The space after a byte's digits counts as its last digit.
"""
byte_cell(b::Buffer, line::Int, col::Int) = begin
  (bytes_page(b) && 1 <= line <= length(b.lines)) || return nothing
  g = byte_grid(b.view)
  n = clamp(ncodeunits(b.lines[line]) - g.chars, 0, g.row)
  before = g.row * (line - 1)
  if col >= g.chars
    k = col - g.chars
    return k < n ? (before + k + 1, :chars, 0) : nothing
  end
  for k in 0:n-1
    c = byte_col(b.view, k)
    c <= col < c + g.wide && return (before + k + 1, :digits, min(col - c, g.digits - 1))
  end
  nothing
end

"Where the caret is for digit `digit` of byte `at` of `b`, or for its character when `part` is :chars"
cell_place(b::Buffer, at::Int, part::Symbol, digit::Int=0) = begin
  g = byte_grid(b.view)
  line, k = (at - 1) ÷ g.row + 1, (at - 1) % g.row
  (line, part == :chars ? g.chars + k : byte_col(b.view, k) + digit)
end

"The byte that the page's mark is on, as `byte_cell` gives it, or nothing while text is selected or the caret is on no byte"
caret_cell(b::Buffer) = selecting(b) ? nothing : byte_cell(b, b.caret...)

"The byte under a point in the window, as `byte_cell` gives it, or nothing"
byte_under(e, (x, y)) = begin
  b = e.buf
  (bytes_page(b) && !isempty(e.layout)) || return nothing
  dx, dy = x - e.origin[1], y - e.origin[2]
  (dx >= 0px && dy >= 0px) || return nothing
  it = e.layout[item_under(e, dx, dy)]
  (it.top <= dy < it.top + it.tall && it.first == it.last && it.content isa Flow) || return nothing
  wide = byte_pitch(it.content)
  wide === nothing ? nothing : byte_cell(b, it.first, floor(Int, num(dx) / num(wide)))
end

"Where a click at a point in the window puts the caret in a page of bytes: on the digit or the character under the point, or nothing when no byte is there"
byte_caret(e, pos) = (c = byte_under(e, pos); c === nothing ? nothing : cell_place(e.buf, c...))

"The mouse moved to `pos`. The window draws again when it's on another byte than before."
byte_hover!(e, pos) = begin
  bytes_page(e.buf) || return
  s = state_of(e, BytesState)
  c = byte_under(e, pos)
  at = c === nothing ? 0 : c[1]
  at == s.hover || (s.hover = at; redraw_in!(e, 0))
  nothing
end

# --- changing a byte ---------------------------------------------------------------------

"Make byte `at` of the page `b`, counted from 1, the byte `x`, as one change that ⌘Z takes back. Its digits and its character both change."
set_byte!(b::Buffer, at::Int, x::UInt8) = begin
  g = byte_grid(b.view)
  line, k = (at - 1) ÷ g.row + 1, (at - 1) % g.row
  row = row_bytes(b.lines[line], b.view)
  row[k+1] = x
  replace_text!(b, (line, 0), line_end(b, line), byte_line(b.view, row); typing=true)
end

"The number that the character `c` is as a digit in the base `base`, or nothing"
digit_value(c::Char, base::Int) = begin
  d = '0' <= c <= '9' ? c - '0' : 'a' <= lowercase(c) <= 'f' ? lowercase(c) - 'a' + 10 : base
  d < base ? d : nothing
end

"""
The character `c` was typed in a page of bytes. It changes the byte that the
page's mark is on, and the mark goes on to the next digit or the next byte. A
digit goes in place of the digit over the mark, and at the right a character
of plain text goes in place of the byte. Anything else changes nothing, and
so does a key in a file that's read-only.
"""
byte_typed!(e, c::Char) = begin
  b = e.buf
  byte_edits(b) || return nothing
  cell = caret_cell(b)
  cell === nothing && return nothing
  at, part, digit = cell
  g = byte_grid(b.view)
  row = row_bytes(b.lines[(at-1)÷g.row+1], b.view)
  old = row[(at-1)%g.row+1]
  total = g.row * (length(b.lines) - 1) + clamp(ncodeunits(b.lines[end]) - g.chars, 0, g.row)
  if part == :digits
    d = digit_value(c, g.base)
    d === nothing && return nothing
    bits = g.base == 16 ? 4 : 1
    shift = bits * (g.digits - 1 - digit)
    mask = UInt8((1 << bits) - 1) << shift
    new = (old & ~mask) | (UInt8(d) << shift)
    next = digit + 1 < g.digits ? (at, :digits, digit + 1) : at < total ? (at + 1, :digits, 0) : cell
  else
    (isascii(c) && isprint(c)) || return nothing
    new = UInt8(c)
    next = at < total ? (at + 1, :chars, 0) : cell
  end
  new == old || set_byte!(b, at, new)
  b.caret = b.anchor = cell_place(b, next...)
  touch!(e)
  handled
end

"""
What a key does in a page of bytes, where `command` is the command that the
key runs: an arrow key moves the page's mark a digit, a byte or a line, and
undo and redo take a change back and make it again. It's true when the key did
something there. Any other key does what it does in a file that's only shown.
"""
byte_key!(e, command, select) = begin
  b = e.buf
  (bytes_page(b) && !b.reading) || return false
  if command in (:undo, :redo)
    isempty(command == :undo ? b.undo : b.redo) && return false
    command == :undo ? undo!(b) : redo!(b)
    touch!(e)
    return true
  end
  (command in (:left, :right, :up, :down) && select !== true) || return false
  cell = caret_cell(b)
  cell === nothing && return false
  at, part, digit = cell
  g = byte_grid(b.view)
  total = g.row * (length(b.lines) - 1) + clamp(ncodeunits(b.lines[end]) - g.chars, 0, g.row)
  final = part == :digits ? g.digits - 1 : 0
  to = command == :left ? (digit > 0 ? (at, digit - 1) : at > 1 ? (at - 1, final) : (at, digit)) :
       command == :right ? (digit < final ? (at, digit + 1) : at < total ? (at + 1, 0) : (at, digit)) :
       command == :up ? (at > g.row ? (at - g.row, digit) : (at, digit)) :
       (at + g.row <= total ? (at + g.row, digit) : (at, digit))
  b.caret = b.anchor = cell_place(b, to[1], part, to[2])
  e.by_step = true
  touch!(e)
  true
end

# --- the bytes that changed since the last commit ------------------------------------------

"""
The runs of bytes of `facts` that are in a line of text that's new or changed
since the last commit, while the top bar's diff button shows the file's
changes. A file that isn't text has none, and nor has a file that git doesn't
have. The last line of a file that's cut short doesn't count, as not all of it
is there.
"""
changed_bytes!(e, facts::ByteFacts) = begin
  b = e.buf
  none() = (facts.changed_for === nothing || (facts.changed = UnitRange{Int}[]; facts.changed_for = nothing); facts.changed)
  (diffing(e) && !isempty(facts.lines)) || return none()
  root = git_top(dirname(b.path))
  isempty(root) && return none()
  s = watch_git!(e, root)
  s.known || return facts.changed
  key = (facts.version, s.head)
  facts.changed_for == key && return facts.changed
  rel = try relative(realpath(b.path), realpath(root)) catch; return none() end
  old = committed_lines(root, rel, s.head)
  n = length(facts.data)
  new = String.(first(lines_from(String(copy(facts.data)))))
  whole = filesize(b.path) <= n
  runs = UnitRange{Int}[]
  if !isempty(old)
    for (_, lines) in changes(old, new)
      (isempty(lines) || (!whole && last(lines) == length(new))) && continue
      from = facts.lines[first(lines)]
      to = last(lines) < length(new) ? facts.lines[last(lines)+1] - 1 : n
      to >= from && push!(runs, from:to)
    end
  end
  facts.changed, facts.changed_for = runs, key
  runs
end

# --- what's drawn over the lines -------------------------------------------------------------

"The bytes of a line of `n` bytes whose digits the columns `from` to `to` take in, counted from 0"
digit_span(view::Symbol, n::Int, from::Int, to::Int) = begin
  g = byte_grid(view)
  lo = findfirst(k -> from < byte_col(view, k) + g.digits && to > byte_col(view, k), 0:n-1)
  lo === nothing && return 0:-1
  hi = findlast(k -> from < byte_col(view, k) + g.digits && to > byte_col(view, k), 0:n-1)
  lo-1:hi-1
end

"The bytes of a line of `n` bytes whose characters the columns `from` to `to` take in, counted from 0"
char_span(view::Symbol, n::Int, from::Int, to::Int) = (g = byte_grid(view); max(0, from - g.chars):min(n, to - g.chars)-1)

"""
The bytes that the selection of `b` takes in, in their digits or in their
characters, as the places of the first and of the last, counted from 1. It's
nothing when nothing is selected, or no byte is.
"""
picked_bytes(b::Buffer) = begin
  (bytes_page(b) && selecting(b)) || return nothing
  g = byte_grid(b.view)
  lo, hi = selection(b)
  spans(i) = begin
    n = clamp(ncodeunits(b.lines[i]) - g.chars, 0, g.row)
    from, to = i == lo[1] ? lo[2] : 0, i == hi[1] ? hi[2] : ncodeunits(b.lines[i])
    d, c = digit_span(b.view, n, from, to), char_span(b.view, n, from, to)
    isempty(d) ? c : isempty(c) ? d : min(first(d), first(c)):max(last(d), last(c))
  end
  first_at = last_at = 0
  for i in lo[1]:hi[1]
    s = spans(i)
    isempty(s) || (first_at = g.row * (i - 1) + first(s) + 1; break)
  end
  for i in hi[1]:-1:lo[1]
    s = spans(i)
    isempty(s) || (last_at = g.row * (i - 1) + last(s) + 1; break)
  end
  first_at > 0 && last_at >= first_at ? (first_at, last_at) : nothing
end

const HOVER = 0.2      # how much of the accent colour marks the byte under the mouse
const MARKED = 0.13    # how much of the colour of the text marks the byte that the next key changes
const CHANGED = 0.16   # how much of git's colour for a new line is behind a byte that changed

"""
Draw what a page of bytes shows over its lines, which are at `ui`: green
behind the bytes that changed since the last commit, a line under the bytes
of each character that takes more than one, the mark of the byte under the
mouse, the mark of the byte that the next key changes, and the selection's
other half: bytes that are selected as digits are marked as characters too,
and the other way round.
"""
draw_bytes(ctx, e, ui) = begin
  b = e.buf
  (bytes_page(b) && !isempty(e.layout)) || return
  facts = byte_facts(e)
  total = length(facts.data)
  g = byte_grid(b.view)
  changed = changed_bytes!(e, facts)
  w = window_of(e)
  s = state_of(e, BytesState)
  under = w === nothing || !(0 < s.hover <= total) ? nothing : byte_under(e, w.mouse)
  hover = under !== nothing && under[1] == s.hover ? char_bytes(facts, s.hover) : nothing
  cell = w !== nothing && w.focus === e && !b.reading ? caret_cell(b) : nothing
  cell !== nothing && cell[1] > total && (cell = nothing)
  green = RGBA(git_colour(:new), CHANGED)
  as_digits, as_chars = Rect[], Rect[]
  for it in e.layout[e.shown]
    f = it.content
    f isa Flow || continue
    wide = byte_pitch(f)
    wide === nothing && continue
    i = it.first
    n = clamp(ncodeunits(b.lines[i]) - g.chars, 0, g.row)
    before = g.row * (i - 1)
    (n > 0 && before + n <= total) || continue
    top = ui.top + it.top
    x(col) = ui.left + wide * col
    # Where the digits of bytes `k1` to `k2` of the line are, and their characters: the left and the right
    digits(k1, k2) = (x(byte_col(b.view, k1)), x(byte_col(b.view, k2) + g.digits))
    chars(k1, k2) = (x(g.chars + k1), x(g.chars + k2 + 1))
    # The bytes of this line that are among the bytes `from` to `to` of the file, or nothing
    here(from, to) = (k1 = max(from - before - 1, 0); k2 = min(to - before - 1, n - 1); k1 <= k2 ? (k1, k2) : nothing)
    box = f.size * 1.35
    y = top + (it.tall - box) / 2
    for r in changed
      last(r) <= before && continue
      first(r) > before + n && break
      ks = here(first(r), last(r))
      for (x1, x2) in (digits(ks...), chars(ks...))
        rectangle(ctx, x1 - 3px, top, x2 - x1 + 6px, it.tall, background=green, border=0px)
      end
    end
    # A line under the bytes of each character that takes more than one byte, and under its cells at the right
    k = 0
    while k < n
      j = before + k + 1
      if facts.spans[j] > 1
        ks = here(char_bytes(facts, j)...)
        for (x1, x2) in (digits(ks...), chars(ks...))
          rectangle(ctx, x1, top + it.tall / 2 + f.size * 0.6, x2 - x1 - 1px, 1px, background=RGBA(colours.string, 0.75), border=0px)
        end
        k = ks[2] + 1
      else
        k += 1
      end
    end
    if hover !== nothing && (ks = here(hover...)) !== nothing
      for (x1, x2) in (digits(ks...), chars(ks...))
        rounded_rectangle(ctx, x1 - 2px, y, x2 - x1 + 4px, box, 3px, background=RGBA(colours.accent, HOVER))
      end
    end
    if cell !== nothing && (ks = here(cell[1], cell[1])) !== nothing
      for (x1, x2) in (digits(ks...), chars(ks...))
        rounded_rectangle(ctx, x1 - 2px, y, x2 - x1 + 4px, box, 3px, background=RGBA(colours.ink, MARKED))
      end
      # The bar is under the digit or the character that the next key changes
      at = cell[2] == :digits ? x(byte_col(b.view, ks[1]) + cell[3]) : x(g.chars + ks[1])
      rectangle(ctx, at, y + box - 2px, wide, 2px, background=colours.ink, border=0px)
    end
    sel = selected(b, i)
    if sel !== nothing
      d, c = digit_span(b.view, n, sel[1], sel[2]), char_span(b.view, n, sel[1], sel[2])
      mirror!(as_chars, setdiff(d, c), chars, top, it.tall)
      mirror!(as_digits, setdiff(c, d), digits, top, it.tall)
    end
  end
  fill_selection(ctx, as_chars)
  fill_selection(ctx, as_digits)
end

"Add to `rects` a box for each run of the bytes `ks` of a line, which is at `top` and `tall` high. `place(k1, k2)` gives the left and the right of bytes `k1` to `k2`."
mirror!(rects::Vector{Rect}, ks, place, top, tall) = begin
  isempty(ks) && return rects
  from = prev = first(ks)
  close(to) = (ends = place(from, to); push!(rects, (num(ends[1]) - 2, num(top), num(ends[2]) + 2, num(top + tall))))
  for k in Iterators.drop(ks, 1)
    k == prev + 1 || (close(prev); from = k)
    prev = k
  end
  close(prev)
  rects
end

# --- what the top bar says --------------------------------------------------------------------

"`n` with a comma between each three digits"
counted(n::Integer) = replace(string(n), r"(?<=\d)(?=(\d{3})+$)" => ",")

"""
What the top bar says of the bytes of the page of `e`: where the byte with the
page's mark is in the file and what it is, or how many bytes are selected and,
for up to 8 of them, what they come to as a whole number, read from each end.
It's "" when no byte is marked or selected.
"""
byte_words(e) = begin
  b = e.buf
  facts = byte_facts(e)
  n = length(facts.data)
  whole = max(n, isfile(b.path) ? filesize(b.path) : n)
  picked = picked_bytes(b)
  if picked !== nothing
    from, to = picked
    to <= n || return ""
    many = to - from + 1
    words = many == 1 ? "1 byte at $(counted(from))" : "$(counted(many)) bytes from $(counted(from))"
    (2 <= many <= 8) || return words
    low = foldr((x, sum) -> (sum << 8) | x, view(facts.data, from:to), init=UInt64(0))
    high = foldl((sum, x) -> (sum << 8) | x, view(facts.data, from:to), init=UInt64(0))
    return "$words  ·  $(counted(low)) low byte first  ·  $(counted(high)) high byte first"
  end
  cell = b.reading ? nothing : caret_cell(b)
  (cell === nothing || cell[1] > n) && return ""
  x = facts.data[cell[1]]
  "Byte $(counted(cell[1])) of $(counted(whole))  ·  $(string(x, base=16, pad=2)) is $(Int(x))"
end

"""
What a page of bytes does in each frame. It reads more of a long file's lines
for the colours of their characters. And it keeps the top bar's words right:
what `byte_words` says, after the words that say how much of a long file
shows. They're worked out again when the caret, the selection or the bytes
change.
"""
bytes_tick!(e) = begin
  b = e.buf
  bytes_page(b) || return
  # The colours of a long file's characters are read a few lines in each frame: see `tone_more!`
  facts = byte_facts(e)
  all_toned(facts) || (tone_more!(facts, 0.004); redraw_in!(e, 0))
  s = state_of(e, BytesState)
  key = (b.path, b.view, b.version, b.caret, b.anchor, b.reading)
  s.said == key && return
  s.said = key
  cut = !isfile(b.path) ? "" : b.view == :hex ? hex_about(b.path) : bits_about(b.path)
  words = byte_words(e)
  b.about = isempty(cut) ? words : isempty(words) ? cut : "$cut  ·  $words"
  nothing
end
each_frame!(bytes_tick!)

# --- the strip at the right --------------------------------------------------------------------

const MAP_W = 64px     # how wide the strip is
const MAP_GAP = 14px   # the room at each side of it

"The strip at the right of a page of bytes: a picture of all the bytes, with a box on the part that the window shows. A click or a drag on it goes to that part."
@def mutable struct ByteMap <: SemanticUI
  box::NTuple{4,Float64} = (0.0, 0.0, 0.0, 0.0)   # where the picture is in the window: its left, its top, how wide and how tall
  per::Int = 16            # how many bytes a row of the picture has
  rows::Int = 0
  grab::Bool = false       # true while a drag that started on it goes on
  image::Ptr{Skia.sk_image_t} = C_NULL
  of::Any = nothing        # what `image` is a picture of
  made_by::Int = 0         # the process that made `image`: a picture that the app's build made is nothing in the app
  has::Any = nothing       # the kinds of byte that the file has, and the bytes that they were found in: see `map_tip`
end

"True when the page of `e` shows the strip: a page of bytes in the window, with a byte to show"
byte_map_shows(e) = bytes_page(e.buf) && hosted(e) === nothing && length(e.buf.lines) > 0 && ncodeunits(e.buf.lines[1]) > byte_grid(e.buf.view).chars

"How much of the page's width the strip takes at the right, so that no line of bytes lies under it"
byte_map_room(e) = byte_map_shows(e) ? MAP_W + 2MAP_GAP : 0px

"`page`, which is the page of `e` in its scroll, with the strip over its right end when the page shows bytes"
byte_map_over(e, page) = byte_map_shows(e) ?
  Stack(width(grow=grow), height(grow=grow), Alignment.Start, page,
    Row(width(grow=grow), height(grow=grow), Alignment.Start, justify=Alignment.End, padding(MAP_GAP, MAP_GAP, MAP_GAP, 0px),
      node!(ByteMap, e, :byte_map))) : page

describe(::ByteMap) = Box(fixed(MAP_W), height(grow=grow))
cursor(::ByteMap) = :hand

"""
How the picture of `n` bytes is set out in a strip `wide` across and `room`
tall, in px: how many bytes a row has, and how big the square of a byte is.
A row has 16 bytes, as a line of hexadecimal has, or 32, 64 or 128 when more
are needed for the picture to fit. The picture of a file too long even for
that is drawn less tall than its squares would make it.
"""
map_grid(n::Int, wide::Float64, room::Float64) = begin
  for per in (16, 32, 64, 128)
    cld(n, per) * wide / per <= room && return (per, wide / per)
  end
  (128, wide / 128)
end

"The colour of the square of a byte of the kind `k`. A space and the byte 0 are near the page's colour, so that text shows as its words."
map_colour(k::ByteKind) = begin
  c, bg = RGB{Float64}(kind_colour(k)), RGB{Float64}(colours.bg)
  t = k == ByteKind.null ? 0.08 : k == ByteKind.space ? 0.18 : k == ByteKind.letter ? 0.6 : 0.85
  RGB(bg.r + (c.r - bg.r) * t, bg.g + (c.g - bg.g) * t, bg.b + (c.b - bg.b) * t)
end

"The picture of the bytes of `facts` with `per` bytes to a row: one pixel for each byte. It's kept until the bytes or the colours change."
map_image!(m::ByteMap, facts::ByteFacts, per::Int) = begin
  look = (per, colours.bg, colours.ink)
  m.made_by == Int(getpid()) || (m.image = Ptr{Skia.sk_image_t}(C_NULL); m.made_by = Int(getpid()))
  m.image != C_NULL && m.of !== nothing && m.of[1] === facts && m.of[2] == look && return m.image
  m.image == C_NULL || Skia.sk_image_unref(m.image)
  n = length(facts.data)
  rows = cld(n, per)
  inks = Dict{ByteKind,UInt32}()
  ink(k) = get!(inks, k) do
    c = map_colour(k)
    0xff000000 | UInt32(round(Int, 255c.r)) << 16 | UInt32(round(Int, 255c.g)) << 8 | UInt32(round(Int, 255c.b))
  end
  pixels = zeros(UInt32, per * rows)   # a pixel past the last byte is clear
  for j in 1:n
    pixels[j] = ink(facts.kinds[j])
  end
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(per), Int32(rows)))
  GC.@preserve info pixels begin
    data = Skia.sk_data_new_with_copy(pointer(pixels), UInt64(4 * per * rows))
    m.image = Skia.sk_image_new_raster_data(info, data, Csize_t(4per))
    Skia.sk_data_unref(data)
  end
  m.of = (facts, look)
  m.image
end

# Each pixel of the picture is a square of one colour, however big it's drawn
const MAP_SAMPLING = Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0), Skia.SK_FILTER_MODE_NEAREST, Skia.SK_MIPMAP_MODE_NONE)

"The bytes that the lines in the window show, as the places of the first and of the last, counted from 1"
shown_bytes(e) = begin
  items = e.layout
  isempty(items) && return (1, 1)
  g = byte_grid(e.buf.view)
  top = e.scroll.offset - page_top(e)
  lo = something(findfirst(it -> it.top + it.tall > top, items), length(items))
  hi = something(findlast(it -> it.top < top + e.scroll.viewport, items), lo)
  (g.row * (items[lo].first - 1) + 1, g.row * items[hi].last)
end

draw(ctx, size, ui::ConcreteRect, m::ByteMap) = begin
  e = editor(m)
  bytes_page(e.buf) || return
  facts = byte_facts(e)
  n = length(facts.data)
  n == 0 && return
  left, top, wide, room = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  per, cell = map_grid(n, wide, room)
  rows = cld(n, per)
  tall = min(rows * cell, room)
  m.box, m.per, m.rows = (left, top, wide, tall), per, rows
  image = map_image!(m, facts, per)
  image == C_NULL && return
  paint = Skia.sk_paint_new()
  from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(per), Float32(rows)))
  to = Ref(Skia.sk_rect_t(Float32(left), Float32(top), Float32(left + wide), Float32(top + tall)))
  Skia.sk_canvas_draw_image_rect(ctx, image, from, to, Ref(MAP_SAMPLING), paint, Skia.SRC_RECT_CONSTRAINT_FAST)
  Skia.sk_paint_delete(paint)
  # How far down the picture the row of byte `at` starts
  down(at) = top + tall * ((at - 1) ÷ per) / rows
  # A green bar beside the rows with a byte that changed since the last commit
  for r in facts.changed
    y1, y2 = down(first(r)), down(last(r)) + tall / rows
    rectangle(ctx, px(left - 5), px(y1), 2px, px(max(y2 - y1, 1.0)), background=RGBA(git_colour(:new), 0.9), border=0px)
  end
  # The box on the part that the window shows
  lo, hi = shown_bytes(e)
  y1, y2 = down(min(lo, n)), down(min(hi, n)) + tall / rows
  rounded_rectangle(ctx, px(left - 2), px(y1 - 1), px(wide + 4), px(max(y2 - y1, 3.0) + 2), 3px,
                    background=RGBA(colours.ink, 0.08), color=RGBA(colours.ink, 0.5), stroke_width=1)
end

"Show the part of the file that's at the point `pos` of the strip, in the middle of the window"
map_go!(m::ByteMap, pos) = begin
  e = editor(m)
  (bytes_page(e.buf) && m.rows > 0 && m.box[4] > 0 && !isempty(e.layout)) || return
  across = clamp((num(pos[2]) - m.box[2]) / m.box[4], 0.0, 1.0)
  at = min(floor(Int, across * m.rows), m.rows - 1) * m.per   # the bytes before the row at the point
  it = e.layout[clamp(at ÷ byte_grid(e.buf.view).row + 1, 1, length(e.layout))]
  s = e.scroll
  s.offset = clamp(it.top + page_top(e) - s.viewport / 2, 0px, max(0px, s.content_height - s.viewport))
  redraw_in!(e, 0)
  nothing
end

"What each kind of byte is called in the strip's tooltip, in the order that the tooltip lists them"
const KIND_NAMES = (ByteKind.letter => "Letters", ByteKind.digit => "Digits", ByteKind.mark => "Punctuation and other marks",
                    ByteKind.space => "Spaces and tabs", ByteKind.ending => "Ends of lines",
                    ByteKind.wide => "Characters of more than one byte, like é", ByteKind.control => "Control bytes",
                    ByteKind.null => "Bytes of 0", ByteKind.high => "Bytes over 127 that are part of no character")

"The byte of the strip `m` that's at the point `pos` of the window, counted from 1, when the file has `n` bytes"
map_byte(m::ByteMap, pos, n::Int) = begin
  (m.rows > 0 && m.box[3] > 0 && m.box[4] > 0) || return 1
  row = clamp(floor(Int, (num(pos[2]) - m.box[2]) / m.box[4] * m.rows), 0, m.rows - 1)
  col = clamp(floor(Int, (num(pos[1]) - m.box[1]) / m.box[3] * m.per), 0, m.per - 1)
  clamp(row * m.per + col + 1, 1, max(n, 1))
end

"""
What the strip's tooltip shows while the mouse is on byte `at`: what a dot is,
the colour of each kind of byte that the file has, the green bar when lines
changed, what the box is, and which byte the mouse is on.
"""
map_tip(m::ByteMap, facts::ByteFacts, at::Int) = begin
  (m.has === nothing || m.has[1] !== facts.kinds) && (m.has = (facts.kinds, Set(facts.kinds)))
  says(words) = label(words, 12px, color=TIP_INK)
  key(colour, words) = Row(Alignment.Center, child_gap=7px, Box(width(9px), height(9px), radius(2px), background(colour)), says(words))
  kinds = (key(map_colour(k), name) for (k, name) in KIND_NAMES if k in m.has[2])
  changed = isempty(facts.changed) ? () : (key(git_colour(:new), "Lines that changed since the last commit"),)
  Box(padding(10px, 8px), Column(Alignment.Start, child_gap=5px,
    says("Each dot is one byte of the file."),
    kinds..., changed...,
    says("The box is the part in the window."),
    says("The mouse is on byte $(counted(at)). Click to go there.")))
end

"Show the strip's tooltip at its left, level with the mouse"
map_tip!(m::ByteMap, w, pos) = begin
  e = editor(m)
  bytes_page(e.buf) || return
  facts = byte_facts(e)
  isempty(facts.data) && return
  show_tooltip!(w, map_tip(m, facts, map_byte(m, pos, length(facts.data))), px(m.box[1]), px(num(pos[2]) - 1), px(m.box[3]), 2px, placement=:left, gap=10px)
  nothing
end

onkey(m::ByteMap, ev::KeyPress{Keys.mouse_left}) = (m.grab = true; map_go!(m, ev.window.mouse); handled)
onkey(m::ByteMap, ::KeyRelease{Keys.mouse_left}) = (m.grab = false; handled)
onmouse(m::ByteMap, ev::MouseMove) = begin
  map_tip!(m, ev.window, ev.position)   # the mouse's next move takes a tooltip away, so each move shows it again
  m.grab && held(m, Keys.mouse_left) ? (map_go!(m, ev.position); handled) : (m.grab = false; nothing)
end
