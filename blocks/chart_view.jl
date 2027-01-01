# The view of a `chart` block: a table's numbers as bars, as lines, as a pie, as a heatmap, as ridges, as violins or as boxes
#
# A code block in the language `chart` draws the numbers of a table of the
# page as bars, as lines, as a pie, as a heatmap, as ridges, as violins or as boxes. chart.jl says how the block is written,
# and works out where each bar goes. A drop-down at the top of the chart
# chooses its kind, and another ticks the columns that it draws. The mouse
# over a bar, a dot, a slice or a square says its number. A click on a name
# over the chart, or on the square of a column in the list of columns, opens a
# card of colours that chooses the colour of that column or row.

@use "github.com/jkroso/Prospects.jl" @def
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" inputs paint_key padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe reuse! window_of with_theme handled draw ui rect popup! close_popup! show_tooltip! hide_tooltip! ishovered cursor placed! with_clip Icon click_starts! click_ends!
@use "../files/pictures" picture
@use "../html" escape
@use "../html_runtime" need! stepped
@use "../markdown" Kind tablecells
@use "./calc_async" CALC_GEN
@use "./sheet" folded
@use "github.com/jkroso/Units.jl" => Units
@use "./chart" => Charts
@use "github.com/jkroso/UI.jl" focus inside redraw_in! ColorPicker popups
@use Colors: @colorant_str, RGBA, RGB, HSV, Colorant
@use "../base" exports...
@use "./csv_view" exports...
@use "./takeoff_view" exports...
@use "./rows_from" exports...
@use "../files/media_view" chart_file chart_path named_table_file istable table_rows
@use "./sleep" tables_now!

export CHART_KINDS, CHART_MENU, ChartMenu, ChartMenuButton, ChartMenuRow, PIE_H, PLOT_H, PlotArea,
       cell_amount, chart_buttons_shown, chart_colour, chart_columns, chart_data, chart_hit, chart_unit, chart_units, choose_unit!,
       chart_html, chart_kind_place, chart_list_open, chart_measure, chart_menu_button, chart_part,
       column_shown, draw_marks, plain_cell, plot_height, plot_wide, row_count, shown!, table_amounts,
       take_chart_row!, toggle_column!

export ChartTab, Flight, Slide, chart_tab, chart_tabs, flown, slid, spark_row

export CHART_COLOURS, ChartColours, ColourReset, ColourSwatch, ColumnColour, chart_hex, chart_hue, chart_paint, chart_paints, colour_name, colour_title,
       open_colours!, set_colour!

const PLOT_H = 260px   # how tall bars and lines are
const PIE_H = 220px    # and a pie
"The colour at place `k` of a chart. Past the eighth, the colours come round again darker, then lighter: see `Charts.shade`."
chart_colour(k::Integer) = begin
  cs = series_colours()
  place, shift = Charts.shade(k, length(cs))
  shift == 0 && return cs[place]
  c = convert(RGBA{Float64}, cs[place])
  towards(x) = shift > 0 ? x + (1 - x) * shift : x * (1 + shift)
  RGBA(towards(c.r), towards(c.g), towards(c.b), 1.0)
end

"The part of a chart that shows the bars, the lines or the pie"
@def mutable struct PlotArea <: SemanticUI
  of::Any = nothing
  down::Bool = false    # the mouse button went down on a group of a treemap or a sunburst, or a name over it
  was::Any = nothing    # the node that had the keyboard before it went down
  opens::Any = nothing  # the group that the click opens, as the names that lead to it
  picks::Int = 0        # the place of the colour whose name the mouse button went down on, or 0
end

"The colour that `word` of a chart's `colours` line names: one of the chart's own by its name, like red, or one like #2a78d6 or navy. A word that names no colour is nothing."
chart_paint(word::AbstractString) = begin
  w = lowercase(strip(word))
  k = findfirst(==(w), Charts.PALETTE)
  k === nothing || return series_colours()[k]
  try convert(RGBA{Float64}, parse(Colorant, w)) catch; nothing end
end

const NO_PAINT = Dict{Int,Any}()

"The colour of each place of the chart `v`, which shows `d`, that its `colours` line names. See `Charts.paint`."
chart_paints(v::ChartView, d=shown!(v)) = begin
  isempty(v.spec.colours) && return NO_PAINT
  out = Dict{Int,Any}()
  for (k, word) in Charts.paint(v.spec, d, v.spec.kind; focus=v.focus)
    c = chart_paint(word)
    c === nothing || (out[k] = c)
  end
  out
end

"""
The place of the colour that the place `k` of the chart `v` is drawn in. It's
`k`, but a row of a slope chart that the `colours` line gives no colour is in
ink (0), or in the first colour when it went up the most.
"""
drawn_place(v::ChartView, k::Integer) = begin
  (v.spec.kind == :slope && k > 1 && !haskey(chart_paints(v), k)) || return Int(k)
  i = findfirst(m -> m.kind == :line && m.label == k - 1, v.marks)
  i === nothing ? 0 : v.marks[i].colour
end

"The colour at place `k` of the chart `v`: the one that its `colours` line gives it, or its own"
chart_hue(v::ChartView, k::Integer) = begin
  at = drawn_place(v, k)
  at == 0 ? colours.ink : get(() -> chart_colour(at), chart_paints(v), at)
end

"The places of the colours of the chart `v`, each with the name of what has it: see `Charts.colour_names`"
colour_names(v::ChartView) = Charts.colour_names(shown!(v), v.spec.kind; focus=v.focus)

"The name of the column or the row that has the colour at place `k` of the chart `v`, or \"\" for none"
colour_name(v::ChartView, k::Integer) = begin
  names = colour_names(v)
  i = findfirst(p -> p.first == k, names)
  i === nothing ? "" : names[i].second
end

"What the card of colours of the place `k` of the chart `v` calls what it colours: the name of its column or its row, or what a chart of one colour draws in it"
colour_title(v::ChartView, k::Integer) = begin
  name = colour_name(v, k)
  isempty(name) || return name
  get(Dict(:heatmap => "The squares", :ridgeline => "The ridges", :violin => "The violins", :boxplot => "The boxes"), v.spec.kind, "")
end

"""
True when a click can choose the colour at place `k` of the chart `v`. A column
with no name can't, because a colour with no name in the `colours` line goes to
the first place that no name takes. A chart of one colour can.
"""
choosable(v::ChartView, k::Integer) = !isempty(colour_name(v, k)) || v.spec.kind in Charts.ONE_COLOURED && k == 1

"The place of a colour of the chart `v` that the mouse is on, whose colour a click there chooses: its `:pick` mark, or nothing"
pick_under_mouse(v::ChartView, w) = begin
  m = Charts.pick_at(v.marks, num(w.mouse[1]) - v.box[1], num(w.mouse[2]) - v.box[2])
  m === nothing || !choosable(v, m.colour) ? nothing : m
end

reread!(v::ChartView, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  v.spec = Charts.chart(lines)
  v.shown = nothing
  v
end

# The chart of a file is no block of a page, so it has no lines to write. It keeps a change to its settings itself.
write_block!(v::ChartView, lang, new::Vector{String}; typing=false, reread::Bool=true) =
  v.table === nothing ? invoke(write_block!, Tuple{Any,Any,Vector{String}}, v, lang, new; typing, reread) : reread!(v, new)

"The text of a cell without the marks that make it bold or code"
plain_cell(text) = begin
  s = strip(text)
  (occursin('*', s) || occursin('_', s) || occursin('`', s)) ? String(strip(replace(s, r"\*\*|__|`" => ""))) : String(s)
end

const PageTable = @NamedTuple{first::Int, last::Int, under::String, rows::Vector{Vector{String}}, headed::Bool, ranged::Bool}

table_rows_vec(rows::Vector{Vector{String}}) = rows
table_rows_vec(rows) = Vector{String}[String[String(c) for c in r] for r in rows]

"Normalize a table entry pushed by `block_tables!` into `PageTable`, accepting any field order and defaulting `headed=true` and `ranged=false`."
page_table(entry::PageTable, i::Int, t::Int, under::AbstractString) = entry
page_table(entry::NamedTuple, i::Int, t::Int, under::AbstractString) = (
  first = Int(get(entry, :first, i)),
  last = Int(get(entry, :last, t)),
  under = String(get(entry, :under, under)),
  rows = table_rows_vec(entry.rows),
  headed = Bool(get(entry, :headed, true)),
  ranged = Bool(get(entry, :ranged, false)),
)

"Collector passed to `block_tables!` that normalizes extension NamedTuples into `PageTable` while staying readable as an `AbstractVector{PageTable}`."
struct PageTableSink <: AbstractVector{PageTable}
  items::Vector{PageTable}
  first::Int
  last::Int
  under::String
end
Base.size(s::PageTableSink) = size(s.items)
Base.IndexStyle(::Type{PageTableSink}) = IndexLinear()
Base.getindex(s::PageTableSink, k::Int) = s.items[k]
Base.push!(s::PageTableSink, entry::PageTable) = (push!(s.items, entry); s)
Base.push!(s::PageTableSink, entry::NamedTuple) = (push!(s.items, page_table(entry, s.first, s.last, s.under)); s)
Base.append!(s::PageTableSink, entries) = (for entry in entries; push!(s, entry); end; s)

"""
Every table of the page that shows: each table, each spreadsheet and each
sheet. Each one has its first and last line, the heading that it's under, and
the text of each cell of each row. A formula's cell holds what the formula
comes to, and a cell with a sum in it holds what the sum shows. `headed` is true when the first row has the names of the columns.
"""
page_tables(e) = begin
  b = e.buf
  slot = (:tables, b.path)
  ver = (b.version, table_reads[], sums_run[], CALC_GEN[], page_day(e))
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == ver && return hit[2]
  ks = kinds(b)
  out = PageTable[]
  under = ""
  i = 1
  while i <= length(ks)
    k = ks[i]
    stop = i
    if k.kind == Kind.heading
      under = plain_cell(rest(b.lines[i], k.prefix))
    elseif k.kind == Kind.table
      run = table(b, i)
      if run !== nothing && run[1] == i
        # A chart draws what a sum in a cell shows, and not its code
        rows = [String[plain_cell(sums_shown(e, r, c.lo, rest(head(b.lines[r], c.hi), c.lo))) for c in tablecells(b.lines[r])] for r in tablerows(run)]
        push!(out, (first=i, last=run[2], under=under, rows=rows, headed=true, ranged=false))
        stop = run[2]
      end
    elseif k.kind == Kind.fence && k.level == 0
      t = codeblock(b, i)[2]
      if haskey(BLOCKS, k.lang) && t > i && ks[t].kind == Kind.fence && ks[t].level == 1
        tables_now!(e, k.lang, BLOCKS[k.lang], i, t, under, PageTableSink(out, i, t, under))
      end
      stop = max(i, t)   # a table in a block of code isn't one
    elseif k.kind == Kind.paragraph && (rows = table_rows(e, i)) !== nothing
      push!(out, (first=i, last=i, under=under, rows=rows, headed=true, ranged=false))   # a line that shows a CSV file as a table
    end
    i = stop + 1
  end
  e.flows[slot] = (ver, out)
  out
end

"""
The rows that a chart draws: its own, or those of a table of the page. With
`from`, that's the first table under the heading that `from` names, or the
tables that it names with commas between them. Without it, it's the table
that's nearest above the chart, or the first one under it. `c` is what the
block says, or other settings to try, and `most` is as Charts.data has it.
"""
chart_data(e, v::ChartView, c::Charts.Chart=v.spec; most=Charts.MOST) = begin
  # The chart of a file draws the file's rows
  v.table === nothing || return Charts.data(c, v.table, headed=true; most)
  isempty(c.rows) || return Charts.data(c, c.rows; most)
  drawn = chart_file(e, c; most)   # `from` can name a CSV file
  drawn === nothing || return drawn
  tables = page_tables(e)
  k = drawn_table(e, v, c, tables)
  k == 0 || return table_data(e, c, tables[k]; most)
  names = chart_sources(c)
  length(names) > 1 && return Charts.joined(c, [chart_part(e, c, tables, name; most) for name in names], names; most)
  Charts.nothing_to_draw(isempty(c.from) ?
    "This page has no table yet. Put a table, a spreadsheet or a sheet over this chart, and the chart draws its numbers." :
    "This page has no table called “$(c.from)”. A table is called by the heading over it, with a number after it for the second table under that heading.")
end

"The place among `tables`, the tables of the page of `e`, of the one table that the chart `v` draws with the settings `c`, or 0 for none"
drawn_table(e, v::ChartView, c::Charts.Chart, tables) =
  isempty(c.from) ? something(findlast(t -> t.last < v.first, tables), findfirst(t -> t.first > v.last, tables), 0) :
                    something(named_table(e, tables, c.from), 0)

"What the chart `c` draws of `t`, a table of the page of `e`"
table_data(e, c::Charts.Chart, t; most=Charts.MOST) =
  sheet_rows(e, t) ? sheet_data(c, t; most) : Charts.data(c, t.rows, headed=t.headed, by_first=t.ranged, values=table_amounts(e, t), most=most)

"""
True when `t`, a table of the page of `e`, is a sheet's names and their
values, a row for each name. A chart of it draws one column of numbers, so
its list of columns lists the sheet's rows, and its `show` line names the rows
that it draws. A sheet over a range is a table with a column for each name, so
it isn't one.
"""
sheet_rows(e, t) = !t.headed && !t.ranged && table_kind(e, t) == "sheet"

"The values of the rows of `t`, a sheet's names and values"
sheet_values(t) = String[r[2] for r in t.rows if length(r) >= 2]

"The unit of the rows of `t`, a sheet's names and values, that the chart `c` draws: see `Charts.unit_drawn`"
sheet_unit(c::Charts.Chart, t) = Charts.unit_drawn(c, sheet_values(t))

"The rows of `t`, a sheet's names and values, whose values are numbers in the unit that the chart `c` draws, in the order of the sheet"
sheet_in_unit(c::Charts.Chart, t) = begin
  unit = sheet_unit(c, t)
  filter(t.rows) do r
    length(r) >= 2 && !isempty(strip(r[1])) || return false
    u = Charts.unit_of(r[2])
    u !== nothing && Charts.same_unit(u, unit)
  end
end

"The names of the rows of `t`, a sheet's names and values, that the chart `c` can draw: those whose values are numbers in its unit, in the order of the sheet"
sheet_names(c::Charts.Chart, t) = unique(String[String(strip(r[1])) for r in sheet_in_unit(c, t)])

"""
The rows of `t`, a sheet's names and values, that the chart `c` draws: those in
its unit that its `show` line names, or each row in its unit. A `show` line that
names no row in that unit is for another unit, so the chart draws each row in it.
"""
sheet_drawn(c::Charts.Chart, t) = begin
  rows = sheet_in_unit(c, t)
  isempty(c.show) && return rows
  named = filter(r -> any(n -> Charts.same(n, r[1]), c.show), rows)
  isempty(named) ? rows : named
end

"The words for the unit `u` of a sheet's rows, as a list or a button says it"
unit_words(u::AbstractString) = u == Charts.NO_UNIT ? "No unit" : String(u)

"What the chart `c` draws of `t`, a sheet's names and values: the rows in its unit that its `show` line names, or each row in its unit"
sheet_data(c::Charts.Chart, t; most=Charts.MOST) = begin
  for name in c.show
    any(r -> Charts.same(r[1], name), t.rows) || return Charts.nothing_to_draw("The sheet has no row called “$(name)”.")
  end
  rows = sheet_drawn(c, t)
  isempty(rows) && !isempty(c.unit) && return Charts.nothing_to_draw("The sheet has no row in $(c.unit).")
  every = Charts.Chart(c.kind, c.title, c.by, String[], c.from, c.rows, c.other, c.x, c.y, c.colours)
  Charts.data(every, rows; most)
end

"The units of the rows of the sheet that the chart `v` draws, each with how many rows are in it, the unit of the most rows first. A chart of anything but a sheet has none."
chart_units(v::ChartView) = (t = drawn_sheet(editor(v), v); t === nothing ? Pair{String,Int}[] : Charts.units_of(sheet_values(t)))

"The table of the page of `e` that the chart `v` draws, when it's a sheet's names and values, or nothing"
drawn_sheet(e, v::ChartView) = begin
  c = v.spec
  (v.table === nothing && isempty(c.rows) && chart_path(e, c) === nothing) || return nothing
  tables = page_tables(e)
  k = drawn_table(e, v, c, tables)
  k != 0 && sheet_rows(e, tables[k]) ? tables[k] : nothing
end

"The tables that the `from` of the chart `c` names, with commas between them. It's one name, or none, for a chart that draws one table."
chart_sources(c::Charts.Chart) = Charts.listed(c.from)

"What the chart `c` draws of `name`, one of the several tables that it draws: the table under a heading of the page, or a CSV file"
chart_part(e, c::Charts.Chart, tables, name; most=Charts.MOST) = begin
  if istable(name)
    t = named_table_file(e, abspath(docdir(e), expanduser(name)))
    return isempty(t.problem) ? Charts.data(c, t.rows, headed=true, part=true, most=most) : Charts.nothing_to_draw(t.problem)
  end
  k = named_table(e, tables, name)
  k === nothing && return Charts.nothing_to_draw("This page has no table called “$(name)”. A table is called by the heading over it.")
  Charts.data(c, tables[k].rows, headed=tables[k].headed, by_first=tables[k].ranged, part=true, values=table_amounts(e, tables[k]), most=most)
end

"The amount of each cell of a Markdown table, where the cell is one sum and the amount has a unit. Any other cell is nothing, and so is a table that isn't rows of the page."
table_amounts(e, t) = begin
  b = e.buf
  run = table(b, t.first)
  (run === nothing || run[1] != t.first) && return nothing
  rows = Vector{Any}[]
  for r in tablerows(run)
    push!(rows, Any[cell_amount(e, r, c.lo, rest(head(b.lines[r], c.hi), c.lo)) for c in tablecells(b.lines[r])])
  end
  rows
end

"The amount a cell holds, when the cell is one sum and that amount has a unit. The % in an amount goes into its number, as the cell shows it."
cell_amount(e, i::Int, col::Int, text::AbstractString) = begin
  m = match(INLINE_CODE, text)
  m === nothing && return nothing
  strip(text) == INLINE * m[1] * "`" || return nothing
  code = String(m[1])
  n = ordinal(e, i, col + length(text, 1, m.offset) + 1, code)
  made(e, code, n)
  value = get(e.nodes, (:amount, e.buf.path, code, n), nothing)
  value isa Units.Unit || return nothing
  y = folded(value)
  y isa Units.Unit ? y : nothing
end

"True when two `Charts.Data` snapshots hold the exact same chart data."
same_chart_data(a::Charts.Data, b::Charts.Data) =
  a.problem == b.problem && a.labels == b.labels && a.before == b.before && a.after == b.after &&
  a.more == b.more && a.apart == b.apart && a.colours == b.colours && a.x == b.x && a.y == b.y &&
  a.days_from == b.days_from && a.tables == b.tables && a.within == b.within &&
  length(a.series) == length(b.series) &&
  all(i -> (sa = a.series[i]; sb = b.series[i]; sa.name == sb.name && sa.before == sb.before && sa.after == sb.after && sa.values == sb.values), eachindex(a.series))

"What the chart shows. It's worked out again when the page has changed."
shown!(v::ChartView) = begin
  e = editor(v)
  key = (e.buf.version, v.first, v.lines, table_reads[], sums_run[], CALC_GEN[], page_day(e), objectid(v.table))
  if v.shown !== nothing && v.shown[1] == key
    return v.shown[2]
  end
  d = chart_data(e, v)
  prev = v.shown !== nothing ? v.shown[2] : nothing
  if prev isa Charts.Data && same_chart_data(prev, d)
    v.shown = (key, prev)
    return prev
  end
  v.shown = (key, d)
  d
end

"How wide `text` is in the font of a chart's words, at the size `size`"
chart_measure(text, size) = num(measure(Face(SANS, "", px(size), colours.ink, false), text))

"The kinds of chart: the icon of each one, and its name in the list of kinds"
const CHART_KINDS = ((:bars, "bar-chart", "Bars"), (:lines, "graph-up", "Lines"), (:pie, "pie-chart", "Pie"), (:doughnut, "life-preserver", "Doughnut"), (:heatmap, "grid-3x3-gap", "Heatmap"),
                     (:ridgeline, "water", "Ridgeline"), (:violin, "symmetry-vertical", "Violin"), (:boxplot, "align-center", "Box plot"),
                     (:waffle, "grid-fill", "Waffle"), (:slope, "shuffle", "Slope"),
                     (:treemap, "grid-1x2", "Treemap"), (:sunburst, "bullseye", "Sunburst"),
                     (:sparkline, "activity", "Sparkline"))
const CHART_MENU = :chart_menu   # the key of the list that a button at the top of a chart opens
push!(BLOCK_ICONS, "grid-fill", "shuffle", "grid-1x2", "bullseye", "life-preserver")
push!(BLOCK_ICONS, "activity")
push!(BLOCK_ICONS, "list-check", "square", "check2-square", "chevron-down", "grid-3x3-gap", "water", "symmetry-vertical", "align-center")

"""
A button at the top of a chart that opens a list under it. One is for the
kind of chart, and shows the icon of the kind that it is now. Its list makes
the chart bars, lines, a pie, a heatmap, a ridgeline, a violin chart, a box plot, a waffle or a slope chart. The other is for the columns of numbers. Its
list has a tick box for each column of the table, and the chart draws the
columns that are ticked. A sheet's numbers are in one column, so for a sheet
the list has a tick box for each row. Each button is only an icon, so the title has room.
A chart of a sheet whose rows are in several units has a third button, which
says the unit that the chart draws. Its list chooses another unit.
"""
@def mutable struct ChartMenuButton <: SemanticUI
  of::Any = nothing     # the chart
  what::Symbol = :kind  # :kind, :columns or :unit
  open::Bool = false    # its list shows
end
"""
The list that floats under such a button. The arrows pick a row, and Return or
a click takes it. A kind closes the list. A column is ticked or unticked, and
the list stays for the next one. Esc, or a click somewhere else, closes it.
"""
@def mutable struct ChartMenu <: SemanticUI
  button::Any = nothing
  side::Symbol = :bottom               # the side of the button that it's on
  pick::Int = 1                        # the row that Return takes
  seen::Int = 0                        # the row that was picked when it was last drawn. A row that the keys pick is brought in sight.
  names::Vector{String} = String[]     # the columns of a list of columns, in the order of their table, or the units of a list of units
  counts::Vector{Int} = Int[]          # how many rows of the sheet are in each unit of a list of units
  sheet::Bool = false                  # the list of columns is of the rows of a sheet
  rows::Vector{Any} = Any[]            # its rows, kept between frames
  scroll::Any = nothing                # what scrolls a long list
end
"A row of that list: a kind of chart, or a column"
@def mutable struct ChartMenuRow <: SemanticUI
  menu::Any = nothing
  k::Int = 0
  square::Any = nothing   # the square of its column's colour, kept between frames
end

"The place in CHART_KINDS of the kind of the chart `v`"
chart_kind_place(v::ChartView) = something(findfirst(k -> k[1] == v.spec.kind, CHART_KINDS), 1)

"The button of the chart `v` that opens the list of `what`: :kind, :columns or :unit"
chart_menu_button(v::ChartView, what::Symbol) = block_part!(() -> ChartMenuButton(of=v, what=what), v, what)

"""
The columns of numbers that the chart `v` can draw, in the order of their
table. They're the columns that a `show` line can name, so a column with no
heading isn't one of them. A chart of a sheet draws its rows, so for it
they're the names of the rows whose values are numbers.
"""
chart_columns(v::ChartView) = begin
  e, c = editor(v), v.spec
  t = drawn_sheet(e, v)
  t === nothing || return sheet_names(c, t)
  showing(names) = Charts.Chart(:bars, "", c.by, names, c.from, c.rows, String[])
  several = several_sources(e, c)
  every = isempty(several) ? [chart_data(e, v, showing(String[]), most=typemax(Int))] :
                             [chart_part(e, showing(String[]), page_tables(e), name, most=typemax(Int)) for name in several]
  found = unique(s.name for d in every for s in d.series if !isempty(s.name))
  filter(name -> isempty(chart_data(e, v, showing([name])).problem), found)
end

"True when the chart `v` draws the column `name`: its `show` line names it, or it has no `show` line. For a sheet, `name` is a row, which it draws as `sheet_drawn` says."
column_shown(v::ChartView, name) = begin
  t = v.spec.show
  isempty(t) && return true
  s = drawn_sheet(editor(v), v)
  s === nothing && return any(n -> Charts.same(n, name), t)
  any(r -> Charts.same(r[1], name), sheet_drawn(v.spec, s))
end

"""
Tick or untick the column `name` of the list `m`, so that the chart draws it
or stops drawing it. The `show` line names the columns that are ticked, and
it goes when every column is. The last column that's ticked stays ticked,
because a chart draws one column at least.
"""
toggle_column!(m::ChartMenu, name) = begin
  v = m.button.of
  on = filter(n -> column_shown(v, n), m.names)
  if column_shown(v, name)
    length(on) == 1 && return handled
    filter!(n -> !Charts.same(n, name), on)
  else
    on = filter(n -> n in on || Charts.same(n, name), m.names)
  end
  c = deepcopy(v.spec)
  c.show = length(on) == length(m.names) ? String[] : on
  write_block!(v, CHART, Charts.written(c))
  handled
end

"How many rows the list `m` has"
row_count(m::ChartMenu) = m.button.what == :kind ? length(CHART_KINDS) : length(m.names)

"The unit of the rows of the sheet that the chart `v` draws, or \"\" for a chart of anything but a sheet"
chart_unit(v::ChartView) = (t = drawn_sheet(editor(v), v); t === nothing ? "" : sheet_unit(v.spec, t))

"""
Make the chart `v` draw the rows of its sheet in the unit `u`. The `unit` line
names it, unless it's the unit of the most rows, which the chart draws without one.
"""
choose_unit!(v::ChartView, u::AbstractString) = begin
  units = chart_units(v)
  c = deepcopy(v.spec)
  c.unit = !isempty(units) && units[1].first == u ? "" : String(u)
  c.unit == v.spec.unit || write_block!(v, CHART, Charts.written(c))
  handled
end

"Take row `k` of the list `m`: make the chart that kind or that unit and close the list, or tick that column"
take_chart_row!(m::ChartMenu, k, w) = begin
  b = m.button
  k in 1:row_count(m) || return handled
  b.what == :columns && return toggle_column!(m, m.names[k])
  b.open = false
  close_popup!(w, CHART_MENU)
  b.what == :unit && return choose_unit!(b.of, m.names[k])
  act!(b.of, (:kind, CHART_KINDS[k][1]), w)
end

describe(b::ChartMenuButton) = begin
  # The unit's button says the unit, because no icon can
  shows = b.what == :unit ? label(unit_words(chart_unit(b.of)), 12px, color=colours.dim) :
                            Icon(b.what == :kind ? CHART_KINDS[chart_kind_place(b.of)][2] : "list-check", size=14px, color=colours.dim)
  Row(height(26px), padding(7px, 0px), child_gap=4px, radius(6px), Alignment.Center, name=b.what == :kind ? "Kind" : b.what == :unit ? "Unit" : "Columns",
      border(1px, :solid, b.open ? colours.accent : colours.line), background(ishovered(b) ? colours.hover : colours.bg),
    shows, Icon("chevron-down", size=9px, color=colours.dim))
end

cursor(::ChartMenuButton) = :hand
# The button shows what's on now, so its tooltip says what a click does
onmouse(b::ChartMenuButton, ev::MouseMove) = b.open ? nothing :
  show_tooltip!(ev.window, tip_label(b.what == :kind ? "Choose the kind of chart" :
                                     b.what == :unit ? "Choose the unit of the rows that the chart draws" :
                                     drawn_sheet(editor(b.of), b.of) === nothing ? "Choose the columns that the chart draws" :
                                     "Choose the rows of the sheet that the chart draws"), b,
                placement=:bottom, gap=6px)
onkey(b::ChartMenuButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::ChartMenuButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  v = b.of
  hide_tooltip!(ev.window)
  units = b.what == :unit ? chart_units(v) : Pair{String,Int}[]
  names = b.what == :columns ? chart_columns(v) : b.what == :unit ? first.(units) : String[]
  pick = b.what == :kind ? chart_kind_place(v) : b.what == :unit ? something(findfirst(==(chart_unit(v)), names), 1) : 1
  b.open = true
  sheet = b.what == :columns && drawn_sheet(editor(v), v) !== nothing
  menu = v.parts[(:menu, b.what)] = ChartMenu(button=b, pick=pick, names=names, counts=last.(units), sheet=sheet)
  popup!(ev.window, menu, anchor=b, placement=:bottom, gap=9px, width=b.what == :columns ? 220px : 150px, key=CHART_MENU,
         onclose=() -> (b.open = false), theme=component_theme(editor(v).zoom))
  handled
end

describe(m::ChartMenu) = begin
  n = row_count(m)
  length(m.rows) == n || (m.rows = Any[ChartMenuRow(menu=m, k=k) for k in 1:n])
  n == 0 && return m.sheet ? float_list(nothing, float_none("The sheet has no row with a number"), name="Rows") :
                             float_list(nothing, float_none("The table has no column of numbers"), name="Columns")
  m.scroll === nothing && (m.scroll = Scroll(width(grow=grow)))
  # Half a row at the bottom says that the list goes on
  m.scroll.height = height(n <= MOST_CHOICES ? n * FLOAT_ROW : MOST_CHOICES * FLOAT_ROW - FLOAT_ROW / 2)
  m.seen == m.pick || (m.seen = m.pick; scroll_into_view!(m.scroll, FLOAT_ROW * (m.pick - 1), FLOAT_ROW * m.pick))
  float_list(nothing, reuse!(m.scroll, Column(width(grow=grow), Alignment.Start, m.rows...)),
             name=m.button.what == :kind ? "Kinds" : m.button.what == :unit ? "Units" : m.sheet ? "Rows" : "Columns")
end

placed!(m::ChartMenu, side) = (m.side = side; nothing)
draw(ctx, size, ui::ConcreteRect, m::ChartMenu) = caret(ctx, ui, m.side, rect(m.button))

onkey(m::ChartMenu, ev::KeyPress{Keys.down}) = unmodified(ev) ? (m.pick = min(m.pick + 1, max(1, row_count(m))); handled) : nothing
onkey(m::ChartMenu, ev::KeyPress{Keys.up}) = unmodified(ev) ? (m.pick = max(m.pick - 1, 1); handled) : nothing
onkey(m::ChartMenu, ev::KeyPress{Keys.enter}) = unmodified(ev) ? take_chart_row!(m, m.pick, ev.window) : nothing

describe(r::ChartMenuRow) = begin
  m = r.menu
  v = m.button.of
  r.k <= row_count(m) || return Box(height(0px))
  if m.button.what == :kind
    _, icon, name = CHART_KINDS[r.k]
    return float_row(name, picked=m.pick == r.k, on=chart_kind_place(v) == r.k, icon=icon)
  end
  if m.button.what == :unit
    u, n = m.names[r.k], m.counts[r.k]
    return float_row(unit_words(u), n == 1 ? "1 row" : "$n rows", picked=m.pick == r.k, on=u == chart_unit(v))
  end
  name = m.names[r.k]
  on = column_shown(v, name)
  # A column that the chart draws has the square of its colour at the right of its row
  k = on && v.spec.kind in (:bars, :lines, :sparkline) ? something(findfirst(s -> Charts.same(s.name, name), shown!(v).series), 0) : 0
  r.square === nothing && (r.square = ColumnColour(row=r))
  r.square.place = k
  float_row(name, picked=m.pick == r.k, icon=on ? "check2-square" : "square", tint=on ? colours.accent : nothing, after=k > 0 ? (r.square,) : ())
end

cursor(::ChartMenuRow) = :hand
onkey(r::ChartMenuRow, ev::KeyPress{Keys.mouse_left}) = take_chart_row!(r.menu, r.k, ev.window)
# The mouse picks the row that it's over, as the arrow keys do. It's in sight already, so the list doesn't scroll to it.
onmouse(r::ChartMenuRow, ::MouseMove) = (m = r.menu; m.pick = m.seen = r.k; handled)

# --- the card of colours ---------------------------------------------------------------------

const CHART_COLOURS = :chart_colours   # the key of the card of colours
const COLOURS_W = 240px                # how wide the card is: a colour picker, and the edge and the padding of the list round it
const SWATCH_W = 20px                  # a swatch of one of the chart's own colours
const COLOURS_PAD = 13px               # in from the edge of the list to the colours, as far as the picker has its square in

"""
A card that chooses the colour of a column of a chart, or of a row of a pie or
of a waffle. Its name is at its top. A swatch of each of the chart's own
colours is under it, and a colour picker for any other colour is under them.
The colour that it chooses goes in the chart's `colours` line, and the chart
shows it at once. ⌘Z takes it back. Esc, or a click somewhere else, closes it.
"""
@def mutable struct ChartColours <: SemanticUI
  of::Any = nothing        # the chart
  place::Int = 0           # the place of the colour that it chooses
  name::String = ""        # the column or the row that has that colour
  from::Any = nothing      # the square in the list of columns that it was opened from, or nothing for a place in the chart
  at::Any = nothing        # where that place in the chart is, from its top left: its left, top, width and height
  side::Symbol = :bottom   # the side of what it was opened from that it's on
  reset::Any = nothing     # the button that gives it its own colour again
  swatches::Vector{Any} = Any[]
  picker::Any = nothing    # the colour picker under the swatches
  shows::String = ""       # the colour that the picker was last set to, as a hex code
end

"The button at the top of the card of colours that gives its column or its row the colour that it has by itself again"
@def mutable struct ColourReset <: SemanticUI
  card::Any = nothing
end

"A swatch of one of the chart's own colours, in the card of colours. A click on it gives its colour to the card's column."
@def mutable struct ColourSwatch <: SemanticUI
  card::Any = nothing
  k::Int = 0               # its place in Charts.PALETTE
end

"""
The square of a column's colour, at the right of the column's row in the list
of columns. A click on it opens the card of colours beside the list.
"""
@def mutable struct ColumnColour <: SemanticUI
  row::Any = nothing       # its row in the list
  place::Int = 0           # the place of its column's colour
end

"A colour as a hex code, like #2a78d6"
chart_hex(c) = (rgb = convert(RGB, c); "#" * join(string(round(Int, 255 * clamp(x, 0, 1)), base=16, pad=2) for x in (rgb.r, rgb.g, rgb.b)))

"""
Open the card of colours for the place `k` of the chart `v`. It goes under
`at`, the place in the chart that was clicked, from the chart's top left, or
under the first place in the chart with that colour. Or it goes beside `from`,
the square of a column in the list of columns.
"""
open_colours!(v::ChartView, k::Integer, w; from=nothing, at=nothing) = begin
  choosable(v, k) || return handled
  hide_tooltip!(w)
  card = ChartColours(of=v, place=k, name=colour_name(v, k), from=from, at=at)
  aim = colours_aim(card)
  aim === nothing && return handled
  v.parts[:colours] = popup!(w, card, anchor=(aim.left, aim.top, aim.width, aim.height), placement=from === nothing ? :bottom : :right,
                             gap=from === nothing ? 9px : 8px, width=COLOURS_W, key=CHART_COLOURS, theme=component_theme(editor(v).zoom))
  handled
end

"Where the card `m` points to in the window: the square that it was opened from, or the swatch over its chart that has its colour. Nothing when that's gone."
colours_aim(m::ChartColours) = begin
  m.from === nothing || return rect(m.from)
  v = m.of
  if m.at === nothing
    i = findfirst(p -> p.kind == :pick && p.colour == m.place, v.marks)
    i === nothing && return nothing
    m.at = v.marks[i].at
  end
  (left=px(v.box[1] + m.at[1]), top=px(v.box[2] + m.at[2]), width=px(m.at[3]), height=px(m.at[4]))
end

"Keep the card of colours of the chart `v` under the swatch that it was opened from, as the page scrolls"
follow_colours!(v::ChartView) = begin
  p = get(v.parts, :colours, nothing)
  p === nothing && return
  w = window_of(v)
  (w === nothing || !any(q -> q === p, popups(w))) && return (delete!(v.parts, :colours); nothing)
  m = p.content
  m isa ChartColours && m.from === nothing || return
  aim = colours_aim(m)
  aim === nothing || (p.anchor = (aim.left, aim.top, aim.width, aim.height))
  nothing
end

"""
Give the column or the row of the card `m` the colour `word`, in its chart's
`colours` line. The colour that it has by itself, or `word` nothing, takes it
out of the line. With `typing`, colours that come one soon after another, as a
drag in the picker gives them, are one step for ⌘Z.
"""
set_colour!(m::ChartColours, word; typing=false) = begin
  v = m.of
  own = Charts.own_colour(v.spec.kind, m.place)
  word !== nothing && own > 0 && lowercase(word) == Charts.PALETTE[own] && (word = nothing)
  c = Charts.recoloured(v.spec, shown!(v), v.spec.kind, m.place, m.name, word; focus=v.focus)
  write_block!(v, CHART, Charts.written(c); typing)
  handled
end

"The colour that the `colours` line of the chart of the card `m` gives its column or its row, as the line writes it, or nothing"
given(m::ChartColours) = (v = m.of; get(Charts.paint(v.spec, shown!(v), v.spec.kind; focus=v.focus), m.place, nothing))

"The place in Charts.PALETTE of the colour that the column or the row of the card `m` has now, or 0 when it has another colour"
chosen(m::ChartColours) = begin
  word = given(m)
  word === nothing && return Charts.own_colour(m.of.spec.kind, drawn_place(m.of, m.place))
  something(findfirst(==(lowercase(strip(word))), Charts.PALETTE), 0)
end

describe(m::ChartColours) = begin
  v = m.of
  now = chart_hue(v, m.place)
  isempty(m.swatches) && (m.swatches = Any[ColourSwatch(card=m, k=k) for k in eachindex(Charts.PALETTE)])
  if m.picker === nothing
    # Each colour that the picker gives goes to the chart. The keyboard goes back to the page, so ⌘Z takes the colour back.
    m.picker = ColorPicker(color=convert(HSV, now), card=false, onchange=p -> begin
      m.shows = chart_hex(p.color)
      set_colour!(m, m.shows; typing=true)
      focus(editor(v))
    end)
    m.shows = chart_hex(now)
  elseif chart_hex(now) != m.shows && m.picker.dragging == :none
    # A colour from somewhere else, like a swatch or ⌘Z, shows in the picker too
    m.picker.color = convert(HSV, now)
    m.shows = chart_hex(now)
  end
  c = found_colours()
  gap = (COLOURS_W - 2 * 7px - 2 * COLOURS_PAD - length(m.swatches) * SWATCH_W) / (length(m.swatches) - 1)
  m.reset === nothing && (m.reset = ColourReset(card=m))
  # The button that takes the colour back shows while the line gives it one
  float_list(nothing, Column(width(grow=grow), Alignment.Start,
      Row(width(grow=grow), height(26px), padding(0px, COLOURS_PAD - 6px, 0px, COLOURS_PAD), Alignment.Center,
        Row(width(grow=grow), height(grow=grow), Alignment.Center, clip=true, label(colour_title(v, m.place), 12px, color=c.dim, weight="Medium")),
        (given(m) === nothing ? () : (m.reset,))...),
      Row(padding(COLOURS_PAD, 4px), child_gap=gap, Alignment.Center, m.swatches...),
      m.picker), name="Colours")
end

placed!(m::ChartColours, side) = (m.side = side; nothing)
draw(ctx, size, ui::ConcreteRect, m::ChartColours) = m.side in (:top, :bottom) ? caret(ctx, ui, m.side, colours_aim(m)) : nothing

describe(s::ColourSwatch) = Box(fixed(SWATCH_W), height(SWATCH_W), name=titlecase(Charts.PALETTE[s.k]))

# The colour that the column has now has a ring round it, and the others grow a little under the mouse
draw(ctx, size, ui::ConcreteRect, s::ColourSwatch) = begin
  x, y, w = num(ui.left), num(ui.top), num(ui.width)
  cx, cy, r = x + w / 2, y + w / 2, w / 2
  fill = series_colours()[s.k]
  if chosen(s.card) == s.k
    round_box(ctx, cx - r + 0.75, cy - r + 0.75, 2r - 1.5, 2r - 1.5, r - 0.75; line=found_colours().ink, wide=1.5)
    disc(ctx, cx, cy, r - 4, fill)
  else
    disc(ctx, cx, cy, ishovered(s) ? r : r - 1.5, fill)
  end
end

cursor(::ColourSwatch) = :hand
onmouse(s::ColourSwatch, ev::MouseMove) = begin
  r = rect(s)
  r === nothing || show_tooltip!(ev.window, tip_label(titlecase(Charts.PALETTE[s.k])), r.left, r.top, r.width, r.height, placement=:top, gap=6px)
  handled
end
onkey(s::ColourSwatch, ev::KeyPress{Keys.mouse_left}) = (click_starts!(s, ev); handled)
onkey(s::ColourSwatch, ev::KeyRelease{Keys.mouse_left}) = click_ends!(s, ev) do
  set_colour!(s.card, Charts.PALETTE[s.k])
  focus(editor(s.card.of))
end

describe(r::ColourReset) = Box(height(22px), padding(6px, 0px), radius(5px), Alignment.Center, name="Reset",
                                background(ishovered(r) ? found_colours().pick : clear), label("Reset", 12px, color=found_colours().dim))

cursor(::ColourReset) = :hand
onmouse(r::ColourReset, ev::MouseMove) = begin
  q = rect(r)
  q === nothing || show_tooltip!(ev.window, tip_label("Click to give it the colour that it has by itself"), q.left, q.top, q.width, q.height,
                                 placement=:top, gap=6px)
  handled
end
onkey(r::ColourReset, ev::KeyPress{Keys.mouse_left}) = (click_starts!(r, ev); handled)
onkey(r::ColourReset, ev::KeyRelease{Keys.mouse_left}) = click_ends!(r, ev) do
  hide_tooltip!(ev.window)
  set_colour!(r.card, nothing)
  focus(editor(r.card.of))
end

describe(q::ColumnColour) = begin
  v = q.row.menu.button.of
  Box(fixed(14px), height(14px), radius(4px), background(chart_hue(v, q.place)),
      border(1px, :solid, ishovered(q) ? colours.ink : RGBA(colours.ink, 0.12)), name="Colour")
end

cursor(::ColumnColour) = :hand
onmouse(q::ColumnColour, ev::MouseMove) = begin
  r = rect(q)
  r === nothing || show_tooltip!(ev.window, tip_label("Choose the colour of this column"), r.left, r.top, r.width, r.height, placement=:top, gap=6px)
  handled
end
onkey(q::ColumnColour, ev::KeyPress{Keys.mouse_left}) = (click_starts!(q, ev); handled)
onkey(q::ColumnColour, ev::KeyRelease{Keys.mouse_left}) = click_ends!(q, ev) do
  open_colours!(q.row.menu.button.of, q.place, ev.window; from=q)
end

"True when one of the lists of the chart `v` is open: its kinds, its columns, its tables or its files"
chart_list_open(v::ChartView) = begin
  v.sourcing && return true
  any(k -> (b = get(v.parts, k, nothing); b !== nothing && b.open), (:kind, :columns, :unit)) && return true
  c = get(v.parts, :sources, nothing)
  c !== nothing && c.asking !== nothing
end

"""
True when the chart `v` shows its buttons: while the mouse is on the
chart, or one of their lists is open. At other times its bar shows only its
title, so the title has the whole bar. A chart with no title has no bar at
those times.
"""
chart_buttons_shown(v::ChartView) = ishovered(v) || chart_list_open(v)

chart_animating(v::ChartView) = (f = v.flight; f isa Opening || (f !== nothing && f.start != 0))

inputs(v::ChartView) = begin
  (chart_buttons_shown(v) || v.sourcing) && return nothing
  e = editor(v)
  d = shown!(v)
  (objectid(d), isempty(d.problem) ? "" : d.problem, v.spec.title, v.spec.kind,
   v.table === nothing, chart_tab(v), e.zoom, e.theme, e.look,
   colours.bg, colours.ink, colours.dim, colours.float, colours.line, colours.accent)
end

describe(v::ChartView) = begin
  e = editor(v)
  d = shown!(v)
  with_theme(component_theme(e.zoom)) do
    # The title's row is as tall as the bar, so what it clips is only a title too long for it. A row as tall as the text
    # would clip the tails of letters like p and y, which hang under the text's box.
    title = isempty(v.spec.title) ? () : (Row(width(grow=grow), height(grow=grow), padding(6px, 0px), Alignment.Center, clip=true,
                                              Box(label(v.spec.title, 13px, weight="Semibold"))),)
    buttons = chart_buttons_shown(v)
    # A waffle, a slope chart, a ridgeline, a violin chart or a box plot that switches between columns or tables has its tabs at the right of the bar
    switch = chart_tabs(v, d)
    gap = isempty(title) && !isempty(switch) ? (Box(width(grow=grow)),) : ()
    bar = buttons ?
      block_bar(chart_menu_button(v, :kind), Box(width(4px)), (v.table === nothing ? (source_button(v), Box(width(4px))) : ())..., chart_menu_button(v, :columns),
                # A chart of a sheet whose rows are in several units has a button that chooses the unit
                (length(chart_units(v)) > 1 ? (Box(width(4px)), chart_menu_button(v, :unit)) : ())...,
                (isempty(title) ? () : (rule(), title...))..., gap..., switch...) :
      block_bar(title..., gap..., switch...)
    plot = isempty(d.problem) ? block_part!(() -> PlotArea(of=v), v, :area) : block_note(d.problem)
    # A chart with no title has no room kept for its bar. The buttons lie over the top of the chart while the mouse is on it.
    # The list of tables and files goes under the bar, so while it's open the bar has its own room. So has a bar with tabs.
    isempty(title) && isempty(switch) && !v.sourcing && return Stack(block_look()..., clip=true, name="Chart", plot, (buttons ? (bar,) : ())...)
    Column(block_look()..., clip=true, name="Chart", bar, (v.sourcing ? from_picker_section(v) : ())..., plot)
  end
end

cursor(::ChartView) = :arrow
# Over a group of a treemap or a sunburst, or a name over it that goes back out, the mouse is a hand: a click opens it.
# So it is over the swatch of a name over the chart, or beside a pie or a waffle: a click chooses its colour.
cursor(a::PlotArea) = begin
  v = a.of
  w = window_of(v)
  w === nothing && return :arrow
  v.spec.kind in Charts.TREE_KINDS && Charts.opens(v.marks, num(w.mouse[1]) - v.box[1], num(w.mouse[2]) - v.box[2]) !== nothing && return :hand
  pick_under_mouse(v, w) === nothing ? :arrow : :hand
end

act!(v::ChartView, action, w) = begin
  action == :close_picker && return (v.sourcing = false; handled)
  action isa Tuple && action[1] == :kind || return handled
  v.spec.kind = action[2]
  write_block!(v, CHART, Charts.written(v.spec))
  handled
end

inputs(a::PlotArea) = (plot_height(a.of),)
describe(a::PlotArea) = Box(width(grow=grow), height(plot_height(a.of)))

"How tall the chart `v` is: a pie, bars and lines with room for the names of their axes, a heatmap as tall as its squares make it, a ridgeline, a waffle or a slope chart with room for each row, a violin chart or a box plot, or sparklines with a row for each few columns"
plot_height(v::ChartView) = (h = Charts.own_height(shown!(v), v.spec.kind)) !== nothing ? px(h) : v.spec.kind == :heatmap ? px(Charts.heat_tall(shown!(v), plot_wide(v), chart_measure)) :
  v.spec.kind == :sparkline ? px(Charts.spark_tall(shown!(v), plot_wide(v))) :
  (v.spec.kind == :pie ? PIE_H : PLOT_H) + px(Charts.axis_room(shown!(v), v.spec.kind))

"How wide the plot of the chart `v` is: as it was last drawn, or as wide as the page's text before it's drawn"
plot_wide(v::ChartView) = v.box[3] > 0 ? v.box[3] : num(editor(v).width)

"The mark of the chart that the mouse is over, or nothing"
chart_hit(v::ChartView) = begin
  w = window_of(v)
  w === nothing ? nothing : Charts.hit(v.marks, num(w.mouse[1]) - v.box[1], num(w.mouse[2]) - v.box[2])
end

"The colour `c` with the opacity `a`"
see_through(c, a) = (c = convert(RGBA{Float64}, c); RGBA(c.r, c.g, c.b, a))

"""
Draw the ridge `m` of a ridgeline, with the top left corner of the chart at
`(x0, y0)`: a fill under its outline, the outline, and a line up from its line
at its median, all in `colour` as strong as `m.size` says. A pale ridge is
faint, while the mouse is on another. A lifted ridge is the one under the
mouse: its fill is stronger, and stronger again over the middle half of its
numbers, from its first quartile to its third.
"""
draw_ridge(ctx, m, x0, y0, colour; pale=false, lifted=false) = begin
  length(m.points) < 2 && return
  strong = m.size * (pale ? 0.35 : 1.0)
  line = y0 + m.at[2]
  outline = x0 == 0 && y0 == 0 ? m.points : [(x0 + a, y0 + b) for (a, b) in m.points]
  clear = see_through(colour, 0.0)
  trace(ctx, [outline; (outline[end][1], line); (outline[1][1], line)], clear, 0.0; fill=see_through(colour, (lifted ? 0.45 : 0.28) * strong), closed=true)
  if lifted
    a, b = m.at[3], m.at[4]
    half = [(a, m.at[2]); (a, Charts.ridge_y(m, a)); [p for p in m.points if a < p[1] < b]; (b, Charts.ridge_y(m, b)); (b, m.at[2])]
    trace(ctx, x0 == 0 && y0 == 0 ? half : [(x0 + p, y0 + q) for (p, q) in half], clear, 0.0; fill=see_through(colour, 0.3), closed=true)
  end
  trace(ctx, outline, see_through(colour, strong), lifted ? 2.0 : 1.5)
  x = x0 + m.at[1]
  trace(ctx, [(x, line), (x, y0 + Charts.ridge_y(m, m.at[1]))], see_through(colour, 0.8strong), 1.0)
end

"""
Draw the violin `m` of a violin chart, with the top left corner of the chart at
`(x0, y0)`: its outline, filled, the box of the middle half of its numbers, and
a dot of the page's colour `surface` at its median, all in `colour` as strong
as `m.size` says. A pale violin is faint, while the mouse is on another. A
lifted violin is the one under the mouse: its fill is stronger.
"""
draw_violin(ctx, m, x0, y0, colour, surface; pale=false, lifted=false) = begin
  length(m.points) < 3 && return
  strong = m.size * (pale ? 0.35 : 1.0)
  outline = x0 == 0 && y0 == 0 ? m.points : [(x0 + a, y0 + b) for (a, b) in m.points]
  trace(ctx, outline, see_through(colour, strong), lifted ? 2.0 : 1.5; fill=see_through(colour, (lifted ? 0.45 : 0.28) * strong), closed=true)
  x, w = x0 + m.at[1], Charts.VIOLIN_BOX
  round_box(ctx, x - w / 2, y0 + m.at[4], w, m.at[3] - m.at[4], w / 2; fill=see_through(colour, 0.85strong))
  disc(ctx, x, y0 + m.at[2], lifted ? 3.5 : 3.0, surface)
end

"""
Draw the box `m` of a box plot, with the top left corner of the chart at
`(x0, y0)`: its whiskers, with a short line across the end of each, its box,
filled, and the line across the box at its median, all in `colour` as strong as
`m.size` says. A pale box is faint, while the mouse is on another. A lifted box
is the one under the mouse: its fill is stronger.
"""
draw_box(ctx, m, x0, y0, colour; pale=false, lifted=false) = begin
  length(m.points) == 3 || return
  strong = m.size * (pale ? 0.35 : 1.0)
  x, top, w, h = x0 + m.at[1], y0 + m.at[2], m.at[3], m.at[4]
  mid = x + w / 2
  (_, my), (_, lo), (_, hi) = m.points
  line = see_through(colour, strong)
  for (a, b) in ((top + h, y0 + lo), (top, y0 + hi))
    trace(ctx, [(mid, a), (mid, b)], line, 1.5)
    trace(ctx, [(mid - w / 4, b), (mid + w / 4, b)], line, 1.5)
  end
  round_box(ctx, x, top, w, h, 3.0; fill=see_through(colour, (lifted ? 0.45 : 0.28) * strong), line=line, wide=lifted ? 2.0 : 1.5)
  trace(ctx, [(x, y0 + my), (x + w, y0 + my)], see_through(colour, pale ? 0.35 : 1.0), 2.0)
end

"""
Draw the marks of a chart, with the top left corner of the chart at `(x0, y0)`.
The mark `hot` is the one under the mouse. `paint` holds the colours that the
chart's `colours` line gives some of its places: see `chart_paints`.
"""
draw_marks(ctx, marks, x0, y0, hot=nothing; lit=0, paint=NO_PAINT) = begin
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_translate(ctx, Float32(x0), Float32(y0))
  try
    draw_marks_local(ctx, marks, hot; lit, paint)
  finally
    Skia.sk_canvas_restore(ctx)
  end
end

draw_marks_local(ctx, marks, hot=nothing; lit=0, paint=NO_PAINT) = begin
  surface = takeoff_back()
  hue(k) = get(() -> chart_colour(k), paint, k)
  # The ridge, the violin or the box under the mouse is drawn last, over the others
  order = hot !== nothing && hot.kind in (:ridge, :violin, :box) ? [filter(m -> m !== hot, marks); hot] : marks
  for m in order
    # While the mouse is over a bar, a slice or a ridge, the others are pale. So are the bars of the other rows,
    # while the mouse is on a row of the chart's table: the row at place `lit`. A ridge of a whole column is of no row.
    # The cells, the names and the shares of a waffle's other rows are pale too, and the lines and the words of a slope chart's.
    fades = m.kind in (:bar, :slice, :ridge, :violin, :box) || m.label > 0 && (m.kind in (:unit, :swatch, :words) || m.style == :slope)
    pale = fades && (hot !== nothing ? (m.label, m.series) != (hot.label, hot.series) : lit > 0 && m.label > 0 && m.label != lit)
    colour = m.colour == 0 ? colours.dim : hue(m.colour)
    # A quiet line of a slope chart is a light ink, and full ink while the mouse is on it or on its row of the table
    if m.style == :slope && m.colour == 0
      colour = (hot !== nothing ? m.label == hot.label : m.label == lit) ? colours.ink : see_through(colours.ink, 0.4)
    end
    pale && (colour = see_through(colour, m.style == :slope ? 0.18 : 0.4))
    # A sparkline after the row that the mouse is on is pale
    m.style == :after && (colour = see_through(colour, 0.3))
    # A square of a heatmap is as strong as its number. One with no number is only a shade of the ink.
    m.kind == :cell && (colour = m.size > 0 ? RGBA(colour, m.size) : RGBA(colours.ink, 0.07))
    x, y = m.at[1], m.at[2]
    if m.kind == :rule
      trace(ctx, [(x, y), (m.at[3], m.at[4])], RGBA(colours.ink, m.style == :strong ? 0.3 : 0.08), 1.0)
    elseif m.kind == :bar
      w, h = m.at[3], m.at[4]
      # Only the end that's away from the line of 0 has round corners, so the box is drawn longer and cut off at that line
      with_clip(ctx, px(x), px(y), px(w), px(h)) do
        round_box(ctx, x, m.style == :down ? y - 4 : y, w, h + 4, min(4.0, w / 2); fill=colour)
      end
    elseif m.kind == :line
      trace(ctx, m.points, colour, 2.0)
    elseif m.kind == :area
      trace(ctx, m.points, see_through(colour, 0.0), 0.0; fill=see_through(colour, 0.12), closed=true)
    elseif m.kind == :dot
      on = hot === m || (hot === nothing && lit > 0 && m.label == lit)
      r = on ? 5.5 : m.at[3]
      r > 0 || continue
      disc(ctx, x, y, r + 2, surface)   # a ring in the colour of the page keeps it apart from the line that it's on
      disc(ctx, x, y, r, colour)
    elseif m.kind == :slice
      trace(ctx, m.points, surface, 2.0; fill=colour, closed=true)
    elseif m.kind == :swatch
      if m.style == :round
        disc(ctx, x + m.at[3] / 2, y + m.at[4] / 2, m.at[3] / 2, colour)
      else
        round_box(ctx, x, y, m.at[3], m.at[4], 2.5; fill=m.style == :ramp ? see_through(colour, m.size) : colour)
        m.style == :framed && round_box(ctx, x + 2.5, y + 2.5, m.at[3] - 5, m.at[4] - 5, 1.0; line=surface, wide=1.0)
      end
    elseif m.kind == :unit
      draw_unit(ctx, m, x, y, colour, surface)
    elseif m.kind == :ridge
      draw_ridge(ctx, m, 0.0, 0.0, hue(m.colour); pale, lifted=m === hot)
    elseif m.kind == :violin
      draw_violin(ctx, m, 0.0, 0.0, hue(m.colour), surface; pale, lifted=m === hot)
    elseif m.kind == :box
      draw_box(ctx, m, 0.0, 0.0, hue(m.colour); pale, lifted=m === hot)
    elseif m.kind == :cell
      round_box(ctx, x, y, m.at[3], m.at[4], min(2.0, m.at[3] / 4); fill=colour)
    elseif m.kind == :chevron
      trace(ctx, Charts.chevron(m), colours.dim, 1.3)
    elseif m.kind == :tile
      # A box of a treemap is its colour, only as strong as `size` says, so that the page shows through it
      round_box(ctx, x, y, m.at[3], m.at[4], Charts.tile_corner(m); fill=see_through(colour, m.size))
    elseif m.kind == :arc
      # While the mouse is over an arc of a sunburst, or on a row of its table, the other arcs are pale
      faint = hot !== nothing ? hot.kind == :arc && hot !== m : lit > 0 && m.label != lit
      trace(ctx, m.points, surface, Charts.arc_gap(m); fill=see_through(colour, m.size * (faint ? 0.35 : 1.0)), closed=true)
    elseif m.kind == :words
      tint = m.tone in (:ink, :strong) ? colours.ink : m.tone == :surface ? surface : m.tone == :colour ? colour : colours.dim
      face = Face(SANS, m.tone == :strong ? "Medium" : "", px(m.size), pale ? see_through(tint, 0.35) : tint, false)
      wide = num(measure(face, m.text))
      write_ink(ctx, m.text, m.style == :end ? x - wide : m.style == :middle ? x - wide / 2 : x, y, face)
    end
  end
  # The square under the mouse, and the squares of the row that the mouse is on in the table, have a ring round them.
  # It's drawn last, so the squares round it don't cover it.
  for m in marks
    m.kind == :cell && m.label > 0 && (hot === m || (hot === nothing && lit > 0 && m.label == lit)) || continue
    round_box(ctx, m.at[1] - 1.5, m.at[2] - 1.5, m.at[3] + 3, m.at[4] + 3, min(3.0, m.at[3] / 3); line=RGBA(colours.ink, 0.75), wide=1.5)
  end
  # So has the box of a treemap under the mouse, or of the row that the mouse is on in the table, inside its edge
  for m in marks
    m.kind == :tile && m.style == :tile && (hot === m || (hot === nothing && lit > 0 && m.label == lit)) || continue
    round_box(ctx, m.at[1] + 0.75, m.at[2] + 0.75, m.at[3] - 1.5, m.at[4] - 1.5, Charts.tile_corner(m); line=RGBA(colours.ink, 0.55), wide=1.5)
  end
end

paint_key(a::PlotArea, ui::ConcreteRect) = begin
  v = a.of
  v.box = (num(ui.left), num(ui.top), num(ui.width), num(ui.height))
  (ishovered(a) || chart_animating(v) || haskey(v.parts, :colours)) && return :always
  e = editor(v)
  d = shown!(v)
  (objectid(d), v.spec.kind, ui.width, ui.height, chart_tab(v), v.focus, spark_row(v, a),
   e.zoom, v.spec.colours, pointed(e), colours.bg, colours.ink, colours.dim, colours.accent)
end

draw(ctx, size, ui::ConcreteRect, a::PlotArea) = begin
  v = a.of
  v.box = (num(ui.left), num(ui.top), num(ui.width), num(ui.height))
  v.box[3] > 0 || return
  d = shown!(v)
  kind = v.spec.kind
  tab = chart_tab(v)
  at = spark_row(v, a)
  # A slope chart draws the rows that the `colours` line names in colour, so its marks change with the line
  paint = chart_paints(v, d)
  pkey = (objectid(d), kind, v.box[3], v.box[4], tab, v.focus, at, editor(v).zoom, v.spec.colours)
  if v.plot_key != pkey
    v.marks = Charts.plot(d, kind, v.box[3], v.box[4], chart_measure; tab, focus=v.focus, at, painted=keys(paint))
    v.plot_key = (objectid(d), kind, v.box[3], v.box[4], tab, copy(v.focus), at, editor(v).zoom, copy(v.spec.colours))
  end
  # A waffle's cells fly to their new places, and a slope chart's lines slide, as do the ridges of a ridgeline.
  # The mouse points at where they go.
  drawn = kind == :waffle ? flown(v, a, d, v.marks) : kind in (:slope, Charts.SPREAD_KINDS...) ? slid(v, a, d, v.marks) :
          kind in Charts.TREE_KINDS ? grown(v, a, v.marks) : v.marks
  with_clip(ctx, ui.left, ui.top, ui.width, ui.height) do
    hot = ishovered(a) ? chart_hit(v) : nothing
    # The row of the table that the mouse is on, in another part of the page, has its bars marked. A calendar's squares
    # are days, which the rows of its table name in their own words, so they aren't marked.
    lit = hot === nothing && d.days_from === nothing ? something(findfirst(name -> marked(v, name), d.labels), 0) : 0
    draw_marks(ctx, drawn, v.box[1], v.box[2], hot; lit, paint)
  end
  follow_colours!(v)
end

"""
The row of the table that the sparklines of the chart `v` show, or 0 for
none: the row that the mouse is on in the sparklines of the plot `a`, or in
the table, in another part of the page.
"""
spark_row(v::ChartView, a::PlotArea) = begin
  v.spec.kind == :sparkline || return 0
  m = ishovered(a) ? chart_hit(v) : nothing
  m !== nothing && m.kind == :spot && return m.label
  something(findfirst(name -> marked(v, name), shown!(v).labels), 0)
end

# The mouse over a bar, a dot, a slice or a square says its number. Sparklines say it over their lines, so they have no tooltip.
onmouse(a::PlotArea, ev::MouseMove) = begin
  v = a.of
  m = Charts.hit(v.marks, num(ev.position[1]) - v.box[1], num(ev.position[2]) - v.box[2])
  # The swatch of a name over the chart, or a key, says what a click on it does. A box of a treemap says its number.
  p = pick_under_mouse(v, ev.window)
  if p !== nothing && (m === nothing || p.style != :tile)
    title = colour_name(v, p.colour)
    show_tooltip!(ev.window, tip_label(isempty(title) ? "Click to choose the colour" : "Click to choose the colour of $title"),
                  px(v.box[1] + p.at[1]), px(v.box[2] + p.at[2]), px(p.at[3]), px(p.at[4]), placement=:top, gap=4px)
    return handled
  end
  m === nothing && return nothing
  m.kind == :spot && return handled
  x, y = v.box[1] + m.at[1], v.box[2] + m.at[2]
  spot = m.kind in (:bar, :cell, :unit, :key, :tile, :box) ? (x, y, m.at[3], m.at[4]) :
         m.kind == :arc ? (p = Charts.arc_middle(m); (v.box[1] + p[1] - 4, v.box[2] + p[2] - 4, 8.0, 8.0)) :
         m.kind == :line ? ((x + v.box[1] + m.at[3]) / 2 - 4, (y + v.box[2] + m.at[4]) / 2 - 4, 8.0, 8.0) : m.kind == :dot ? (x - 6, y - 6, 12.0, 12.0) :
         m.kind == :ridge ? (x - 4, v.box[2] + Charts.ridge_y(m, m.at[1]) - 4, 8.0, 8.0) :
         m.kind == :violin ? (x - 4, y - 4, 8.0, 8.0) :
         (mid = (m.at[3] + m.at[4]) / 2; (x + 0.6m.size * cos(mid) - 4, y + 0.6m.size * sin(mid) - 4, 8.0, 8.0))
  show_tooltip!(ev.window, tip_label(Charts.said(shown!(v), m)), px.(spot)..., placement=:top, gap=6px)
  handled
end

# --- opening a group of a treemap or a sunburst ------------------------------------------------

"The group of a treemap or a sunburst that a click where the mouse is opens, or nothing"
group_under_mouse(v::ChartView, w) = Charts.opens(v.marks, num(w.mouse[1]) - v.box[1], num(w.mouse[2]) - v.box[2])

# A click on a group of a treemap or a sunburst opens it. A click on a name over the chart, or on the middle of a
# sunburst, goes back out. It acts when the mouse button comes up over what it went down on, as a Mac's buttons do.
# The window sends the release to the node that has the keyboard, so the chart takes the keyboard while the button is down.
onkey(a::PlotArea, ev::KeyPress{Keys.mouse_left}) = begin
  v = a.of
  # A click on the swatch of a name over the chart, or on a key or a box that opens nothing, opens the card of its colours, when the
  # mouse button comes up over it. The name of a group of a treemap chooses its colour, and the rest of its box opens it.
  p = unmodified(ev) ? pick_under_mouse(v, ev.window) : nothing
  if p !== nothing
    a.picks = p.colour
    click_starts!(a, ev)
    return handled
  end
  path = v.spec.kind in Charts.TREE_KINDS ? group_under_mouse(v, ev.window) : nothing
  path === nothing && return nothing
  a.down, a.was, a.opens = true, ev.window.focus, path
  focus(a)
  handled
end
onkey(a::PlotArea, ev::KeyRelease{Keys.mouse_left}) = begin
  if a.picks > 0
    k, a.picks = a.picks, 0
    return click_ends!(a, ev) do
      p = pick_under_mouse(a.of, ev.window)
      p !== nothing && p.colour == k && open_colours!(a.of, k, ev.window; at=p.at)
    end
  end
  a.down || return nothing
  w = ev.window
  was, a.down, a.was = a.was, false, nothing
  w.focus === a && (w.focus = was)
  group_under_mouse(a.of, w) == a.opens && open_group!(a, a.opens)
  handled
end

"""
How a treemap or a sunburst moves when it opens a group or goes back out: the
group that it was open at, its marks then, where its whole starts (see
`Charts.start_of`, worked out at the first frame after), and when it began
"""
mutable struct Opening
  from::Vector{String}
  marks::Vector{Charts.Mark}
  start::Any
  began::Float64
end

const OPEN_TIME = 0.45   # how long a treemap or a sunburst takes to open a group, in seconds

"Open the group of the chart of `a` that the names in `path` lead to, or go back out to it"
open_group!(a::PlotArea, path) = begin
  v = a.of
  path == v.focus && return
  v.flight = Opening(copy(v.focus), v.marks, nothing, time())
  v.focus = copy(path)
  hide_tooltip!(window_of(v))
  redraw_in!(a, 0)
end

"""
The marks of a treemap or a sunburst on their way to where they go, while it
opens a group or goes back out. A treemap's boxes grow out of the group's box
to fill the chart, and a sunburst's arcs swing round from the group's arc.
While they move, the window draws again at once.
"""
grown(v::ChartView, a::PlotArea, marks) = begin
  o = v.flight
  o isa Opening || return marks
  t = (time() - o.began) / OPEN_TIME
  o.start === nothing && (o.start = something(Charts.start_of(v.spec.kind, o.from, v.focus, o.marks, marks), false))
  (t >= 1 || o.start === false) && (v.flight = nothing; return marks)
  redraw_in!(a, 0)
  Charts.opening(marks, v.spec.kind, o.start, ease(t))
end

# --- the tabs, and the cells and lines that move ---------------------------------------------

"""
A tab at the top of a waffle or a slope chart. Each is one of the columns or
the tables that the chart switches between: see `Charts.tabs`. A click on one
shows it, when the mouse comes up over it, and the cells or the lines move to
where its numbers put them.
"""
@def mutable struct ChartTab <: SemanticUI
  of::Any = nothing     # the chart
  k::Int = 0            # its place among the tabs
  name::String = ""
  down::Bool = false    # the mouse went down on it
  was::Any = nothing    # what had the keyboard before the mouse went down
end

"The view that the chart `v` shows: its tab, kept within the tabs that it has now"
chart_tab(v::ChartView) = clamp(v.tab, 1, length(Charts.tabs(shown!(v), v.spec.kind)))

"The tabs of the chart `v`, which shows `d`, as a row of the bar at its top. A chart with one view has none."
chart_tabs(v::ChartView, d) = begin
  v.spec.kind in (:waffle, :slope, Charts.SPREAD_KINDS...) && isempty(d.problem) || return ()
  views = Charts.tabs(d, v.spec.kind)
  length(views) > 1 || return ()
  tabs = map(enumerate(views)) do (k, (name, _))
    t = block_part!(() -> ChartTab(of=v, k=k), v, (:tab, k))
    t.name = name
    t
  end
  (Row(height(26px), padding(2px), child_gap=2px, radius(7px), Alignment.Center, name="Tabs", background(RGBA(colours.ink, 0.05)), tabs...),)
end

describe(t::ChartTab) = begin
  on = chart_tab(t.of) == t.k
  # Every tab has a line round it, clear when it's not the one that shows, so that it's as wide either way
  Box(height(22px), padding(9px, 0px), radius(5px), Alignment.Center, name="Tab", border(1px, :solid, on ? colours.line : clear),
      background(on ? colours.bg : ishovered(t) ? RGBA(colours.ink, 0.05) : clear),
    label(Charts.fit(t.name, 140, chart_measure, 12.0), 12px, color=on ? colours.ink : colours.dim, weight=on ? "Medium" : ""))
end

cursor(::ChartTab) = :hand
onkey(t::ChartTab, ev::KeyPress{Keys.mouse_left}) = begin
  t.down, t.was = true, ev.window.focus
  focus(t)
  handled
end
onkey(t::ChartTab, ev::KeyRelease{Keys.mouse_left}) = begin
  t.down || return nothing
  w = ev.window
  was, t.down, t.was = t.was, false, nothing
  w.focus === t && (w.focus = was)
  r = rect(t)
  r !== nothing && inside(r, w.mouse) && (t.of.tab = t.k)
  handled
end

"How far along a move of time `t` is, from 0 to 1, when it starts slow, goes fast and ends slow"
ease(t) = t < 0.5 ? 4t^3 : 1 - (2 - 2t)^3 / 2

"How far along a move of time `t` is, from 0 to 1, when it starts fast and ends slow"
ease_out(t) = 1 - (1 - t)^3

const FLY_TIME = 0.62   # how long a cell of a waffle takes to fly to its new place, in seconds
const FLY_WAIT = 0.32   # how long the last cell waits to go, after the first. The cells go in turn, like a wave.
const SLIDE_TIME = 0.5  # how long the lines of a slope chart take to slide to their new place

"""
The cells of a waffle, as they fly to new places when the chart shows another
tab or its numbers change. Each cell keeps its row while the row still needs
it, so only the cells that change rows move. See `Charts.reassign`.
"""
mutable struct Flight
  rows::Vector{String}             # the name of each row, in order: see `Charts.row_keys`
  counts::Vector{Int}              # how many cells each row has
  to::Vector{Tuple{String,Int}}    # the row and the place of each cell
  from::Vector{Tuple{String,Int}}  # and where it was before the flight
  start::Float64                   # when the flight began, or 0 when the cells are still
end

"""
The marks of a waffle, with each cell where it is now on its way from its old
place to its new one. A cell that moves gets smaller half way, and takes the
colour of its new row there, so it looks as if it's lifted out of one row and
put down in the other. The cells go in the order of their new places. While a
cell is on its way, the window draws again at once.
"""
flown(v::ChartView, a::PlotArea, d, marks) = begin
  units = [m for m in marks if m.kind == :unit]
  length(units) == Charts.GRID^2 || return marks
  keys = Charts.row_keys(d.labels)
  counts = [count(m -> m.label == i, units) for i in eachindex(keys)]
  f = v.flight
  if !(f isa Flight)
    to = Charts.reassign([("", s) for s in eachindex(units)], keys, counts)
    v.flight = Flight(keys, counts, to, to, 0.0)
    return marks
  end
  if f.rows != keys || f.counts != counts
    f.from, f.to = f.to, Charts.reassign(f.to, keys, counts)
    f.rows, f.counts, f.start = keys, counts, time()
  end
  f.start == 0 && return marks
  now = time() - f.start
  row = Dict(k => i for (i, k) in enumerate(keys))
  moving = false
  shown = filter(m -> m.kind != :unit, marks)
  for ((key, place), (old, was)) in zip(f.to, f.from)
    t = clamp((now - FLY_WAIT * (place - 1) / length(units)) / FLY_TIME, 0.0, 1.0)
    t < 1 && (moving = true)
    p, q = units[was].at, units[place].at
    e = ease(t)
    size = q[3] * ((key, place) == (old, was) ? 1.0 : 1 - 0.38sin(π * t))
    x, y = p[1] + (q[1] - p[1]) * e + (q[3] - size) / 2, p[2] + (q[2] - p[2]) * e + (q[3] - size) / 2
    i = get(row, t < 0.42 ? old : key, 0)
    k = i == 0 ? 0 : Charts.hue(d, i)
    push!(shown, Charts.Mark(:unit, (x, y, size, size), colour=k, style=i == 0 ? :empty : Charts.unit_shape(k), label=i, series=units[place].series))
  end
  moving ? redraw_in!(a, 0) : (f.start = 0.0)
  shown
end

"""
The marks of a slope chart as they slide from where they were to where they
go, when the chart shows another tab or its numbers change. A mark of a row
goes from that row's mark of the same kind. A chart that's only wider or
narrower than before doesn't slide.
"""
mutable struct Slide
  from::Vector{Charts.Mark}
  names::Vector{String}            # the name of each row of `from`
  to::Vector{Charts.Mark}
  made::Any                        # the tab and the numbers that `to` shows
  start::Float64                   # when the slide began, or 0 when the lines are still
end

"The marks `from` of the rows `names`, each part of the way to its mark in `marks`, of the rows of `d`. `t` is how far."
between(from, names, marks, d, t) = begin
  seen = Dict{Tuple{String,Symbol,Int},Charts.Mark}()
  count!(n, m) = (k = (n, m.kind, 1); while haskey(seen, k); k = (n, m.kind, k[3] + 1) end; k)
  for m in from
    m.label > 0 && m.label <= length(names) && (seen[count!(names[m.label], m)] = m)
  end
  taken = Set{Tuple{String,Symbol,Int}}()
  map(marks) do m
    m.label > 0 || return m
    k = (d.labels[m.label], m.kind, 1)
    while k in taken; k = (k[1], k[2], k[3] + 1) end
    push!(taken, k)
    old = get(seen, k, nothing)
    old === nothing ? m : Charts.tween(old, m, t)
  end
end

"The marks of a slope chart, where they are on their way to where they go. While they move, the window draws again at once."
slid(v::ChartView, a::PlotArea, d, marks) = begin
  made = (chart_tab(v), d.labels, [s.values for s in d.series])
  f = v.flight
  if !(f isa Slide)
    v.flight = Slide(marks, d.labels, marks, made, 0.0)
    return marks
  end
  if f.made != made
    # A slide that hasn't finished starts the next one from where its marks are now
    now = f.start == 0 ? f.to : between(f.from, f.names, f.to, d, ease_out(clamp((time() - f.start) / SLIDE_TIME, 0.0, 1.0)))
    f.from, f.names, f.made, f.start = now, copy(d.labels), made, time()
  end
  f.to = marks
  f.start == 0 && return marks
  t = clamp((time() - f.start) / SLIDE_TIME, 0.0, 1.0)
  t >= 1 && (f.start = 0.0; return marks)
  redraw_in!(a, 0)
  between(f.from, f.names, marks, d, ease_out(t))
end

"""
Draw the cell `m` of a waffle, with its top left corner at `(x, y)`: a square
with round corners, a circle, or a square with a ring in the colour of the
page `surface` inside its edge. A cell of no row is only a shade of the ink.
"""
draw_unit(ctx, m, x, y, colour, surface) = begin
  w = m.at[3]
  w > 0 || return
  if m.style == :empty
    round_box(ctx, x, y, w, w, 0.22w; fill=RGBA(colours.ink, 0.06))
  elseif m.style == :round
    disc(ctx, x + w / 2, y + w / 2, w / 2, colour)
  else
    round_box(ctx, x, y, w, w, 0.22w; fill=colour)
    m.style == :framed && w > 8 && round_box(ctx, x + 2.9, y + 2.9, w - 5.8, w - 5.8, 0.22(w - 5.8); line=surface, wide=0.8)
  end
end

"The colour `over`, as strong as `share` says, on `under`: one colour that a page of HTML can name"
blend(over, under, share) = begin
  a, b = RGB{Float64}(over), RGB{Float64}(under)
  RGB(b.r + (a.r - b.r) * share, b.g + (a.g - b.g) * share, b.b + (a.b - b.b) * share)
end

"""
The chart as HTML: the card that the editor draws, with the chart's title in
its bar and the chart as a picture, drawn from the same marks and in the
theme's colours. A bar, a dot, a slice or a square says its number while the
mouse is on it, in the words that the editor's tooltip has.
"""
chart_html(e, v::ChartView) = begin
  d = shown!(v)
  isempty(d.problem) || return nothing
  paint = Charts.paint(v.spec, d, v.spec.kind)
  surface = takeoff_back()
  numbered(m) = m.kind in (:tile, :arc, :ridge, :violin, :box) ? !isempty(m.text) : m.kind in (:bar, :dot, :slice, :unit, :cell) && m.label > 0 && m.series > 0
  tip(m) = numbered(m) ? (try Charts.said(d, m) catch; "" end) : ""
  draw(wide) = begin
    tall = v.spec.kind == :heatmap ? Charts.heat_tall(d, wide, chart_measure) : v.spec.kind == :sparkline ? Charts.spark_tall(d, wide) : num(plot_height(v))
    Charts.svg(Charts.plot(d, v.spec.kind, wide, tall, chart_measure; painted=keys(paint)), wide, tall, colours=css_colour.(series_colours()),
               ink=css_colour(colours.ink), dim=css_colour(colours.dim), line=css_colour(blend(colours.ink, surface, 0.08)),
               strong=css_colour(blend(colours.ink, surface, 0.3)), surface=css_colour(surface),
               family="-apple-system, BlinkMacSystemFont, 'Helvetica Neue', Helvetica, Arial, sans-serif", paint=paint, tip=tip)
  end
  # As wide as the page's text gets, whatever the width of the window is now. The card has a line of 1px down each side.
  # A wide chart is drawn for wider windows too: see `stepped`.
  picture = stepped(draw, num(e.widest) - 2)
  bar = isempty(v.spec.title) ? "" : "<div class=\"ld-block-bar\">$(escape(v.spec.title))</div>\n"
  need!(:chart)
  "<div class=\"ld-block ld-chart\">\n$bar$picture\n</div>"
end

BLOCKS[CHART] = ChartView
block_name(::Type{ChartView}) = "Chart"
block_icon(::Type{ChartView}) = "bar-chart"
block_insert(::Type{ChartView}) = ("Chart", ["```$CHART", "```", "", ""], (4, 0))
block_html(e, v::ChartView) = chart_html(e, v)
