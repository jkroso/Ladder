# A table that code gives, as a grid
#
# A value that Tables.jl calls a table, like a DataFrame, a list of named
# tuples or a named tuple of columns, shows in a `result` block or a `ui`
# block as a CSV file's table shows when it fills the window: the grid of
# csv_grid.jl, with its toolbar and its search, the numbers of its rows, its
# headings that sort the rows and show fewer, its row of totals, and its cells
# that you select and copy. It differs from a file's table in what code can
# say and a file can't:
#
#   - Each column has the kind of its values' type: numbers, days, yes or no,
#     or text. A file's column has the kind that its text looks like, so a
#     column of strings like "12" is a column of numbers in a file and of text
#     here. A column whose type says nothing of its kind, like one of Any,
#     has the kind that its text looks like, as a file's does.
#   - A cell shows its value as Julia has it: yes or no as a tick box, a
#     colour as a swatch beside its code, and missing and nothing as a faint
#     word. A table in a cell shows its size, like 3×2 DataFrame. Add a method
#     to `value_cell` to show a type of your own.
#   - It's only shown. The code makes it, so a key doesn't change it.
#
# In a page, it shows its first `TABLE_ROWS` rows, and the line under it shows
# the rest, and then the first ones only again. While it's taller than the
# window, its toolbar and its headings stay at the top of the window, and its
# row of totals at the foot, as a file's do. A total counts every row that the
# search and the headings keep, and not only the first ones that show.
#
# While a cell of the table is selected, the table takes the keys: see "the
# keys" in csv_grid.jl.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onscroll
@use "github.com/jkroso/UI.jl" px Box Row Column Icon width height Alignment radius background border SemanticUI describe carry! handled cursor ishovered MouseScroll redraw_in!
@use Colors: Colorant, hex
@use Dates
@use "./csv" => Csvs
@use "../base" exports...
@use "./sketch_view" exports...
@use "./csv_view" exports...
@use "./csv_grid" exports...
@use "./live_view" ValueTable
@use "../files/media_view" TABLE_ROWS

export value_cell, value_kind, MoreRows, more_rows, value_sheet!, table_need

"""
The kind of the values of the type `T` in a column, as csv.jl names a column's
kind: :number, :day, :yesno or :text. Missing and nothing don't count. It's
nothing for a type that says nothing of its kind, like Any, and for a number
whose text Ladder can't read as one, like a complex number.
"""
value_kind(T) = begin
  U = try Base.typesplit(Base.typesplit(T, Missing), Nothing) catch; T end
  U === Union{} ? nothing :
  U <: Bool ? :yesno :
  U <: Real ? :number :
  U <: Union{Dates.Date,Dates.DateTime} ? :day :
  U <: Union{AbstractString,Symbol,AbstractChar} ? :text : nothing
end

"Give the columns of `s` the kinds of the types `types` of their values, where a type says a kind"
typed!(s::FileSheet, types) = begin
  for (c, T) in enumerate(types)
    c <= length(s.kinds) || break
    kind = value_kind(T)
    kind === nothing && continue
    s.kinds[c] = kind
    c <= length(s.right) && (s.right[c] = kind == :number)
  end
  s
end

"The table that `v` shows, and what's chosen for it, made the first time that it shows"
value_sheet!(v::ValueTable) = begin
  v.table isa FileSheet && return v.table::FileSheet
  s = typed!(sheet_of(v.values, :value, nothing), v.types)
  s.most, s.toolbar = TABLE_ROWS, v.toolbar
  v.table = s
end

"""
How wide the table of `v` is with each column that shows as wide as its text
needs, or as a drag of its edge made it: its row numbers, its columns and the
line round it. A page that lets it be wider than its text gives it this much.
"""
table_need(v::ValueTable) = begin
  isempty(v.values.numbers) && return 0px
  s = value_sheet!(v)
  isempty(s.table.problem) || return 0px
  columns = sum((c in s.hidden ? 0px : get(s.chosen, c, s.natural[c]) for c in eachindex(s.natural)), init=0px)
  2SHEET_LINE + gutter_width(s.table.rows) + columns
end

current_sheet!(v::ValueTable, e) = value_sheet!(v)
sheet_edits(::ValueTable) = false
in_part(::ValueTable) = true

"""
The editor of the page that `node` is in, or nothing when it's in none, as a
node that the code made again is once its block shows the new one
"""
node_editor(node) = begin
  while node !== nothing && !(node isa Editor)
    node = getfield(node, :parent)
  end
  node
end

# When the code runs again, as while you drag a number, the table keeps what was chosen for it: its order, what
# its headings and its search keep, which columns show and how wide they are, the cells that are selected, and
# whether every row shows. Its rows are found again, since their values are new.
carry!(new::ValueTable, old::ValueTable) = begin
  new.whole = old.whole
  was = old.table
  was isa FileSheet || return nothing
  s = typed!(sheet_of(new.values, :value, was), new.types)
  s.sought = nothing
  new.table = s
  # The headings, the menus and the fields of the old table are the new one's
  for part in Iterators.flatten((values(s.parts), (s.finder, s.field, s.upto, s.input)))
    part === nothing && continue
    hasproperty(part, :of) && part.of === old && (part.of = new)
    getfield(part, :parent) === old && setfield!(part, :parent, new)
  end
  e = node_editor(old)
  e === nothing || (p = state_of(e, PickedGrid); p.grid === old && (p.grid = new))
  nothing
end

"""
Where the table of `v` is in its page, and how much of the page the window
shows: see `grid_window`. Until the table is drawn, and in a part of another
page, which doesn't scroll with the window, every row is made and nothing
stays at the top of the window.
"""
grid_window(v::ValueTable, e, s::FileSheet) =
  s.place === nothing || hosted(e) !== nothing ? (0px, 10_000_000px) : (e.scroll.offset - s.place::px, window_size(e)[2] - above_page(e))

# Where the table is drawn says how far down its page it is
framed!(v::ValueTable, f) = begin
  s = v.table
  s isa FileSheet || return nothing
  e = editor(v)
  hosted(e) === nothing || return nothing
  place = f.rect[2] + SHEET_LINE - above_page(e) + e.scroll.offset
  # The page above it changed, so the toolbar and the rows that are made move in the next frame
  (s.place === nothing || abs(s.place - place) > 0.5px) && redraw_in!(v, 0)
  s.place = place
  nothing
end

# A cell shows its value as Julia has it, when its type has a way to show it
cell_shows(v::ValueTable, s::FileSheet, r, c, room, face) = begin
  row = get(v.cells, r - 1, nothing)
  if row !== nothing && c <= length(row)
    node = Base.invokelatest(value_cell, row[c], face)
    node === nothing || return node
  end
  cell_label(shown_cell(s, r, c, room, face), face)
end

"""
What shows the value `x` in a cell of a table that code gives, in the face
`face`, or nothing to show it as text. Add a method to show a type of your own.
"""
value_cell(x, face) = nothing
value_cell(x::Bool, face) = Icon(x ? "check-square-fill" : "square", size=face.size, color=x ? colours.accent : colours.faint)
value_cell(::Missing, face) = cell_label("missing", Face(face, color=colours.faint))
value_cell(::Nothing, face) = cell_label("nothing", Face(face, color=colours.faint))
value_cell(c::Colorant, face) = Row(child_gap=6px, Alignment.Center,
  Box(width(12px), height(12px), radius(3px), background(c), border(1px, :solid, colours.line)),
  cell_label("#" * hex(c), face))

# Two fingers that move sideways, or the wheel with ⇧ held, scroll a wide table sideways. Their move up or down scrolls the page.
onscroll(v::ValueTable, ev::MouseScroll) = begin
  s = v.table
  (s isa FileSheet && ev.delta[1] != 0px) || return nothing
  s.across = clamp(s.across - 30ev.delta[1], 0px, max(0px, sum(s.widths, init=0px) - s.wide))
  ev.delta[2] == 0px ? handled : nothing
end

describe(v::ValueTable) = begin
  e = editor(v)
  v.size = body(e).size * 0.76
  isempty(v.values.numbers) && return Box(width(grow=grow), height(v.size * 2.1), Alignment.Center, label("The table has no columns.", v.size, color=colours.dim))
  s = value_sheet!(v)
  s.most, s.toolbar = v.whole ? typemax(Int) : TABLE_ROWS, v.toolbar
  # Cells stay selected while the table has the keys
  s.pick === nothing || page_grid(e) === v || (s.pick = nothing)
  frame = sheet_view(v, e, _ -> nothing)
  frame === nothing && return Box(width(grow=grow), height(v.size * 2.1), Alignment.Center, label(s.table.problem, v.size, color=colours.dim))
  more = !isempty(more_rows(v)[1]) || !isempty(more_rows(v)[2])
  Column(width(grow=grow), Alignment.Start, name="Value table", frame, (more ? (block_part!(() -> MoreRows(of=v), v, :more),) : ())...)
end

cursor(::ValueTable) = :arrow

"The line under a table that code gives, while it has more rows than show: a click shows them all, or only the first ones again"
@def mutable struct MoreRows <: SemanticUI
  of::Any = nothing
end

"""
What the line under the table of `v` says, and what it says after that in
fainter words. Both are "" when every row shows and there's nothing to say.
"""
more_rows(v::ValueTable) = begin
  s = v.table::FileSheet
  n = length(s.found)
  cut = s.table.more ? "The table has more rows than Ladder shows." : ""
  rest = n - s.most
  rest > 0 && return ("and $(s.table.more ? "more than " : "")$(commas(rest)) more row$(rest == 1 ? "" : "s")", "")
  v.whole && n > TABLE_ROWS ? ("Show the first $TABLE_ROWS rows only", cut) : ("", cut)
end

describe(m::MoreRows) = begin
  v = m.of
  words, after = more_rows(v)
  Row(width(grow=grow), height(v.size * 2.1), Alignment.Center, child_gap=v.size * 0.8, clip=true,
    (isempty(words) ? () : (Box(label(words, v.size, color=ishovered(m) ? colours.accent : colours.dim)),))...,
    (isempty(after) ? () : (Box(label(after, v.size, color=colours.faint)),))...)
end

cursor(m::MoreRows) = isempty(more_rows(m.of)[1]) ? :arrow : :hand

# A click on the line under the table shows every row, or only the first ones again. When rows go, the line stays under the mouse.
onkey(m::MoreRows, ::KeyPress{Keys.mouse_left}) = begin
  v = m.of
  isempty(more_rows(v)[1]) && return nothing
  s = v.table::FileSheet
  before = length(shown_rows(s))
  v.whole = !v.whole
  s.most = v.whole ? typemax(Int) : TABLE_ROWS
  e = editor(v)
  v.whole || (e.scroll.offset = max(0px, e.scroll.offset - ROW_H * (before - length(shown_rows(s)))))
  handled
end
