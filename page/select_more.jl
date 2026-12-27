# A selection that grows: ⌘A selects a little more each time, and Esc steps back

@use "github.com/jkroso/Prospects.jl" @def
@use "../markdown" Kind indented_code
@use "../base" exports...

export GrownSelection, grown_spans, select_more!, select_less!

# --- a selection that grows ------------------------------------------------------------------
#
# ⌘A selects a little more of the page each time it's pressed. From a caret in
# a line of a list, that's the words of the line, then the line with all that's
# indented under it, then the item that it's under with all of that item's,
# and so on out to the whole list. After the list comes the section that it's
# in, from the section's heading to the next heading of the same size, then
# the section that the section is in, and last the whole page.
#
# Other lines start the same way and join in where they fit:
#
# - A paragraph or a heading: its words, then its section.
# - A line of a block of code: the line, then the code of the block.
# - A cell of a table or of a sheet: the cell's words, then the table.
# - A block that the caret is on as a whole, like a diagram: the section that
#   it's in, since the block is selected already.
#
# A step that would select what's selected already is left out, so each
# press selects more, until the whole page is selected. A selection that's
# there before the first press grows from where it is.
#
# Esc steps back: each press puts back what was selected before the last ⌘A,
# and the last one puts the caret back where it was. A click, an arrow key or
# a change to the text ends it, and Esc then does what it does at any other
# time.
#
# The steps are the page's own selection, so ⌘C, ⌘X, ⌫ and typing work on them
# as on any selected text. Select All in the page's menu still selects the
# whole page at once, and so does ⌘A in a small field, like the words that you
# type to an agent.

"""
What ⌘A has grown the selection of a window's page from. `from` has the two
ends of each selection that a press grew, the oldest first, and whether the
page had no caret then. `at` says which page and which selection the last
press left: the buffer, its version, and the two ends. When the page's
selection is another one, something else moved it, and `from` is out of date.
"""
@def mutable struct GrownSelection
  from::Vector{Tuple{Pos,Pos,Bool}} = Tuple{Pos,Pos,Bool}[]
  at::Tuple{UInt,Int,Pos,Pos} = (UInt(0), -1, (0, 0), (0, 0))
end

"The selection of `b`, as `GrownSelection` keeps it"
selection_key(b::Buffer) = (objectid(b), b.version, b.anchor, b.caret)

"""
The parts of the page `b` around line `i` that ⌘A selects in turn, each with
its two ends, and each inside the next: see "a selection that grows". `col`
is the caret's column, which says which cell of a table's row comes first.
None of them reaches past lines `s` to `t`, which are the last of them.
"""
grown_spans(b::Buffer, i::Int, col::Int=0, s::Int=1, t::Int=length(b.lines)) = begin
  ks = kinds(b)
  out = Tuple{Pos,Pos}[]
  # Each one holds the one before it, and is more than it
  add!(lo::Pos, hi::Pos) = begin
    (s <= lo[1] && hi[1] <= t && lo < hi) || return out
    (isempty(out) || (lo <= out[end][1] && out[end][2] <= hi && (lo, hi) != out[end])) && push!(out, (lo, hi))
    out
  end
  # The words of a line start after its indent and its markup, like the dash of a list item
  words(j) = (j, ks[j].kind == Kind.code ? leading(b.lines[j]) : min(ks[j].prefix, length(b.lines[j])))
  # Lines `a` to `z`. One line alone is its words, so a list item with nothing under it isn't a step of its own.
  add!(a::Int, z::Int) = add!(a == z ? words(a) : (a, 0), line_end(b, z))
  markdown = b.view == :markdown
  k = ks[i].kind
  blank(j) = ks[j].kind == Kind.blank
  listed(j) = ks[j].kind in (Kind.bullet, Kind.ordered, Kind.todo)
  coded(j) = markdown && ks[j].kind in (Kind.fence, Kind.code)
  # A block of code counts as one line of a list: it's as far in as the line that opens it
  opener(j) = coded(j) ? codeblock(b, j)[1] : j
  closer(j) = coded(j) ? codeblock(b, j)[2] : j
  depth(j) = leading(b.lines[j])
  top = i   # the first line of the block that line `i` is in
  whole = rich(b) ? part(b, i) : nothing
  if !markdown
    # A file of code or of plain text: the line, the lines round it up to an empty line, then the file
    add!(i, i)
    bare(j) = isempty(strip(b.lines[j]))
    a = z = i
    while a > s && !bare(a - 1); a -= 1 end
    while z < t && !bare(z + 1); z += 1 end
    bare(i) || add!(a, z)
  elseif k in (Kind.fence, Kind.code)
    a, z = codeblock(b, i)
    top = a
    closed = z > a && ks[z].kind == Kind.fence
    # Code that's indented has no lines that open and close it, so each line of the block is code
    spaced = indented_code(ks[i])
    inside = spaced || (a < i && (i < z || !closed))
    cell = inside ? cellat(b, (i, col)) : nothing
    cell === nothing ? inside && add!(i, i) : add!((i, cell.lo), (i, cell.limit))
    # The code of the block, without the two lines that open and close it
    spaced ? add!((a, b.plain ? 0 : ks[a].prefix), line_end(b, z)) : inside && add!(a + 1, closed ? z - 1 : z)
    # In rich text those two lines don't show, so the whole block is a step only when it shows as one thing, like a diagram
    !spaced && (b.plain || whole !== nothing) && add!(a, z)
  elseif whole !== nothing
    # A part that shows as one thing, like a picture or a line across the page
    add!(whole...)
  elseif k == Kind.table
    cell = cellat(b, (i, col))
    cell === nothing ? add!(i, i) : add!((i, cell.lo), (i, cell.limit))
    run = table(b, i)
    run === nothing || (top = run[1]; add!(run...))
  elseif k in (Kind.paragraph, Kind.blockquote)
    add!(i, i)
    # The lines of the paragraph or of the quote
    a = z = i
    while a > s && ks[a-1].kind == k; a -= 1 end
    while z < t && ks[z+1].kind == k; z += 1 end
    top = a
    add!(a, z)
  elseif k != Kind.blank
    add!(i, i)
  end
  if markdown && k != Kind.heading && !blank(i)
    # The list item with what's indented under it, then each item that it's under
    j = top
    while true
      d = depth(j)
      if listed(j)
        z = n = j
        while (n += 1) <= t
          blank(n) && continue
          (ks[n].kind != Kind.heading && depth(n) > d) || break
          z = n = closer(n)
        end
        add!(j, z)
      end
      d > 0 || break
      up = j - 1
      while up >= s
        blank(up) && (up -= 1; continue)
        up = opener(up)
        (ks[up].kind != Kind.heading && depth(up) >= d) || break
        up -= 1
      end
      (up >= s && listed(up)) || break
      j = up
    end
    if listed(j)
      # Then the whole list: the items that are as far in as this one, with the lines under each of them
      d = depth(j)
      member(n) = ks[n].kind != Kind.heading && (depth(n) > d || (listed(n) && depth(n) == d))
      a = z = j
      while true
        up = a - 1
        while up >= s && blank(up); up -= 1 end
        (up >= s && member(opener(up))) || break
        a = opener(up)
      end
      while true
        down = z + 1
        while down <= t && blank(down); down += 1 end
        (down <= t && member(down)) || break
        z = closer(down)
      end
      add!(a, z)
    end
  end
  if markdown
    # The section that the line is in, then each section that the section is in
    h = i
    while h >= s && ks[h].kind != Kind.heading; h -= 1 end
    while h >= s
      level = ks[h].level
      z = h
      while z < t && !(ks[z+1].kind == Kind.heading && ks[z+1].level <= level); z += 1 end
      while z > h && blank(z); z -= 1 end
      add!(h, z)
      h -= 1
      while h >= s && !(ks[h].kind == Kind.heading && ks[h].level < level); h -= 1 end
    end
  end
  s <= t && add!((s, 0), line_end(b, t))
  out
end

"How many spaces and tabs start `line`"
leading(line::AbstractString) = length(line) - length(lstrip(line))

"""
Select a little more of the page of `e` than is selected now: see "a
selection that grows". A page with no caret has nowhere to grow from, so all
of it is selected. It's true when the selection changed.
"""
select_more!(e) = begin
  b = e.buf
  isempty(b.lines) && return false
  grown = state_of(e, GrownSelection)
  grown.at == selection_key(b) || empty!(grown.from)
  was = (b.anchor, b.caret, b.reading)
  # In a part of another page, the last step is all of the part
  s, t = hosted(e) === nothing ? (1, length(b.lines)) : shown_span(e)
  # A part that the caret is on as a whole, like a diagram, is selected already, so the first step is what it's in
  run = picked(b)
  lo, hi = run === nothing ? minmax(b.anchor, b.caret) : ((run[1], 0), line_end(b, run[2]))
  spans = caretless(b) ? [((s, 0), line_end(b, t))] : grown_spans(b, clamp(lo[1], s, t), lo[2], s, t)
  n = findfirst(((a, z),) -> caretless(b) || (a <= lo && hi <= z && (a, z) != (lo, hi)), spans)
  n === nothing && return false
  b.reading = false   # a selection shows the caret's end of it
  b.anchor, b.caret = spans[n]
  push!(grown.from, was)
  grown.at = selection_key(b)
  true
end

"""
Put back what was selected in the page of `e` before the last ⌘A that grew
the selection, as Esc does. It's false when the selection isn't one that ⌘A
grew, or when something has moved it since.
"""
select_less!(e) = begin
  b = e.buf
  grown = state_of(e, GrownSelection)
  (grown.at == selection_key(b) && !isempty(grown.from)) || return false
  b.anchor, b.caret, b.reading = pop!(grown.from)
  # A page that had no caret has none again: the caret is back where it stood, so `caret_back!` leaves it hidden
  b.reading && (b.stood = b.caret)
  grown.at = selection_key(b)
  true
end
