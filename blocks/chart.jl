# A chart draws the numbers of a table. In a document the chart is a code block
# in the language `chart`:
#
#     ```chart
#     kind: lines
#     title: Sales and costs
#     by: Month
#     show: Sales, Costs
#     from: Budget
#     ```
#
# `kind` is `bars`, `lines`, `pie`, `heatmap`, `waffle` or `slope`. Without it,
# the chart has bars.
# `by` names the column whose words name each bar. Without it, that's the
# first column that isn't numbers. When every column is numbers, it's the
# first column, like the years or the sizes along the bottom of a line.
# `show` names the columns of numbers to draw. Without it, the chart draws
# each column of numbers. The `show` of a chart of a sheet names rows of the
# sheet, like `show: Hull cost, Battery pack`.
#
# A sheet's rows can each be in a unit of their own, like USD, kg and USD/ton.
# A chart of a sheet draws the rows in one unit, because a bar in kg beside one
# in USD, or a slice of each, means nothing. That unit is the one that the most
# rows of the sheet have, unless a `unit` line names another: `unit: kg`. Rows
# that `show` names in another unit aren't drawn. A row that is a number with
# no unit is in the unit `none`.
#
# Bars and lines have a name on each axis. The one under the chart is the
# heading of the `by` column. The one at the top of the numbers on the left
# is the name of the column that the chart draws, when it draws one. A
# chart that draws several has their names over it, so that axis has no
# name. `x: Batch size` and `y: Tokens a second` name the axes, and
# `x: none` takes a name away.
#
# Each column of numbers has a colour of its own, and so has each slice of a
# pie and each row of a waffle. A `colours` line changes them, by the name of
# the column or the row: `colours: Heating = red, Cooling = #2a78d6`. A colour
# is one of the chart's own, by its name in `PALETTE`, or one as CSS writes it.
# A colour with no name before it goes to the first column that no name takes,
# so `colours: red, blue` makes the first column red and the second blue. A
# click on the swatch of a name over a chart chooses its colour, and writes
# this line. A click on the name itself doesn't.
#
# A heatmap, a ridgeline, a violin chart and a box plot have one colour, with no
# name: `colours: green`. A click on their key chooses it. A slope chart draws
# its rows in ink, and the row that went up the most in colour: a colour with no
# name is that row's, and a row's name gives it a colour of its own. A click on
# the name of a row chooses it. A treemap, a sunburst and a doughnut colour
# their parts by name, like `colours: Europe = blue`. A click on the swatch of a
# name beside a sunburst or a doughnut chooses its colour. So does a click on the name of a
# group of a treemap, or on a box that opens nothing.
#
# The numbers come from a table of the page: a table, a spreadsheet or a
# sheet. `from` names the heading that the table is under. Without it, the
# chart draws the table that's nearest above it. A line that shows a CSV file
# as a table counts as a table, and `from` can name a CSV file, like
# `from: prices.csv`. The chart then draws the file's numbers. `from` can
# name several tables, with commas between them, like
# `from: The solar cells, The chips`. The chart then draws the columns of
# each over the same names, so two sheets over the same range are two lines.
#
# A chart can hold its own rows too. They go under the settings, with a |
# between the cells, and the first row has the names of the columns:
#
#     ```chart
#     kind: pie
#
#     Room | Area
#     Kitchen | 14
#     Lounge | 22
#     ```
#
# This file reads and writes those lines, and turns the rows of a table into
# what a chart shows. It draws nothing.
#
# A heatmap of a table whose rows are named by days, like 2025-03-18 or
# 18 Mar 2025, is a calendar: a square for each day, in a column for each week,
# that's darker as the day's number is bigger. The rows of one day add up. A
# heatmap of any other table has a square for each cell of numbers, in its row
# and its column.
#
# A waffle is a square of ten by ten cells, and each cell is one hundredth of
# the whole. Each row of the table fills its share of the cells, column by
# column from the bottom left, in the order of the table. A table with several
# columns of numbers has a waffle for each, and tabs at the top of the chart
# switch between them, like the countries of one year.
#
# A slope chart has a line for each row, from its number in the first column
# that it draws to its number in the last. So it shows which rows went up,
# which went down, and how their order changed. Beside each number on the
# right is how many places the row went up or down. A chart of several tables
# that each have two columns of numbers has a tab for each table, like the
# regions of two quarters.
#
# A ridgeline (`kind: ridgeline`) shows how the numbers of each group spread
# out: a ridge for each group, over a line of its own, and taller where more of
# its numbers are. A line goes up through each ridge at its median. A table
# with a row for each number names the group of each row in a column whose
# words repeat, like the month of each day's highest temperature. The chart
# takes the first such column, unless `by` names one. A table with no such
# column has a ridge for each column of numbers. A ridge's colour is stronger
# as its median is bigger. Rows in groups with several columns of numbers have
# a tab for each column, like the towns of the same days, and each ridge
# changes its shape to the new column's when the tab changes.
#
# A violin chart (`kind: violin`) shows the same as a ridgeline, with its
# groups side by side: a violin for each group, wider where more of its numbers
# are, on both sides of a line up its middle. A box in each violin goes from
# its first quartile to its third, with a dot at its median. The numbers go up
# the left. It finds its groups, and has its tabs, as a ridgeline does. It suits
# a few groups, and a ridgeline suits many.
#
# A box plot (`kind: box plot`) shows the same groups side by side as boxes: a
# box from the first quartile of each group's numbers to the third, with a line
# across it at the median, and whiskers out to the least number and the most
# that aren't far from the box. A number further out is a dot of its own.
#
# A treemap (`kind: treemap`) has a box for each row, as big as its number.
# A sunburst (`kind: sunburst`) has a ring, and an arc of it for each row, as
# long as its number. Both show groups in groups: the columns of words at the
# left of the table are the groups, the biggest first, like Region and then
# Country. `by: Region, Country` names them. An empty cell of a group's column
# is in the group of the row over it. A treemap has a pale box for each group,
# with the boxes of its parts in it. A sunburst has a ring for each level, the
# biggest groups in the middle. A click on a group opens it, so that its parts
# fill the chart, and the names over the chart go back out. A doughnut
# (`kind: doughnut`) is a sunburst with one ring: the groups, or the rows of a
# table with no groups. The first column of numbers sizes the parts. A second one shades a treemap's boxes, like how much
# each country grew.
#
# A sparkline is a small line of each column of numbers, with the column's
# name, its last number and how much it changed since its first. Several
# columns have a sparkline each, side by side. The mouse along one shows every
# sparkline as of that row.
#
# A row named In all, Total or Sum adds the others up. The chart keeps that
# row apart from the bars and the slices, and writes it on its own. A cell
# whose value has a unit, like USD, is read in that unit. The words million
# and billion are only for a cell that is text.

@use "github.com/jkroso/Units.jl" => Units
@use "github.com/jkroso/Units.jl/Money" => Cash
@use "../numbers" number isnumber tight
@use "../dates" when dayfirst
@use Dates: Dates, Date, Day

"The language of a code block that is a chart"
const CHART = "chart"

"The kinds of chart, and the words that a block can name each one by"
const KINDS = (bars=("bars", "bar", "columns", "column"), lines=("lines", "line"), pie=("pie", "pies"),
               heatmap=("heatmap", "heat map", "heatmaps", "heat"), waffle=("waffle", "waffles"), slope=("slope", "slopes", "slopegraph"),
               ridgeline=("ridgeline", "ridgelines", "ridges", "ridge", "joyplot"), violin=("violin", "violins", "violin plot"),
               boxplot=("box plot", "boxplot", "box plots", "boxplots", "box", "boxes", "box and whisker"),
               treemap=("treemap", "tree map", "treemaps"), sunburst=("sunburst", "sunbursts"), doughnut=("doughnut", "donut", "doughnuts", "donuts"),
               sparkline=("sparkline", "sparklines", "spark"))

mutable struct Chart
  kind::Symbol                   # :bars, :lines, :pie, :heatmap, :waffle, :slope, :ridgeline, :violin, :boxplot, :treemap, :sunburst or :doughnut
  title::String
  by::String                     # the column whose words name each bar, or "" for the first column that isn't numbers
  show::Vector{String}           # the columns to draw, or none for every column of numbers
  from::String                   # the heading that the table is under, or a CSV file, or "" for the table above the chart
  rows::Vector{Vector{String}}   # the chart's own rows
  other::Vector{String}          # the settings that this file doesn't know, kept as they are
  x::String                      # the name under the chart, or "" for the heading of the `by` column, or "none"
  y::String                      # the name of the numbers on the left, or "" for the name of the column, or "none"
  colours::Vector{Pair{String,String}}   # the colour of each column or row that the `colours` line names, by its name, in the order of the line
  unit::String                   # the unit of the rows of a sheet that the chart draws, or "" for the unit of the most rows
end

Chart(kind, title, by, show, from, rows, other) = Chart(kind, title, by, show, from, rows, other, "", "")
Chart(kind, title, by, show, from, rows, other, x, y) = Chart(kind, title, by, show, from, rows, other, x, y, Pair{String,String}[])
Chart(kind, title, by, show, from, rows, other, x, y, colours) = Chart(kind, title, by, show, from, rows, other, x, y, colours, "")
Chart() = Chart(:bars, "", "", String[], "", Vector{String}[], String[])

"The cells of a row that has a | between them"
cells(line::AbstractString) = String[strip(c) for c in split(strip(strip(line), '|'), '|')]

"The names in a list that has commas between them"
listed(text::AbstractString) = String[strip(n) for n in split(text, ',') if !isempty(strip(n))]

"""
The names of the chart's own colours, in the order that it gives them to its
columns. The window and a page of HTML each have the colours themselves, as
SERIES_LIGHT and SERIES_DARK in folder_page.jl have them.
"""
const PALETTE = ("blue", "orange", "teal", "yellow", "pink", "green", "purple", "red")

"The colours of a `colours` line, each after the name of its column or row and an =. A colour with no name has \"\" for its name."
painted(text::AbstractString) = map(listed(text)) do entry
  i = findlast('=', entry)
  i === nothing ? ("" => String(entry)) : (String(strip(entry[1:prevind(entry, i)])) => String(strip(entry[nextind(entry, i):end])))
end

"The kind of chart that `word` names, or nothing"
kind(word::AbstractString) = begin
  w = lowercase(strip(word))
  for k in keys(KINDS)
    w in KINDS[k] && return k
  end
  nothing
end

"Read a chart from the lines of its block"
chart(lines) = begin
  c = Chart()
  for line in lines
    text = strip(line)
    isempty(text) && continue
    if occursin('|', text)
      push!(c.rows, cells(text))
      continue
    end
    m = isempty(c.rows) ? match(r"^(\w+)\s*:\s*(.*)$", text) : nothing
    key, value = m === nothing ? ("", "") : (lowercase(m[1]), String(strip(m[2])))
    if key == "kind" && kind(value) !== nothing
      c.kind = kind(value)
    elseif key == "title"
      c.title = value
    elseif key == "by"
      c.by = value
    elseif key == "show"
      c.show = listed(value)
    elseif key == "from"
      c.from = value
    elseif key == "x"
      c.x = value
    elseif key == "y"
      c.y = value
    elseif key in ("colours", "colors", "colour", "color")
      c.colours = painted(value)
    elseif key in ("unit", "units")
      c.unit = value
    elseif isempty(c.rows) && kind(text) !== nothing
      c.kind = kind(text)   # the kind by itself, like `pie`
    elseif isempty(c.rows)
      push!(c.other, String(text))
    else
      push!(c.rows, [String(text)])   # a row with one cell
    end
  end
  c
end

"The lines of a chart's block"
written(c::Chart) = begin
  out = String["kind: " * KINDS[c.kind][1]]
  isempty(c.title) || push!(out, "title: " * c.title)
  isempty(c.by) || push!(out, "by: " * c.by)
  isempty(c.show) || push!(out, "show: " * join(c.show, ", "))
  isempty(c.from) || push!(out, "from: " * c.from)
  isempty(c.x) || push!(out, "x: " * c.x)
  isempty(c.y) || push!(out, "y: " * c.y)
  isempty(c.colours) || push!(out, "colours: " * join((isempty(n) ? w : "$n = $w" for (n, w) in c.colours), ", "))
  isempty(c.unit) || push!(out, "unit: " * c.unit)
  append!(out, c.other)
  isempty(c.rows) || push!(out, "", (join(row, " | ") for row in c.rows)...)
  out
end

# --- numbers -----------------------------------------------------------------------

"The number `x` is, in its own unit, with what is written before it and after it. A value with no unit is nothing, so the chart reads the cell's text."
reading(x) = nothing
reading(x::Real) = isfinite(Float64(x)) ? (Float64(x), "", "") : nothing
reading(x::Cash.Money{code}) where code = begin
  v = Float64(x.value)
  isfinite(v) || return nothing
  mark = Cash.symbols[code]
  mark == :$ ? (v, "", " $code") : (v, string(mark), "")
end
reading(x::Units.Unit) = begin
  v = try Float64(x.value) catch; return nothing end
  isfinite(v) || return nothing
  unit = Units.abbr(typeof(x))
  isempty(unit) ? (v, "", "") : tight(unit) ? (v, "", unit) : (v, "", " " * unit)
end

"`s` with a comma after each three digits of its whole part"
commas(s::AbstractString) = replace(s, r"(?<=\d)(?=(\d{3})+(?!\d))" => ",", count=typemax(Int))

"A number the way a person writes it: 54 not 54.0, and 14,285.7 not 14285.714285714286"
words(x::Real) = begin
  isfinite(x) || return string(x)
  places = abs(x) >= 100 ? 1 : 2
  whole, part = divrem(round(Int, abs(x) * 10^places), 10^places)
  part = rstrip(lpad(part, places, '0'), '0')
  (x < 0 && (whole > 0 || !isempty(part)) ? "−" : "") * commas(string(whole)) * (isempty(part) ? "" : "." * part)
end

"A big number the way a person says it: 22.4 billion, 100 million. A smaller one stays as `words` writes it."
spoken(x::Real) = begin
  scale = x >= 1e12 ? (1e12, " trillion") : x >= 1e9 ? (1e9, " billion") : x >= 1e6 ? (1e6, " million") : nothing
  scale === nothing ? words(x) : words(x / scale[1]) * scale[2]
end

"A number on a chart's side, short where the numbers get big: 12K, 3.5M, 22.4B"
short(x::Real, most::Real) = begin
  div, mark = most >= 1e12 ? (1e12, "T") : most >= 1e9 ? (1e9, "B") : most >= 1e6 ? (1e6, "M") : most >= 1e4 ? (1e3, "K") : (1.0, "")
  words(x / div) * mark
end

"""
The numbers to write beside a chart whose values go from `lo` to `hi`: about
`n` of them, each a round number, with the first at or under `lo` and the last
at or over `hi`.
"""
ticks(lo::Real, hi::Real, n::Int=5) = begin
  if lo == hi
    # One number alone is in the middle
    room = lo == 0 ? 1.0 : abs(lo) / 2
    lo, hi = lo - room, hi + room
  end
  raw = (hi - lo) / max(n, 1)
  power = 10.0^floor(log10(raw))
  steps = (1, 2, 2.5, 5, 10)
  step = power * steps[findfirst(k -> k * power >= raw * (1 - 1e-9), steps)]
  [round(k * step, digits=10) for k in floor(lo / step + 1e-9):ceil(hi / step - 1e-9)]
end

# --- the unit of a sheet's rows ----------------------------------------------------

"The word of the unit of a row that is a number with no unit"
const NO_UNIT = "none"

"""
The unit of the value `text` of a row of a sheet, as the row writes it: `USD` for
5,457.94 USD, `USD/ton` for 1,500USD/ton, `\$` for \$1,200, or `none` for a number
with no unit. A value that isn't a number has no unit: nothing.
"""
unit_of(text::AbstractString) = begin
  got = number(text)
  got === nothing && return nothing
  _, before, after = got
  u = before * strip(after)
  isempty(u) ? NO_UNIT : String(u)
end

"""
The units of the values `texts` of a sheet's rows, each with how many rows are
in it: the unit of the most rows first. Units of as many rows go in the order of
the sheet.
"""
units_of(texts) = begin
  counts = Pair{String,Int}[]
  for text in texts
    u = unit_of(text)
    u === nothing && continue
    k = findfirst(p -> p.first == u, counts)
    k === nothing ? push!(counts, u => 1) : (counts[k] = u => counts[k].second + 1)
  end
  sort!(counts, by=p -> -p.second)   # sort! is stable, so units of as many rows keep their order
end

"The unit of the rows of a sheet that the chart `c` draws, of the rows whose values are `texts`: the one its `unit` line names, or the unit of the most rows"
unit_drawn(c::Chart, texts) = begin
  isempty(c.unit) || return c.unit
  found = units_of(texts)
  isempty(found) ? "" : found[1].first
end

"True when `a` and `b` name the same unit. Case counts, because mm and Mm are different units."
same_unit(a::AbstractString, b::AbstractString) = strip(a) == strip(b)

# --- what a chart shows --------------------------------------------------------------

"One column of numbers. A cell that isn't a number is nothing."
struct Series
  name::String
  values::Vector{Union{Nothing,Float64}}
  before::String   # what's written before each of its numbers, like \$, when they all have the same
  after::String    # and after each, like %
end

Series(name, values) = Series(name, values, "", "")

"What a chart shows: the name of each bar, and each column of numbers"
struct Data
  labels::Vector{String}
  series::Vector{Series}
  before::String    # what's written before each number, like \$, when every number has the same
  after::String     # and after each number, like % or m
  problem::String   # why there's nothing to draw, or ""
  more::Int         # how many columns of numbers it leaves out, because a chart has `MOST` colours
  apart::Union{Nothing,Tuple{String,Float64}}   # a total row, kept out of the bars and the slices: its name, then its number
  colours::Vector{Int}   # the colour of each name, for a pie: the place of its row in the table, or 0 for Other. None when each column has a colour.
  x::String         # the name of the axis under the chart, or ""
  y::String         # and of the numbers on its left
  days_from::Union{Nothing,Date}   # the day of the first name, when the names are each day from it on: a heatmap's calendar
  tables::Vector{String}   # the name of the table that each column comes from, when the chart draws several, or none
  within::Vector{Vector{String}}   # the groups that each name is in, the biggest first: a treemap's or a sunburst's. None when the names are in no groups.
end

Data(labels, series, before, after, problem, more=0, apart=nothing, colours=Int[]) = Data(labels, series, before, after, problem, more, apart, colours, "", "")
Data(labels, series, before, after, problem, more, apart, colours, x, y) = Data(labels, series, before, after, problem, more, apart, colours, x, y, nothing)
Data(labels, series, before, after, problem, more, apart, colours, x, y, days_from) = Data(labels, series, before, after, problem, more, apart, colours, x, y, days_from, String[])
Data(labels, series, before, after, problem, more, apart, colours, x, y, days_from, tables) = Data(labels, series, before, after, problem, more, apart, colours, x, y, days_from, tables, Vector{String}[])
nothing_to_draw(problem) = Data(String[], Series[], "", "", problem)

"The most columns that a chart draws. Each has a colour of its own, and a chart has this many colours."
const MOST = 8

same(a::AbstractString, b::AbstractString) = lowercase(strip(a)) == lowercase(strip(b))

"The name of an axis: what the block's `setting` says, or `found` when it says nothing, or none when it says none"
axis_name(setting::AbstractString, found::AbstractString) = same(setting, "none") ? "" : isempty(setting) ? String(found) : String(setting)

"The most slices that a pie has: one for each colour. The smallest of any more are one slice, called Other."
const SLICES = MOST

"""
What the chart `c` shows of a table. `rows` holds the text of each cell of
each row. With `headed`, the first row has the names of the columns. Without
it, the first row is the names when none of its cells but the first is a number.
With `by_first`, the first column names each row, even when it holds numbers,
unless the chart names another: the rows of a sheet over a range are like that.
With `part`, the table is one of several that the chart draws. A column that
`show` names and this table doesn't have is in another table, so it isn't a
problem, and a pie's slices are made when the tables are together.
`values` holds the amount of each cell, in the same place as `rows`. A cell
whose amount has a unit is read from that unit. The text is used when it has none.
`most` is how many columns of numbers it keeps: as many as a chart has colours,
unless something else, like a list of the columns, wants them all.
"""
data(c::Chart, rows::Vector{Vector{String}}; headed::Bool=false, by_first::Bool=false, part::Bool=false, values=nothing, most::Int=MOST) = begin
  if values !== nothing && length(values) == length(rows)
    kept = [i for (i, row) in enumerate(rows) if any(!isempty, row)]
    rows, values = rows[kept], values[kept]
  else
    rows = filter(row -> any(!isempty, row), rows)
    values = nothing
  end
  isempty(rows) && return nothing_to_draw("This table has no rows yet.")
  wide = maximum(length, rows)
  cell(row, k) = k <= length(row) ? row[k] : ""
  headed = headed || (length(rows) > 1 && !any(isnumber, rows[1][2:end]) && !(wide == 1 && isnumber(rows[1][1])))
  head = headed ? [cell(rows[1], k) for k in 1:wide] : fill("", wide)
  body = headed ? rows[2:end] : rows
  isempty(body) && return nothing_to_draw("This table has no rows under its headings yet.")
  origin = length(rows) - length(body) + 1
  # The amount of the cell in row `r` of the whole table, or nothing
  amount_at(r, k) = values === nothing || !(1 <= r <= length(values)) || k > length(values[r]) ? nothing : values[r][k]
  readat(i, k) = begin
    got = reading(amount_at(origin + i - 1, k))
    got === nothing ? number(cell(body[i], k)) : got
  end
  column(k) = [cell(row, k) for row in body]
  # A column of numbers has a number in most of its cells that hold something (sampled up to 2,000 rows and memoized per column)
  n_body = length(body)
  sample_step = n_body > 2_000 ? fld(n_body, 2_000) : 1
  num_cache = fill(Int8(-1), wide)
  numeric(k) = begin
    cached = num_cache[k]
    cached != Int8(-1) && return cached == Int8(1)
    nonempty = 0
    nums = 0
    for i in 1:sample_step:n_body
      if !isempty(cell(body[i], k)) || reading(amount_at(origin + i - 1, k)) !== nothing
        nonempty += 1
        readat(i, k) !== nothing && (nums += 1)
      end
    end
    ok = nonempty > 0 && 2nums > nonempty
    num_cache[k] = ok ? Int8(1) : Int8(0)
    ok
  end
  ridged = c.kind in SPREAD_KINDS
  # A ridgeline's, a violin chart's or a box plot's groups are the first column of words that repeat, like the month of each day
  grouping(k) = !numeric(k) && (!ridged || repeated(filter(!isempty, column(k))))
  # `by` can name several columns, with commas between them: the groups of a treemap or a sunburst, the biggest first,
  # then the column that names each row. Without it, a treemap's or a sunburst's groups are the columns of words at its left.
  levels = Int[]
  if !isempty(c.by) && occursin(',', c.by) && findfirst(k -> same(head[k], c.by), 1:wide) === nothing
    for name in listed(c.by)
      k = findfirst(k -> same(head[k], name), 1:wide)
      k === nothing && return nothing_to_draw("The table has no column called “$(name)”.")
      push!(levels, k)
    end
  elseif isempty(c.by) && !by_first && c.kind in TREE_KINDS
    while length(levels) < wide && !numeric(length(levels) + 1)
      push!(levels, length(levels) + 1)
    end
  end
  by = !isempty(levels) ? levels[end] : !isempty(c.by) ? findfirst(k -> same(head[k], c.by), 1:wide) : by_first ? 1 :
       something(findfirst(grouping, 1:wide), findfirst(k -> !numeric(k), 1:wide), Some(nothing))
  # When every column is numbers, the first names the rows, unless `show` draws it. A ridgeline's rows need no names.
  by === nothing && isempty(c.by) && !ridged && wide > 1 && !any(n -> same(head[1], n), c.show) && (by = 1)
  !isempty(c.by) && by === nothing && return nothing_to_draw("The table has no column called “$(c.by)”.")
  shown = Int[]
  for name in c.show
    k = findfirst(k -> same(head[k], name), 1:wide)
    k === nothing && (part ? continue : return nothing_to_draw("The table has no column called “$(name)”."))
    numeric(k) || return nothing_to_draw("The column “$(name)” has no numbers.")
    push!(shown, k)
  end
  part && !isempty(c.show) && isempty(shown) && return Data(String[], Series[], "", "", "")   # what it shows is in the other tables
  isempty(shown) && (shown = [k for k in 1:wide if k != by && !(k in levels) && numeric(k)])
  isempty(shown) && return nothing_to_draw("This table has no column of numbers.")
  labels = by === nothing ? string.(1:length(body)) : column(by)
  # The groups of each row, the biggest first. An empty cell of a group's column is in the group of the row over it. A row
  # whose own name is empty, like a group's total, is named by the smallest group that it names.
  within = Vector{String}[]
  if length(levels) > 1 && c.kind in TREE_KINDS
    above = fill("", length(levels) - 1)
    for (i, row) in enumerate(body)
      for (j, k) in enumerate(levels[1:end-1])
        name = cell(row, k)
        isempty(name) || (above[j] = name; above[j+1:end] .= "")
      end
      path = filter(!isempty, [above; labels[i]])
      labels[i] = isempty(path) ? "" : path[end]
      push!(within, path[1:end-1])
    end
  end
  found = [readat(i, k) for i in eachindex(body), k in shown]
  marks(place) = unique(n[place] for n in found if n !== nothing)
  before, after = marks(2), marks(3)
  # What each column writes before and after its numbers, when all its numbers have the same
  own(j, place) = (m = unique(n[place] for n in found[:, j] if n !== nothing); length(m) == 1 ? m[1] : "")
  series = [Series(isempty(head[k]) ? (length(shown) == 1 ? "" : "Column $k") : head[k],
                   Union{Nothing,Float64}[n === nothing ? nothing : n[1] for n in found[:, j]], own(j, 2), own(j, 3)) for (j, k) in enumerate(shown)]
  kept = first(series, most)
  alone = length(kept) == 1 ? kept[1].name : ""
  # A ridgeline has its numbers along the bottom, and the name of its groups over them. A violin chart and a box plot have their groups along the bottom.
  grouped_by = by !== nothing && repeated(labels) ? head[by] : ""
  under, side = c.kind == :ridgeline ? (alone, grouped_by) : c.kind in SPREAD_KINDS ? (grouped_by, alone) : (by === nothing ? "" : head[by], alone)
  # A treemap or a sunburst calls its whole by its biggest groups, like All regions
  c.kind in TREE_KINDS && !isempty(levels) && (under = head[levels[1]])
  d = Data(labels, kept, length(before) == 1 ? before[1] : "", length(after) == 1 ? after[1] : "", "", max(length(series) - most, 0), nothing, Int[],
           axis_name(c.x, under), axis_name(c.y, side), nothing, String[], within)
  d = part ? d : without_total(d)
  part ? d : c.kind == :pie ? slices(d) : c.kind == :heatmap ? heat(d) : whole(d, c.kind)
end

"Names of a row that adds the others up"
const TOTALS = ("in all", "total", "totals", "sum", "overall")

total_row(name) = lowercase(strip(name)) in TOTALS

"""
The rows of `d` with a total taken out. The total is the last row named In all,
Total or Sum, and it has a number. With one column of numbers, that row is
`apart`, so the chart can write it on its own.
"""
without_total(d::Data) = begin
  i = findlast(total_row, d.labels)
  i === nothing && return d
  any(s -> s.values[i] !== nothing, d.series) || return d
  keep = [k for k in eachindex(d.labels) if k != i]
  isempty(keep) && return d
  apart = length(d.series) == 1 ? (d.labels[i], d.series[1].values[i]) : nothing
  Data(d.labels[keep], [Series(s.name, s.values[keep], s.before, s.after) for s in d.series], d.before, d.after, d.problem, d.more, apart,
       isempty(d.colours) ? d.colours : d.colours[keep], d.x, d.y, d.days_from, d.tables, isempty(d.within) ? d.within : d.within[keep])
end

"""
What the chart `c` shows of several tables at once: the `data` of each, with
the name that the chart calls it by in `names`. Each table's columns are drawn
over the same names, like the years of two sheets over the same range. A name
that only some tables have is a gap in the lines of the others. When every
name is a number, they go in the order of their numbers. Two columns with the
same name get the names of their tables after them. `most` is as `data` has it.
"""
joined(c::Chart, ds::Vector{Data}, names::Vector{String}; most::Int=MOST) = begin
  for (d, name) in zip(ds, names)
    isempty(d.problem) && continue
    return nothing_to_draw(replace(d.problem, r"^(The|This) table " => "The table “$(name)” ", "The column “" => "The column of “$(name)” called “"))
  end
  missed = [n for n in c.show if !any(d -> any(s -> same(s.name, n), d.series), ds)]
  isempty(missed) || return nothing_to_draw("No table has a column called “$(missed[1])”.")
  # A ridgeline's rows in groups stay as they are, each table's after the last, so that no two rows with one name become one
  stacked = c.kind in SPREAD_KINDS && any(grouped, ds)
  labels = stacked ? String[l for d in ds for l in d.labels] : unique(l for d in ds for l in d.labels)
  stacked || all(isnumber, labels) && sort!(labels, by=l -> number(l)[1])
  place = Dict(l => k for (k, l) in enumerate(labels))
  series, tables = Series[], String[]
  start = 0
  for (d, name) in zip(ds, names)
    for s in d.series
      values = Vector{Union{Nothing,Float64}}(nothing, length(labels))
      for (k, l) in enumerate(d.labels)
        k <= length(s.values) && (values[stacked ? start + k : place[l]] = s.values[k])
      end
      twice = count(d -> any(t -> same(t.name, s.name), d.series), ds) > 1
      push!(series, Series(twice ? "$(s.name) ($name)" : s.name, values))
      push!(tables, name)
    end
    start += length(d.labels)
  end
  isempty(series) && return nothing_to_draw("These tables have no column of numbers.")
  agreed(f) = (marks = unique(f(d) for d in ds if !isempty(d.series)); length(marks) == 1 ? marks[1] : "")
  kept = first(series, most)
  # The axis under the chart has a name when every table gives it the same one. A ridgeline's numbers are under it.
  alone = length(kept) == 1 ? kept[1].name : ""
  under, side = c.kind == :ridgeline ? (alone, agreed(d -> d.y)) : (agreed(d -> d.x), alone)
  d = Data(labels, kept, agreed(d -> d.before), agreed(d -> d.after), "", sum(d -> d.more, ds) + max(length(series) - most, 0), nothing, Int[],
           axis_name(c.x, under), axis_name(c.y, side), nothing, first(tables, length(kept)))
  c.kind == :pie ? slices(d) : c.kind == :heatmap ? heat(d) : whole(d, c.kind)
end

"""
`d`, or why a waffle or a slope chart of it has nothing to draw. A waffle
needs a number that's more than nothing. A slope chart needs two columns of
numbers: where each row starts and where it ends.
"""
whole(d::Data, kind::Symbol) = begin
  if kind == :waffle
    any(s -> any(v -> v !== nothing && v > 0, s.values), d.series) || return nothing_to_draw("A waffle needs numbers that are more than nothing.")
  elseif kind == :slope
    length(d.series) >= 2 || return nothing_to_draw("A slope chart needs two columns of numbers: where each row starts, and where it ends.")
  elseif kind == :sparkline
    any(s -> count(!isnothing, s.values) >= 2, d.series) || return nothing_to_draw("A sparkline needs two numbers or more, one after the other.")
  elseif kind in TREE_KINDS
    any(v -> v !== nothing && v > 0, d.series[1].values) ||
      return nothing_to_draw("A $kind needs numbers that are more than nothing.")
  end
  d
end

"""
The name of column `j` of `d`. A chart of several tables calls a column by its
table, when the table gives it only that column, and leaves out the table's
name that `joined` put after the column's name.
"""
column_name(d::Data, j::Int) = begin
  name = d.series[j].name
  isempty(d.tables) && return name
  table = d.tables[j]
  count(==(table), d.tables) == 1 && return table
  endswith(name, " ($table)") ? name[1:end-ncodeunits(" ($table)")] : name
end

"""
What a chart of `d` can switch between, with tabs at its top: the name of each
view, and the columns that it draws. A waffle shows one column at a time. A
slope chart of several tables shows one table at a time, when each table has
two columns of numbers or more. A ridgeline, a violin chart or a box plot of rows
in groups shows one column at a time, like the towns of the same days. Any other chart has
one view, of every column.
"""
tabs(d::Data, kind::Symbol) = begin
  n = length(d.series)
  kind == :waffle && n > 0 && return [(column_name(d, j), [j]) for j in 1:n]
  kind in SPREAD_KINDS && n > 1 && grouped(d) && return [(column_name(d, j), [j]) for j in 1:n]
  if kind == :slope && !isempty(d.tables)
    views = [(t, [j for j in 1:n if d.tables[j] == t]) for t in unique(d.tables)]
    length(views) > 1 && all(v -> length(v[2]) >= 2, views) && return views
  end
  [("", collect(1:n))]
end

"""
The slices of a pie: the first column of numbers, biggest first. A number
that's nothing or less has no slice. The smallest of more than `SLICES` slices
are one slice, called Other.

Each slice has the colour of its row's place in the table, not of its place in
the pie. So two pies of one table, like its costs and its weights, show each
row in the same colour, though their biggest slices differ. Other is a
different set of rows in each pie, so it has a colour of no row.
"""
slices(d::Data) = begin
  s = d.series[1]
  parts = [(d.labels[i], s.values[i], i) for i in eachindex(s.values) if s.values[i] !== nothing && s.values[i] > 0]
  isempty(parts) && return nothing_to_draw("A pie needs numbers that are more than nothing.")
  sort!(parts, by=p -> p[2], rev=true)
  if length(parts) > SLICES
    rest = sum(p -> p[2], parts[SLICES:end])
    parts = [parts[1:SLICES-1]; ("Other", rest, 0)]
  end
  Data(first.(parts), [Series(s.name, Union{Nothing,Float64}[p[2] for p in parts])], d.before, d.after, "", 0, d.apart, last.(parts), d.x, d.y)
end

"The most weeks that a heatmap's calendar shows in one band. Days further apart have a band for each year."
const WEEKS = 53

"The Monday of the week that `t` is in"
monday(t::Date) = t - Day(Dates.dayofweek(t) - 1)

"How many weeks from the one that `a` is in to the one that `b` is in, both counted"
weeks(a::Date, b::Date) = Dates.value(monday(b) - monday(a)) ÷ 7 + 1

"""
What a heatmap of `d` shows. When each row is named by a day, like 2025-03-18
or 18 Mar 2025, with or without a time of day, it's a calendar of the first
column of numbers. The rows of one day add up, and a day with no row has no
number. Its names are each day from the first to the last, or every day of
their years when they're more than `WEEKS` weeks apart. The name of the
numbers is that column's. Any other table shows as it is: a square for each
cell, in its row and its column.
"""
heat(d::Data) = begin
  named = [i for i in eachindex(d.labels) if !isempty(strip(d.labels[i]))]
  isempty(named) && return d
  first_day = dayfirst(d.labels[named])
  days = Date[]
  for i in named
    t = when(d.labels[i]; dayfirst=first_day)
    t === nothing && return d
    push!(days, Date(t))
  end
  s = d.series[1]
  sums = Dict{Date,Float64}()
  for (i, t) in zip(named, days)
    v = s.values[i]
    v === nothing || (sums[t] = get(sums, t, 0.0) + v)
  end
  lo, hi = extrema(days)
  weeks(lo, hi) > WEEKS && ((lo, hi) = (Date(Dates.year(lo), 1, 1), Date(Dates.year(hi), 12, 31)))
  span = lo:Day(1):hi
  Data([Dates.format(t, "e d u yyyy") for t in span], [Series(s.name, Union{Nothing,Float64}[get(sums, t, nothing) for t in span])],
       d.before, d.after, "", 0, nothing, Int[], "", length(d.series) == 1 ? d.y : s.name, lo)
end

"""
Where the colour at place `k` comes from, when a chart has `n` colours: the
place of one of them, and how far to take it towards white (more than 0) or
black (less than 0). The first `n` places have the colours as they are. After
them the colours come round again darker, then lighter, as a spreadsheet's do.
So the rows of a long table each have a colour of their own.
"""
shade(k::Integer, n::Integer) = (mod1(k, n), SHADES[mod1(cld(k, n), length(SHADES))])
const SHADES = (0.0, -0.35, 0.4)

"The colour at place `k` among `colours`, each as CSS writes a colour like #2a78d6. See `shade`."
coloured(colours::AbstractVector, k::Integer) = begin
  place, shift = shade(k, length(colours))
  c = colours[place]
  (shift == 0 || !occursin(r"^#[0-9a-fA-F]{6}$", c)) && return c
  parts = [parse(Int, c[i:i+1], base=16) for i in (2, 4, 6)]
  "#" * join(string(round(Int, shift > 0 ? x + (255 - x) * shift : x * (1 + shift)), base=16, pad=2) for x in parts)
end

"The place of the colour of row `i` of `d`: its place in the table"
hue(d::Data, i::Integer) = isempty(d.colours) ? i : d.colours[i]

"The kinds of chart that give each row a colour of its own"
const ROW_COLOURED = (:pie, :waffle)

"The kinds of chart that have one colour, as strong as their numbers are big"
const ONE_COLOURED = (:heatmap, :ridgeline, :violin, :boxplot)

"""
The place of each colour of a chart of `d` that's a `kind`, with the name of
what has it: a column of bars, of lines or of sparklines, a row of a pie or of
a waffle, or a part of a treemap, a sunburst or a doughnut. A `colours` line
names them. A pie's Other has no colour of its own. A chart of one colour has
one place, with no name, and so has the row of a slope chart that went up the
most. Each row of a slope chart has a place of its own too, after it: see
`slope`. A sunburst or a doughnut colours the parts of the group that it's open
at, which `focus` leads to.
"""
colour_names(d::Data, kind::Symbol; focus=String[]) =
  kind in ROW_COLOURED ? [hue(d, i) => d.labels[i] for i in eachindex(d.labels) if hue(d, i) > 0] :
  kind in (:bars, :lines, :sparkline) ? [j => s.name for (j, s) in enumerate(d.series)] :
  kind in ONE_COLOURED ? [1 => ""] :
  kind == :slope ? [1 => ""; [i + 1 => l for (i, l) in enumerate(d.labels)]] :
  kind in TREE_KINDS ? tree_colours(d, kind, focus) : Pair{Int,String}[]

"The place of the colour of each part of a treemap of `d`, or of a sunburst or a doughnut open at the group that `focus` leads to, with its name. See `painted!`."
tree_colours(d::Data, kind::Symbol, focus) = begin
  isempty(d.series) && return Pair{Int,String}[]
  root = tree(d)
  at, went = kind == :treemap ? (root, String[]) : opened(root, focus)
  painted!(at, isempty(went))
  [p.colour => p.name for p in at.parts if p.colour > 0]
end

"""
The place among the chart's own colours of the colour that the place `k` of a
chart of `kind` has when the `colours` line gives it none. It's 0 when that's
none of them: a row of a slope chart is ink, and a place past the last of them
is a shade of one.
"""
own_colour(kind::Symbol, k::Integer) = kind == :slope && k > 1 ? 0 : k <= length(PALETTE) ? Int(k) : 0

"""
Which colour of the `colours` line of `c` each place of a chart of `d` that's
a `kind` has: its place in the line. A place that the line gives nothing to
keeps the chart's own colour, so it isn't in here. The colours with no name go
to the places that no name takes, in order.
"""
givers(c::Chart, d::Data, kind::Symbol; focus=String[]) = begin
  out = Dict{Int,Int}()
  isempty(c.colours) && return out
  names = colour_names(d, kind; focus)
  for (e, (name, _)) in enumerate(c.colours), (k, n) in names
    !isempty(name) && same(n, name) && (out[k] = e)
  end
  free = sort!(unique(k for (k, _) in names if !haskey(out, k)))
  for (k, e) in zip(free, (e for (e, (n, _)) in enumerate(c.colours) if isempty(n)))
    out[k] = e
  end
  out
end

"The colour that the `colours` line of `c` gives each place of a chart of `d` that's a `kind`, as the line writes it. See `givers`."
paint(c::Chart, d::Data, kind::Symbol; focus=String[]) = Dict{Int,String}(k => c.colours[e].second for (k, e) in givers(c, d, kind; focus))

"""
`c` with `word` as the colour of the place `k` of a chart of `d` that's a
`kind`, where `name` has that colour. `focus` is as `colour_names` has it.
The colour that the place had from the `colours` line becomes `word`, with
`name` before it, so it stays where it was in the line. With `word` nothing,
the place has the chart's own colour again: the line no longer names it, and
the line goes when it names nothing. When that would move a colour with no
name to another place, the place gets the chart's own colour by its name
instead.
"""
recoloured(c::Chart, d::Data, kind::Symbol, k::Integer, name::AbstractString, word; focus=String[]) = begin
  out = deepcopy(c)
  e = get(givers(c, d, kind; focus), k, nothing)
  if word !== nothing
    e === nothing ? push!(out.colours, String(name) => String(word)) : (out.colours[e] = String(name) => String(word))
  elseif e !== nothing
    own = own_colour(kind, k) > 0 ? PALETTE[own_colour(kind, k)] : nothing
    # A colour with no name goes to the first place that no name takes, so it moves when a place before it is let go.
    # Taking out a colour with no name moves only those after it.
    others = [i for (i, (n, _)) in enumerate(c.colours) if isempty(n) && i != e]
    moves = isempty(c.colours[e].first) ? any(>(e), others) : !isempty(others)
    if own === nothing || !moves
      deleteat!(out.colours, e)
    else
      out.colours[e] = c.colours[e].first => own
    end
  end
  out
end

"The colour that `word` of a `colours` line names, as CSS writes it: one of `colours`, the chart's own, by its name in `PALETTE`, or `word` itself. A word that CSS can't read is nothing."
css_paint(word::AbstractString, colours::AbstractVector) = begin
  w = lowercase(strip(word))
  k = findfirst(==(w), PALETTE)
  k === nothing || return coloured(colours, k)
  occursin(r"^#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$", w) || occursin(r"^[a-z]+$", w) ? w : nothing
end

"A number of the chart `d` in words, with what its table writes before and after each number"
amount(d::Data, x::Real) = (x < 0 ? "−" : "") * d.before * spoken(abs(x)) * d.after

"The least and the most of the numbers that `d` shows, or nothing when it shows none"
extent(d::Data) = begin
  all = [v for s in d.series for v in s.values if v !== nothing]
  isempty(all) ? nothing : extrema(all)
end

"""
The numbers beside a chart of `d`. Bars stand on the line of 0, so 0 is always
one of them. Lines show 0 too, unless every number is far from it.
"""
scale(d::Data, kind::Symbol) = begin
  ex = extent(d)
  ex === nothing && return [0.0, 1.0]
  lo, hi = ex
  near = kind == :bars || lo <= 0 <= hi || (lo > 0 && lo < 0.6hi) || (hi < 0 && hi > 0.6lo)
  near ? ticks(min(lo, 0.0), max(hi, 0.0)) : ticks(lo, hi)
end

# --- where each part of a chart goes -----------------------------------------------------
#
# `plot` turns what a chart shows into marks: the bars, the lines, the dots,
# the slices, the words and the lines behind them, each with its place. The
# editor draws the marks in its window, and `svg` writes them as a picture
# for a page of HTML. So the two always show the same chart.

"""
One part of a chart, and where it goes. What `at` holds depends on its kind:

- `:bar`: its left, top, width and height. `style` is `:up` or `:down`, the way that it stands from the line of 0.
- `:line`: nothing. It goes through `points`.
- `:dot`: its middle, then its radius.
- `:slice`: the middle of its pie, then the two angles that it's between. `size` is the pie's radius, and `points` is its outline.
- `:rule`: its two ends. `style` is `:strong` for the line of 0.
- `:swatch`: its left, top, width and height. With `style` `:ramp`, `size` is how strong its colour is, up to 1.
- `:ridge`: a ridge of a ridgeline: the x of its median, the y of the line that it stands on, then the x of its first and third quartiles. `points` is its outline from left to right, `size` is how strong its colour is, up to 1, and `text` says what its numbers are.
- `:violin`: a violin of a violin chart: the x of its middle, then the y of its median, its first quartile and its third. `points` is its outline, up its right side and down its left, `size` is how strong its colour is, up to 1, and `text` says what its numbers are.
- `:box`: a box of a box plot: its left, top, width and height, as a bar has them. `points` holds the middle of the line across it at its median, then the low end of its whiskers and the high end. `size` is how strong its colour is, up to 1, and `text` says what its numbers are. A `:dot` with the style `:far` is a number far from its box, and its `text` says so.
- `:tile`: a box of a treemap: its left, top, width and height. `size` is how strong its colour is, from 0 to 1. `style` is `:group` for the pale box of a group, `:tile` for a part, or `:key` for a shade of the key under it. `text` is what the mouse over it says.
- `:arc`: a part of a ring of a sunburst or a doughnut: the middle of its rings, then the two angles that it's between. `points` is its outline, `size` is how strong its colour is, and `text` is what the mouse over it says. `style` is `:apart` for a doughnut's, which have wider gaps between them.
- `:chevron`: the › between two names over a treemap or a sunburst: its middle, then how far it reaches to the left and up and down.
- `:hole`: the middle of a sunburst: its middle, then its radius. It shows nothing, but a click on it goes back out.
- `:cell`: a square of a heatmap: its left, top, width and height. `size` is how strong its colour is: 0 for no number or the least, up to 1 for the most.
- `:words`: where its text starts, ends or has its middle, as `style` says: `:start`, `:end` or `:middle`. `size` is the size of its text, and `tone` is `:ink`, `:dim`, `:strong` for ink a little heavier, or `:surface` for words on a dark square.
- `:unit`: a cell of a waffle: its left, top, width and height. `style` is its shape: `:square`, `:round`, `:framed`, or `:empty` for a cell of no row.
- `:key`: a row of the list beside a waffle, which the mouse can point at: its left, top, width and height. It draws nothing.
- `:area`: the quiet fill under a sparkline: `points` is its outline. `at` is the box that it's in.
- `:spot`: the band of a sparkline that stands for a row, which the mouse can point at: its left, top, width and height. It draws nothing.
- `:pick`: a place that a click on chooses the colour at the place `colour`: the swatch of a name over a chart, or beside a pie, a waffle or a sunburst, but not the name, the key of a heatmap, a ridgeline, a violin chart or a box plot, the name of a row of a slope chart, or the name of a group of a treemap or a box that opens nothing (`style` `:tile`, whose mouse over it says its number). Its left, top, width and height. It draws nothing.

Words with the `tone` `:colour` are in the mark's colour. A `:line` or a `:dot`
with the style `:after` is pale: the part of a sparkline after the row that
the mouse is on.

A `:swatch` of a waffle has the shape of the cells of its row, as `style` says.
The `:line`, the `:dot`s and the words of a row of a slope chart have the
row's label, and the line and the dots have the style `:slope`.

`colour` is the place of its colour among the chart's colours (see `shade`), or 0
for the quiet colour of the page's words, as a pie's Other slice has. `label` and
`series` say which number it stands for, or 0 when it stands for none.
"""
struct Mark
  kind::Symbol
  at::NTuple{4,Float64}
  points::Vector{NTuple{2,Float64}}
  text::String
  colour::Int
  style::Symbol
  tone::Symbol
  size::Float64
  label::Int
  series::Int
  path::Union{Nothing,Vector{String}}   # the group of a treemap or a sunburst that a click on it opens, or nothing
end

Mark(kind, at; points=NTuple{2,Float64}[], text="", colour=0, style=:none, tone=:dim, size=11.0, label=0, series=0, path=nothing) =
  Mark(kind, Float64.(at), points, text, colour, style, tone, Float64(size), label, series, path)
Mark(kind, at, points, text, colour, style, tone, size, label, series) = Mark(kind, at, points, text, colour, style, tone, size, label, series, nothing)

const SMALL = 11.0    # the size of the words of a chart
const LEGEND_H = 22.0 # how tall a row of the names of the colours is
const BAR_MOST = 24.0 # the widest that a bar gets
const BAR_GAP = 2.0   # between two bars that are side by side
const AXIS_H = 18.0   # how much taller the name of an axis makes a chart

"""
How much taller a chart of `d` is than one with no names on its axes, so that
its bars or lines have the same room. A pie has no axes. The name of the
numbers on the left shares a row with a total, when the chart has one.
"""
axis_room(d::Data, kind::Symbol) = kind in (:pie, :heatmap, :waffle, :slope, :sparkline, TREE_KINDS...) ? 0.0 : (isempty(d.x) ? 0.0 : AXIS_H) + (isempty(d.y) || d.apart !== nothing ? 0.0 : AXIS_H)

"`text`, cut short with … so that it's no wider than `room`. `measure(text, size)` says how wide text is."
fit(text::AbstractString, room::Real, measure, size=SMALL) = begin
  measure(text, size) <= room && return String(text)
  chars = collect(text)
  lo, hi = 0, length(chars)
  while lo < hi
    mid = (lo + hi + 1) >>> 1
    measure(String(@view chars[1:mid]) * "…", size) <= room ? (lo = mid) : (hi = mid - 1)
  end
  lo == 0 ? "" : rstrip(String(@view chars[1:lo])) * "…"
end

"""
A line of `text` over a chart that's `wide` wide, on the line at `y`, with
its middle at `middle`. It's cut short with … to fit `margin` in from each
edge, and moves in from an edge that it would cross.
"""
over_line(text::AbstractString, middle::Real, y::Real, wide::Real, margin::Real, measure; size=12.0, tone=:dim) = begin
  words = fit(text, wide - 2margin, measure, size)
  half = measure(words, size) / 2
  Mark(:words, (clamp(middle, margin + half, max(margin + half, wide - margin - half)), y, 0, 0), text=words, style=:middle, tone=tone, size=size)
end

"""
The names of the colours, in rows across the top of a chart that's `wide`
wide. It gives the marks, and how tall the rows are together. A chart of one
column of numbers has no names: its title says what it shows.
"""
legend(d::Data, wide::Real, measure) = begin
  marks = Mark[]
  length(d.series) > 1 || d.more > 0 || return marks, 0.0
  x, y = 12.0, 2.0
  entries = [(j, s.name) for (j, s) in enumerate(d.series)]
  d.more > 0 && push!(entries, (0, d.more == 1 ? "and 1 more column that isn't drawn" : "and $(d.more) more columns that aren't drawn"))
  for (j, name) in entries
    words = fit(name, wide - 44, measure, 12.0)
    w = (j > 0 ? 16.0 : 0.0) + measure(words, 12.0) + 18
    x > 12 && x + w > wide && ((x, y) = (12.0, y + LEGEND_H))
    j > 0 && push!(marks, Mark(:swatch, (x, y + 4, 10, 10), colour=j),
                       Mark(:pick, (x - 4, y, 18, 18), colour=j))
    push!(marks, Mark(:words, (x + (j > 0 ? 16 : 0), y + 13, 0, 0), text=words, style=:start, tone=j > 0 ? :ink : :dim, size=12.0))
    x += w
  end
  marks, y + LEGEND_H
end

"""
The marks of a chart of `d` that's `wide` wide and `tall` tall. `kind` is
`:bars`, `:lines`, `:pie`, `:heatmap`, `:ridgeline`, `:waffle` or `:slope`.
`measure(text, size)` says how wide text is. `tab` is the view that a waffle
or a slope chart shows: see `tabs`. `focus` names the group that a treemap, a
sunburst or a doughnut is open at, and the groups that it's in. `painted`
holds the places that a `colours` line gives a colour, so that a slope chart
draws those rows in colour: see `slope`.
"""
plot(d::Data, kind::Symbol, wide::Real, tall::Real, measure; tab::Int=1, focus=String[], at::Int=0, painted=()) = begin
  (isempty(d.series) || isempty(d.labels)) && return Mark[]
  kind == :sparkline && return sparklines(d, wide, tall, measure; at)
  kind == :treemap && return treemap(d, wide, tall, measure; focus)
  kind in (:sunburst, :doughnut) && return sunburst(d, wide, tall, measure; focus, one=kind == :doughnut)
  if kind in (:waffle, :slope)
    tab = clamp(tab, 1, length(tabs(d, kind)))
    return kind == :waffle ? waffle(d, tabs(d, kind)[tab][2][1], wide, tall, measure) : slope(d, tab, wide, tall, measure; painted)
  end
  kind == :pie && return pie(d, wide, tall, measure)
  kind == :ridgeline && return ridgeline(d, wide, tall, measure; columns=tabs(d, kind)[clamp(tab, 1, length(tabs(d, kind)))][2])
  kind == :violin && return violins(d, wide, tall, measure; columns=tabs(d, kind)[clamp(tab, 1, length(tabs(d, kind)))][2])
  kind == :boxplot && return boxes(d, wide, tall, measure; columns=tabs(d, kind)[clamp(tab, 1, length(tabs(d, kind)))][2])
  kind == :heatmap && return d.days_from === nothing ? grid(d, wide, tall, measure) : calendar(d, wide, tall, measure)
  marks, top = legend(d, wide, measure)
  top += 18
  # A total goes at the right of a row over the chart, and the name of the numbers at its left
  total = d.apart === nothing ? "" : d.apart[1] * "  " * amount(d, d.apart[2])
  isempty(total) || push!(marks, Mark(:words, (wide - 14, top + 4, 0, 0), text=total, style=:end, tone=:ink, size=12.0))
  up = isempty(d.y) ? "" : fit(d.y, wide - 26 - (isempty(total) ? 0.0 : measure(total, 12.0) + 16), measure)
  isempty(up) || push!(marks, Mark(:words, (12, top + 4, 0, 0), text=up, style=:start, tone=:ink))
  isempty(total) && isempty(up) || (top += AXIS_H)
  ts = scale(d, kind)
  lo, hi = ts[1], ts[end]
  most = max(abs(lo), abs(hi))
  beside = [(t < 0 ? "−" : "") * d.before * short(abs(t), most) * d.after for t in ts]
  left = maximum(w -> measure(w, SMALL), beside) + 20
  right, bottom = 14.0, isempty(d.x) ? 26.0 : 26.0 + AXIS_H
  pw, ph = max(wide - left - right, 10.0), max(tall - top - bottom, 10.0)
  y(v) = top + (hi - v) / (hi - lo) * ph
  for (t, words) in zip(ts, beside)
    push!(marks, Mark(:rule, (left, y(t), left + pw, y(t)), style=t == 0 ? :strong : :none))
    push!(marks, Mark(:words, (left - 8, y(t) + 4, 0, 0), text=words, style=:end))
  end
  n, m = length(d.labels), length(d.series)
  band = pw / n
  middle(i) = left + (i - 0.5) * band
  # A name goes under every bar where there's room, or under every second or third one where there isn't
  widest = min(maximum(l -> measure(l, SMALL), d.labels), 96.0)
  every = max(1, ceil(Int, (widest + 10) / band))
  for i in 1:every:n
    words = fit(d.labels[i], max(band * every - 6, 16.0), measure)
    isempty(words) || push!(marks, Mark(:words, (middle(i), top + ph + 17, 0, 0), text=words, style=:middle))
  end
  across = isempty(d.x) ? "" : fit(d.x, pw, measure)
  isempty(across) || push!(marks, Mark(:words, (left + pw / 2, top + ph + 17 + AXIS_H, 0, 0), text=across, style=:middle, tone=:ink))
  base = y(clamp(0.0, lo, hi))
  if kind == :bars
    bw = clamp((band * 0.72 - BAR_GAP * (m - 1)) / m, 1.0, BAR_MOST)
    group = m * bw + BAR_GAP * (m - 1)
    # One column of numbers has each number over its bar, where they all have room
    said = [v === nothing ? "" : amount(d, v) for v in d.series[1].values]
    capped = m == 1 && maximum(w -> measure(w, SMALL), said) <= band - 6
    for i in 1:n, (j, s) in enumerate(d.series)
      v = s.values[i]
      v === nothing && continue
      x = middle(i) - group / 2 + (j - 1) * (bw + BAR_GAP)
      tip = y(v)
      push!(marks, Mark(:bar, (x, min(tip, base), bw, abs(tip - base)), colour=j, style=v >= 0 ? :up : :down, label=i, series=j))
      capped && push!(marks, Mark(:words, (x + bw / 2, v >= 0 ? tip - 5 : tip + 13, 0, 0), text=said[i], style=:middle))
    end
  else
    for (j, s) in enumerate(d.series)
      run = NTuple{2,Float64}[]
      # A cell that isn't a number makes a gap in the line
      for i in 1:n+1
        v = i <= n ? s.values[i] : nothing
        if v === nothing
          length(run) > 1 && push!(marks, Mark(:line, (0, 0, 0, 0), points=run, colour=j))
          run = NTuple{2,Float64}[]
        else
          push!(run, (middle(i), y(v)))
        end
      end
    end
    # The dots go over every line. A chart with a lot of numbers has a dot only where a number stands alone.
    for (j, s) in enumerate(d.series), i in 1:n
      v = s.values[i]
      v === nothing && continue
      alone = (i == 1 || s.values[i-1] === nothing) && (i == n || s.values[i+1] === nothing)
      push!(marks, Mark(:dot, (middle(i), y(v), n <= 40 || alone ? 4.0 : 0.0, 0), colour=j, label=i, series=j))
    end
  end
  marks
end

"The share that `v` is of `total`, like 28.6%"
percent(v::Real, total::Real) = words(round(100v / total, digits=1)) * "%"

"""
The marks of a pie of `d`: its slices on the left, and the name and the share
of each on the right. The pie and its names are in the middle of the chart,
when they don't fill it.
"""
pie(d::Data, wide::Real, tall::Real, measure) = begin
  marks = Mark[]
  values = Float64[v for v in d.series[1].values]
  hue(i) = isempty(d.colours) ? i : d.colours[i]
  total = sum(values)
  r = max(min(tall - 24, wide * 0.42) / 2, 10.0)
  row = 24.0
  shares = ["$(amount(d, v))  ·  $(percent(v, total))" for v in values]
  total_words = d.apart === nothing ? "" : amount(d, d.apart[2])
  labels = d.apart === nothing ? d.labels : [d.labels; d.apart[1]]
  longest = maximum(l -> measure(l, 12.0), labels)
  widest = maximum(s -> measure(s, 12.0), [shares; total_words])
  # A name starts 16 after its swatch, and stops 16 before the edge. The shares are
  # in a column of their own after the longest name, with the total under them,
  # but only where every name fits whole beside them. The names come first: the
  # mouse on a slice says its share.
  room = max(wide - (16 + 2r + 28) - 32, 30.0)
  sharing = room - 40 - widest >= longest
  named = [fit(l, room, measure, 12.0) for l in labels]
  key = sharing ? 16 + longest + 40 + widest : 16 + maximum(n -> measure(n, 12.0), named)   # from a swatch to the end of its row
  cx, cy = 16 + r + max((wide - 32 - 2r - 28 - key) / 2, 0.0), tall / 2
  from = -π / 2
  for (i, v) in enumerate(values)
    to = from + 2π * v / total
    steps = max(2, ceil(Int, (to - from) / 0.05))
    outline = [(cx, cy); [(cx + r * cos(a), cy + r * sin(a)) for a in range(from, to, length=steps + 1)]]
    push!(marks, Mark(:slice, (cx, cy, from, to), points=outline, colour=hue(i), size=r, label=i, series=1))
    from = to
  end
  x = cx + r + 28
  right = x + key
  y = cy - row * length(labels) / 2
  for i in eachindex(values)
    push!(marks, Mark(:swatch, (x, y + 7, 10, 10), colour=hue(i)))
    hue(i) > 0 && push!(marks, Mark(:pick, (x - 4, y + 3, 18, 18), colour=hue(i)))
    push!(marks, Mark(:words, (x + 16, y + 16, 0, 0), text=named[i], style=:start, tone=:ink, size=12.0))
    sharing && push!(marks, Mark(:words, (right, y + 16, 0, 0), text=shares[i], style=:end, size=12.0))
    y += row
  end
  if d.apart !== nothing
    y += 4
    push!(marks, Mark(:rule, (x, y, right, y)))
    push!(marks, Mark(:words, (x, y + 18, 0, 0), text=named[end], style=:start, tone=:ink, size=12.0))
    sharing && push!(marks, Mark(:words, (right, y + 18, 0, 0), text=total_words, style=:end, size=12.0))
  end
  marks
end

# --- a heatmap ---------------------------------------------------------------------------

"How many shades a heatmap's squares have, past the one of no number"
const LEVELS = 4
const DAY_MOST = 15.0  # the most room that a day of a calendar has, with the gap after it
const HEAT_TOP = 30.0  # the line over a calendar, which says what its numbers add up to
const MONTH_H = 16.0   # the row of the names of the months
const BAND_GAP = 14.0  # between the years of a calendar
const HEAT_FOOT = 30.0 # the key of the shades, under a heatmap
const GRID_TOP = 24.0  # the names of the columns, over a heatmap that isn't a calendar
const GRID_ROW = 26.0  # the tallest that a row of it is

"The least and the most that the shades of a heatmap of `d` go from and to. The least is 0, unless a number is less."
heat_range(d::Data) = (ex = extent(d); ex === nothing ? (0.0, 0.0) : (min(ex[1], 0.0), ex[2]))

"The shade of `v`, from 0 for no number or the least to `LEVELS` for the most, in a heatmap whose numbers go from `lo` to `hi`"
level(v, lo::Real, hi::Real) = v === nothing || hi <= lo ? 0 : clamp(ceil(Int, LEVELS * (v - lo) / (hi - lo) - 1e-9), 0, LEVELS)

"The first and the last day of each band of a calendar of `d`: one band for all its days, or one for each year"
bands(d::Data) = begin
  lo = d.days_from
  hi = lo + Day(length(d.labels) - 1)
  weeks(lo, hi) <= WEEKS && return [(lo, hi)]
  [(max(lo, Date(y, 1, 1)), min(hi, Date(y, 12, 31))) for y in Dates.year(lo):Dates.year(hi)]
end

"The words on the left of a calendar of `d`: the days of the week that have a name, and the year of each band when it has several"
day_names(d::Data) = (bs = bands(d); ["Mon", "Wed", "Fri", (length(bs) > 1 ? [string(Dates.year(b[1])) for b in bs] : String[])...])

"Where the squares of a calendar of `d` start, past the words on their left"
calendar_left(d::Data, measure) = 12 + maximum(w -> measure(w, SMALL), day_names(d)) + 8

"The room that a day of a calendar of `d` has, with the gap after it, so that the widest band fits in `wide` and every band in `tall`"
day_room(d::Data, wide::Real, measure, tall::Real=Inf) = begin
  bs = bands(d)
  n = length(bs)
  across = (wide - calendar_left(d, measure) - 14) / maximum(b -> weeks(b...), bs)
  down = (tall - HEAT_TOP - HEAT_FOOT - n * MONTH_H - (n - 1) * BAND_GAP) / 7n
  clamp(min(across, down), 3.0, DAY_MOST)
end

"How tall a heatmap of `d` is when it's `wide` wide: its squares are as big as the width lets them be"
heat_tall(d::Data, wide::Real, measure) = begin
  isempty(d.labels) && return GRID_TOP + HEAT_FOOT
  d.days_from === nothing && return GRID_TOP + length(d.labels) * grid_row(length(d.labels)) + HEAT_FOOT
  n = length(bands(d))
  HEAT_TOP + n * (MONTH_H + 7day_room(d, wide, measure)) + (n - 1) * BAND_GAP + HEAT_FOOT
end

"How tall a row of a heatmap of `n` rows is. Many rows are thinner, so the heatmap isn't too tall."
grid_row(n::Int) = clamp(round(420 / n), 6.0, GRID_ROW)

"""
The key of the shades of a heatmap whose numbers go from `lo` to `hi`: a square
of each shade, with the least before them and the most after them. Its right
end is at `right`, and its top at `top`. A click on it chooses the colour.
"""
heat_key(d::Data, lo::Real, hi::Real, right::Real, top::Real, measure) = begin
  most, least = amount(d, hi), amount(d, lo)
  x = right - measure(most, SMALL) - 6 - (LEVELS + 1) * 13
  marks = [Mark(:cell, (x + k * 13, top, 10, 10), colour=1, size=k / LEVELS) for k in 0:LEVELS]
  push!(marks, Mark(:words, (x - 6, top + 9, 0, 0), text=least, style=:end), Mark(:words, (right, top + 9, 0, 0), text=most, style=:end))
  # A click on the key chooses the heatmap's colour
  from = x - 6 - measure(least, SMALL) - 4
  push!(marks, Mark(:pick, (from, top - 4, right + 4 - from, 18), colour=1))
  marks
end

"""
The marks of a calendar of `d`: a square for each day, in a column for each
week from Monday to Sunday, with the names of the months over them and of
some days of the week on their left. A line over it says what the numbers add
up to, and the key of the shades is under it.
"""
calendar(d::Data, wide::Real, tall::Real, measure) = begin
  marks = Mark[]
  values = d.series[1].values
  lo, hi = heat_range(d)
  p = day_room(d, wide, measure, tall)
  gap = p >= 9 ? 2.0 : 1.0
  left = calendar_left(d, measure)
  start = d.days_from
  # The line over it: what the numbers add up to, in the years of the days that have one
  years = [Dates.year(start + Day(i - 1)) for i in eachindex(values) if values[i] !== nothing]
  isempty(years) && (years = [Dates.year(start)])
  y1, y2 = extrema(years)
  total = sum(v for v in values if v !== nothing; init=0.0)
  head = (isempty(d.y) ? "" : d.y * ":  ") * amount(d, total) * (y1 == y2 ? " in $y1" : " from $y1 to $y2")
  bs = bands(d)
  top = HEAT_TOP
  # The squares, the words on their left and the key under them are in the middle of the chart, when they don't
  # fill it. The line over them has its middle over theirs.
  widest = left + maximum(b -> weeks(b...), bs) * p - gap   # the right edge of the last column of squares
  stop = clamp(widest, left + 150, wide - 14)               # and of the key
  shift = max((wide - 12 - max(widest, stop)) / 2, 0.0)
  push!(marks, over_line(head, shift + (12 + max(widest, stop)) / 2, 16, wide, 12, measure, tone=:ink))
  edge, left, stop = 12 + shift, left + shift, stop + shift
  for (a, b) in bs
    first_monday = monday(a)
    column(t) = Dates.value(monday(t) - first_monday) ÷ 7
    length(bs) > 1 && push!(marks, Mark(:words, (edge, top + 11, 0, 0), text=string(Dates.year(a)), style=:start, tone=:ink))
    # The name of each month goes over the week of its first day. A name that would touch the one before it is left out,
    # and so is the name of a month that the band starts late in, when the next month's name would touch it.
    names = Tuple{Float64,String}[]
    m = Date(Dates.year(a), Dates.month(a), 1)
    while m <= b
      t = max(m, a)
      push!(names, (left + column(t) * p, Dates.monthabbr(t)))
      m += Dates.Month(1)
    end
    length(names) > 1 && names[2][1] < names[1][1] + measure(names[1][2], SMALL) + 4 && popfirst!(names)
    ends = -Inf
    for (x, name) in names
      x < ends + 4 && continue
      push!(marks, Mark(:words, (x, top + 11, 0, 0), text=name, style=:start))
      ends = x + measure(name, SMALL)
    end
    rows = top + MONTH_H
    # Mon, Wed and Fri name their rows, where the rows aren't too thin for them
    if 2p >= SMALL
      for (r, name) in ((0, "Mon"), (2, "Wed"), (4, "Fri"))
        push!(marks, Mark(:words, (edge, rows + r * p + (p - gap) / 2 + 4, 0, 0), text=name, style=:start))
      end
    end
    for t in a:Day(1):b
      i = Dates.value(t - start) + 1
      x, y = left + column(t) * p, rows + (Dates.dayofweek(t) - 1) * p
      push!(marks, Mark(:cell, (x, y, p - gap, p - gap), colour=1, size=level(values[i], lo, hi) / LEVELS, label=i, series=1))
    end
    top = rows + 7p + BAND_GAP
  end
  append!(marks, heat_key(d, lo, hi, stop, top - BAND_GAP + 12, measure))
  marks
end

"""
The marks of a heatmap of a table whose rows aren't days: a square for each
cell of numbers, in its row and its column, with the number in it where it
fits. The names of the columns are over them, and of the rows on their left.
"""
grid(d::Data, wide::Real, tall::Real, measure) = begin
  marks = Mark[]
  n, m = length(d.labels), length(d.series)
  lo, hi = heat_range(d)
  h = max(min(grid_row(n), (tall - GRID_TOP - HEAT_FOOT) / n), 2.0)
  room = min(maximum(l -> measure(l, SMALL), d.labels), wide * 0.35)
  left = 12 + room + 10
  across = max((wide - left - 14) / m, 4.0)
  gap = 2.0
  for (j, s) in enumerate(d.series)
    name = fit(s.name, across - 4, measure)
    isempty(name) || push!(marks, Mark(:words, (left + (j - 0.5) * across - gap / 2, GRID_TOP - 8, 0, 0), text=name, style=:middle, tone=:ink))
  end
  # A row has its name where there's room, or every second or third row has where there isn't
  every = max(1, ceil(Int, 13 / h))
  for i in 1:n
    y = GRID_TOP + (i - 1) * h
    (i - 1) % every == 0 && push!(marks, Mark(:words, (12, y + (h - gap) / 2 + 4, 0, 0), text=fit(d.labels[i], room, measure), style=:start))
    for (j, s) in enumerate(d.series)
      v = s.values[i]
      k = level(v, lo, hi)
      x = left + (j - 1) * across
      push!(marks, Mark(:cell, (x, y, across - gap, h - gap), colour=1, size=k / LEVELS, label=i, series=j))
      # The number goes in its square where it fits, in the page's colour on a dark square
      words = v === nothing ? "" : amount(d, v)
      h >= 16 && !isempty(words) && measure(words, SMALL) <= across - gap - 6 &&
        push!(marks, Mark(:words, (x + (across - gap) / 2, y + (h - gap) / 2 + 4, 0, 0), text=words, style=:middle, tone=k >= 3 ? :surface : :ink))
    end
  end
  append!(marks, heat_key(d, lo, hi, left + m * across - gap, GRID_TOP + n * h + 10, measure))
  marks
end

# --- a ridgeline ---------------------------------------------------------------------------

const RIDGE_ROW = 24.0    # how far apart the lines that the ridges stand on are
const RIDGE_RISE = 1.7    # how many rows the tallest ridge rises over its line
const RIDGE_HEAD = 28.0   # the row over the ridges, with the name of the groups and the key of the colours
const RIDGE_STEPS = 120   # the points along the outline of a ridge
const RIDGE_FAINT = 0.4   # how strong the colour of the ridge with the least median is. That of the most is 1.
const BINS = 200          # a ridge of more numbers than this puts them in bins first

"The kinds of chart that show how the numbers of each group spread out, and find their groups the same way"
const SPREAD_KINDS = (:ridgeline, :violin, :boxplot)

"True when the names of the rows of a table repeat: two rows or more to a name, on average. A ridgeline has a line for each name then."
repeated(names) = length(names) > 1 && 2length(unique(names)) <= length(names)

"True when the rows of `d` are in groups, so that a ridgeline of it has a line for each name, and not for each column"
grouped(d::Data) = repeated(d.labels)

"The lines of a ridgeline of `d`: the name of each group of rows, or of each column"
ridge_lines(d::Data) = begin
  if length(d.labels) > 1
    u = unique(d.labels)
    2length(u) <= length(d.labels) && return u
  end
  [s.name for s in d.series]
end

"""
The groups of numbers that a ridgeline of `d` draws, line by line. Each has
the line that it's on, the place of its column, the first row of the table
that's in it (0 for a whole column), and its numbers from the least to the
most. Rows in groups have a group for each name and each column. Otherwise
each column is a group.
"""
ridge_groups(d::Data) = begin
  out = @NamedTuple{line::Int, series::Int, row::Int, values::Vector{Float64}}[]
  if grouped(d)
    # Single O(N) pass to bucket row indices by label instead of O(G*S*N) rescans
    order = String[]
    buckets = Dict{String,Vector{Int}}()
    for (i, lbl) in enumerate(d.labels)
      rows = get(buckets, lbl, nothing)
      if rows === nothing
        push!(order, lbl)
        buckets[lbl] = Int[i]
      else
        push!(rows, i)
      end
    end
    for (r, name) in enumerate(order), (j, s) in enumerate(d.series)
      rows = buckets[name]
      push!(out, (line=r, series=j, row=rows[1], values=sort!(Float64[s.values[i] for i in rows if s.values[i] !== nothing])))
    end
  else
    for (j, s) in enumerate(d.series)
      push!(out, (line=j, series=j, row=0, values=sort!(Float64[v for v in s.values if v !== nothing])))
    end
  end
  out
end

"The number `p` of the way along the numbers `vs`, which go from the least to the most, as a spreadsheet's PERCENTILE finds it"
quantile(vs::AbstractVector{Float64}, p::Real) = begin
  h = (length(vs) - 1) * p + 1
  k = floor(Int, h)
  k >= length(vs) ? vs[end] : vs[k] + (h - k) * (vs[k+1] - vs[k])
end

"""
How wide the bell curve round each of the numbers `vs` is: Silverman's rule,
from how far they spread and how many there are. It's `least` at the least, so
that numbers that are all the same still make a ridge.
"""
bandwidth(vs::AbstractVector{Float64}, least::Real) = begin
  n = length(vs)
  n < 2 && return Float64(least)
  mean = sum(vs) / n
  sd = sqrt(sum(v -> (v - mean)^2, vs) / (n - 1))
  iqr = (quantile(vs, 0.75) - quantile(vs, 0.25)) / 1.34
  max(0.9 * (iqr > 0 ? min(sd, iqr) : sd) * n^(-1 / 5), Float64(least))
end

"""
How thick the numbers `vs` are at each place of `xs`: a bell curve `h` wide
round each number, all added up, over how many numbers there are. `vs` go
from the least to the most. More than `BINS` of them go in bins first, so a
long file draws as fast as a short table.
"""
density(vs::AbstractVector{Float64}, xs, h::Real) = begin
  isempty(vs) && return zeros(length(xs))
  lo, hi = vs[1], vs[end]
  weighed = if length(vs) > BINS && hi > lo
    counts = zeros(Int, BINS)
    for v in vs
      counts[clamp(floor(Int, (v - lo) / (hi - lo) * BINS) + 1, 1, BINS)] += 1
    end
    [(lo + (k - 0.5) * (hi - lo) / BINS, c) for (k, c) in enumerate(counts) if c > 0]
  else
    [(v, 1) for v in vs]
  end
  [sum(w * exp(-0.5 * ((x - v) / h)^2) for (v, w) in weighed) / (length(vs) * h * sqrt(2π)) for x in xs]
end

"""
How tall a ridgeline of `d` is: a row for each line, with room over the first
line for its ridge, the row over the ridges, and room under them for the
numbers.
"""
ridge_height(d::Data) = RIDGE_HEAD + (max(length(ridge_lines(d)), 1) - 1 + RIDGE_RISE) * RIDGE_ROW + 26 + (isempty(d.x) ? 0.0 : AXIS_H)

"""
What a ridgeline or a violin chart of `d` draws, worked out from every column
of numbers: each group of numbers that has some (see `ridge_groups`), how thick
its numbers are at each place of `xs`, its median, and the thickest that any
group gets. `xs` go from `a` to `b`, a little past the least number and the
most, for the tails of the curves. `hs` holds how wide each group's bell curves
are (see `bandwidth`). `least` and `greatest` are the least median and the
greatest. As they come from every column, a tab changes only the shapes,
and not where the numbers go. It's nothing when there are no numbers.
"""
spreads(d::Data) = begin
  every = filter(g -> !isempty(g.values), ridge_groups(d))
  isempty(every) && return nothing
  lo, hi = extrema(v for g in every for v in g.values)
  span = hi > lo ? hi - lo : max(abs(lo), 1.0)
  hs = [bandwidth(g.values, span / 40) for g in every]
  pad = min(3maximum(hs), 0.25span)
  a, b = lo - pad, hi + pad
  xs = range(a, b, length=RIDGE_STEPS)
  thick = [density(g.values, xs, h) for (g, h) in zip(every, hs)]
  peak = maximum(maximum, thick)
  medians = [quantile(g.values, 0.5) for g in every]
  (; every, a, b, xs, hs, thick, peak=peak > 0 ? peak : 1.0, medians, least=minimum(medians), greatest=maximum(medians))
end

"How strong the colour of a group of `s` whose median is `m` is: `RIDGE_FAINT` for the least median of `s`, up to 1 for the greatest"
median_strength(s, m::Real) = s.greatest == s.least ? 1.0 : RIDGE_FAINT + (1 - RIDGE_FAINT) * (m - s.least) / (s.greatest - s.least)

"What the numbers `vs` of the group `name` are, in words: their median, their middle half and how many there are"
spread_words(d::Data, name::AbstractString, vs) =
  (isempty(name) ? "" : name * ":  ") * "median $(amount(d, quantile(vs, 0.5)))  ·  middle half $(amount(d, quantile(vs, 0.25))) to " *
  "$(amount(d, quantile(vs, 0.75)))  ·  " * (length(vs) == 1 ? "1 number" : "$(length(vs)) numbers")

"""
The row over a ridgeline or a violin chart of `d` that's `wide` wide, with its
words on the line `head`: `name` on the left, and on the right a key of what the
strength of a colour says, where there's room for it. A click on the key chooses
the colour.
"""
spread_head(d::Data, s, name::AbstractString, wide::Real, head::Real, measure) = begin
  marks = Mark[]
  up = isempty(name) ? "" : fit(name, wide / 2 - 20, measure)
  isempty(up) || push!(marks, Mark(:words, (12, head, 0, 0), text=up, style=:start, tone=:ink))
  s.greatest > s.least || return marks
  from, to = amount(d, s.least), amount(d, s.greatest)
  k = wide - 14 - (measure("Median", SMALL) + 8 + measure(from, SMALL) + 6 + 5 * 13 - 3 + 6 + measure(to, SMALL))
  k > 12 + (isempty(up) ? 0.0 : measure(up, SMALL) + 16) || return marks
  # A click on the key chooses the chart's colour
  push!(marks, Mark(:pick, (k - 4, head - 13, wide - 14 - k + 8, 18), colour=1))
  push!(marks, Mark(:words, (k, head, 0, 0), text="Median", style=:start))
  k += measure("Median", SMALL) + 8
  push!(marks, Mark(:words, (k, head, 0, 0), text=from, style=:start))
  k += measure(from, SMALL) + 6
  for i in 0:4
    push!(marks, Mark(:swatch, (k + 13i, head - 9, 10, 10), colour=1, style=:ramp, size=RIDGE_FAINT + (1 - RIDGE_FAINT) * i / 4))
  end
  push!(marks, Mark(:words, (k + 5 * 13 - 3 + 6, head, 0, 0), text=to, style=:start))
  marks
end

"""
The marks of a ridgeline of `d`, `wide` wide and `tall` tall: a line for each
group, with its name on the left and its ridge over it. A ridge is a bell curve
round each of its numbers, all added up, so it's taller where more of them are,
and a line goes up through it at its median. The tallest ridge rises
`RIDGE_RISE` rows over its line, and the others are in proportion. The numbers
are along the bottom. A ridge's colour is stronger as its median is bigger, and
a key at the top right says so.

Rows in groups with several columns of numbers have a tab for each column (see
`tabs`), and the chart draws the ridges of the `columns` of one tab. Where the
numbers go, how tall a ridge is and how strong its colour is come from every
column (see `spreads`), so a ridge changes only as much as its numbers do when
the tab changes.
"""
ridgeline(d::Data, wide::Real, tall::Real, measure; columns=eachindex(d.series)) = begin
  s = spreads(d)
  s === nothing && return Mark[]
  lines = ridge_lines(d)
  # The row over the ridges: the name of the groups on the left, and the key of the colours on the right
  marks = spread_head(d, s, d.y, wide, 18.0, measure)
  top = RIDGE_HEAD
  # A line at each round number along the bottom
  a, b = s.a, s.b
  ts = filter(t -> a <= t <= b, ticks(a, b))
  names = [fit(l, 120, measure) for l in lines]
  left = 12 + maximum(n -> measure(n, SMALL), names) + 14
  right, bottom = 14.0, isempty(d.x) ? 26.0 : 26.0 + AXIS_H
  pw, ph = max(wide - left - right, 10.0), max(tall - top - bottom, 10.0)
  step = ph / (length(lines) - 1 + RIDGE_RISE)
  base(r) = top + (RIDGE_RISE + r - 1) * step
  x(v) = left + (v - a) / (b - a) * pw
  most = max(abs(a), abs(b))
  for t in ts
    push!(marks, Mark(:rule, (x(t), top, x(t), top + ph)))
    push!(marks, Mark(:words, (x(t), top + ph + 17, 0, 0), text=(t < 0 ? "−" : "") * d.before * short(abs(t), most) * d.after, style=:middle))
  end
  across = isempty(d.x) ? "" : fit(d.x, pw, measure)
  isempty(across) || push!(marks, Mark(:words, (left + pw / 2, top + ph + 17 + AXIS_H, 0, 0), text=across, style=:middle, tone=:ink))
  for (r, name) in enumerate(names)
    push!(marks, Mark(:words, (12, base(r) - 4, 0, 0), text=name, style=:start, tone=:ink))
  end
  for (g, f, med) in zip(s.every, s.thick, s.medians)
    g.series in columns || continue
    y = base(g.line)
    outline = [(x(s.xs[k]), y - f[k] / s.peak * RIDGE_RISE * step) for k in eachindex(s.xs)]
    push!(marks, Mark(:ridge, (x(med), y, x(quantile(g.values, 0.25)), x(quantile(g.values, 0.75))), points=outline,
                      text=spread_words(d, lines[g.line], g.values), colour=1, size=median_strength(s, med), label=g.row, series=g.series))
  end
  marks
end

# --- a violin chart ------------------------------------------------------------------------

const VIOLIN_TALL = 300.0   # how tall a violin chart is, with the names under its violins
const VIOLIN_WIDEST = 64.0  # the furthest that a violin spreads to each side of its middle
const VIOLIN_BOX = 7.0      # how wide the box of the middle half of a violin's numbers is

"How tall a violin chart or a box plot of `d` is, with room under it for the name of its groups"
violin_tall(d::Data) = VIOLIN_TALL + (isempty(d.x) ? 0.0 : AXIS_H)

"""
The marks of a violin chart of `d`, `wide` wide and `tall` tall: a violin for
each group, side by side, with its name under it. A violin is a bell curve round
each of its numbers, all added up, on both sides of a line up its middle, so
it's wider where more of them are. It ends a little past its least number and
its most. The widest violin spreads `VIOLIN_WIDEST` to
each side, or less where violins would touch, and the others are in proportion.
A box in each violin goes from its first quartile to its third, with a dot at
its median. The numbers are up the left. A violin's colour is stronger as its
median is bigger, and a key at the top right says so. `columns` are those of
one tab, as a ridgeline has them.
"""
violins(d::Data, wide::Real, tall::Real, measure; columns=eachindex(d.series)) = begin
  s = spreads(d)
  s === nothing && return Mark[]
  marks, y, middle, band = upright(d, s, wide, tall, measure)
  a, b = s.a, s.b
  widest = min(VIOLIN_WIDEST, 0.45band)
  for (g, h, med) in zip(s.every, s.hs, s.medians)
    g.series in columns || continue
    x = middle(g.line)
    # A violin ends three bell curves' widths past its least number and its most, where it's as thin as a line.
    # It has as many points as any other, so it can slide to another violin's shape.
    along = range(max(g.values[1] - 3h, a), min(g.values[end] + 3h, b), length=RIDGE_STEPS)
    f = density(g.values, along, h)
    side(k) = min(f[k] / s.peak * widest, widest)
    # Up its right side from the least number, and down its left side again
    outline = [[(x + side(k), y(along[k])) for k in eachindex(along)]; [(x - side(k), y(along[k])) for k in reverse(eachindex(along))]]
    push!(marks, Mark(:violin, (x, y(med), y(quantile(g.values, 0.25)), y(quantile(g.values, 0.75))), points=outline,
                      text=spread_words(d, ridge_lines(d)[g.line], g.values), colour=1, size=median_strength(s, med), label=g.row, series=g.series))
  end
  marks
end

"""
The frame of a violin chart or a box plot of `d`, `wide` wide and `tall` tall,
whose numbers go from `s.a` to `s.b` (see `spreads`): the row over it, with the
name of the numbers on the left and the key of the colours on the right, a line
at each round number with the number on the left, and the name of each group
under its place. It gives those marks, where a number goes up the side, where
the middle of the place of the group on line `r` is, and how wide a place is.
"""
upright(d::Data, s, wide::Real, tall::Real, measure) = begin
  lines = ridge_lines(d)
  marks = spread_head(d, s, d.y, wide, 18.0, measure)
  top = RIDGE_HEAD
  a, b = s.a, s.b
  ts = filter(t -> a <= t <= b, ticks(a, b))
  most = max(abs(a), abs(b))
  beside = [(t < 0 ? "−" : "") * d.before * short(abs(t), most) * d.after for t in ts]
  left = (isempty(beside) ? 0.0 : maximum(w -> measure(w, SMALL), beside)) + 20
  right, bottom = 14.0, isempty(d.x) ? 26.0 : 26.0 + AXIS_H
  pw, ph = max(wide - left - right, 10.0), max(tall - top - bottom, 10.0)
  y(v) = top + (b - v) / (b - a) * ph
  for (t, words) in zip(ts, beside)
    push!(marks, Mark(:rule, (left, y(t), left + pw, y(t))))
    push!(marks, Mark(:words, (left - 8, y(t) + 4, 0, 0), text=words, style=:end))
  end
  # A name goes under every group where there's room, or under every second or third one where there isn't
  n = length(lines)
  band = pw / n
  middle(r) = left + (r - 0.5) * band
  every = max(1, ceil(Int, (min(maximum(l -> measure(l, SMALL), lines), 96.0) + 10) / band))
  for r in 1:every:n
    words = fit(lines[r], max(band * every - 6, 16.0), measure)
    isempty(words) || push!(marks, Mark(:words, (middle(r), top + ph + 17, 0, 0), text=words, style=:middle, tone=:ink))
  end
  across = isempty(d.x) ? "" : fit(d.x, pw, measure)
  isempty(across) || push!(marks, Mark(:words, (left + pw / 2, top + ph + 17 + AXIS_H, 0, 0), text=across, style=:middle, tone=:ink))
  marks, y, middle, band
end

"""
The violin of `violins` that the mouse at `(x, y)` is on: the one whose middle
is nearest, when the mouse is no further from that than half the way to the
next violin, or than a violin alone spreads, and is between the top of its
outline and the bottom.
"""
violin_hit(violins::Vector{Mark}, x::Real, y::Real) = begin
  m = argmin(m -> abs(x - m.at[1]), violins)
  middles = sort!(unique(v.at[1] for v in violins))
  reach = length(middles) > 1 ? minimum(diff(middles)) / 2 : maximum(p -> abs(p[1] - m.at[1]), m.points)
  ys = [p[2] for p in m.points]
  abs(x - m.at[1]) <= reach && minimum(ys) <= y <= maximum(ys) ? m : nothing
end

# --- a box plot ----------------------------------------------------------------------------

const BOX_WIDE = 28.0   # the widest that a box of a box plot is

"""
The ends of the whiskers of the numbers `vs`, which go from the least to the
most: the least number and the most that are no further from the middle half
than one and a half times its height, as Tukey drew them. A number past them is
far out.
"""
whiskers(vs::AbstractVector{Float64}) = begin
  q1, q3 = quantile(vs, 0.25), quantile(vs, 0.75)
  reach = 1.5(q3 - q1)
  (minimum(v for v in vs if v >= q1 - reach), maximum(v for v in vs if v <= q3 + reach))
end

"The rows of `d` that hold the numbers of the group `g` of a ridgeline, a violin chart or a box plot (see `ridge_groups`)"
group_rows(d::Data, g) = begin
  s = d.series[g.series]
  name = grouped(d) ? ridge_lines(d)[g.line] : ""
  [i for i in eachindex(d.labels) if s.values[i] !== nothing && (!grouped(d) || d.labels[i] == name)]
end

"""
The marks of a box plot of `d`, `wide` wide and `tall` tall: a box for each
group, side by side, with its name under it. A box goes from the first quartile
of its group's numbers to the third, so it holds the middle half of them, and a
line goes across it at the median. A whisker goes down from it to the least
number that isn't far out (see `whiskers`), and another goes up to the most. A
number further out is a dot of its own. The numbers are up the left. A box's
colour is stronger as its median is bigger, and a key at the top right says so.
`columns` are those of one tab, as a ridgeline has them.
"""
boxes(d::Data, wide::Real, tall::Real, measure; columns=eachindex(d.series)) = begin
  s = spreads(d)
  s === nothing && return Mark[]
  marks, y, middle, band = upright(d, s, wide, tall, measure)
  lines = ridge_lines(d)
  w = min(BOX_WIDE, 0.5band)
  for (g, med) in zip(s.every, s.medians)
    g.series in columns || continue
    x = middle(g.line)
    q1, q3 = quantile(g.values, 0.25), quantile(g.values, 0.75)
    lo, hi = whiskers(g.values)
    values = d.series[g.series].values
    far = [i for i in group_rows(d, g) if !(lo <= values[i] <= hi)]
    name = lines[g.line]
    words = spread_words(d, name, g.values) * (isempty(far) ? "" : "  ·  $(length(far)) far from the others")
    push!(marks, Mark(:box, (x - w / 2, y(q3), w, y(q1) - y(q3)), points=[(x, y(med)), (x, y(lo)), (x, y(hi))], text=words, colour=1,
                      size=median_strength(s, med), label=g.row, series=g.series))
    for i in far
      push!(marks, Mark(:dot, (x, y(values[i]), 3.0, 0), text=(isempty(name) ? "" : name * ":  ") * amount(d, values[i]) * ", far from the others",
                        colour=1, style=:far, label=i, series=g.series))
    end
  end
  marks
end

"""
The mark of a box plot's `marks` that the mouse at `(x, y)` is on: the dot of a
number far out, within a few points of the mouse, or else the box whose middle
is nearest, when the mouse is no further from that than half the way to the
next box, and between the ends of its whiskers. `boxes` are its boxes.
"""
box_hit(marks::Vector{Mark}, boxes::Vector{Mark}, x::Real, y::Real) = begin
  dots = filter(m -> m.kind == :dot && m.style == :far, marks)
  if !isempty(dots)
    near = argmin(m -> hypot(x - m.at[1], y - m.at[2]), dots)
    hypot(x - near.at[1], y - near.at[2]) <= 6 && return near
  end
  centre(m) = m.at[1] + m.at[3] / 2
  m = argmin(m -> abs(x - centre(m)), boxes)
  middles = sort!(unique(centre(b) for b in boxes))
  reach = length(middles) > 1 ? minimum(diff(middles)) / 2 : 2m.at[3]
  abs(x - centre(m)) <= reach && m.points[3][2] - 6 <= y <= m.points[2][2] + 6 ? m : nothing
end

"Where the outline of the ridge `m` is at `x`: its y there, or the y of its line past either end"
ridge_y(m::Mark, x::Real) = begin
  ps = m.points
  k = findfirst(p -> p[1] >= x, ps)
  k === nothing && return m.at[2]
  k == 1 && return ps[1][1] == x ? ps[1][2] : m.at[2]
  (x1, y1), (x2, y2) = ps[k-1], ps[k]
  x2 == x1 ? y2 : y1 + (y2 - y1) * (x - x1) / (x2 - x1)
end

"""
The ridge of `ridges` that the mouse at `(x, y)` is on. It's on the first line
at or under the mouse, when the mouse is no higher over that line than the
line before it, or than a ridge rises over the first line. Of several ridges
on one line, it's the one that's tallest where the mouse is.
"""
ridge_hit(ridges::Vector{Mark}, x::Real, y::Real) = begin
  bases = sort!(unique(m.at[2] for m in ridges))
  k = findfirst(b -> b >= y - 3, bases)
  k === nothing && return nothing
  over = k > 1 ? bases[k] - bases[k-1] :
         length(bases) > 1 ? RIDGE_RISE * (bases[2] - bases[1]) : bases[1] - minimum(p[2] for m in ridges for p in m.points)
  y >= bases[k] - over - 3 || return nothing
  argmin(m -> ridge_y(m, x), filter(m -> m.at[2] == bases[k], ridges))
end

# --- a waffle ----------------------------------------------------------------------------

const GRID = 10           # a waffle is GRID cells wide and GRID tall, so each cell is one hundredth of the whole
const UNIT_GAP = 3.0      # between two cells of a waffle
const WAFFLE_TOP = 30.0   # the line over a waffle, which says what the whole is
const WAFFLE_H = 260.0    # how tall a waffle is, unless its rows need more room
const KEY_ROW = 28.0      # how tall a row of the names beside a waffle is

"How tall a waffle of `d` is: as tall as its cells, or as its list of rows when that's taller"
waffle_tall(d::Data) = max(WAFFLE_H, WAFFLE_TOP + KEY_ROW * length(d.labels) + 14)

"""
The shape of the cells of the row whose colour is at place `k`. They're square
at the first place. After it they're square, round and framed in turn, so
rows side by side differ in shape as well as in colour.
"""
unit_shape(k::Integer) = k <= 1 ? :square : (:square, :round, :framed)[mod1(k - 1, 3)]

"""
How many of `cells` cells each of `values` gets: its share of them, rounded so
that they add up to `cells`. Each gets the whole part of its share first, and
the cells that are left go to the biggest parts left over, as an election
shares out seats. A number that's nothing or less gets none.
"""
allocate(values, cells::Integer=GRID^2) = begin
  vs = Float64[v === nothing ? 0.0 : max(Float64(v), 0.0) for v in values]
  total = sum(vs; init=0.0)
  counts = zeros(Int, length(vs))
  total > 0 || return counts
  exact = vs ./ total .* cells
  counts .= floor.(Int, exact)
  for k in sortperm(exact .- counts, rev=true)[1:clamp(cells - sum(counts), 0, length(vs))]
    counts[k] += 1
  end
  counts
end

"""
Where cell `slot` of a waffle goes: its left and its top. The cells fill each
column from the bottom up, then the next column, like a glass filling. `left`
and `top` are the waffle's corner, and `size` is how big a cell is.
"""
unit_at(slot::Integer, left::Real, top::Real, size::Real) = begin
  col, up = divrem(slot - 1, GRID)
  (left + col * (size + UNIT_GAP), top + (GRID - 1 - up) * (size + UNIT_GAP))
end

"The share that `v` is of `total`, as the list beside a waffle says it: a whole number, like 43%, or <1% for a share too small for that"
share_words(v::Real, total::Real) = total <= 0 ? "0%" : (p = 100v / total; p > 0 && round(p) == 0 ? "<1%" : "$(round(Int, p))%")

"""
Give the cells of a waffle to its rows, and move as few as possible. `before`
holds the row and the place of each cell. Each row keeps the cells that it
had, as many as it still needs. The cells that are over go, in the order of
their places, to the rows that need more. A row's cells take its places in
the order that they had theirs, so no two cross on the way. It gives the row
and the place of each cell, in the order of `before`. A cell with no row has
"" for it. `keys` names each row, and `counts` says how many cells it gets.
"""
reassign(before::Vector{Tuple{String,Int}}, keys::Vector{String}, counts::Vector{Int}) = begin
  want = Dict(zip(keys, counts))
  kept = Dict{String,Vector{Int}}()
  spare = Int[]
  for id in sortperm(last.(before))
    key = before[id][1]
    own = get!(kept, key, Int[])
    !isempty(key) && length(own) < get(want, key, 0) ? push!(own, id) : push!(spare, id)
  end
  after = similar(before)
  place = 0
  for (key, n) in zip(keys, counts)
    own = isempty(key) ? Int[] : get(kept, key, Int[])
    while length(own) < n && !isempty(spare)
      push!(own, popfirst!(spare))
    end
    for id in sort(own, by=id -> before[id][2])
      after[id] = (key, place += 1)
    end
  end
  for id in spare
    after[id] = ("", place += 1)
  end
  after
end

"A name for each of `labels` that no other has: a name that's there twice gets its count after it the second time"
row_keys(labels) = begin
  seen = Dict{String,Int}()
  [(n = seen[l] = get(seen, l, 0) + 1; n == 1 ? String(l) : "$l\0$n") for l in labels]
end

"""
The marks of a waffle of column `j` of `d`. A line over it says what the
whole is. The cells of each row are on the left, and the name and the share
of each row are on the right. A row keeps its colour and its place in the
list, even with a share of nothing, so each tab of a waffle has the same rows.
"""
waffle(d::Data, j::Int, wide::Real, tall::Real, measure) = begin
  marks = Mark[]
  values = Float64[v === nothing ? 0.0 : max(v, 0.0) for v in d.series[j].values]
  total = sum(values; init=0.0)
  name = column_name(d, j)
  whole = amount(d, total)
  over = isempty(name) || same(d.after, name) ? whole : "$name, $whole"
  body = tall - WAFFLE_TOP - 14
  side = max(min(body, wide * 0.42, 300.0), 40.0)
  size = (side - UNIT_GAP * (GRID - 1)) / GRID
  # The cells and the names beside them are in the middle of the chart, when they don't fill it, and the line over
  # them has its middle over theirs
  key = min(wide - 16 - (16 + side + 28), 320.0)   # how wide the names are
  left, top = 16 + max((wide - 32 - side - 28 - key) / 2, 0.0), WAFFLE_TOP + max(body - side, 0.0) / 2
  push!(marks, over_line(over, left + (side + 28 + key) / 2, 18, wide, 16, measure))
  slot = 0
  for (i, n) in enumerate(allocate(values)), _ in 1:n
    slot += 1
    k = hue(d, i)
    push!(marks, Mark(:unit, (unit_at(slot, left, top, size)..., size, size), colour=k, style=unit_shape(k), label=i, series=j))
  end
  # A waffle of nothing has empty cells
  for s in slot+1:GRID^2
    push!(marks, Mark(:unit, (unit_at(s, left, top, size)..., size, size), style=:empty))
  end
  x = left + side + 28
  right = x + key
  shares = [share_words(v, total) for v in values]
  room = max(right - x - 18 - maximum(s -> measure(s, 13.0), shares) - 12, 20.0)
  y = WAFFLE_TOP + max(body - KEY_ROW * length(values), 0.0) / 2
  for i in eachindex(values)
    k = hue(d, i)
    middle = y + KEY_ROW / 2
    push!(marks, Mark(:key, (x - 6, y, right - x + 12, KEY_ROW), label=i, series=j))
    named = fit(d.labels[i], room, measure, 12.0)
    push!(marks, Mark(:swatch, (x, middle - 5, 10, 10), colour=k, style=unit_shape(k), label=i, series=j),
                 Mark(:pick, (x - 4, middle - 9, 18, 18), colour=k))
    push!(marks, Mark(:words, (x + 18, middle + 4, 0, 0), text=named, style=:start, tone=:ink, size=12.0, label=i, series=j))
    push!(marks, Mark(:words, (right, middle + 4.5, 0, 0), text=shares[i], style=:end, tone=:strong, size=13.0, label=i, series=j))
    y += KEY_ROW
  end
  marks
end

# --- a slope chart -----------------------------------------------------------------------

const SLOPE_HEAD = 30.0   # the names of the two columns, over the lines
const SLOPE_ROW = 36.0    # how much taller a slope chart is for each row, past its least height
const SLOPE_LEAST = 200.0
const SLOPE_SPAN = 460.0  # the furthest apart that the two columns go, so that the lines don't get flat
const NAME_GAP = 18.0     # the least room from the middle of a name beside a column to the middle of the next
const SLOPE_PAD = 12.0    # from the ends of the columns to the biggest and the smallest numbers

"How tall a slope chart of `d` is: room for each of its rows"
slope_tall(d::Data) = SLOPE_HEAD + max(SLOPE_LEAST, SLOPE_ROW * length(d.labels)) + 10

"""
How tall a chart of `d` is when it's a waffle, a slope chart or a ridgeline,
which are as tall as their rows need, or a violin chart, a box plot, a treemap,
a sunburst or a doughnut. It's nothing for any other kind.
"""
own_height(d::Data, kind::Symbol) = kind == :waffle ? waffle_tall(d) : kind == :slope ? slope_tall(d) :
  kind == :ridgeline ? ridge_height(d) : kind in (:violin, :boxplot) ? violin_tall(d) : kind == :doughnut ? DOUGHNUT_TALL : kind in TREE_KINDS ? TREE_TALL : nothing

"""
Where the names beside one column of a slope chart go, so that no two touch:
each as near as it can be to where it `wants` to be. Names that would be less
than `gap` apart are a group. A group sits where its names want to be on the
whole, and stays between `low` and `high`.
"""
spread(wants::Vector{Float64}, gap::Real, low::Real, high::Real) = begin
  groups = [(members=[k], top=wants[k]) for k in sortperm(wants)]
  changed = true
  while changed
    changed = false
    next = similar(groups, 0)
    for g in groups
      if !isempty(next) && next[end].top + length(next[end].members) * gap > g.top
        members = [next[end].members; g.members]
        next[end] = (members=members, top=sum(wants[m] - (k - 1) * gap for (k, m) in enumerate(members)) / length(members))
        changed = true
      else
        push!(next, g)
      end
    end
    groups = [(members=g.members, top=clamp(g.top, low, max(low, high - (length(g.members) - 1) * gap))) for g in next]
  end
  out = similar(wants)
  for g in groups, (k, m) in enumerate(g.members)
    out[m] = g.top + (k - 1) * gap
  end
  out
end

"""
What a slope chart from column `a` of `d` to column `b` draws: the rows that
have a number in both, then the place of each row in the order of each
column, 1 for the biggest.
"""
ranks(d::Data, a::Int, b::Int) = begin
  s0, s1 = d.series[a].values, d.series[b].values
  rows = [i for i in eachindex(d.labels) if s0[i] !== nothing && s1[i] !== nothing]
  place(s) = (r = zeros(Int, length(d.labels)); for (k, i) in enumerate(rows[sortperm([s[i] for i in rows], rev=true)]); r[i] = k end; r)
  rows, place(s0), place(s1)
end

"A move in the order of a slope chart: ↑2 for two places up, ↓1 for one place down, and = for none"
move_words(m::Integer) = m > 0 ? "↑$m" : m < 0 ? "↓$(-m)" : "="

"The two columns of the view `tab` of a slope chart of `d`: the first that it draws, and the last"
slope_ends(d::Data, tab::Int) = (cols = tabs(d, :slope)[tab][2]; (first(cols), last(cols)))

"""
The marks of the view `tab` of a slope chart of `d`: a line for each row,
from its number in the first column to its number in the last. Each row's
name and first number are on the left, and its last number and how many
places it moved are on the right. Names that would touch move apart, with a
short line to their dot. The row that went up the most places has the
chart's first colour, and the others are quiet.
"""
slope(d::Data, tab::Int, wide::Real, tall::Real, measure; painted=()) = begin
  marks = Mark[]
  a, b = slope_ends(d, tab)
  a == b && return [Mark(:words, (wide / 2, tall / 2, 0, 0), text="A slope chart needs two columns of numbers.", style=:middle, size=12.0)]
  rows, r0, r1 = ranks(d, a, b)
  isempty(rows) && return marks
  s0, s1 = d.series[a].values, d.series[b].values
  first_words = Dict(i => amount(d, s0[i]) for i in rows)
  last_words = Dict(i => amount(d, s1[i]) for i in rows)
  moves = Dict(i => r0[i] - r1[i] for i in rows)
  # Room on the left for each name and its first number, and on the right for each last number and its move
  on_left = min(maximum(i -> measure(d.labels[i], 12.0) + 8 + measure(first_words[i], 12.0), rows), wide * 0.4)
  on_right = maximum(i -> measure(last_words[i], 12.0) + 6 + measure(move_words(moves[i]), SMALL), rows)
  x0, x1 = 16 + on_left + 10, wide - 16 - on_right - 10
  x1 - x0 > SLOPE_SPAN && ((x0, x1) = (x0 + (x1 - x0 - SLOPE_SPAN) / 2, x1 - (x1 - x0 - SLOPE_SPAN) / 2))
  x1 = max(x1, x0 + 40)
  top, bottom = SLOPE_HEAD, tall - 10
  lo, hi = extrema(Float64[v for i in rows for v in (s0[i], s1[i])])
  hi - lo < 1e-9 && ((lo, hi) = (lo - 1, hi + 1))
  y(v) = top + SLOPE_PAD + (hi - v) / (hi - lo) * (bottom - top - 2SLOPE_PAD)
  l0 = spread([y(s0[i]) for i in rows], NAME_GAP, top + 6, bottom - 6)
  l1 = spread([y(s1[i]) for i in rows], NAME_GAP, top + 6, bottom - 6)
  heading = min(x1 - x0, 2(x0 - 8))
  push!(marks, Mark(:words, (x0, 16, 0, 0), text=fit(column_name(d, a), heading, measure, 12.0), style=:middle, size=12.0),
               Mark(:words, (x1, 16, 0, 0), text=fit(column_name(d, b), heading, measure, 12.0), style=:middle, size=12.0),
               Mark(:rule, (x0, top, x0, bottom)), Mark(:rule, (x1, top, x1, bottom)))
  best = maximum(i -> moves[i], rows)
  star = best > 0 ? rows[findfirst(i -> moves[i] == best, rows)] : 0
  for (k, i) in enumerate(rows)
    y0, y1 = y(s0[i]), y(s1[i])
    # A row that the `colours` line names is in its colour, at the place after its own. The row that went up the most is in the first colour.
    c = i + 1 in painted ? i + 1 : i == star ? 1 : 0
    push!(marks, Mark(:rule, (x0 - 7, l0[k], x0 - 2, y0), style=:strong), Mark(:rule, (x1 + 2, y1, x1 + 7, l1[k]), style=:strong),
                 Mark(:line, (x0, y0, x1, y1), points=[(x0, y0), (x1, y1)], colour=c, style=:slope, label=i, series=a),
                 Mark(:dot, (x0, y0, 3.5, 0), colour=c, style=:slope, label=i, series=a),
                 Mark(:dot, (x1, y1, 3.5, 0), colour=c, style=:slope, label=i, series=a))
    wide0 = measure(first_words[i], 12.0)
    named = fit(d.labels[i], x0 - 30 - wide0, measure, 12.0)
    # A click on a row's name chooses its colour
    isempty(named) || push!(marks, Mark(:pick, (x0 - 18 - wide0 - measure(named, 12.0) - 4, l0[k] - 9, measure(named, 12.0) + 8, 18), colour=i + 1))
    push!(marks, Mark(:words, (x0 - 10, l0[k] + 4, 0, 0), text=first_words[i], style=:end, tone=c > 0 ? :strong : :ink, size=12.0, label=i, series=a),
                 Mark(:words, (x0 - 18 - wide0, l0[k] + 4, 0, 0), text=named, style=:end,
                      tone=c > 0 ? :ink : :dim, size=12.0, label=i, series=a),
                 Mark(:words, (x1 + 10, l1[k] + 4, 0, 0), text=last_words[i], style=:start, tone=c > 0 ? :strong : :ink, size=12.0, label=i, series=a),
                 Mark(:words, (x1 + 16 + measure(last_words[i], 12.0), l1[k] + 4, 0, 0), text=move_words(moves[i]), style=:start, label=i, series=a))
  end
  marks
end

"What a row of a slope chart is, in words: its two numbers, how much it changed, and how its place in the order moved"
slope_said(d::Data, m::Mark) = begin
  a = m.series
  b = last(first(cols for (_, cols) in tabs(d, :slope) if a in cols))
  _, r0, r1 = ranks(d, a, b)
  i = m.label
  v0, v1 = d.series[a].values[i], d.series[b].values[i]
  change = v1 == v0 ? "no change" : (v1 > v0 ? "+" : "−") * d.before * spoken(abs(v1 - v0)) * d.after
  move = r0[i] == r1[i] ? "same place" : r1[i] < r0[i] ? "up $(r0[i] - r1[i]) to place $(r1[i])" : "down $(r1[i] - r0[i]) to place $(r1[i])"
  "$(d.labels[i]):  $(amount(d, v0)) → $(amount(d, v1))  ·  $change  ·  $move"
end

"""
`b`, part of the way from where `a` is: `t` is 0 at `a` and 1 at `b`. It's how
a mark of a slope chart slides when the chart shows another view.
"""
tween(a::Mark, b::Mark, t::Real) = begin
  at = a.at .+ (b.at .- a.at) .* t
  points = length(a.points) == length(b.points) ? [p .+ (q .- p) .* t for (p, q) in zip(a.points, b.points)] : b.points
  Mark((f == :at ? at : f == :points ? points : getfield(b, f) for f in fieldnames(Mark))...)
end

# --- a sparkline -------------------------------------------------------------------------

const SPARK_HEAD = 34.0   # the row over a sparkline: its name, its number and how much it changed
const SPARK_LINE = 60.0   # how tall the line of a sparkline is
const SPARK_GAP = 24.0    # between two sparklines side by side, and between two rows of them
const SPARK_LEAST = 220.0 # the narrowest that a sparkline gets, when several share a row
const SPARK_INSET = 5.0   # over the biggest number and under the smallest, so the line isn't cut

"How many sparklines of `d` go side by side in a chart `wide` wide: one for each column of numbers, as many as fit"
spark_columns(d::Data, wide::Real) = clamp(floor(Int, (wide - 32 + SPARK_GAP) / (SPARK_LEAST + SPARK_GAP)), 1, max(length(d.series), 1))

"How tall a chart of the sparklines of `d` is when it's `wide` wide: a row for each few columns of numbers"
spark_tall(d::Data, wide::Real) = (rows = cld(max(length(d.series), 1), spark_columns(d, wide)); 28 + rows * (SPARK_HEAD + SPARK_LINE) + (rows - 1) * SPARK_GAP)

"""
A smooth line through the points `(xs[k], ys[k])`, with the xs in order: as
many points along it as it needs to look smooth. Its slope at each point keeps
it from going past the numbers on either side, so it shows no hill or dip that
isn't in them.
"""
smooth(xs::Vector{Float64}, ys::Vector{Float64}) = begin
  n = length(xs)
  n < 3 && return collect(zip(xs, ys))
  slopes = [(ys[k+1] - ys[k]) / max(xs[k+1] - xs[k], 1e-9) for k in 1:n-1]
  tangents = zeros(n)
  for k in 2:n-1
    a, b = slopes[k-1], slopes[k]
    tangents[k] = (sign(a) + sign(b)) * min(abs(a), abs(b), abs(a + b) / 4)
  end
  tangents[1] = (3slopes[1] - tangents[2]) / 2
  tangents[n] = (3slopes[n-1] - tangents[n-1]) / 2
  lo, hi = extrema(ys)
  steps = clamp(round(Int, 128 / (n - 1)), 1, 16)
  out = NTuple{2,Float64}[]
  for k in 1:n-1, s in 0:steps-1
    t = s / steps
    h = xs[k+1] - xs[k]
    y = (2t^3 - 3t^2 + 1) * ys[k] + (t^3 - 2t^2 + t) * h * tangents[k] + (3t^2 - 2t^3) * ys[k+1] + (t^3 - t^2) * h * tangents[k+1]
    push!(out, (xs[k] + t * h, clamp(y, lo, hi)))
  end
  push!(out, (xs[n], ys[n]))
  out
end

"""
How much a number went up or down from `a` to `b`, as a sparkline says it: as
a share of `a`, like +7.2%. When the numbers are shares themselves, or `a` is
0, it's the difference, like +1.2%.
"""
change_words(d::Data, a::Real, b::Real) = begin
  diff = b - a
  sign = diff < 0 ? "−" : "+"
  occursin('%', d.after) || a == 0 ? sign * d.before * words(abs(diff)) * d.after : sign * words(round(abs(100diff / a), digits=1)) * "%"
end

"""
The marks of a sparkline for each column of numbers of `d`, side by side as
many as fit, in rows. Each has the column's name, its last number and how
much it changed since its first, over a smooth line with a quiet fill under
it and a dot at its end. `at` is the row of the table that the mouse is on,
or 0. Then each sparkline has a dot at that row and says its number and its
name, and its line is pale after it, so the sparklines read as of that row.
"""
sparklines(d::Data, wide::Real, tall::Real, measure; at::Int=0) = begin
  marks = Mark[]
  n = length(d.labels)
  per = spark_columns(d, wide)
  w = (wide - 32 - (per - 1) * SPARK_GAP) / per
  step = n > 1 ? w / (n - 1) : w
  for (j, s) in enumerate(d.series)
    row, col = divrem(j - 1, per)
    left, top = 16 + col * (w + SPARK_GAP), 14 + row * (SPARK_HEAD + SPARK_LINE + SPARK_GAP)
    right, base = left + w, top + SPARK_HEAD + SPARK_LINE
    known = [i for i in 1:n if s.values[i] !== nothing]
    isempty(known) && continue
    lo, hi = extrema(s.values[i] for i in known)
    x(i) = n > 1 ? left + (i - 1) * step : left + w / 2
    y(v) = hi > lo ? top + SPARK_HEAD + SPARK_INSET + (hi - v) / (hi - lo) * (SPARK_LINE - 2SPARK_INSET) : top + SPARK_HEAD + SPARK_LINE / 2
    # The mouse can point at each row, in a band from half way to the row before it to half way to the row after
    for i in 1:n
      push!(marks, Mark(:spot, (x(i) - step / 2, top, step, SPARK_HEAD + SPARK_LINE), label=i, series=j))
    end
    reading = at in known
    shown = reading ? at : known[end]
    said = reading ? d.labels[at] : change_words(d, s.values[known[1]], s.values[known[end]])
    number = amount(d, s.values[shown])
    aside = measure(said, 12.0)
    push!(marks, Mark(:words, (right, top + 20, 0, 0), text=said, style=:end, tone=reading ? :dim : :colour, colour=j, size=12.0),
                 Mark(:words, (right - aside - 8, top + 21, 0, 0), text=number, style=:end, tone=:ink, size=18.0),
                 Mark(:words, (left, top + 20, 0, 0), text=fit(column_name(d, j), w - aside - measure(number, 18.0) - 20, measure, 12.0), style=:start, size=12.0))
    curve = smooth(Float64[x(i) for i in known], Float64[y(s.values[i]) for i in known])
    push!(marks, Mark(:area, (left, top + SPARK_HEAD, w, SPARK_LINE), points=[curve; (curve[end][1], base); (curve[1][1], base)], colour=j))
    cut = reading ? x(at) : Inf
    before = filter(p -> p[1] <= cut + 1e-6, curve)
    after = filter(p -> p[1] >= cut - 1e-6, curve)
    length(before) > 1 && push!(marks, Mark(:line, (0, 0, 0, 0), points=before, colour=j, style=:spark))
    reading && length(after) > 1 && push!(marks, Mark(:line, (0, 0, 0, 0), points=after, colour=j, style=:after))
    last = known[end]
    push!(marks, Mark(:dot, (x(last), y(s.values[last]), 3.0, 0), colour=j, style=reading && at != last ? :after : :spark))
    reading && push!(marks, Mark(:dot, (x(at), y(s.values[at]), 4.0, 0), colour=j, style=:spark))
  end
  marks
end

# --- a sparkline in a line of text --------------------------------------------------------
#
# Inline code that calls `sparkline` draws a small line in a line of text, as
# big as a word: !`sparkline("Signups")` draws the column of that name of the
# first table of the page that has one, or of the table under the heading that
# `from` names. !`sparkline(12, 18, 15)` draws numbers of its own. Ladder draws
# it in the window, and a page of HTML has it as a picture: see `spark_svg`.

"What `sparkline` makes: its own numbers, or the column `column` of a table of the page, under the heading `from` or of the first table that has that column"
struct Sparkline
  values::Vector{Union{Nothing,Float64}}   # its own numbers, or none when it draws a column
  column::String
  from::String
  before::String   # what's written before each of its own numbers, like $, and after them, like m
  after::String
end

"""
A small line of numbers to show in a line of text, as big as a word. Give it
the numbers, like `sparkline(12, 18, 15)` or `sparkline(weights)`, or the
name of a column of a table of the page, like `sparkline("Signups")`. With
`from`, the table is the one under that heading.
"""
sparkline(values::AbstractVector) = begin
  read = [x === nothing || x === missing ? nothing : reading(x) for x in values]
  known = filter(!isnothing, read)
  mark(k) = (m = unique(r[k] for r in known); length(m) == 1 ? m[1] : "")
  Sparkline(Union{Nothing,Float64}[r === nothing ? nothing : r[1] for r in read], "", "", mark(2), mark(3))
end
sparkline(values...) = sparkline(collect(values))
sparkline(column::AbstractString; from::AbstractString="") = Sparkline(Union{Nothing,Float64}[], String(column), String(from), "", "")

"True when the first row of the cells `rows` of a table names the column of the sparkline `s`"
has_column(s::Sparkline, rows) = !isempty(rows) && any(cell -> same(cell, s.column), rows[1])

"""
The numbers of the sparkline `s` in a table with the cells `rows`, as `data`
reads a table: the numbers, the name of each one's row, and what's written
before and after them. A column that the table hasn't got, or that has no
numbers, gives none.
"""
spark_column(s::Sparkline, rows; headed::Bool=true, by_first::Bool=false, values=nothing) = begin
  d = data(Chart(:lines, "", "", [s.column], "", Vector{String}[], String[]), rows; headed, by_first, values)
  isempty(d.problem) && !isempty(d.series) || return (Union{Nothing,Float64}[], String[], "", "")
  (d.series[1].values, d.labels, d.before, d.after)
end

"Where the numbers `values` of a sparkline go in a box `wide` by `tall`: a function that gives the x of each row, and one that gives the y of a number"
spark_place(values, wide::Real, tall::Real) = begin
  known = [v for v in values if v !== nothing]
  lo, hi = isempty(known) ? (0.0, 1.0) : extrema(known)
  inset = 2.5   # so that the dot at an end isn't cut
  n = length(values)
  x(i) = n > 1 ? inset + (i - 1) / (n - 1) * (wide - 2inset) : wide / 2
  y(v) = hi > lo ? inset + (hi - v) / (hi - lo) * (tall - 2inset) : tall / 2
  x, y
end

const SPARK_WIDE = 4.5   # how wide a sparkline in a line of text is, in sizes of the text
const SPARK_TALL = 0.8   # and how tall: as tall as the text's capitals

"""
A sparkline of `values` as an SVG picture, to stand in a line of text: a
smooth line in `colour` with a dot at its last number. It's as big as the
text around it, so it grows with it. `dim` is the colour of the dash that
stands for too few numbers, and `label` says what the picture shows.
"""
spark_svg(values; colour, dim, label="") = begin
  wide, tall = 10SPARK_WIDE, 10SPARK_TALL
  c = coord
  head = "<svg xmlns=\"http://www.w3.org/2000/svg\" class=\"spark\" viewBox=\"0 0 $(c(wide)) $(c(tall))\" width=\"$(SPARK_WIDE)em\" height=\"$(SPARK_TALL)em\" " *
         "style=\"vertical-align:-0.05em\" role=\"img\" aria-label=\"$(xml(label))\">"
  rows = [i for i in eachindex(values) if values[i] !== nothing]
  length(rows) < 2 && return head * "<line x1=\"0\" y1=\"$(c(tall / 2))\" x2=\"$(c(wide))\" y2=\"$(c(tall / 2))\" stroke=\"$dim\" stroke-opacity=\"0.5\" stroke-width=\"0.6\"/></svg>"
  x, y = spark_place(values, wide, tall)
  line = smooth(Float64[x(i) for i in rows], Float64[y(values[i]) for i in rows])
  points = join(("$(c(p[1])),$(c(p[2]))" for p in line), " ")
  head * "<polyline points=\"$points\" fill=\"none\" stroke=\"$colour\" stroke-width=\"0.9\" stroke-linejoin=\"round\" stroke-linecap=\"round\"/>" *
    "<circle cx=\"$(c(x(rows[end])))\" cy=\"$(c(y(values[rows[end]])))\" r=\"1.2\" fill=\"$colour\"/></svg>"
end

"""
The mark that stands for a number at the place `(x, y)`, or nothing. A bar
counts for the whole height of the chart over and under it, and a dot for a
little way round it, so that neither is hard to point at. A square of a
heatmap counts for half the gap round it too. A ridge counts for its row, and
a violin or a box for its part of the width.
"""
hit(marks::Vector{Mark}, x::Real, y::Real) = begin
  ridges = filter(m -> m.kind == :ridge, marks)
  isempty(ridges) || return ridge_hit(ridges, x, y)
  bodies = filter(m -> m.kind == :violin, marks)
  isempty(bodies) || return violin_hit(bodies, x, y)
  boxed = filter(m -> m.kind == :box, marks)
  isempty(boxed) || return box_hit(marks, boxed, x, y)
  best, near = nothing, 14.0
  for m in marks
    m.label == 0 && continue
    if m.kind == :bar
      m.at[1] - 1 <= x <= m.at[1] + m.at[3] + 1 && return m
    elseif m.kind in (:cell, :unit, :key, :spot)
      m.at[1] - 1 <= x <= m.at[1] + m.at[3] + 1 && m.at[2] - 1 <= y <= m.at[2] + m.at[4] + 1 && return m
    elseif m.kind == :line && m.style == :slope
      # A line of a slope chart counts for a little way over and under it
      x0, y0, x1, y1 = m.at
      x0 - 10 <= x <= x1 + 10 || continue
      far = abs(y0 + (y1 - y0) * clamp((x - x0) / max(x1 - x0, 1.0), 0.0, 1.0) - y)
      far < near && ((best, near) = (m, far))
    elseif m.kind == :dot && m.style != :slope
      far = hypot(x - m.at[1], y - m.at[2])
      far < near && ((best, near) = (m, far))
    elseif m.kind == :slice
      dx, dy = x - m.at[1], y - m.at[2]
      hypot(dx, dy) <= m.size || continue
      a = mod(atan(dy, dx) + π / 2, 2π) - π / 2   # the angle, counted from the top as the slices are
      m.at[3] <= a < m.at[4] && return m
    elseif m.kind == :tile
      m.at[1] <= x <= m.at[1] + m.at[3] && m.at[2] <= y <= m.at[2] + m.at[4] && return m
    elseif m.kind == :arc
      enclosed(m.points, x, y) && return m
    end
  end
  best
end

"The place at `(x, y)` whose colour a click there chooses, like the swatch of a name over a chart: its `:pick` mark. Or nothing."
pick_at(marks::Vector{Mark}, x::Real, y::Real) = begin
  for m in marks
    m.kind == :pick && m.at[1] <= x <= m.at[1] + m.at[3] && m.at[2] <= y <= m.at[2] + m.at[4] && return m
  end
  nothing
end

"What the number that `m` stands for is, in words: the name of its bar, the name of its column and the number. A square of a heatmap can have no number."
said(d::Data, m::Mark) = begin
  (m.kind in (:ridge, :violin, :box) || m.style == :far) && return m.text   # its median, its middle half and how many numbers it has
  m.kind in (:tile, :arc) && return m.text   # its groups, its name, its number and its share
  m.style == :slope && return slope_said(d, m)
  s = d.series[m.series]
  v = s.values[m.label]
  if m.kind in (:unit, :key)
    total = sum(x -> x === nothing ? 0.0 : max(x, 0.0), s.values; init=0.0)
    n = v === nothing ? 0.0 : max(v, 0.0)
    return "$(d.labels[m.label]):  $(amount(d, n))" * (total > 0 ? "  ·  " * percent(n, total) : "")
  end
  share = m.kind == :slice ? "  ·  " * percent(v, sum(x -> something(x, 0.0), s.values)) : ""
  name = length(d.series) > 1 && !isempty(s.name) ? "$(d.labels[m.label])  ·  $(s.name)" : d.labels[m.label]
  "$name:  $(v === nothing ? "none" : amount(d, v))$share"
end

# --- a treemap and a sunburst --------------------------------------------------------------
#
# A treemap and a sunburst show what a whole is made of, and what each part of
# it is made of. A treemap has a box for each part, as big as its number. A
# sunburst has a ring for each level of groups, and an arc of the ring for each
# part, as long as its number. A click on a group opens it, so that its parts
# fill the chart. The names over the chart go back out. A doughnut is a
# sunburst with one ring, thinner, so a table with no groups is a doughnut of
# its rows, as a pie is.

"The kinds of chart that show groups in groups"
const TREE_KINDS = (:treemap, :sunburst, :doughnut)
const CRUMB_H = 30.0  # the row over a treemap or a sunburst: the names of the groups that it's open at
const HEAD_H = 24.0   # the name of a group of a treemap, over the boxes of its parts
const TILE_GAP = 3.0  # between two boxes of a treemap
const KEY_H = 30.0    # the key of the shades, under a treemap that a second column shades
const RINGS = (1.0, 0.62, 0.4, 0.28, 0.2)   # how strong the colour of each ring of a sunburst is, from the middle out
const TREE_TALL = 360.0   # how tall a treemap or a sunburst is
const DOUGHNUT_TALL = 260.0   # and a doughnut
const RING_KEY_ROW = 24.0     # how tall a row of the names beside a sunburst is

"A part of a treemap or a sunburst: a row of the table, or a group of rows"
mutable struct Part
  name::String
  value::Float64                  # its number, or what its parts add up to
  shade::Union{Nothing,Float64}   # its number in the second column, or the mean of its parts' by their size, or nothing
  row::Int                        # its place among the names of the chart, or 0 for a group
  colour::Int                     # the place of its colour among the chart's colours
  parts::Vector{Part}
end

Part(name) = Part(name, 0.0, nothing, 0, 0, Part[])

"""
The parts of `d` that a treemap or a sunburst shows: one for each row whose
number is more than nothing, in the groups that the row is in. A row that
names a group and no part of it, like the group's own total, adds nothing,
because the group's parts add up. Rows with the same name in the same group
are one part.
"""
tree(d::Data) = begin
  root = Part("")
  sizes = d.series[1].values
  shades = length(d.series) > 1 ? d.series[2].values : nothing
  for i in eachindex(d.labels)
    v = sizes[i]
    (v === nothing || v <= 0) && continue
    at = root
    for name in (isempty(d.within) ? String[] : d.within[i])
      isempty(name) && continue
      k = findfirst(p -> p.name == name, at.parts)
      k === nothing && (push!(at.parts, Part(name)); k = length(at.parts))
      at = at.parts[k]
    end
    k = findfirst(p -> p.name == d.labels[i], at.parts)
    if k === nothing
      push!(at.parts, Part(d.labels[i], v, shades === nothing ? nothing : shades[i], i, 0, Part[]))
    elseif at.parts[k].row > 0
      at.parts[k].value += v
    end
  end
  settled!(root)
end

"`p`, with the number of each group worked out from its parts"
settled!(p::Part) = begin
  isempty(p.parts) && return p
  foreach(settled!, p.parts)
  p.row = 0
  p.value = sum(q -> q.value, p.parts)
  shaded = [q for q in p.parts if q.shade !== nothing]
  p.shade = isempty(shaded) ? nothing : sum(q -> q.shade * q.value, shaded) / sum(q -> q.value, shaded)
  p
end

"""
The group of `root` that the names in `path` lead to, one inside the other,
and the names that it took to get there. A name that leads to no group stops it.
"""
opened(root::Part, path) = begin
  at, went = root, String[]
  for name in path
    k = findfirst(p -> p.name == name && !isempty(p.parts), at.parts)
    k === nothing && break
    at = at.parts[k]
    push!(went, name)
  end
  at, went
end

"How many levels of parts `p` has under it"
depth(p::Part) = isempty(p.parts) ? 0 : 1 + maximum(depth, p.parts)

"""
Give each part of `at` a colour of its own, and its parts the same colour.
When `at` is the whole, and each part is a row, a part has the colour of its
row's place in the table, as the slice of a pie has. A treemap colours the
parts of the whole, so a group keeps its colour when it opens. A sunburst
colours the parts of the group that it's open at, because its arcs have no
names on them, and the names beside it need a colour each.
"""
painted!(at::Part, top::Bool) = begin
  rows = top && all(p -> isempty(p.parts), at.parts)
  paint!(p, k) = (p.colour = k; foreach(q -> paint!(q, k), p.parts))
  for (k, p) in enumerate(at.parts)
    paint!(p, rows ? p.row : k)
  end
  at
end

"""
`word` as the name of many: a region is regions, and a country is countries.
A word that ends in s names many already.
"""
plural(word::AbstractString) = begin
  w = String(strip(word))
  isempty(w) && return w
  all(c -> !isletter(c) || isuppercase(c), w) && return w * "s"   # SKU is SKUs
  w = string(lowercase(first(w))) * w[nextind(w, 1):end]
  endswith(w, "s") && return w
  occursin(r"[^aeiou]y$", w) && return w[1:prevind(w, lastindex(w))] * "ies"
  occursin(r"(x|z|ch|sh)$", w) ? w * "es" : w * "s"
end

"What a treemap or a sunburst of `d` calls the whole of it: All, and the name of its biggest groups, like All regions"
everything(d::Data) = isempty(d.x) ? "All" : "All " * plural(d.x)

"What column `j` of `d` writes before and after its numbers"
marks_of(d::Data, j::Int) = (s = d.series[j]; isempty(s.before) && isempty(s.after) ? (d.before, d.after) : (s.before, s.after))

"A number of column `j` of `d` in words, with what that column writes before and after its numbers"
amount(d::Data, x::Real, j::Int) = ((before, after) = marks_of(d, j); (x < 0 ? "−" : "") * before * spoken(abs(x)) * after)

"A number of column `j` of `d`, short enough for a box of a treemap: \$18.4M, 8.9K or 12"
brief(d::Data, x::Real, j::Int=1) = begin
  before, after = marks_of(d, j)
  a = abs(x)
  div, mark = a >= 1e12 ? (1e12, "T") : a >= 1e9 ? (1e9, "B") : a >= 1e6 ? (1e6, "M") : a >= 1e3 ? (1e3, "K") : (1.0, "")
  n = a / div
  (x < 0 ? "−" : "") * before * words(div == 1 ? n : round(n, digits=n >= 100 ? 0 : 1)) * mark * after
end

"""
The row over a treemap or a sunburst: the whole, then each group that it's
open at, like All regions › Europe. A click on a name before the last goes
back out to it. With `total`, what the parts add up to is at the right end.
With `middle`, the names have their middle there, as far as the left edge and
the total let them.
"""
tree_top(d::Data, at::Part, went, wide::Real, measure; total::Bool=true, middle=nothing) = begin
  marks = Mark[]
  sum_words = total ? brief(d, at.value) : ""
  right = wide - 12 - (total ? measure(sum_words, 13.0) + 16 : 0.0)
  names = [everything(d); went]
  x = 12.0
  for (k, name) in enumerate(names)
    last = k == length(names)
    words = fit(name, right - x, measure, 13.0)
    isempty(words) && break
    w = measure(words, 13.0)
    # A name to go back to keeps how wide it is, so that a click can find it
    push!(marks, Mark(:words, (x, 19, w, 0), text=words, style=:start, tone=last ? :strong : :dim, size=13.0, path=last ? nothing : went[1:k-1]))
    last && break
    push!(marks, Mark(:chevron, (x + w + 9, 14.5, 3.5, 0)))
    x += w + 22
  end
  if middle !== nothing && !isempty(marks)
    ends = maximum(m -> m.at[1] + m.at[3], filter(m -> m.kind == :words, marks))
    move = clamp(middle - (12 + ends) / 2, 0.0, max(right - ends, 0.0))
    marks = [Mark(m.kind, (m.at[1] + move, m.at[2], m.at[3], m.at[4]), m.points, m.text, m.colour, m.style, m.tone, m.size, m.label, m.series, m.path) for m in marks]
  end
  total && push!(marks, Mark(:words, (wide - 12, 19, 0, 0), text=sum_words, style=:end, tone=:strong, size=13.0))
  marks
end

"""
Where each of `values` goes in the box `(x, y, w, h)`, as a squarified
treemap lays them out: each box as big as its number, and as near to a square
as it can be. The numbers are biggest first. Each box is its left, top, width
and height.
"""
squarify(values::Vector{Float64}, x::Real, y::Real, w::Real, h::Real) = begin
  boxes = NTuple{4,Float64}[]
  total = sum(values; init=0.0)
  (total <= 0 || w <= 0 || h <= 0) && return [(Float64(x), Float64(y), 0.0, 0.0) for _ in values]
  areas = values .* (w * h / total)
  # How far from square the worst box of a row is, when the row's boxes add up to `s` and the row is `side` long
  worst(s, most, least, side) = max(side^2 * most / s^2, s^2 / (side^2 * least))
  i, n = 1, length(areas)
  while i <= n
    side = min(w, h)
    j, s = i, areas[i]
    while j < n && worst(s + areas[j+1], areas[i], areas[j+1], side) <= worst(s, areas[i], areas[j], side)
      j += 1
      s += areas[j]
    end
    # The last row takes what's left, so that a little error in the sums leaves no gap
    thick = j == n ? (w >= h ? w : h) : s / side
    if w >= h   # the row is a column at the left
      top = y
      for k in i:j
        push!(boxes, (x, top, thick, areas[k] / thick))
        top += areas[k] / thick
      end
      x, w = x + thick, w - thick
    else        # the row goes along the top
      left = x
      for k in i:j
        push!(boxes, (left, y, areas[k] / thick, thick))
        left += areas[k] / thick
      end
      y, h = y + thick, h - thick
    end
    i = j + 1
  end
  boxes
end

"The parts in `parts`, biggest first, each with its box in `(x, y, w, h)`"
placed(parts::Vector{Part}, x, y, w, h) = (big = sort(parts, by=p -> p.value, rev=true); zip(big, squarify([p.value for p in big], x, y, w, h)))

"The box `(x, y, w, h)` with `g` taken off each side"
inset((x, y, w, h), g) = (x + g, y + g, w - 2g, h - 2g)

"""
A box of a treemap for the part `p`, with its name and its number in it where
they fit. `name` is what the mouse over it calls it, `whole` is the number
that its share is of, and `opens` the group that a click on it opens.
"""
tile!(marks, d::Data, p::Part, (x, y, w, h), name, whole, opens, strength, measure) = begin
  (w >= 1 && h >= 1) || return marks
  said = "$name:  $(amount(d, p.value, 1))  ·  $(percent(p.value, whole))"
  p.row > 0 && p.shade !== nothing && (said *= "  ·  $(d.series[2].name) $(amount(d, p.shade, 2))")
  push!(marks, Mark(:tile, (x, y, w, h), colour=p.colour, size=strength, style=:tile, label=p.row > 0 ? p.row : -1, series=1, text=said, path=opens))
  # A click on a box that opens nothing chooses its colour. The mouse over it says its number, not what a click does.
  opens === nothing && p.colour > 0 && push!(marks, Mark(:pick, (x, y, w, h), colour=p.colour, style=:tile))
  if h >= 22 && w >= 26
    title = fit(p.name, w - 14, measure, 12.0)
    isempty(title) || push!(marks, Mark(:words, (x + 7, y + 17, 0, 0), text=title, style=:start, tone=:ink, size=12.0))
    number = brief(d, p.value)
    !isempty(title) && h >= 40 && measure(number, 12.0) <= w - 14 &&
      push!(marks, Mark(:words, (x + 7, y + 33, 0, 0), text=number, style=:start, tone=:ink, size=12.0))
  end
  marks
end

"The name of the group `p` along the top of its box, and what its parts add up to at the right, where it fits. A click on the name chooses its colour."
heading(d::Data, p::Part, x, y, w, measure) = begin
  total = brief(d, p.value)
  room = w - 16 - measure(total, 12.0) - 10
  both = room >= measure(p.name, 12.0) || room >= 40
  name = fit(p.name, both ? room : w - 16, measure, 12.0)
  marks = Mark[]
  isempty(name) || push!(marks, Mark(:words, (x + 8, y + 16, 0, 0), text=name, style=:start, tone=:strong, size=12.0))
  # A click on the name chooses the group's colour. A click on the rest of its box opens it.
  !isempty(name) && p.colour > 0 && push!(marks, Mark(:pick, (x + 4, y + 3, measure(name, 12.0) + 8, 18), colour=p.colour))
  both && push!(marks, Mark(:words, (x + w - 8, y + 16, 0, 0), text=total, style=:end, size=12.0))
  marks
end

"How strong the colour of a box is for the shade `s`, when the shades go from `lo` to `hi`"
strength(s, lo, hi) = s === nothing || hi <= lo ? 0.4 : 0.16 + 0.5 * (s - lo) / (hi - lo)

"""
The key under a treemap that a second column shades: the name of that
column, its least number, a box of each shade, then its most, with its words
on the line at `y`
"""
shade_key(d::Data, lo::Real, hi::Real, y::Real, measure) = begin
  marks = Mark[]
  x = 12.0
  name = d.series[2].name
  if !isempty(name)
    push!(marks, Mark(:words, (x, y, 0, 0), text=name, style=:start, tone=:ink, size=12.0))
    x += measure(name, 12.0) + 12
  end
  least = brief(d, lo, 2)
  push!(marks, Mark(:words, (x, y, 0, 0), text=least, style=:start, size=12.0))
  x += measure(least, 12.0) + 8
  for k in 0:4
    push!(marks, Mark(:tile, (x, y - 10, 16, 11), colour=0, size=strength(lo + (hi - lo) * k / 4, lo, hi), style=:key))
    x += 19
  end
  push!(marks, Mark(:words, (x + 5, y, 0, 0), text=brief(d, hi, 2), style=:start, size=12.0))
  marks
end

"""
The marks of a treemap of `d`, open at the group that the names in `focus`
lead to. Each part of that group is a box as big as its number. A part that's
a group has a pale box, with its name and what its parts add up to at the
top, and a box for each of its parts under them. A click on it opens it. A
part that's a row has its name and its number in its box.

When the chart draws a second column of numbers, it shades each box by its
number in that column: the bigger the number, the stronger the colour. The key
under the chart says how.
"""
treemap(d::Data, wide::Real, tall::Real, measure; focus=String[]) = begin
  root = tree(d)
  at, went = opened(root, focus)
  painted!(root, true)
  marks = tree_top(d, at, went, wide, measure, middle=wide / 2)
  shades = length(d.series) > 1 ? Float64[v for v in d.series[2].values if v !== nothing] : Float64[]
  lo, hi = isempty(shades) ? (0.0, 0.0) : extrema(shades)
  how(p, plain) = isempty(shades) ? plain : strength(p.shade, lo, hi)
  bottom = isempty(shades) ? tall - 6 : tall - KEY_H
  g = TILE_GAP / 2
  for (p, box) in placed(at.parts, 8.0, CRUMB_H, wide - 16, bottom - CRUMB_H)
    x, y, w, h = inset(box, g)
    (w >= 1 && h >= 1) || continue
    if isempty(p.parts)
      tile!(marks, d, p, (x, y, w, h), p.name, at.value, nothing, how(p, 0.34), measure)
      continue
    end
    here = [went; p.name]
    push!(marks, Mark(:tile, (x, y, w, h), colour=p.colour, size=0.12, style=:group, path=here))
    inner = inset((x, y, w, h), g)
    if h >= HEAD_H + 16 && w >= 30
      append!(marks, heading(d, p, x, y, w, measure))
      inner = (x + g, y + HEAD_H, w - 2g, h - HEAD_H - g)
    end
    for (q, box) in placed(p.parts, inner...)
      tile!(marks, d, q, inset(box, g), p.name * " › " * q.name, at.value, here, how(q, 0.3), measure)
    end
  end
  isempty(shades) || append!(marks, shade_key(d, lo, hi, tall - 10, measure))
  marks
end

"The outline of the part of a ring from the angle `a` to the angle `b`, between the radii `inner` and `outer`, round `(cx, cy)`"
arc_outline(cx, cy, inner, outer, a, b) = begin
  steps = max(2, ceil(Int, (b - a) / 0.03))
  out = [(cx + outer * cos(t), cy + outer * sin(t)) for t in range(a, b, length=steps + 1)]
  back = [(cx + inner * cos(t), cy + inner * sin(t)) for t in range(b, a, length=steps + 1)]
  [out; back]
end

"""
The arcs of the parts of `p`, from the angle `from` to the angle `to`, in
ring `k` and the rings out from it. `names` is what the mouse over an arc
calls the groups that it's in, and `whole` is the number that its share is of.
"""
arcs!(marks, d::Data, p::Part, went, names, centre, inner, ring, from, to, k, whole; rings=typemax(Int), style=:none) = begin
  cx, cy = centre
  span = to - from
  for q in p.parts   # in the order of the table, as the slices of a pie are
    a, b = from, from + span * q.value / p.value
    from = b
    b - a < 0.002 && continue
    here = [went; q.name]
    called = [names; q.name]
    said = "$(join(called, " › ")):  $(amount(d, q.value, 1))  ·  $(percent(q.value, whole))"
    push!(marks, Mark(:arc, (cx, cy, a, b), points=arc_outline(cx, cy, inner + (k - 1) * ring, inner + k * ring, a, b), colour=q.colour,
                      size=RINGS[min(k, length(RINGS))], style=style, label=q.row > 0 ? q.row : -1, series=1, text=said, path=isempty(q.parts) ? nothing : here))
    isempty(q.parts) || k >= rings || arcs!(marks, d, q, here, called, centre, inner, ring, a, b, k + 1, whole; rings, style)
  end
  marks
end

"""
The marks of a sunburst of `d`, open at the group that the names in `focus`
lead to. Each part of that group is an arc of the ring round the middle, as
long as its number. The parts of each part are arcs of the next ring out, in
their part's colour but paler. The middle says what it all adds up to, and a
click there goes back out. A click on the arc of a group opens that group.
The name of each part of the inner ring, its number and its share are on the
right, as the pie has them.

With `one`, it's a doughnut: one ring, thinner, with wider gaps between its
arcs. A doughnut of a table with groups shows the groups, and a click on one
opens it, so that the ring shows its parts.

A sunburst or a doughnut of a table with no groups can't open anything, so it
has no row of names over it.
"""
sunburst(d::Data, wide::Real, tall::Real, measure; focus=String[], one::Bool=false) = begin
  root = tree(d)
  at, went = opened(root, focus)
  painted!(at, isempty(went))
  grouped = depth(root) > 1
  isempty(at.parts) && return grouped ? tree_top(d, at, went, wide, measure, total=false) : Mark[]
  top = grouped ? CRUMB_H : 0.0
  r = max(min((tall - top - 8) / 2, wide * 0.25), 12.0)
  # The rings and the names beside them are in the middle of the chart, when they don't fill it. The names
  # take as much room as those of the group with the widest names, so the rings stay where they are when
  # a group opens.
  aside = wide - (16 + 2r + 32) - 16   # the room for the names
  fits = max(1, floor(Int, (tall - top) / RING_KEY_ROW))
  beside = aside >= 40 ? 32 + maximum(g -> ring_key(d, g, aside, fits, measure).wide, openable(root)) : 0.0
  cx, cy = 16 + r + max((wide - 32 - 2r - beside) / 2, 0.0), top + (tall - top - 8) / 2 + 4
  # The names over the chart have their middle over the rings and the names beside them
  marks = grouped ? tree_top(d, at, went, wide, measure, total=false, middle=cx + beside / 2) : Mark[]
  hole = one ? 0.7r : 0.36r
  rings = one ? 1 : depth(at)
  arcs!(marks, d, at, went, String[], (cx, cy), hole, (r - hole) / rings, -π / 2, 3π / 2, 1, at.value; rings, style=one ? :apart : :none)
  # The middle: what's open, or the name of the numbers, then what it all adds up to, then its share of the whole or how
  # many groups it has. The sum is written in full where it fits.
  room = 2hole - 12
  n = length(at.parts)
  name = !isempty(went) ? went[end] : !isempty(d.series[1].name) ? d.series[1].name : everything(d)
  under = !isempty(went) ? percent(at.value, root.value) * " of all" :
          !grouped ? "" : isempty(d.x) ? "$n $(n == 1 ? "group" : "groups")" : "$n $(n == 1 ? lowercase(d.x) : plural(d.x))"
  big = one ? 22.0 : 20.0
  total = measure(amount(d, at.value, 1), big) <= room ? amount(d, at.value, 1) : brief(d, at.value)
  y = cy + (isempty(under) ? -9 : 0)
  push!(marks, Mark(:words, (cx, y - 15, 0, 0), text=fit(name, room, measure, 12.0), style=:middle, size=12.0))
  push!(marks, Mark(:words, (cx, y + 10, 0, 0), text=fit(total, room, measure, big), style=:middle, tone=:strong, size=big))
  isempty(under) || push!(marks, Mark(:words, (cx, y + 28, 0, 0), text=fit(under, room, measure, 11.0), style=:middle, size=11.0))
  push!(marks, Mark(:hole, (cx, cy, hole, 0), path=isempty(went) ? nothing : went[1:end-1]))
  # The name of each part on the right, with its number and its share in a column after the longest name, where they fit.
  # A part that the height has no room for is in a last row that counts them.
  aside >= 40 || return marks
  x = cx + r + 32
  key = ring_key(d, at, aside, fits, measure)
  y = cy - RING_KEY_ROW * (length(key.listed) + !isempty(key.more)) / 2
  for (q, name, share) in zip(key.listed, key.names, key.shares)
    push!(marks, Mark(:swatch, (x, y + 7, 10, 10), colour=q.colour))
    q.colour > 0 && push!(marks, Mark(:pick, (x - 4, y + 3, 18, 18), colour=q.colour))
    push!(marks, Mark(:words, (x + 16, y + 16, 0, 0), text=name, style=:start, tone=:ink, size=12.0))
    key.sharing && push!(marks, Mark(:words, (x + key.right, y + 16, 0, 0), text=share, style=:end, size=12.0))
    y += RING_KEY_ROW
  end
  isempty(key.more) || push!(marks, Mark(:words, (x + 16, y + 16, 0, 0), text=key.more, style=:start, size=12.0))
  marks
end

"Each group of the parts of `p`, and `p` itself: each part that a sunburst can be open at"
openable(p::Part) = isempty(p.parts) ? Part[] : [p; (g for q in p.parts for g in openable(q))...]

"""
The names beside a sunburst open at `at`, which have `room` and `fits` rows:
the parts that it lists, the name of each as it fits, the number and the
share of each, and the last row that counts the parts that it doesn't list.
`sharing` is true when the shares fit beside the names. `right` is how far
from a swatch the shares end, and `wide` how far its row goes.
"""
ring_key(d::Data, at::Part, room::Real, fits::Int, measure) = begin
  n = length(at.parts)
  listed = n <= fits ? at.parts : at.parts[1:fits-1]
  shares = ["$(amount(d, q.value, 1))  ·  $(percent(q.value, at.value))" for q in listed]
  longest = maximum(q -> measure(q.name, 12.0), listed)
  widest = maximum(s -> measure(s, 12.0), shares)
  sharing = room - 16 - 32 - widest >= min(longest, 80.0)
  names = [fit(q.name, sharing ? room - 16 - 32 - widest : room - 16, measure, 12.0) for q in listed]
  more = n > length(listed) ? "and $(n - length(listed)) more" : ""
  right = 16 + min(longest, room - 16 - 32 - widest) + 32 + widest
  wide = sharing ? right : 16 + maximum(w -> measure(w, 12.0), [names; more])
  (; listed, names, shares, more, sharing, right, wide)
end

"How wide the line of the page's colour round the arc `m` is, which keeps it apart from the arcs beside it"
arc_gap(m::Mark) = m.style == :apart ? 3.0 : 1.5

"The three points of the chevron `m`, from its top to its tip to its bottom"
chevron(m::Mark) = ((x, y, r) = m.at; [(x - r / 2, y - r), (x + r / 2, y), (x - r / 2, y + r)])

"The radius of the corners of the box `m` of a treemap: round for a group, less for a part, and less again for a shade of the key"
tile_corner(m::Mark) = min(m.style == :group ? 6.0 : m.style == :key ? 2.0 : 4.0, m.at[3] / 2, m.at[4] / 2)

"True when `(x, y)` is inside the outline `points`"
enclosed(points, x::Real, y::Real) = begin
  inside = false
  j = length(points)
  for i in eachindex(points)
    (xi, yi), (xj, yj) = points[i], points[j]
    (yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi && (inside = !inside)
    j = i
  end
  inside
end

"""
The group that a click at `(x, y)` opens, as the names that lead to it, or
nothing. It's a name over a treemap or a sunburst, the middle of a sunburst,
or the box or the arc of a group.
"""
opens(marks::Vector{Mark}, x::Real, y::Real) = begin
  for m in Iterators.reverse(marks)   # a group's box is under the boxes of its parts
    m.path === nothing && continue
    on = m.kind == :words ? m.at[1] - 2 <= x <= m.at[1] + m.at[3] + 2 && m.at[2] - 15 <= y <= m.at[2] + 5 :
         m.kind == :tile ? m.at[1] <= x <= m.at[1] + m.at[3] && m.at[2] <= y <= m.at[2] + m.at[4] :
         m.kind == :hole ? hypot(x - m.at[1], y - m.at[2]) <= m.at[3] :
         m.kind == :arc && enclosed(m.points, x, y)
    on && return m.path
  end
  nothing
end

"How far from the middle of its rings the outer and the inner edge of the arc `m` of a sunburst are"
radii(m::Mark) = (hypot(m.points[1][1] - m.at[1], m.points[1][2] - m.at[2]), hypot(m.points[end][1] - m.at[1], m.points[end][2] - m.at[2]))

"The middle of the arc `m` of a sunburst, half way round it and half way across it"
arc_middle(m::Mark) = begin
  outer, inner = radii(m)
  r, a = (outer + inner) / 2, (m.at[3] + m.at[4]) / 2
  (m.at[1] + r * cos(a), m.at[2] + r * sin(a))
end

"The box round the boxes of a treemap's parts, as its left, top, width and height, or nothing when it has none"
bounds(marks::Vector{Mark}) = begin
  boxes = [m.at for m in marks if m.kind == :tile && m.style != :key]
  isempty(boxes) && return nothing
  x, y = minimum(b -> b[1], boxes), minimum(b -> b[2], boxes)
  (x, y, maximum(b -> b[1] + b[3], boxes) - x, maximum(b -> b[2] + b[4], boxes) - y)
end

const WHOLE_RING = (-π / 2, 3π / 2)   # the angles that a sunburst's rings go round between

"""
Where the whole of a treemap or a sunburst starts, as it opens the group `to`
from the group `from`, or goes back out from `from` to `to`. For a treemap
it's the box that the box round its parts starts as, and for a sunburst the
two angles that its ring starts between. When it opens a group, the whole
starts where that group was. When it goes back out, the group that it was in
starts as big as the whole. `before` and `after` are its marks before and
after. It's nothing when it can't tell, as when the table changed.
"""
start_of(kind::Symbol, from, to, before::Vector{Mark}, after::Vector{Mark}) = begin
  area(m) = kind == :treemap ? m.at : (m.at[3], m.at[4])
  whole = kind == :treemap ? bounds(after) : WHOLE_RING
  whole === nothing && return nothing
  if length(to) > length(from) && to[1:length(from)] == from
    # A sunburst can open a group two rings out. It starts where that arc was.
    k = something(findfirst(m -> m.kind in (:tile, :arc) && m.path == to, before),
                  findfirst(m -> m.kind in (:tile, :arc) && m.path == to[1:length(from)+1], before), Some(nothing))
    k === nothing ? nothing : area(before[k])
  elseif length(from) > length(to) && from[1:length(to)] == to
    k = findfirst(m -> m.kind in (:tile, :arc) && m.path == from[1:length(to)+1], after)
    k === nothing && return nothing
    # The box or the angles that the whole would be, if the group were as big as the whole
    inside = area(after[k])
    if kind == :treemap
      sx, sy = whole[3] / inside[3], whole[4] / inside[4]
      (whole[1] - (inside[1] - whole[1]) * sx, whole[2] - (inside[2] - whole[2]) * sy, whole[3] * sx, whole[4] * sy)
    else
      k = (whole[2] - whole[1]) / (inside[2] - inside[1])
      a = whole[1] - (inside[1] - whole[1]) * k
      (a, a + (whole[2] - whole[1]) * k)
    end
  end
end

"""
The marks of a treemap or a sunburst part of the way from where its whole
starts to where it is: `t` goes from 0 to 1, and `start` is as `start_of`
gives it. The names over the chart stay where they are, and are drawn over the
boxes that grow past them. The words in the boxes show only near the end, when
the boxes are nearly big enough for them.
"""
opening(marks::Vector{Mark}, kind::Symbol, start, t::Real) = begin
  lerp(a, b) = a .+ (b .- a) .* t
  if kind == :treemap
    whole = bounds(marks)
    whole === nothing && return marks
    now = lerp(start, whole)
    move(x, y) = (now[1] + (x - whole[1]) * now[3] / whole[3], now[2] + (y - whole[2]) * now[4] / whole[4])
    inside(m) = whole[2] <= m.at[2] <= whole[2] + whole[4]
    boxes = map(filter(m -> m.kind == :tile && m.style != :key, marks)) do m
      (x, y), (r, b) = move(m.at[1], m.at[2]), move(m.at[1] + m.at[3], m.at[2] + m.at[4])
      Mark(m.kind, (x, y, r - x, b - y), m.points, m.text, m.colour, m.style, m.tone, m.size, m.label, m.series, m.path)
    end
    words = t < 0.75 ? Mark[] : [Mark(m.kind, (move(m.at[1], m.at[2])..., m.at[3], m.at[4]), m.points, m.text, m.colour, m.style, m.tone, m.size, m.label, m.series, m.path)
                                 for m in marks if m.kind == :words && inside(m)]
    rest = filter(m -> !(m.kind == :tile && m.style != :key) && !(m.kind == :words && inside(m)), marks)
    [boxes; words; rest]
  else
    now = lerp(start, WHOLE_RING)
    turn(a) = clamp(now[1] + (a - WHOLE_RING[1]) * (now[2] - now[1]) / (WHOLE_RING[2] - WHOLE_RING[1]), WHOLE_RING...)
    map(marks) do m
      m.kind == :arc || return m
      a, b = turn(m.at[3]), turn(m.at[4])
      outer, inner = radii(m)
      Mark(m.kind, (m.at[1], m.at[2], a, b), arc_outline(m.at[1], m.at[2], inner, outer, a, b), m.text, m.colour, m.style, m.tone, m.size, m.label, m.series, m.path)
    end
  end
end

# --- a chart as a picture for a page of HTML ---------------------------------------------

xml(s::AbstractString) = replace(s, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;")
coord(x::Real) = (r = round(x, digits=1); r == round(r) ? string(round(Int, r)) : string(r))

"True for a line or a dot of a slope chart that's in no colour: it's lighter than the page's quiet words"
quiet(m::Mark) = m.style == :slope && m.colour == 0

"The outline of a bar, for an SVG path. The end that's away from the line of 0 has round corners."
bar_path(m::Mark) = begin
  x, y, w, h = m.at
  r = min(4.0, w / 2, h)
  c = coord
  m.style == :down ?
    "M$(c(x)),$(c(y))H$(c(x + w))V$(c(y + h - r))Q$(c(x + w)),$(c(y + h)) $(c(x + w - r)),$(c(y + h))H$(c(x + r))Q$(c(x)),$(c(y + h)) $(c(x)),$(c(y + h - r))Z" :
    "M$(c(x)),$(c(y + h))V$(c(y + r))Q$(c(x)),$(c(y)) $(c(x + r)),$(c(y))H$(c(x + w - r))Q$(c(x + w)),$(c(y)) $(c(x + w)),$(c(y + r))V$(c(y + h))Z"
end

"""
The marks of a chart as an SVG picture. `colours` holds the chart's colours,
which `coloured` takes darker and lighter past the last of them, and `ink`, `dim`, `line` and `surface` are the colours of
the page's text, its quiet text, its lines and the page itself, each as CSS
writes a colour. `strong` is the colour of the line of 0. `paint` holds the colours of a `colours` line, by their
places: see `paint`. `tip(m)` gives the words that the mark `m` says while the mouse is on it, or "" for a mark that says nothing.
"""
svg(marks::Vector{Mark}, wide::Real, tall::Real; colours, ink, dim, line, surface, strong=dim, family="sans-serif", paint=Dict{Int,String}(), tip=m -> "") = begin
  page = IOBuffer()
  out = IOBuffer()
  c = coord
  through(points) = join(("$(c(x)),$(c(y))" for (x, y) in points), " ")
  println(page, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 $(c(wide)) $(c(tall))\" width=\"$(c(wide))\" font-family=\"$(xml(family))\" role=\"img\">")
  own = Dict(k => w for (k, w) in ((k, css_paint(w, colours)) for (k, w) in paint) if w !== nothing)
  for m in marks
    colour = m.colour == 0 ? dim : get(() -> coloured(colours, m.colour), own, m.colour)
    if m.kind == :rule
      println(out, "<line x1=\"$(c(m.at[1]))\" y1=\"$(c(m.at[2]))\" x2=\"$(c(m.at[3]))\" y2=\"$(c(m.at[4]))\" stroke=\"$(m.style == :strong ? strong : line)\" stroke-width=\"1\"/>")
    elseif m.kind == :bar
      println(out, "<path d=\"$(bar_path(m))\" fill=\"$colour\"/>")
    elseif m.kind == :line
      println(out, "<polyline points=\"$(through(m.points))\" fill=\"none\" stroke=\"$colour\"$(quiet(m) ? " stroke-opacity=\"0.6\"" : m.style == :after ? " stroke-opacity=\"0.3\"" : "") stroke-width=\"2\" stroke-linejoin=\"round\" stroke-linecap=\"round\"/>")
    elseif m.kind == :dot
      m.at[3] > 0 && println(out, "<circle cx=\"$(c(m.at[1]))\" cy=\"$(c(m.at[2]))\" r=\"$(c(m.at[3]))\" fill=\"$colour\"$(quiet(m) ? " fill-opacity=\"0.6\"" : m.style == :after ? " fill-opacity=\"0.3\"" : "") stroke=\"$surface\" stroke-width=\"2\"/>")
    elseif m.kind == :slice
      println(out, "<polygon points=\"$(through(m.points))\" fill=\"$colour\" stroke=\"$surface\" stroke-width=\"2\" stroke-linejoin=\"round\"/>")
    elseif m.kind == :swatch
      strength = m.style == :ramp ? " fill-opacity=\"$(round(m.size, digits=2))\"" : ""
      println(out, "<rect x=\"$(c(m.at[1]))\" y=\"$(c(m.at[2]))\" width=\"$(c(m.at[3]))\" height=\"$(c(m.at[4]))\" rx=\"$(m.style == :round ? c(m.at[3] / 2) : "2.5")\" fill=\"$colour\"$strength/>")
      m.style == :framed && println(out, "<rect x=\"$(c(m.at[1] + 2.5))\" y=\"$(c(m.at[2] + 2.5))\" width=\"$(c(m.at[3] - 5))\" height=\"$(c(m.at[4] - 5))\" rx=\"1\" fill=\"none\" stroke=\"$surface\" stroke-width=\"1\"/>")
    elseif m.kind == :unit
      # A cell of a waffle has round corners, or is round, or has a ring of the page's colour in it
      x, y, w = m.at[1], m.at[2], m.at[3]
      println(out, "<rect x=\"$(c(x))\" y=\"$(c(y))\" width=\"$(c(w))\" height=\"$(c(w))\" rx=\"$(c(m.style == :round ? w / 2 : 0.22w))\" fill=\"$(m.style == :empty ? line : colour)\"/>")
      m.style == :framed && println(out, "<rect x=\"$(c(x + 2.9))\" y=\"$(c(y + 2.9))\" width=\"$(c(w - 5.8))\" height=\"$(c(w - 5.8))\" rx=\"$(c(0.22(w - 5.8)))\" fill=\"none\" stroke=\"$surface\" stroke-width=\"0.8\"/>")
    elseif m.kind == :ridge && length(m.points) > 1
      # A fill under its outline, the outline, and a line up from its line at its median
      ps, y = m.points, m.at[2]
      println(out, "<path d=\"M$(c(ps[1][1])),$(c(y))L$(through(ps)) $(c(ps[end][1])),$(c(y))Z\" fill=\"$colour\" fill-opacity=\"$(round(0.28m.size, digits=2))\"/>")
      println(out, "<polyline points=\"$(through(ps))\" fill=\"none\" stroke=\"$colour\" stroke-opacity=\"$(round(m.size, digits=2))\" stroke-width=\"1.5\" stroke-linejoin=\"round\"/>")
      println(out, "<line x1=\"$(c(m.at[1]))\" y1=\"$(c(y))\" x2=\"$(c(m.at[1]))\" y2=\"$(c(ridge_y(m, m.at[1])))\" stroke=\"$colour\" stroke-opacity=\"$(round(0.8m.size, digits=2))\" stroke-width=\"1\"/>")
    elseif m.kind == :box && length(m.points) == 3
      # Its whiskers with a short line across each end, its box, and the line across it at its median
      x, top, w, h = m.at
      mid = x + w / 2
      (_, my), (_, lo), (_, hi) = m.points
      faint = round(m.size, digits=2)
      for (a, b) in ((top + h, lo), (top, hi))
        println(out, "<line x1=\"$(c(mid))\" y1=\"$(c(a))\" x2=\"$(c(mid))\" y2=\"$(c(b))\" stroke=\"$colour\" stroke-opacity=\"$faint\" stroke-width=\"1.5\"/>")
        println(out, "<line x1=\"$(c(mid - w / 4))\" y1=\"$(c(b))\" x2=\"$(c(mid + w / 4))\" y2=\"$(c(b))\" stroke=\"$colour\" stroke-opacity=\"$faint\" stroke-width=\"1.5\"/>")
      end
      println(out, "<rect x=\"$(c(x))\" y=\"$(c(top))\" width=\"$(c(w))\" height=\"$(c(h))\" rx=\"3\" fill=\"$colour\" fill-opacity=\"$(round(0.28m.size, digits=2))\" stroke=\"$colour\" stroke-opacity=\"$faint\" stroke-width=\"1.5\"/>")
      println(out, "<line x1=\"$(c(x))\" y1=\"$(c(my))\" x2=\"$(c(x + w))\" y2=\"$(c(my))\" stroke=\"$colour\" stroke-width=\"2\"/>")
    elseif m.kind == :violin && length(m.points) > 2
      # Its outline, filled, then the box of its middle half and the dot of its median
      x, w = m.at[1], VIOLIN_BOX
      println(out, "<polygon points=\"$(through(m.points))\" fill=\"$colour\" fill-opacity=\"$(round(0.28m.size, digits=2))\" stroke=\"$colour\" stroke-opacity=\"$(round(m.size, digits=2))\" stroke-width=\"1.5\" stroke-linejoin=\"round\"/>")
      println(out, "<rect x=\"$(c(x - w / 2))\" y=\"$(c(m.at[4]))\" width=\"$(c(w))\" height=\"$(c(m.at[3] - m.at[4]))\" rx=\"$(c(w / 2))\" fill=\"$colour\" fill-opacity=\"$(round(0.85m.size, digits=2))\"/>")
      println(out, "<circle cx=\"$(c(x))\" cy=\"$(c(m.at[2]))\" r=\"3\" fill=\"$surface\"/>")
    elseif m.kind == :cell
      # A square with no number has the colour of the page's lines. The others are the colour, as strong as their number.
      shade = m.size > 0 ? "fill=\"$colour\"" * (m.size < 1 ? " fill-opacity=\"$(round(m.size, digits=2))\"" : "") : "fill=\"$line\""
      println(out, "<rect x=\"$(c(m.at[1]))\" y=\"$(c(m.at[2]))\" width=\"$(c(m.at[3]))\" height=\"$(c(m.at[4]))\" rx=\"$(c(min(2.0, m.at[3] / 4)))\" $shade/>")
    elseif m.kind == :tile
      # A box of a treemap is its colour, only as strong as `size` says, so the page shows through it
      println(out, "<rect x=\"$(c(m.at[1]))\" y=\"$(c(m.at[2]))\" width=\"$(c(m.at[3]))\" height=\"$(c(m.at[4]))\" rx=\"$(tile_corner(m))\" fill=\"$colour\" fill-opacity=\"$(round(m.size, digits=2))\"/>")
    elseif m.kind == :chevron
      println(out, "<polyline points=\"$(through(chevron(m)))\" fill=\"none\" stroke=\"$dim\" stroke-width=\"1.3\" stroke-linejoin=\"round\" stroke-linecap=\"round\"/>")
    elseif m.kind == :arc
      println(out, "<polygon points=\"$(through(m.points))\" fill=\"$colour\" fill-opacity=\"$(round(m.size, digits=2))\" stroke=\"$surface\" stroke-width=\"$(arc_gap(m))\" stroke-linejoin=\"round\"/>")
    elseif m.kind == :area
      println(out, "<polygon points=\"$(through(m.points))\" fill=\"$colour\" fill-opacity=\"0.12\"/>")
    elseif m.kind == :words
      anchor = m.style == :end ? "end" : m.style == :middle ? "middle" : "start"
      println(out, "<text x=\"$(c(m.at[1]))\" y=\"$(c(m.at[2]))\" font-size=\"$(c(m.size))\" text-anchor=\"$anchor\" fill=\"$(m.tone in (:ink, :strong) ? ink : m.tone == :surface ? surface : m.tone == :colour ? colour : dim)\"$(m.tone == :strong ? " font-weight=\"500\"" : "")>$(xml(m.text))</text>")
    end
    drawn = String(take!(out))
    said = isempty(drawn) ? "" : tip(m)
    if isempty(said)
      print(page, drawn)
    else
      # A mark that stands for a number is a group that says the number. A dot is small, so it has more room round it for the mouse.
      near = m.kind == :dot ? "<circle cx=\"$(c(m.at[1]))\" cy=\"$(c(m.at[2]))\" r=\"$(c(max(m.at[3], 3.0) + 5))\" fill=\"none\" pointer-events=\"all\"/>\n" : ""
      print(page, "<g class=\"ld-mark ld-mark-$(m.kind)\" data-tip=\"$(xml(said))\">\n", near, drawn, "</g>\n")
    end
  end
  print(page, "</svg>")
  String(take!(page))
end
