# What a row of a sheet came to, all of it, in a card
#
# A row of a sheet shows what it came to in a chip of no more than 48
# characters. When the chip shows only a part of the value, or the value is a
# named tuple, a click on the chip shows all of it in a card under the chip.
#
# The card is a tree of the value. Its first row is the whole value, with the
# row's name. Under it is a row for each field of a named tuple or of a
# struct, each item of a tuple, a list or a set, and each key of a dictionary,
# a step in from the row of what holds it. A row whose value holds more has an
# arrow, and a click on the row opens it or closes it. ⌥-click opens or closes
# everything in it too. A closed one shows what it holds on its row, as much
# as the row has room for. An open one says how many fields, items or keys it
# has. At first the tree is open as far as about VALUE_ROWS rows go. A value
# with more than MOST_TREE_PARTS parts shows the first of them, then how many more
# there are.
#
# A number, a string, a date and the like show as the sheet shows them, as
# one piece. So does a value of any type that has no fields.
#
# A click outside the card, or Escape, closes it. While it shows, it follows
# the row: when the row comes to a new value, the card shows that one. A drag
# along the chip of a row changes the number of the row, but only of a row that
# is one number, like `16m`, and such a row's chip has room for all of it. So a
# chip that opens a card has no number to drag.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow px Box Column Row Scroll Text width height GrowType Alignment radius SemanticUI WrapMode describe reuse! window_of handled rect ishovered cursor popup! hide_tooltip! Bubble Icon click_starts! click_ends!
@use Colors: RGBA
@use Dates: Dates
@use "../blocks/sheet" shown parts
@use "../base" exports...
@use "../blocks/sheet_view" exports...

export VALUE_CARD, VALUE_ROWS, VALUE_CHARS, MOST_TREE_PARTS, ValueRow, ValueTree, ValueLine, show_value!, one_piece, part_count,
       tree_parts, value_peek, tree_words, plant_value!, tree_rows, value_row_h, toggle_value!

const VALUE_CARD = :value_card   # the key of the card
const VALUE_ROWS = 16            # rows that the card shows before it scrolls, and about as many as it opens at first
const VALUE_CHARS = 72           # characters that a row of the card shows at most
const MOST_TREE_PARTS = 200           # parts of one value that the card shows
const MOST_TREE_ROWS = 2000           # rows that the tree has at most, however much of it is open
const VALUE_STEP = 14            # px that each level of the tree is in from the one that holds it, before the page is zoomed
const VALUE_ARROW = 14           # px of room for the arrow of a value that holds more, before the page is zoomed

"What a field that has no value yet holds"
struct Undefined end
const UNDEFINED = Undefined()

# --- the parts of a value ---------------------------------------------------------------------

const COLLECTION = Union{Tuple,NamedTuple,AbstractArray,AbstractDict,AbstractSet}

"True for a value that shows as one piece, with no parts that the tree opens"
one_piece(@nospecialize(v)) =
  v isa Union{Number,AbstractString,AbstractChar,Symbol,Nothing,Missing,Undefined,Function,Type,Module,Enum,Regex,Dates.TimeType,Dates.Period} ||
  (!(v isa COLLECTION) && fieldcount(typeof(v)) == 0)

"How many parts `v` has: fields, items or keys. A value that shows as one piece has none."
part_count(@nospecialize(v)) = one_piece(v) ? 0 : v isa COLLECTION ? length(v) : fieldcount(typeof(v))

"The parts of `v`, as far as MOST_TREE_PARTS: the name, key or place of each, with its value"
tree_parts(v::NamedTuple) = Pair{String,Any}[string(k) => v[k] for k in first(keys(v), MOST_TREE_PARTS)]
tree_parts(v::Tuple) = Pair{String,Any}[string(i) => v[i] for i in 1:min(length(v), MOST_TREE_PARTS)]
tree_parts(v::AbstractDict) = Pair{String,Any}[tree_key(k) => x for (k, x) in Iterators.take(v, MOST_TREE_PARTS)]
tree_parts(v::AbstractSet) = Pair{String,Any}["" => x for x in Iterators.take(v, MOST_TREE_PARTS)]
tree_parts(v::AbstractArray) = Pair{String,Any}[tree_place(i) => v[i] for i in Iterators.take(keys(v), MOST_TREE_PARTS)]
tree_parts(v) = one_piece(v) ? Pair{String,Any}[] :
  Pair{String,Any}[string(f) => (isdefined(v, f) ? getfield(v, f) : UNDEFINED) for f in first(fieldnames(typeof(v)), MOST_TREE_PARTS)]

"A key of a dictionary as the tree shows it: a string in its quotes, and a symbol with its colon"
tree_key(k::AbstractString) = repr(k)
tree_key(k::Symbol) = repr(k)
tree_key(k) = as_one_line(k)

"The place of an item in a list, counted from 1 as Julia counts, or in a table as its row and its column"
tree_place(i::Integer) = string(i)
tree_place(i::CartesianIndex) = join(Tuple(i), ", ")
tree_place(i) = string(i)

"`v` as the sheet shows it, on one line"
as_one_line(@nospecialize(v)) = begin
  v isa Undefined && return "#undef"
  s = v isa AbstractString ? repr(v) : v === nothing ? "nothing" : Base.invokelatest(shown, v)
  replace(s, r"\s*\n\s*" => " ")
end

"`s` no longer than `room` characters. A longer one stops with an …"
tree_cut(s::AbstractString, room::Int) = length(s) <= room ? s : first(s, max(1, room - 1)) * "…"

"What goes round the parts of `v` when it's written out: the start and the end"
tree_brackets(v::NamedTuple) = ("(", ")")
tree_brackets(v::Tuple) = ("(", ")")
tree_brackets(v::AbstractArray) = ("[", "]")
tree_brackets(v::AbstractDict) = ("$(nameof(typeof(v)))(", ")")
tree_brackets(v::AbstractSet) = ("$(nameof(typeof(v)))([", "])")
tree_brackets(v) = ("$(nameof(typeof(v)))(", ")")

"How many parts `v` has, in words: 3 fields, 22 items or 1 key"
parts_in_words(v) = begin
  n = part_count(v)
  kind = v isa AbstractDict ? "key" : v isa Union{NamedTuple,Tuple,AbstractArray,AbstractSet} ? (v isa NamedTuple ? "field" : "item") : "field"
  v isa AbstractArray && ndims(v) > 1 && return join(size(v), "×")
  "$(commas(n)) $kind$(n == 1 ? "" : "s")"
end

"What `x` shows as in a closed value that holds it: a value that holds more in short, and anything else no longer than 40 characters"
tree_brief(@nospecialize(x)) = begin
  part_count(x) == 0 && !one_piece(x) && return join(tree_brackets(x))
  one_piece(x) ? tree_cut(as_one_line(x), 40) : join(tree_brackets(x), "…")
end

"""
What a closed value holds, on one line of no more than `room` characters, as
far as there's room. The end says how many more there are.
"""
value_peek(v, room::Int) = begin
  start, stop = tree_brackets(v)
  n = part_count(v)
  named = !(v isa Union{Tuple,AbstractArray,AbstractSet})
  joint = v isa AbstractDict ? " => " : " = "
  shown_parts = String[]
  used = length(start) + length(stop)
  for (key, x) in tree_parts(v)
    part = (named ? key * joint : "") * tree_brief(x)
    left = n - length(shown_parts) - 1   # how many come after this one
    more = left > 0 ? length(", … $(commas(left)) more") : 0
    !isempty(shown_parts) && used + 2 + length(part) + more > room && break
    used += (isempty(shown_parts) ? 0 : 2) + length(part)
    push!(shown_parts, part)
  end
  left = n - length(shown_parts)
  inside = join(shown_parts, ", ") * (left > 0 ? (isempty(shown_parts) ? "" : ", ") * "… $(commas(left)) more" : "")
  tree_cut(start * inside * stop, room)
end

# --- the tree ---------------------------------------------------------------------------------

"""
A row of the tree of a value: how many steps in it is, its field's name, key
or place, its value, and where it is in the tree, as the place of each part on
the way to it from the top. The row after the last part that shows of a value
with more than MOST_TREE_PARTS parts has `more`, how many more parts there are.
"""
struct ValueRow
  depth::Int
  key::String
  value::Any
  path::Vector{Int}
  more::Int
end

"The card's tree of what the row of the chip `chip` came to"
@def mutable struct ValueTree <: SemanticUI
  chip::Any = nothing                                  # the ValueChip whose value it shows
  value::Any = nothing                                 # the value that it shows: the chip's, or the last one it had
  open::Set{Vector{Int}} = Set{Vector{Int}}()          # the places of the values that are open
  rows::Vector{ValueRow} = ValueRow[]                  # the rows that show, worked out again on each frame
  words::Vector{Tuple{String,String,Any}} = Tuple{String,String,Any}[]   # the key, the value's text and its colour, for each row
  lines::Vector{Any} = Any[]                           # a node for each row, kept from frame to frame
  scroll::Any = nothing
end

"A row of the card's tree, as its place in the tree's rows. It's kept from frame to frame."
@def mutable struct ValueLine <: SemanticUI
  tree::Any = nothing
  k::Int = 0
end

"The name of the row of the chip `c`, or \"\" for a row with none"
chip_row_name(c) = String(strip(parts(c.line)[1]))

"The value that the tree shows: what the chip's row came to, or the last value it had while it comes to none"
tree_value(t::ValueTree) = begin
  v = t.chip.result.value
  v === nothing || (t.value = v)
  t.value
end

"""
Open the value of `t` as far as about VALUE_ROWS rows go. The whole value is
always open. Then each level opens as a whole while there's room for all of it.
"""
plant_value!(t::ValueTree) = begin
  empty!(t.open)
  v = tree_value(t)
  part_count(v) > 0 || return t
  push!(t.open, Int[])
  count = 1 + min(part_count(v), MOST_TREE_PARTS)
  level = Tuple{Vector{Int},Any}[(Int[], v)]
  while true
    next = Tuple{Vector{Int},Any}[([p; k], x) for (p, y) in level for (k, (_, x)) in enumerate(tree_parts(y)) if part_count(x) > 0]
    isempty(next) && break
    n = sum(((_, x),) -> min(part_count(x), MOST_TREE_PARTS), next)
    count + n > VALUE_ROWS && break
    foreach(((p, _),) -> push!(t.open, p), next)
    count += n
    level = next
  end
  t
end

"The rows that show: the whole value first, and under each value that's open, the rows of its parts"
tree_rows(t::ValueTree) = begin
  rows = ValueRow[]
  add!(depth, key, v, path) = begin
    length(rows) >= MOST_TREE_ROWS && return
    push!(rows, ValueRow(depth, key, v, path, 0))
    (part_count(v) > 0 && path in t.open) || return
    ps = tree_parts(v)
    for (k, (name, x)) in enumerate(ps)
      add!(depth + 1, name, x, [path; k])
    end
    n = part_count(v)
    n > length(ps) && length(rows) < MOST_TREE_ROWS && push!(rows, ValueRow(depth + 1, "", nothing, [path; 0], n - length(ps)))
  end
  add!(0, chip_row_name(t.chip), tree_value(t), Int[])
  rows
end

"True when row `i` of the tree is a value that holds more and is open"
value_opened(t::ValueTree, i) = (row = t.rows[i]; part_count(row.value) > 0 && row.path in t.open)

"""
Open row `i` if it's closed, or close it. With `all`, everything in it opens
or closes with it, as far as six levels in.
"""
toggle_value!(t::ValueTree, i; all=false) = begin
  row = t.rows[i]
  part_count(row.value) > 0 || return t
  shut = row.path in t.open
  set!(p) = shut ? delete!(t.open, p) : push!(t.open, p)
  each(v, path, depth) = begin
    set!(path)
    depth > 0 || return
    for (k, (_, x)) in enumerate(tree_parts(v))
      part_count(x) > 0 && each(x, [path; k], depth - 1)
    end
  end
  all ? each(row.value, row.path, 6) : set!(row.path)
  t
end

"The face of the card's text: the sheet's font, at the size of the sheet's text, in `colour`"
value_face(t::ValueTree, colour=colours.ink) = Face(SHEET_FONT, SHEET_WEIGHT, t.chip.size, colour, false)

"How far apart the rows of the tree are"
value_row_h(t::ValueTree) = t.chip.size * 1.6

"The colour of the text of a value that shows as one piece"
value_colour(@nospecialize(v)) =
  v isa Bool || v === nothing || v isa Missing || v isa Symbol || v isa Undefined ? colours.keyword :
  v isa Number ? colours.number : v isa Union{AbstractString,AbstractChar} ? colours.string : colours.ink

"""
The words of row `i` of the tree: its key, its value's text and that text's
colour. A row has no more than VALUE_CHARS characters, less one for each step
in that it is.
"""
tree_words(t::ValueTree, i) = begin
  row = t.rows[i]
  row.more > 0 && return ("", "… $(commas(row.more)) more", colours.faint)
  key = isempty(row.key) ? "" : row.key * ": "
  room = max(12, VALUE_CHARS - 2row.depth - length(key))
  v = row.value
  text, colour = one_piece(v) ? (tree_cut(as_one_line(v), room), value_colour(v)) :
                 part_count(v) == 0 ? (join(tree_brackets(v)), colours.dim) :
                 value_opened(t, i) ? (join(tree_brackets(v), parts_in_words(v)), colours.dim) :
                                      (value_peek(v, room), colours.dim)
  (key, text, colour)
end

"Words of the tree, in `colour`"
tree_text(t::ValueTree, s, colour) = Box(height(grow=grow), Alignment.Center,
  Text(String(s), size=t.chip.size, family=SHEET_FONT, subfamily=SHEET_WEIGHT, color=colour, wrap=WrapMode.none))

describe(t::ValueTree) = begin
  t.rows = tree_rows(t)
  n = length(t.rows)
  t.words = Tuple{String,String,Any}[tree_words(t, i) for i in 1:n]
  while length(t.lines) < n; push!(t.lines, ValueLine(tree=t, k=length(t.lines) + 1)) end
  z = t.chip.zoom
  h = value_row_h(t)
  # The font is monospaced, so the widest row is the one with the most characters
  wide = measure(value_face(t), "0")
  pad = 6px * z
  # Each row has `pad` at its two ends, and the card has as much round the rows. A whole pixel more, so a row that just fits isn't cut.
  w = maximum(i -> (VALUE_STEP * t.rows[i].depth + VALUE_ARROW) * z + wide * (length(t.words[i][1]) + length(t.words[i][2])), 1:n) + 2pad + 1px
  t.scroll === nothing && (t.scroll = Scroll(width(grow=grow)))
  # Half a row at the bottom says that the tree goes on
  t.scroll.height = height(n <= VALUE_ROWS ? n * h : VALUE_ROWS * h - h / 2)
  Box(width(w + 2pad), padding(pad, pad), reuse!(t.scroll, Column(width(grow=grow), Alignment.Start, t.lines[1:n]...)))
end

describe(l::ValueLine) = begin
  t = l.tree
  l.k <= length(t.rows) || return Box(height(0px))
  row = t.rows[l.k]
  key, text, colour = t.words[l.k]
  z = t.chip.zoom
  holds = part_count(row.value) > 0
  arrow = holds ? Icon(value_opened(t, l.k) ? "chevron-down" : "chevron-right", size=10px * z, color=colours.dim) : Box()
  keyed = isempty(key) ? () :
          row.depth == 0 ? (tree_text(t, key, colours.ink),) :
          (tree_text(t, String(chop(key, tail=2)), row.value isa Undefined || isdigit(first(key)) ? colours.faint : colours.call), tree_text(t, ": ", colours.dim))
  Row(width(grow=grow), height(value_row_h(t)), Alignment.Center, padding(6px * z, 0px), radius(4px * z),
      background(holds && ishovered(l) ? colours.hover : clear), clip=true,
    Box(width(VALUE_STEP * row.depth * z)), Box(width(VALUE_ARROW * z), height(grow=grow), Alignment.Center, arrow),
    keyed..., tree_text(t, text, colour))
end

cursor(l::ValueLine) = l.k <= length(l.tree.rows) && part_count(l.tree.rows[l.k].value) > 0 ? :hand : :arrow

# A click on a value that holds more opens it or closes it, and with ⌥ it opens or closes everything in it too.
# A row of a tree acts on the press, as a row of a JSON file's tree does.
onkey(l::ValueLine, ev::KeyPress{Keys.mouse_left}) = begin
  t = l.tree
  l.k <= length(t.rows) && toggle_value!(t, l.k, all=only_held(ev, Keys.opt))
  handled
end

# --- the chip and its card --------------------------------------------------------------------

"Show what the row of the chip `c` came to, all of it, in a card under the chip, in the window `w`"
show_value!(c::ValueChip, w) = begin
  hide_tooltip!(w)
  th = component_theme(c.zoom)
  tree = plant_value!(ValueTree(chip=c))
  card = Bubble(content=tree, target=c, placement=:bottom, fill=th.surface, line=th.line, corner=8px,
                shade=shadow(0, 6, 24, RGBA(0, 0, 0, 0.18)))
  popup!(w, card; anchor=c, placement=:bottom, gap=8px, key=VALUE_CARD, theme=th)
  handled
end

cursor(::ValueChip) = :hand

# A click with a key held, like ⌥, goes on to the page. A chip acts when the button comes up, as a button does.
onkey(c::ValueChip, ev::KeyPress{Keys.mouse_left}) = unmodified(ev) ? (click_starts!(c, ev); handled) : nothing
onkey(c::ValueChip, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> show_value!(c, ev.window), c, ev)
