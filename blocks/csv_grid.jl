# A table that fills the window: a grid
#
# A CSV file, a table of a database and the values of a JSON file show as a
# table of rows when they fill the window. That table is a grid, as a
# spreadsheet's is, with more than a table in a page has:
#
#   - A toolbar over the headings. Its search field shows only the rows that
#     have each of its words in their cells. It says how many cells are
#     selected, and how many of them have something in them. When they hold
#     numbers, it says their sum, their average, the smallest and the
#     largest. Reset shows every row and column again, in the file's order,
#     with each column as wide as its text needs. Columns lists the columns,
#     and a click on one hides it or shows it.
#   - The number of each row in the file, down the left. It stays at the left
#     while the table scrolls sideways.
#   - A row of totals under the rows, which stays at the foot of the window
#     while the rows go on under it. A column of numbers says its sum at
#     first. A click on a total chooses another: the average, the smallest,
#     the largest, how many cells have something, or none. A total counts the
#     rows that show.
#   - A click selects a cell. ⇧ and a click, or a drag, selects every cell
#     from the one that was selected first to that one. A click on a row's
#     number selects the row, and a drag down the numbers selects rows. The
#     arrow keys move the selection, and ⇧ with them makes it bigger. ⌘ with
#     an arrow goes to the first or the last row or column. Home and End go to
#     the ends of the row, and with ⌘ to the ends of the table. Tab goes right,
#     and from the end of a row to the start of the next. ⇧Tab goes back. ⌘A
#     selects every cell. Esc selects only the cell that the selection ends
#     at, and then nothing.
#   - ⌘C copies the cells that are selected, one row to a line with a tab
#     between two cells, as a spreadsheet copies them.
#   - In a table that changes its file, what's typed goes in the cell that's
#     selected in place of its text. Return or two clicks open the cell's
#     field with the caret after its text. See "changing a CSV file" in
#     csv_view.jl for the field. Delete takes the text out of the cells that
#     are selected. When their rows are empty already, Delete takes the rows
#     away. ⌘X copies the cells and then takes their text out. ⌘V pastes
#     what was copied from the cell that's selected on: one row to a line, and
#     a tab between two cells. One value pasted over several cells goes in
#     each of them. Rows pasted past the last row are new rows, when the table
#     shows every row in the file's order. ⌘D copies the top row of the
#     selection down over the rest. Each of these is one change, which ⌘Z
#     takes back. A right-click on a selection of several rows offers to
#     delete them all.
#   - A drag of the right edge of a heading makes its column wider or
#     narrower. Two clicks on the edge make it as wide as its text needs.
#
# The search, the hidden columns, the widths and the totals that are chosen
# are the table's while its file is open. They aren't written in the file.

@use "github.com/jkroso/Prospects.jl" @def
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe carry! detach! window_of focus onblur with_theme handled draw paint_key ui hittest rect popup! close_popup! ishovered cursor MouseScroll Icon WrapMode clipboard! clipboard click_starts! click_ends! popups show_tooltip!
@use "./chart" => Charts
@use "./csv" => Csvs
@use "../files/database" => Databases
@use "../pasteboard" => Pasteboard
@use "../base" exports...
@use "./sketch_view" exports...
@use "./csv_view" exports...
# Other files have functions with these names, so they aren't in csv_view.jl's exports
@use "./csv_view" narrowed keep! hold! row_at column_at add_row!

export sheet_view, cell_layer, SheetTools, GridButton, SheetColumns, ColumnTick, SheetTotal, SheetEdge, GUTTER_PAD, HEAD_EDGE_W,
       LEAST_COLUMN, SEARCH_W, TOTAL_WORDS, gutter_width, pick_cells, pick_rows, place_in, pick_said, total_kind, total_choices,
       total_text, total_figure, marked_figure, grid_key!, grid_typed!, move_pick!, pick_all!, copy_cells!, cut_cells!, paste_cells!, clear_cells!, delete_cells!,
       fill_down!, put_cells!, delete_rows!, reset_view!, changed_view, show_or_hide!, pasted_block, columns_open, rows_menu,
       grid_window, cell_shows, framed!, in_part, PickedGrid, took_keys!, page_grid, SheetShift, shift_columns!, more_columns, column_starts, most_across

const GUTTER_PAD = 10px    # on each side of a row's number
const HEAD_EDGE_W = 8px         # how wide the edge of a heading that a drag moves is
const LEAST_COLUMN = 40px  # the narrowest a drag makes a column
const SEARCH_W = 220px     # how wide the search field of the toolbar is
const BUTTON_H = 28px      # how tall the buttons and the search field of the toolbar are
push!(BLOCK_ICONS, "chevron-left", "chevron-right")

"The face of a row's number at the left of the table, or of one whose row is selected with `on`"
gutter_face(on=false) = Face(SHEET_FONT, SHEET_WEIGHT, 11px, on ? colours.ink : colours.faint, false)

"How wide the column of row numbers is for a table with the rows `rows`: room for the longest number"
gutter_width(rows) = max(40px, measure(gutter_face(), string(max(row_total(rows), 1))) + 2GUTTER_PAD)

"""
The table of the CSV file that `v` shows, or nothing when the file has no
table. It's as wide as the page and as tall as all the rows that show, but only
the rows in the window are made. The toolbar and the headings stay at the top
of the window while the page is scrolled down the table, and the row of totals
stays at its foot. `note(words)` adds to what the top bar says of the file.
"""
sheet_view(v, e, note) = begin
  s = current_sheet!(v, e)
  isempty(s.table.problem) || return nothing
  # What the fields of a heading's menu hold is what its column keeps, as it's typed
  c = s.asking
  if c > 0 && s.field isa MenuField
    ranged(s, c) ? hold!(s, c, cell_text(s.field), s.upto isa MenuField ? cell_text(s.upto) : "") :
      values_of(s, c) === nothing && keep!(s, c, cell_text(s.field))
  end
  # And what the search field holds is what the rows must have
  s.finder isa SearchField && (s.search = String(strip(cell_text(s.finder))))
  sheet_rows!(e, s)
  found = shown_rows(s)
  held = s.table.rows
  n, total = length(found), row_total(held)
  note(rows_note(s, held, n))
  s.gutter = gutter_width(held)
  inside = e.width - 2SHEET_LINE   # the room inside the line round the table
  wide = inside - s.gutter         # and the room for the columns, past the row numbers
  spread!(s, wide)
  used = sum(s.widths, init=0px)
  room = max(used, wide)   # the rows go on past the last column, to the line round the table
  s.across = clamp(s.across, 0px, max(0px, used - wide))
  # A new row that's being written shows after the others, and so does an empty row under headings with no rows
  shown = n + (blank_row(v, s) ? 1 : 0)
  into, seen = grid_window(v, e, s)
  lo = clamp(floor(Int, (into - table_top(s)) / ROW_H) - 4, 0, shown)
  hi = min(shown, lo + ceil(Int, (seen + TOPBAR_H) / ROW_H) + 8)
  show_rows!(held, @view found[lo+1:min(hi, n)])
  plain = cell_face()
  line = border(TABLE_LINE, :solid, colours.line)
  # The rows and the columns that are selected are lit at the edges of the table
  got = pick_cells(s)
  lit_rows = got === nothing ? Set{Int}() : Set(got[1])
  # A number is at the right of its cell
  # A new row of a database's table shows what's typed in it. What shows at the end of a cell takes room from its text.
  cell(r, c, w) = (after = cell_end(v, held, r, c);
    Row(fixed(w), height(ROW_H), padding(CELL_PAD, 0px), Alignment.Center, clip=true,
        (get(s.right, c, false) ? (Box(width(grow=grow)),) : ())...,
        Box(r <= length(held) ? cell_shows(v, s, r, c, w - 2CELL_PAD - (isempty(after) ? 0px : 20px), plain) : cell_label(get(s.draft, c, ""), plain)),
        after...))
  row_of(k) = k <= n ? found[k] : length(held) + 1
  row(k) = (r = row_of(k);
    Row(fixed(room), height(ROW_H), Alignment.Start, (row_lit(s, held, r) ? (background(colours.select),) : ())...,
        [cell(r, c, w) for (c, w) in enumerate(s.widths) if w > 0px]...))
  # Each row's number in the file, which is lit while a cell of it is selected
  number(k) = (r = row_of(k); on = r in lit_rows;
    Row(fixed(s.gutter), height(ROW_H), padding(GUTTER_PAD, 0px), Alignment.Center, (on ? (background(colours.hover),) : ())...,
        Box(width(grow=grow)), r <= length(held) ? cell_label(string(r - 1), gutter_face(on)) : Box()))
  none = shown == 0 && total > 0 ? (Box(fixed(min(room, wide)), height(2ROW_H), padding(CELL_PAD, 0px), Alignment.Center,
                                        label("No row has what the search and the headings keep.", 12px, color=colours.dim)),) : ()
  body = ROW_H * shown + (isempty(none) ? 0px : 2ROW_H)
  feet = foot_shows(s) ? FOOT_H : 0px
  rows = Column(fixed(room), Alignment.Start, background(colours.float),
                spacer(table_top(s) + ROW_H * lo), [row(k) for k in lo+1:hi]..., spacer(ROW_H * (shown - hi)), none..., spacer(feet))
  numbers = Column(fixed(s.gutter), Alignment.Start, background(colours.float), line[:right],
                   spacer(table_top(s) + ROW_H * lo), [number(k) for k in lo+1:hi]..., spacer(body - ROW_H * hi + feet))
  # The toolbar and the headings are over the rows, and move down with the window until the rows end. The row of
  # totals is under the rows, and stays at the foot of the window while there are rows under it.
  stick = clamp(into, 0px, ROW_H * max(shown - 1, 0))
  s.stick = stick
  s.foot = feet == 0px ? table_top(s) + body + 1000ROW_H : max(min(table_top(s) + body, into + seen - FOOT_H), stick + table_top(s))
  shows = [c for c in eachindex(s.widths) if s.widths[c] > 0px]
  heads = Row(fixed(room), height(HEAD_H), Alignment.Start, background(colours.float), line[:bottom],
    [sheet_part!(() -> SheetHead(of=v, column=c), v, (:head, c)) for c in shows]...)
  # The right edge of each heading, which a drag moves
  edge(c) = (x = sum(s.widths[1:c], init=0px); g = sheet_part!(() -> SheetEdge(of=v, column=c), v, (:edge, c));
             Box(Alignment.Start, offset_x=clamp(x - HEAD_EDGE_W / 2, 0px, max(0px, room - HEAD_EDGE_W)), g))
  # The field of the cell that's being changed lies over its cell, and over the rows under it when its text needs them
  field = s.editing === nothing ? nothing : cell_layer(v, s, found)
  over_rows = field === nothing || s.editing[1] == 1 ? () : (field,)
  over_heads = field === nothing || s.editing[1] != 1 ? () : (field,)
  table = Stack(fixed(room), Alignment.Start, rows, pick_layer(s, found, lo, hi)..., over_rows...)
  # What scrolls sideways is cut off at the row numbers, which stay where they are
  across(x) = Row(fixed(wide), Alignment.Start, clip_x=true, Box(Alignment.Start, offset_x=-s.across, x))
  # A chevron at an end of the headings, while columns past that end don't show, moves the table by a column. The
  # left one is in the corner over the row numbers, so it covers no heading: a click puts a whole column at the left.
  # The right one covers the end of the last heading, which is cut off while it shows.
  shift(side) = (b = sheet_part!(() -> SheetShift(of=v, side=side), v, (:shift, side));
                 Box(Alignment.Start, offset_x=side > 0 ? wide - SHIFT_W : s.gutter - SHIFT_W - TABLE_LINE, b))
  corner = Stack(fixed(s.gutter), height(HEAD_H), Alignment.Start,
                 Box(fixed(s.gutter), height(HEAD_H), background(colours.float), line[:bottom], line[:right]),
                 (more_columns(s, -1) ? (shift(-1),) : ())...)
  tops = Column(fixed(inside), Alignment.Start, (s.toolbar ? (sheet_part!(() -> SheetTools(of=v), v, :tools),) : ())...,
                Row(Alignment.Start, corner, Stack(fixed(wide), height(HEAD_H), Alignment.Start,
                    across(Stack(fixed(room), height(HEAD_H), Alignment.Start, heads, [edge(c) for c in shows]..., over_heads...)),
                    (more_columns(s, 1) ? (shift(1),) : ())...)))
  # The totals are made only where they show: each one reads every row of the table, which a database reads one at a time
  totals() = Row(fixed(room), height(FOOT_H), Alignment.Start, background(colours.float), line[:top],
                 [sheet_part!(() -> SheetTotal(of=v, column=c), v, (:total, c)) for c in shows]...)
  feet_row = feet == 0px ? () : (Box(Alignment.Start, offset_y=s.foot, Row(Alignment.Start,
    Box(fixed(s.gutter), height(FOOT_H), background(colours.float), line[:top], line[:right]), across(totals()))),)
  frame = sheet_part!(() -> SheetFrame(of=v), v, :frame)
  frame.wide = e.width
  frame.inside = Stack(fixed(inside), Alignment.Start, Row(Alignment.Start, numbers, across(table)), feet_row..., Box(Alignment.Start, offset_y=stick, tops))
  peek_link!(v, held)
  frame
end

"""
How far the top of the window is past the top of the table `s` that `v` shows,
and how much of the page the window shows under the top bar. The toolbar and
the headings stay at the top of what the window shows, and the row of totals at
its foot, and only the rows near it are made.
"""
grid_window(v, e, s::FileSheet) = (e.scroll.offset - sheet_top(s), window_size(e)[2] - TOPBAR_H)

"What shows the cell in row `r`, column `c` of the table `s` that `v` shows, in the room `room` and the face `face`: its text on one line, cut short with an … when it's too long"
cell_shows(v, s::FileSheet, r, c, room, face) = cell_label(shown_cell(s, r, c, room, face), face)

"Note where the frame `f` round the table of `v` was drawn, for a table that moves with its page"
framed!(v, f) = nothing

"True when the table of `v` takes the selected cells' keys from the page: a table in a part of a page, which has cells selected"
in_part(v) = false

"True when the table `s` has a row of totals: its rows are in memory. A database's big table reads only the rows that show."
foot_shows(s::FileSheet) = !(s.table.rows isa Databases.Fetched)

"True when the table `s` has a search field: its rows are in memory, so the search can look in them"
has_finder(s::FileSheet) = !(s.table.rows isa Databases.Fetched)

"The field of the cell of `s` that's being changed, where the cell is in the table, or nothing when the cell doesn't show"
cell_layer(v, s::FileSheet, found) = begin
  r, c = s.editing
  k = r == 1 ? 0 : r > length(s.table.rows) ? length(found) + 1 : findfirst(==(r), found)
  (k === nothing || !(s.input isa CellField)) && return nothing
  f = s.input::CellField
  f.wide, f.heading = s.widths[c], r == 1
  f.icon = r == 1 ? get(KIND_ICONS, s.kinds[c], "") : ""
  Box(Alignment.Start, offset_x=sum(s.widths[1:c-1], init=0px), offset_y=r == 1 ? 0px : table_top(s) + ROW_H * (k - 1), f)
end

# --- the cells that are selected ------------------------------------------------------------

"Where row `r` of `s` shows among the rows that show `found`: its place, one more than the last for the new row, or nothing when it doesn't show"
place_in(s::FileSheet, found, r) = r > length(s.table.rows) ? length(found) + 1 : findfirst(==(r), found)

"""
The rows and the columns of the cells of `s` that are selected: the rows in
the order that they show, and the columns that show from the left. The new row
after the last isn't one of them. Nothing when no cell is selected, or when the
selection's cells don't show.
"""
pick_cells(s::FileSheet) = begin
  p = s.pick
  (p === nothing || isempty(s.widths)) && return nothing
  found = shown_rows(s)
  (ra, ca), (rb, cb) = p
  ka, kb = place_in(s, found, ra), place_in(s, found, rb)
  (ka === nothing || kb === nothing) && return nothing
  k1, k2 = minmax(ka, kb)
  c1, c2 = minmax(clamp(ca, 1, length(s.widths)), clamp(cb, 1, length(s.widths)))
  [found[k] for k in k1:min(k2, length(found))], [c for c in c1:c2 if !(c in s.hidden)]
end

"The rows of `s` that have a cell that's selected, in the order that they show"
pick_rows(s::FileSheet) = (got = pick_cells(s); got === nothing ? Int[] : got[1])

"""
What shows the cells of `s` that are selected, over the rows: a tint over
them, with a line round them, and a thicker line round the cell that the
selection ends at. Only what's near the rows `lo` to `hi` that are made is
drawn: the rest is under the headings or the row of totals, or out of the
window. While a cell's field is open, its field shows where it is.
"""
pick_layer(s::FileSheet, found, lo, hi) = begin
  p = s.pick
  (p === nothing || isempty(s.widths)) && return ()
  (ra, ca), (rb, cb) = p
  ka, kb = place_in(s, found, ra), place_in(s, found, rb)
  (ka === nothing || kb === nothing) && return ()
  ca, cb = clamp(ca, 1, length(s.widths)), clamp(cb, 1, length(s.widths))
  k1, k2 = minmax(ka, kb)
  c1, c2 = minmax(ca, cb)
  left(c) = sum(s.widths[1:c-1], init=0px)
  top(k) = table_top(s) + ROW_H * (k - 1)
  layers = Any[]
  t1, t2 = max(k1, lo - 1), min(k2, hi + 2)
  if (k1, c1) != (k2, c2) && t1 <= t2
    x1, x2 = left(c1), left(c2) + s.widths[c2]
    push!(layers, Box(Alignment.Start, offset_x=x1, offset_y=top(t1),
                      Box(fixed(x2 - x1), height(ROW_H * (t2 - t1 + 1)), background(tint(colours.accent, 0.08)), border(1px, :solid, tint(colours.accent, 0.55)))))
  end
  if s.editing === nothing && lo - 1 <= kb <= hi + 2 && s.widths[cb] > 0px
    push!(layers, Box(Alignment.Start, offset_x=left(cb), offset_y=top(kb),
                      Box(fixed(s.widths[cb]), height(ROW_H), border(2px, :solid, colours.accent))))
  end
  layers
end

"""
What the toolbar says of the cells of `s` that are selected: a word and its
value for each thing it says. The first says which cells they are. With two
cells or more, it says how many of them hold something, and when some hold
numbers, their sum, their average, the smallest and the largest. It's worked
out again when the selection or the rows change.
"""
pick_said(s::FileSheet) = begin
  key = (s.sought, s.pick, copy(s.hidden))
  s.counted !== nothing && s.counted[1] == key && return s.counted[2]
  said = Tuple{String,String}[]
  got = pick_cells(s)
  if got !== nothing && !isempty(got[1]) && !isempty(got[2])
    rows, cols = got
    held = s.table.rows
    name(c) = (t = strip(held[1][c]); isempty(t) ? "column $c" : length(t) > 24 ? first(t, 23) * "…" : t)
    nr, nc = length(rows), length(cols)
    push!(said, ("", nr == 1 && nc == 1 ? "Row $(commas(rows[1] - 1)), $(name(cols[1]))" :
                     nr == 1 ? "Row $(commas(rows[1] - 1)), $nc columns" :
                     nc == 1 ? "$(name(cols[1])), $(commas(nr)) rows" : "$(commas(nr)) rows × $nc columns"))
    # A database's table reads its rows as they show, so a big selection of one says only how big it is
    if 1 < nr * nc <= MOST_SUMMED && !(held isa Databases.Fetched && nr > FETCHED_SUMMED)
      held isa Databases.Fetched && show_rows!(held, rows)
      full, sum_, least, most, nums = 0, 0.0, Inf, -Inf, 0
      marks, cents = nothing, false
      for r in rows, c in cols
        text = held[r][c]
        isempty(strip(text)) && continue
        full += 1
        got = Charts.number(text)
        got === nothing && continue
        x, before, after = got
        nums += 1
        sum_ += x
        cents |= cents_written(text)
        least, most = min(least, x), max(most, x)
        marks = marks === nothing ? (before, after) : marks == (before, after) ? marks : ("", "")
      end
      push!(said, ("Count", commas(full)))
      if nums > 0
        before, after = something(marks, ("", ""))
        sayit(x) = marked_figure(x, before, after, cents)
        push!(said, ("Sum", sayit(sum_)), ("Average", sayit(sum_ / nums)), ("Smallest", sayit(least)), ("Largest", sayit(most)))
      end
    end
  end
  s.counted = (key, said)
  said
end

"The most cells that the toolbar adds up. Of more, it says only how many rows and columns are selected."
const MOST_SUMMED = 500_000
"The most rows of a database's table that the toolbar reads from the database to add up"
const FETCHED_SUMMED = 10_000

"""
A number as the totals and the toolbar write it: to two places after the
point at most, as 12,300, 163.25 or 0.43, and a very small one with three
figures, as 0.00123
"""
total_figure(x::Real) = begin
  isfinite(x) || return string(x)
  a = abs(x)
  text = if a == 0
    "0"
  elseif a < 0.01
    string(round(a, sigdigits=3))
  elseif a >= 1e30
    string(round(a, sigdigits=6))
  else
    whole, part = divrem(round(Int128, a * 100), 100)
    part = rstrip(lpad(part, 2, '0'), '0')
    Charts.commas(string(whole)) * (isempty(part) ? "" : "." * part)
  end
  (x < 0 ? "−" : "") * text
end

"The codes of the currencies that a number can have after it, like USD"
const MONEY_CODES = Set(string.(keys(Charts.Cash.symbols)))

"True when what's written before a number and after it says that it's money: a sign like \$, A\$ or €, or a code like USD"
ismoney(before, after) = occursin(r"\p{Sc}", before * after) || strip(first(split(after, '/'))) in MONEY_CODES

"True when the number in the text `text` is written with a decimal point, as \$4.00 is and \$4 isn't"
cents_written(text) = occursin(r"\d\.\d", text)

"""
A number as the totals and the toolbar write it, between the marks `before` and
`after` that its cells have. It's as `total_figure` writes it, but money keeps
its cents: \$67.20, and not \$67.2. With `cents`, some of the cells have a
decimal point, so a whole sum of them has cents too, like \$9.00. The sum of
prices that are all whole is whole.
"""
marked_figure(x::Real, before, after, cents::Bool) = begin
  text = total_figure(abs(x))
  if ismoney(before, after) && (x == 0 || 0.01 <= abs(x) < 1e15) && (cents || '.' in text)
    whole, part = '.' in text ? split(text, '.') : (text, "")
    text = whole * "." * rpad(part, 2, '0')
  end
  (x < 0 ? "−" : "") * before * text * after
end

# --- the toolbar ------------------------------------------------------------------------------

"The toolbar over the headings of a table that fills the window: its search field, what's selected, Reset and Columns"
@def mutable struct SheetTools <: SemanticUI
  of::Any = nothing   # the FileView
end

"A button of the toolbar of a table: :reset or :columns"
@def mutable struct GridButton <: SemanticUI
  of::Any = nothing
  what::Symbol = :columns
end

const BUTTON_WORDS = Dict(:reset => ("arrow-counterclockwise", "Reset"), :columns => ("layout-three-columns", "Columns"))

"True when the table `s` shows other than the file's rows and columns as the file has them, so that Reset has something to do"
changed_view(s::FileSheet) = s.sort !== nothing || narrowed(s) || !isempty(s.search) || !isempty(s.hidden) || !isempty(s.chosen)

"The search field of the table of `v`, made the first time that it's asked for"
finder!(v, s::FileSheet) = begin
  s.finder isa SearchField || (s.finder = field_editor!(own!(v, SearchField(of=v))))
  f = s.finder::SearchField
  f.wide = SEARCH_W
  f
end

"How wide a button of the toolbar is"
tool_button_width(what::Symbol) = 10px + 12px + 6px + measure(Face(SANS, "", 13px, colours.dim, false), BUTTON_WORDS[what][2]) + 10px

"How wide a thing that the toolbar says of the selected cells is: its word and its value"
said_room((word, value)) = (isempty(word) ? 0px : measure(Face(SANS, "", 12px, colours.dim, false), word) + 4px) +
                            measure(Face(SANS, "", 12px, colours.ink, false), value)

describe(t::SheetTools) = begin
  v = t.of
  e = editor(v)
  s = v.table::FileSheet
  inside = e.width - 2SHEET_LINE
  search = has_finder(s) ? (finder!(v, s),) : ()
  buttons = Any[sheet_part!(() -> GridButton(of=v, what=w), v, (:button, w)) for w in (:reset, :columns) if w != :reset || changed_view(s)]
  # What's said of the selected cells fits between the search field and the buttons. What doesn't fit is left out, from the last.
  said = pick_said(s)
  gap = 14px
  room = inside - 2 * 8px - (isempty(search) ? 0px : SEARCH_W + gap) - sum(b -> tool_button_width(b.what) + 4px, buttons, init=0px) - gap
  shown, used = Any[], 0px
  for item in said
    w = said_room(item) + (isempty(shown) ? 0px : gap)
    used + w > room && break
    used += w
    word, value = item
    push!(shown, Row(child_gap=4px, Alignment.Center, (isempty(word) ? () : (label(word, 12px, color=colours.dim),))...,
                     label(value, 12px, color=isempty(word) ? colours.dim : colours.ink)))
  end
  Row(fixed(inside), height(TOOL_H), padding(8px, 0px), child_gap=gap, Alignment.Center, background(colours.float),
      border(TABLE_LINE, :solid, colours.line)[:bottom], name="Table toolbar",
    search..., shown..., Box(width(grow=grow)), Row(child_gap=4px, Alignment.Center, buttons...))
end

# A click on the toolbar past its parts is the toolbar's, so it doesn't reach the table under it
onkey(::SheetTools, ::KeyPress{Keys.mouse_left}) = handled
onmouse(::SheetTools, ::MouseMove) = handled

describe(f::SearchField) = begin
  w = window_of(f)
  on = w !== nothing && w.focus === f.sub
  room = max(f.wide - 2 * 8px - 2px - 12px - 6px, 12px)
  text, tall, one = field_text(f, room)
  Row(fixed(f.wide), height(max(BUTTON_H, tall + BUTTON_H - one)), padding((BUTTON_H - one) / 2 - 1px, 8px, 0px, 8px), radius(6px), child_gap=6px,
      Alignment.Start, border(1px, :solid, on ? colours.accent : colours.line), background(colours.bg), name="Search field",
    Box(fixed(12px), height(one), Alignment.Center, Icon("search", size=11px, color=colours.dim)), text)
end

describe(b::GridButton) = begin
  s = b.of.table::FileSheet
  icon, words = BUTTON_WORDS[b.what]
  open = b.what == :columns && (w = window_of(b); w !== nothing && columns_open(w))
  lit = ishovered(b) || open
  Row(height(BUTTON_H), padding(10px, 0px), radius(6px), child_gap=6px, Alignment.Center, background(lit ? colours.hover : clear),
      name=words, Icon(icon, size=12px, color=colours.dim), label(words, 13px, color=colours.dim))
end

cursor(::GridButton) = :hand
onmouse(::GridButton, ::MouseMove) = handled
onkey(b::GridButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::GridButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  b.what == :reset ? reset_view!(b.of) : open_columns!(b, ev.window)
  handled
end

"""
Show every row and column of the table of `v` again, in the file's order, with
each column as wide as its text needs, and nothing in the search field
"""
reset_view!(v) = begin
  stop_edit!(v)
  s = v.table::FileSheet
  s.sort = nothing
  empty!(s.filters); empty!(s.picks); empty!(s.bounds)
  s.search = ""
  s.finder isa SearchField && fill_cell!(s.finder, "")
  empty!(s.hidden); empty!(s.chosen)
  respread!(s)
  handled
end

"The key of the list of the columns that the toolbar's Columns button opens"
const COLUMNS_KEY = :sheet_columns

"The list of the columns of a table, which the toolbar's Columns button opens. A click on a column hides it or shows it."
@def mutable struct SheetColumns <: SemanticUI
  of::Any = nothing
end
"A column in the list of the columns of a table: a tick says that it shows"
@def mutable struct ColumnTick <: SemanticUI
  of::Any = nothing
  column::Int = 1
end

"True when the list of the columns of a table is open in the window `w`"
columns_open(w) = any(p -> p.key == COLUMNS_KEY, popups(w))

"Open the list of the columns of the table of the toolbar's button `b`, under it, or close it when it's open"
open_columns!(b::GridButton, w) = begin
  v = b.of
  e = editor(v)
  columns_open(w) && return close_popup!(w, COLUMNS_KEY)
  menu = sheet_part!(() -> SheetColumns(of=v), v, :columns)
  popup!(w, menu, anchor=b, placement=:below, gap=4px, width=SHEET_MENU_W, key=COLUMNS_KEY,
         onclose=() -> focus(e), theme=component_theme(e.zoom))
end

describe(m::SheetColumns) = begin
  v, c = m.of, found_colours()
  s = v.table::FileSheet
  ticks = [sheet_part!(() -> ColumnTick(of=v, column=k), v, (:tick, k)) for k in eachindex(s.widths)]
  Box(width(grow=grow), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line), shadow(0, 6, 16, c.shade), name="Columns",
    Column(width(grow=grow), Alignment.Start,
      Row(width(grow=grow), height(22px), padding(8px, 0px), Alignment.Center, label("COLUMNS", 10px, color=c.dim, weight="Semibold")),
      ticks...))
end

describe(t::ColumnTick) = begin
  s, c = t.of.table::FileSheet, found_colours()
  on = !(t.column in s.hidden)
  name = strip(s.table.rows[1][t.column])
  Row(width(grow=grow), height(26px), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      background(ishovered(t) ? c.pick : c.frame),
    Box(fixed(10px), (on ? (Icon("check", size=10px, color=c.ink),) : ())...),
    Box(width(grow=grow), Alignment.Start, clip_x=true,
      label(isempty(name) ? "Column $(t.column)" : name, 13px, color=on ? c.ink : c.dim)))
end

cursor(::ColumnTick) = :hand
onmouse(::ColumnTick, ::MouseMove) = handled
onkey(t::ColumnTick, ::KeyPress{Keys.mouse_left}) = (show_or_hide!(t.of, t.column); handled)

"Hide column `c` of the table of `v`, or show it when it's hidden. The last column that shows stays."
show_or_hide!(v, c) = begin
  s = v.table::FileSheet
  if c in s.hidden
    delete!(s.hidden, c)
    respread!(s)
  else
    hide_column!(v, c)
  end
  v
end

# --- the row of totals ---------------------------------------------------------------------------

"The total of a column, in the row of totals under a table's rows. A click chooses what it says."
@def mutable struct SheetTotal <: SemanticUI
  of::Any = nothing
  column::Int = 1
end

"The word that each total says before its value"
const TOTAL_WORDS = Dict(:sum => "Sum", :mean => "Average", :least => "Smallest", :most => "Largest", :count => "Count",
                         :yes => "Yes", :none => "None")

"What the row of totals can say under a column of the kind `kind`, in the order of its menu"
total_choices(kind::Symbol) = kind == :number ? [:sum, :mean, :least, :most, :count, :none] :
                              kind == :day ? [:least, :most, :count, :none] :
                              kind == :yesno ? [:yes, :count, :none] : [:count, :none]

"The word of the total `what` under a column of the kind `kind`: days have the earliest and the latest"
total_word(kind::Symbol, what::Symbol) = kind == :day && what == :least ? "Earliest" : kind == :day && what == :most ? "Latest" : TOTAL_WORDS[what]

"What the row of totals says under column `c` of `s`: what was chosen, or else the sum of a column of numbers, and nothing under another"
total_kind(s::FileSheet, c::Int) = get(s.totals, c, s.kinds[c] == :number ? :sum : :none)

"""
The value of the total `what` of column `c` of `s`, as the row of totals
writes it, of the rows that show, and a shorter way to write it for a narrow
column, like 60.5K for 60,460. It's "" when there's nothing to say, like the
sum of a column that has no numbers. Each is worked out once for the rows that
show.
"""
total_text(s::FileSheet, c::Int, what::Symbol) = begin
  (s.summed === nothing || s.summed[1] !== s.sought) && (s.summed = (s.sought, Dict{Tuple{Int,Symbol},Tuple{String,String}}()))
  get!(s.summed[2], (c, what)) do
    rows = s.table.rows
    cells = (rows[r][c] for r in s.found if r <= length(rows))
    twice(t) = (t, t)
    what == :count && return twice(commas(count(t -> !isempty(strip(t)), cells)))
    what == :yes && return twice(commas(count(t -> Csvs.yesno(t) === true, cells)))
    if s.kinds[c] == :day
      best = nothing
      for t in cells
        x = worth(s, c, t)
        x === nothing && continue
        (best === nothing || (what == :least ? x < best[1] : x > best[1])) && (best = (x, t))
      end
      return twice(best === nothing ? "" : best[2])
    end
    nums, sum_, least, most, marks, cents = 0, 0.0, Inf, -Inf, nothing, false
    for t in cells
      got = Charts.number(t)
      got === nothing && continue
      x, before, after = got
      nums += 1
      sum_ += x
      cents |= cents_written(t)
      least, most = min(least, x), max(most, x)
      marks = marks === nothing ? (before, after) : marks == (before, after) ? marks : ("", "")
    end
    nums == 0 && return twice("")
    x = what == :sum ? sum_ : what == :mean ? sum_ / nums : what == :least ? least : most
    before, after = something(marks, ("", ""))
    figure = marked_figure(x, before, after, cents)
    # Under 10,000, the short way has no K to write, so money stays as it is, with its cents
    ismoney(before, after) && abs(x) < 1e4 && return twice(figure)
    (figure, (x < 0 ? "−" : "") * before * Charts.short(abs(x), abs(x)) * after)
  end
end

describe(t::SheetTotal) = begin
  s = t.of.table::FileSheet
  c = t.column
  w = s.widths[c]
  what = total_kind(s, c)
  value, short = what == :none ? ("", "") : total_text(s, c, what)
  lit = ishovered(t)
  face = cell_face()
  word = total_word(s.kinds[c], what)
  # A total that doesn't fit its column leaves out its word, and then writes its number shorter
  room = w - 2CELL_PAD
  said = measure(Face(SANS, "", 12px, colours.dim, false), word) + 6px
  with_word = said + measure(face, value) <= room
  value = with_word || measure(face, value) <= room ? value : short
  # While the mouse is over a column that says no total, it says that a click gives one
  words = what == :none || isempty(value) ? (lit ? (Box(label(what == :none ? "Total" : word, 12px, color=colours.faint)),
                                                    Icon("chevron-down", size=9px, color=colours.faint)) : ()) :
          ((with_word ? (Box(label(word, 12px, color=colours.dim)),) : ())..., Box(cell_label(value, face)))
  Row(fixed(w), height(FOOT_H), padding(CELL_PAD, 0px), child_gap=6px, Alignment.Center, clip=true, background(lit ? colours.hover : clear),
      name="Total", (get(s.right, c, false) ? (Box(width(grow=grow)),) : ())..., words...)
end

cursor(::SheetTotal) = :hand
onmouse(::SheetTotal, ::MouseMove) = handled
onkey(t::SheetTotal, ev::KeyPress{Keys.mouse_left}) = begin
  v = t.of
  stop_edit!(v)
  s = v.table::FileSheet
  c = t.column
  kind = s.kinds[c]
  choices = total_choices(kind)
  items = [total_word(kind, k) for k in choices]
  now = findfirst(==(total_kind(s, c)), choices)
  act(i...) = (k = get(choices, last(i), nothing); k === nothing || ((v.table::FileSheet).totals[c] = k); nothing)
  ticked = now === nothing ? () : (now,)
  drawn_menu!(ev.window, items, act; ticked)
  handled
end

# --- the edges of the headings ---------------------------------------------------------------------

"The right edge of the heading of a column. A drag of it makes the column wider or narrower, and two clicks make it as wide as its text needs."
@def mutable struct SheetEdge <: SemanticUI
  of::Any = nothing
  column::Int = 1
  from::Any = nothing        # where the mouse went down and how wide the column was then, while a drag of it goes on
  clicked::Float64 = 0.0     # when it was last clicked
end

describe(g::SheetEdge) = begin
  on = g.from !== nothing || ishovered(g)
  Row(fixed(HEAD_EDGE_W), height(HEAD_H), Alignment.Center, justify=Alignment.Center, name="Column edge",
      Box(width(2px), height(HEAD_H - 12px), background(on ? colours.accent : clear)))
end

cursor(::SheetEdge) = :resize_x
onkey(g::SheetEdge, ev::KeyPress{Keys.mouse_left}) = begin
  v = g.of
  stop_edit!(v)
  s = v.table::FileSheet
  if time() - g.clicked < 0.4
    delete!(s.chosen, g.column)
    respread!(s)
    g.clicked = 0.0
    return handled
  end
  g.clicked = time()
  g.from = (ev.window.mouse[1], s.widths[g.column])
  handled
end
onmouse(g::SheetEdge, ev::MouseMove) = begin
  g.from === nothing && return handled
  Keys.mouse_left in ev.window.keys || (g.from = nothing; return handled)
  s = g.of.table::FileSheet
  x, w = g.from
  s.chosen[g.column] = max(LEAST_COLUMN, w + (ev.window.mouse[1] - x))
  respread!(s)
  handled
end
onkey(g::SheetEdge, ::KeyRelease{Keys.mouse_left}) = (g.from = nothing; handled)

# --- the chevrons at the ends of the headings ------------------------------------------------------

"""
The chevron at one end of the row of headings, while the table has columns
past that end that don't show. A click moves the table sideways by a column.
"""
@def mutable struct SheetShift <: SemanticUI
  of::Any = nothing
  side::Int = 1   # 1 at the right end of the headings, and -1 at the left
end

"How wide the chevron at an end of the row of headings is"
const SHIFT_W = 24px

"The left edge of each column of `s` that shows, from the left edge of the first"
column_starts(s::FileSheet) = begin
  x, out = 0px, typeof(0px)[]
  for w in s.widths
    w > 0px && push!(out, x)
    x += w
  end
  out
end

"How far `s` can scroll sideways: how much wider its columns are than the room for them"
most_across(s::FileSheet) = max(0px, sum(s.widths, init=0px) - s.wide)

"True when the table `s` has columns past its `side` end that don't show, or part of one: 1 is the right end, and -1 the left"
more_columns(s::FileSheet, side) = side > 0 ? s.across < most_across(s) - 0.5px : s.across > 0.5px

"""
Move the table of `v` sideways by a column. To the right, the next column's
left edge goes to the left edge of the room, so the column that was first
goes out of sight. To the left, the column before comes back in at the left.
At an end, the table goes as far as it can.
"""
shift_columns!(v, side) = begin
  s = v.table::FileSheet
  starts = column_starts(s)
  k = side > 0 ? findfirst(x -> x > s.across + 0.5px, starts) : findlast(x -> x < s.across - 0.5px, starts)
  s.across = clamp(k === nothing ? (side > 0 ? most_across(s) : 0px) : starts[k], 0px, most_across(s))
  v
end

# It covers the end of the headings, over the line under them
describe(b::SheetShift) = begin
  on = ishovered(b)
  Row(fixed(SHIFT_W), height(HEAD_H - TABLE_LINE), Alignment.Center, justify=Alignment.Center, name="Column chevron",
      background(on ? colours.hover : colours.float),
    Icon(b.side > 0 ? "chevron-right" : "chevron-left", size=11px, color=on ? colours.ink : colours.dim))
end

cursor(::SheetShift) = :hand
onmouse(b::SheetShift, ev::MouseMove) = begin
  r = rect(b)
  r === nothing || Keys.mouse_left in ev.window.keys ||
    show_tooltip!(ev.window, tip_label(b.side > 0 ? "Scroll right by a column" : "Scroll left by a column"), r.left, r.top, r.width, r.height, placement=:bottom, gap=6px)
  handled
end
onkey(b::SheetShift, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::SheetShift, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> shift_columns!(b.of, b.side), b, ev)

# --- the frame round the table ---------------------------------------------------------------------

describe(f::SheetFrame) = Row(fixed(f.wide), Alignment.Start, padding(SHEET_LINE), clip_x=true, name="Table frame", detach!(f.inside))
cursor(::SheetFrame) = :arrow

# Its line is drawn, not a border, so it says it's a card
own_card(::SheetFrame) = SHEET_ROUND
own_line(::SheetFrame) = SHEET_LINE

"Note that the frame `f` is at `ui` in the window, for the mouse to find the cell that it's over"
note_frame!(f::SheetFrame, ui::ConcreteRect) = (f.rect = (ui.left, ui.top, ui.width, ui.height); framed!(f.of, f); nothing)

# A scroll moves the frame and doesn't draw it again, so this notes its place too
paint_key(f::SheetFrame, ui::ConcreteRect) = (note_frame!(f, ui); (colours.bg, colours.line))

# The rows of the table have square ends, so the page's colour goes over what of them is outside the
# round corners. The line goes round on top of that.
draw(ctx, size, ui::ConcreteRect, f::SheetFrame) = begin
  note_frame!(f, ui)
  x, y, w, h, r = num(ui.left), num(ui.top), num(ui.width), num(ui.height), num(SHEET_ROUND)
  shape = Skia.sk_path_new()
  rect = Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)))
  Skia.sk_path_add_rounded_rect(shape, rect, Float32(r), Float32(r), Skia.SK_PATH_DIRECTION_CW)
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_clip_path_with_operation(ctx, shape, Skia.SK_CLIP_OP_DIFFERENCE, true)
  foreach(((cx, cy),) -> round_box(ctx, cx, cy, r, r, 0; fill=colours.bg), ((x, y), (x + w - r, y), (x, y + h - r), (x + w - r, y + h - r)))
  Skia.sk_canvas_restore(ctx)
  Skia.sk_path_delete(shape)
  line = num(SHEET_LINE)
  round_box(ctx, x + line / 2, y + line / 2, w - line, h - line, r - line / 2; line=colours.line, wide=line)
  nothing
end

"""
A press on the table. On a cell, it selects the cell, or with ⇧ held every
cell from the one that was selected first to that one, and a drag from there
selects more. Two clicks on a cell of a table that changes its file open its
field. On a row's number, it selects the row, or with ⇧ the rows from the one
that was selected first. Anywhere else, nothing is selected. A cell's field
that was open keeps what was typed.
"""
onkey(f::SheetFrame, ev::KeyPress{Keys.mouse_left}) = begin
  v = f.of
  w = ev.window
  x, y = w.mouse[1], w.mouse[2]
  stop_edit!(v)
  s = v.table::FileSheet
  r = row_at(v, y)
  gutter = on_gutter(v, x)
  c = gutter ? nothing : column_at(v, x)
  cols = shown_columns(s)
  if r === nothing || (!gutter && c === nothing) || isempty(cols)
    s.pick = nothing
    f.dragging = :none
    return handled
  end
  shift = only_held(w, Keys.shft) && s.pick !== nothing
  if gutter
    r > length(s.table.rows) && return handled
    from = shift ? s.pick[1][1] : r
    s.pick = ((from, cols[1]), (r, cols[end]))
    f.dragging = :rows
  else
    t, before, count = f.clicked
    # The second click is on the cell that the first selected, and that's still all that's selected
    count = time() - t < 0.4 && before == (r, c) && s.pick == ((r, c), (r, c)) ? count + 1 : 1
    f.clicked = (time(), (r, c), count)
    count == 2 && sheet_edits(v) && return edit_cell!(v, r, c; whole=false)
    s.pick = shift ? (s.pick[1], (r, c)) : ((r, c), (r, c))
    f.dragging = :cells
  end
  in_part(v) && took_keys!(v)
  focus(editor(v))
  handled
end

onkey(f::SheetFrame, ::KeyRelease{Keys.mouse_left}) = (f.dragging = :none; nothing)

# A drag that started on the table selects from where it started to the cell, or the row, that the mouse is on.
# A database's table does something with the cell that the mouse is on: see `hover_cell!`.
onmouse(f::SheetFrame, ev::MouseMove) = begin
  v = f.of
  s = v.table
  s isa FileSheet || return nothing
  hover_cell!(v, s.table.rows, ev.window)
  f.dragging == :none && return nothing
  Keys.mouse_left in ev.window.keys || (f.dragging = :none; return nothing)
  (s.pick === nothing || s.editing !== nothing) && return nothing
  r = row_at(v, ev.window.mouse[2])
  (r === nothing || r > length(s.table.rows)) && return nothing
  if f.dragging == :rows
    s.pick = (s.pick[1], (r, s.pick[2][2]))
  else
    c = column_at(v, ev.window.mouse[1])
    c === nothing || (s.pick = (s.pick[1], (r, c)))
  end
  nothing
end

"The menu of a row of a table, for the rows `rows` that it acts on: with several, it deletes them all"
rows_menu(rows::AbstractVector, n) = n > 1 ? [m == "Delete Row" ? "Delete $(commas(n)) Rows" : m for m in row_menu(rows)] : row_menu(rows)

onkey(f::SheetFrame, ev::KeyPress{Keys.mouse_right}) = begin
  v = f.of
  sheet_edits(v) || return nothing
  w = ev.window
  stop_edit!(v)
  s = v.table::FileSheet
  rows = s.table.rows
  r = row_at(v, w.mouse[2])
  (r === nothing || !(2 <= r <= length(rows))) && return handled
  # A row outside the selection is selected first, at the cell under the mouse
  picked = pick_rows(s)
  if !(r in picked)
    c = something(column_at(v, w.mouse[1]), first(shown_columns(s)))
    s.pick = ((r, c), (r, c))
    picked = [r]
  end
  menu = rows_menu(rows, length(picked))
  act(i...) = (item = get(menu, last(i), "");
               startswith(item, "Delete") ? (length(picked) > 1 ? delete_rows!(v, picked) : delete_row!(v, r); (v.table::FileSheet).pick = nothing) :
               item in ("Add Row Above", "Add Row Below", "Add Row") ? add_row!(v, r, item != "Add Row Above") : nothing)
  drawn_menu!(w, menu, act)
  handled
end

# --- the keys ------------------------------------------------------------------------------------------

# A table in a part of a page, like the table that a `result` block's code
# gives, takes the keys while it has cells selected, as a table that fills the
# window does: the arrows, Tab, Esc, ⌘A and ⌘C. A key that would change the
# page's text, like a character, Return or Delete, does nothing then. A click
# in the page's text, which moves its caret, gives the keys back to the page,
# and so does Esc once nothing is selected.

"The table in a part of a page whose cells were selected last, and where the page's caret was after the click"
@def mutable struct PickedGrid
  grid::Any = nothing
  caret::Any = nothing
end

"""
Note that the table of `v`, in a part of a page, takes the keys. The click goes
on to select the part that the table is in, which puts the page's caret on it,
so where the caret is is noted when it's next asked for.
"""
took_keys!(v) = begin
  p = state_of(editor(v), PickedGrid)
  p.grid, p.caret = v, nothing
  v
end

"""
The table in a part of the page of `e` that has cells selected, which takes the
keys, or nothing. Once the page's caret has moved, no cell of it is selected.
"""
page_grid(e) = begin
  p = state_of(e, PickedGrid)
  v = p.grid
  v === nothing && return nothing
  s = v.table
  b = e.buf
  p.caret === nothing && (p.caret = (b.caret, b.anchor))
  (s isa FileSheet && s.pick !== nothing && p.caret == (b.caret, b.anchor)) && return v
  s isa FileSheet && (s.pick = nothing)
  p.grid = nothing
  nothing
end

"""
What the key `K`, which runs `command`, does to the table of `v` that fills
the window of `e` while the page has the keyboard: `handled`, or nothing for a
key that the page takes as it always does. See the top of this file.
"""
grid_key!(v, e, K, w, command) = begin
  s = v.table
  (s isa FileSheet && w.focus === e && e.popup == :none && s.editing === nothing && isempty(s.table.problem)) || return nothing
  # ⌘A selects every cell, whether a cell was selected or not
  command in (:select_all, :select_more) && return pick_all!(v)
  s.pick === nothing && return nothing
  plain, shift = unmodified(w), only_held(w, Keys.shft)
  cmd, both = only_held(w, Keys.cmd), only_held(w, Keys.cmd | Keys.shft)
  edits = sheet_edits(v)
  if K in (Keys.up, Keys.down, Keys.left, Keys.right) && (plain || shift || cmd || both)
    way = K == Keys.up ? :up : K == Keys.down ? :down : K == Keys.left ? :left : :right
    return move_pick!(v, way; far=cmd || both, grow=shift || both)
  end
  # As in a spreadsheet: Home and End go to the first and the last column, and with Ctrl, or ⌘ on a Mac, to the first and the last cell
  if K in (Keys.home, Keys._end) && (plain || shift || cmd || both)
    (cmd || both) && move_pick!(v, K == Keys.home ? :up : :down; far=true, grow=both)
    return move_pick!(v, K == Keys.home ? :left : :right; far=true, grow=shift || both)
  end
  K == Keys.tab && (plain || shift) && return tab_pick!(v, plain ? :right : :left)
  if K == Keys.escape && plain
    p = s.pick
    s.pick = p[1] == p[2] ? nothing : (p[2], p[2])
    return handled
  end
  K == Keys.enter && plain && edits && return edit_cell!(v, s.pick[2]...; whole=false)
  K in (Keys.backspace, Keys.delete) && plain && edits && return delete_cells!(v)
  K == Keys.d && cmd && edits && return fill_down!(v)
  command == :copy && return copy_cells!(v, w)
  command == :cut && edits && return cut_cells!(v, w)
  # In the app the copy is the Mac's, and a window that isn't on the screen, as in a test, keeps its own
  command == :paste && edits && return paste_cells!(v, Sys.isapple() && isopen(w) ? Pasteboard.text() : clipboard(w))
  # A key that would change the text of the page that a table is part of does nothing while the table has cells selected
  in_part(v) && (command in (:cut, :paste) || (plain && K in (Keys.enter, Keys.backspace, Keys.delete))) && return handled
  nothing
end

"""
What a character that's typed does to the table of `v` that fills the window
of `e`: in a table that changes its file, it opens the field of the cell
that's selected with that character in place of the cell's text. `handled`,
or nothing when the table doesn't take it.
"""
grid_typed!(v, e, ev) = begin
  s = v.table
  (s isa FileSheet && s.pick !== nothing && s.editing === nothing && ev.window.focus === e && e.popup == :none) || return nothing
  # A character typed while a table in a part of a page has cells selected doesn't go in the page's text
  sheet_edits(v) || return in_part(v) ? handled : nothing
  r, c = s.pick[2]
  (c in s.hidden || r == 1) && return nothing
  edit_cell!(v, r, c)
  s = v.table::FileSheet
  (s.editing == (r, c) && s.input isa CellField) || return handled
  f = s.input::CellField
  fill_cell!(f, string(ev.char))
  f.sub.buf.anchor = f.sub.buf.caret
  handled
end

"""
Move the selection of the table of `v` one cell `way`: :up, :down, :left or
:right, or with `far` to the first or the last row or column. With `grow`, the
selection keeps where it started and gets bigger or smaller. Down from the last
row is the new row after it, in a table that can have one, but not with
`grow`. A new row of a database's table goes in the database when the
selection leaves it.
"""
move_pick!(v, way; far=false, grow=false) = begin
  s = v.table::FileSheet
  anchor, (r, c) = s.pick
  found = shown_rows(s)
  cols = shown_columns(s)
  (isempty(cols) || (isempty(found) && r <= length(s.table.rows))) && return handled
  c in cols || (c = cols[1])
  next = if far
    way == :up ? (isempty(found) ? (r, c) : (found[1], c)) : way == :down ? (isempty(found) ? (r, c) : (found[end], c)) :
    way == :left ? (r, cols[1]) : (r, cols[end])
  elseif way in (:left, :right)
    i = findfirst(==(c), cols)
    j = way == :left ? i - 1 : i + 1
    1 <= j <= length(cols) ? (r, cols[j]) : nothing
  else
    n = next_cell(v, r, c, way)
    n === nothing || n[1] == 1 || (grow && n[1] > length(s.table.rows)) ? nothing : n
  end
  next === nothing && return handled
  go_pick!(v, grow ? anchor : next, next)
end

"Tab in the table of `v`: the selection goes to the next cell `way`, :right or :left, and on to the next row or back to the last"
tab_pick!(v, way) = begin
  s = v.table::FileSheet
  r, c = s.pick[2]
  n = next_cell(v, r, c, way)
  (n === nothing || n[1] == 1) && return handled
  go_pick!(v, n, n)
end

"""
Select the cells of the table of `v` from `from` to `to`, and scroll to `to`.
A new row of a database's table goes in the database when the selection
leaves it, and when the database refuses it, the selection stays.
"""
go_pick!(v, from, to) = begin
  s = v.table::FileSheet
  rows = s.table.rows
  was = s.pick[2][1]
  if was > length(rows) && to[1] != was && !isempty(s.draft)
    leave_row!(v, rows) || return handled
    s = v.table::FileSheet
  end
  s.pick = (from, to)
  show_cell!(v, to...)
  handled
end

"Select every cell of the table of `v` that shows"
pick_all!(v) = begin
  s = v.table::FileSheet
  found, cols = shown_rows(s), shown_columns(s)
  (isempty(found) || isempty(cols)) && return handled
  s.pick = ((found[1], cols[1]), (found[end], cols[end]))
  handled
end

"""
The text of the cells of the table `s` in the rows `rows` and the columns
`cols`, as a spreadsheet copies cells: one row to a line, with a tab between
two cells. A cell with a tab, a line break or a quote in it is in quotes.
"""
cells_text(s::FileSheet, rows, cols) = begin
  held = s.table.rows
  held isa Databases.Fetched && show_rows!(held, rows)
  join((join((Csvs.written(held[r][c], '\t') for c in cols), '\t') for r in rows if r <= length(held)), '\n')
end

"Copy the cells of the table of `v` that are selected, as the window `w`'s copy, to paste in a spreadsheet or another table"
copy_cells!(v, w) = begin
  got = pick_cells(v.table::FileSheet)
  (got === nothing || isempty(got[1]) || isempty(got[2])) && return handled
  rows, cols = got
  held = (v.table::FileSheet).table.rows
  held isa Databases.Fetched && length(rows) > FILE_ROWS && (rows = rows[1:FILE_ROWS])
  clipboard!(w, cells_text(v.table::FileSheet, rows, cols))
  handled
end

"Copy the cells of the table of `v` that are selected, and then take their text out"
cut_cells!(v, w) = (copy_cells!(v, w); clear_cells!(v))

"""
Delete in the table of `v`: take the text out of the cells that are selected.
When each cell of their rows is empty already, in a CSV file's table, take the
rows away instead, and select the cell that's then where the first of them was.
Either is one change, which ⌘Z takes back.
"""
delete_cells!(v) = begin
  s = v.table::FileSheet
  got = pick_cells(s)
  got === nothing && return handled
  rows, cols = got
  held = s.table.rows
  # Delete only empties a database's cells: its rows go one change each, so one ⌘Z wouldn't put them all back
  blank(r) = all(x -> isempty(strip(x)), held[r])
  (held isa Databases.Fetched || isempty(rows) || !all(blank, rows)) && return clear_cells!(v)
  e = editor(v)
  k = something(place_in(s, shown_rows(s), rows[1]), 1)
  c = s.pick[2][2]
  delete_rows!(v, rows)
  s = current_sheet!(v, e)
  found = sheet_rows!(e, s)
  if isempty(found)
    s.pick = nothing
  else
    r = found[min(k, length(found))]
    s.pick = ((r, c), (r, c))
    show_cell!(v, r, c)
  end
  handled
end

"Take the text out of the cells of the table of `v` that are selected. It's one change."
clear_cells!(v) = begin
  s = v.table::FileSheet
  got = pick_cells(s)
  got === nothing && return handled
  rows, cols = got
  put_cells!(v, [(r, c, "") for r in rows for c in cols])
  handled
end

"Copy each cell of the top row of the selection of the table of `v` down over the cells under it that are selected. It's one change."
fill_down!(v) = begin
  s = v.table::FileSheet
  got = pick_cells(s)
  got === nothing && return handled
  rows, cols = got
  length(rows) < 2 && return handled
  held = s.table.rows
  put_cells!(v, [(r, c, held[rows[1]][c]) for r in rows[2:end] for c in cols])
  handled
end

"""
The cells of `text`, which was copied from a spreadsheet or a table: a row of
cells for each line, with a tab between two cells. A cell in quotes can have a
tab or a line break in it.
"""
pasted_block(text::AbstractString) = begin
  text = replace(text, "\r\n" => "\n", '\r' => '\n')
  endswith(text, '\n') && (text = text[1:prevind(text, lastindex(text))])
  isempty(text) && return Vector{String}[]
  # A line with quotes that don't close is the text of one cell, with its quotes
  lines = occursin('"', text) ? Csvs.records(text) : String.(split(text, '\n'))
  [String[strip(c) for c in (occursin('\t', l) || startswith(l, '"') ? Csvs.cells(l, '\t') : [l])] for l in lines]
end

"""
Paste `text` in the table of `v`, from the cell that's selected on: a row of
cells for each line, with a tab between two cells. One value goes in each cell
that's selected. Cells past the last column are left out. Rows past the last
row are new rows when the table shows every row of the file in its order, and
are left out when it doesn't. What was pasted is selected after. It's one change.
"""
paste_cells!(v, text) = begin
  s = v.table::FileSheet
  s.pick === nothing && return handled
  block = pasted_block(text)
  isempty(block) && return handled
  got = pick_cells(s)
  cols = shown_columns(s)
  found = s.found
  if length(block) == 1 && length(block[1]) == 1 && got !== nothing && length(got[1]) * length(got[2]) > 1
    rows, picked = got
    put_cells!(v, [(r, c, block[1][1]) for r in rows for c in picked])
    return handled
  end
  # From the top left of the selection: the new row, when that's where it is
  (ra, ca), (rb, cb) = s.pick
  ka, kb = place_in(s, found, ra), place_in(s, found, rb)
  (ka === nothing || kb === nothing) && return handled
  k = min(ka, kb)
  i = something(findfirst(==(min(ca, cb)), cols), findfirst(>(min(ca, cb)), cols), 1)
  ends = sheet_whole(v) && s.sort === nothing && !narrowed(s) && isempty(s.search)
  changes = Tuple{Int,Int,String}[]
  last_r, last_c = 0, 0
  for (dk, cells) in enumerate(block)
    place = k + dk - 1
    r = place <= length(found) ? found[place] : ends && !(s.table.rows isa Databases.Fetched) ? length(s.table.rows) + (place - length(found)) : nothing
    r === nothing && break
    for (dc, text) in enumerate(cells)
      j = i + dc - 1
      j <= length(cols) || break
      push!(changes, (r, cols[j], text))
      last_r, last_c = r, cols[j]
    end
  end
  isempty(changes) && return handled
  put_cells!(v, changes)
  first_r = changes[1][1]
  (v.table::FileSheet).pick = ((first_r, cols[i]), (last_r, last_c))
  handled
end

"""
Write each `(r, c, text)` of `changes` in the table of `v`: `text` in the cell
in row `r`, column `c`. A row after the last is a new row. It's one change of
the page's lines, which ⌘Z takes back. A database's table writes each cell in
the database, as one cell's field does.
"""
put_cells!(v, changes) = (sheet_edits(v) && !isempty(changes) && put_cells!(v, (v.table::FileSheet).table.rows, changes); v)
put_cells!(v, f::Databases.Fetched, changes) = begin
  for (r, c, text) in changes
    2 <= r <= length((v.table::FileSheet).table.rows) && put_cell!(v, r, c, text)
  end
  v
end
put_cells!(v, ::AbstractVector, changes) = begin
  e = editor(v)
  b = e.buf
  s = current_sheet!(v, e)
  rows = s.table.rows
  isempty(s.lines) && return v
  # What's written in each row, which keeps its other cells as the file writes them
  byrow = Dict{Int,Vector{Tuple{Int,String}}}()
  for (r, c, text) in changes
    text = String(strip(text))
    r >= 2 || continue
    r <= length(rows) && c <= length(rows[r]) && rows[r][c] == text && continue
    push!(get!(Vector{Tuple{Int,String}}, byrow, r), (c, text))
  end
  isempty(byrow) && return v
  row_text(r) = foldl(((t, (c, x)) -> Csvs.with_cell(t, s.mark, c, x)), byrow[r];
                      init=r <= length(s.lines) ? join(b.lines[s.lines[r]], "\n") : empty_row(s))
  old = sort([r for r in keys(byrow) if r <= length(s.lines)])
  # New rows go after the last, up to the last of them that has something in it
  new = sheet_whole(v) ? sort([r for r in keys(byrow) if r > length(s.lines)]) : Int[]
  while !isempty(new) && all(((_, x),) -> isempty(x), byrow[new[end]])
    pop!(new)
  end
  added = [r in keys(byrow) ? row_text(r) : empty_row(s) for r in length(s.lines)+1:(isempty(new) ? length(s.lines) : new[end])]
  stop = last(s.lines[end])   # the last line of the last row
  if isempty(old)
    isempty(added) && return v
    add_line!(b, stop, join(added, "\n"))
  else
    # With new rows, the change goes on to the last line, so that they're in it too
    lo, hi = first(s.lines[old[1]]), isempty(added) ? last(s.lines[old[end]]) : stop
    out = b.lines[lo:hi]
    # From the last row up, so that the lines of the rows above stay where they are
    for r in reverse(old)
      splice!(out, s.lines[r] .- (lo - 1), String.(split(row_text(r), '\n')))
    end
    text = join(out, "\n")
    isempty(added) || (text *= "\n" * join(added, "\n"))
    table_edit!(b, (lo, 0), (hi, length(b.lines[hi])), text)
  end
  current_sheet!(v, e)
  v
end

"Take away the rows `rows` of the table of `v`, and the lines that they're on. It's one change."
delete_rows!(v, rows) = sheet_edits(v) ? delete_rows!(v, (v.table::FileSheet).table.rows, rows) : v
delete_rows!(v, ::Databases.Fetched, rows) = (foreach(r -> delete_row!(v, r), sort(unique(rows), rev=true)); v)
delete_rows!(v, ::AbstractVector, rows) = begin
  e = editor(v)
  b = e.buf
  s = current_sheet!(v, e)
  rows = sort(unique(r for r in rows if 2 <= r <= length(s.lines)), rev=true)
  isempty(rows) && return v
  length(rows) == 1 && return delete_row!(v, rows[1])
  out = copy(b.lines)
  foreach(r -> deleteat!(out, s.lines[r]), rows)
  n = length(b.lines)
  table_edit!(b, (1, 0), (n, length(b.lines[n])), join(out, "\n"))
  current_sheet!(v, e)
  v
end
