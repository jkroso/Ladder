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
# `kind` is `bars`, `lines`, `pie` or `heatmap`. Without it, the chart has bars.
# `by` names the column whose words name each bar. Without it, that's the
# first column that isn't numbers. When every column is numbers, it's the
# first column, like the years or the sizes along the bottom of a line.
# `show` names the columns of numbers to draw. Without it, the chart draws
# each column of numbers.
#
# Bars and lines have a name on each axis. The one under the chart is the
# heading of the `by` column. The one at the top of the numbers on the left
# is the name of the column that the chart draws, when it draws one. A
# chart that draws several has their names over it, so that axis has no
# name. `x: Batch size` and `y: Tokens a second` name the axes, and
# `x: none` takes a name away.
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
               heatmap=("heatmap", "heat map", "heatmaps", "heat"))

mutable struct Chart
  kind::Symbol                   # :bars, :lines, :pie or :heatmap
  title::String
  by::String                     # the column whose words name each bar, or "" for the first column that isn't numbers
  show::Vector{String}           # the columns to draw, or none for every column of numbers
  from::String                   # the heading that the table is under, or a CSV file, or "" for the table above the chart
  rows::Vector{Vector{String}}   # the chart's own rows
  other::Vector{String}          # the settings that this file doesn't know, kept as they are
  x::String                      # the name under the chart, or "" for the heading of the `by` column, or "none"
  y::String                      # the name of the numbers on the left, or "" for the name of the column, or "none"
end

Chart(kind, title, by, show, from, rows, other) = Chart(kind, title, by, show, from, rows, other, "", "")
Chart() = Chart(:bars, "", "", String[], "", Vector{String}[], String[])

"The cells of a row that has a | between them"
cells(line::AbstractString) = String[strip(c) for c in split(strip(strip(line), '|'), '|')]

"The names in a list that has commas between them"
listed(text::AbstractString) = String[strip(n) for n in split(text, ',') if !isempty(strip(n))]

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

# --- what a chart shows --------------------------------------------------------------

"One column of numbers. A cell that isn't a number is nothing."
struct Series
  name::String
  values::Vector{Union{Nothing,Float64}}
end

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
end

Data(labels, series, before, after, problem, more=0, apart=nothing, colours=Int[]) = Data(labels, series, before, after, problem, more, apart, colours, "", "")
Data(labels, series, before, after, problem, more, apart, colours, x, y) = Data(labels, series, before, after, problem, more, apart, colours, x, y, nothing)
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
  # A column of numbers has a number in most of its cells that hold something
  numeric(k) = begin
    idx = [i for i in eachindex(body) if !isempty(cell(body[i], k)) || reading(amount_at(origin + i - 1, k)) !== nothing]
    !isempty(idx) && 2count(i -> readat(i, k) !== nothing, idx) > length(idx)
  end
  by = !isempty(c.by) ? findfirst(k -> same(head[k], c.by), 1:wide) : by_first ? 1 : findfirst(k -> !numeric(k), 1:wide)
  # When every column is numbers, the first names the rows, unless `show` draws it
  by === nothing && isempty(c.by) && wide > 1 && !any(n -> same(head[1], n), c.show) && (by = 1)
  !isempty(c.by) && by === nothing && return nothing_to_draw("The table has no column called “$(c.by)”.")
  shown = Int[]
  for name in c.show
    k = findfirst(k -> same(head[k], name), 1:wide)
    k === nothing && (part ? continue : return nothing_to_draw("The table has no column called “$(name)”."))
    numeric(k) || return nothing_to_draw("The column “$(name)” has no numbers.")
    push!(shown, k)
  end
  part && !isempty(c.show) && isempty(shown) && return Data(String[], Series[], "", "", "")   # what it shows is in the other tables
  isempty(shown) && (shown = [k for k in 1:wide if k != by && numeric(k)])
  isempty(shown) && return nothing_to_draw("This table has no column of numbers.")
  labels = by === nothing ? string.(1:length(body)) : column(by)
  found = [readat(i, k) for i in eachindex(body), k in shown]
  marks(place) = unique(n[place] for n in found if n !== nothing)
  before, after = marks(2), marks(3)
  series = [Series(isempty(head[k]) ? (length(shown) == 1 ? "" : "Column $k") : head[k],
                   Union{Nothing,Float64}[n === nothing ? nothing : n[1] for n in found[:, j]]) for (j, k) in enumerate(shown)]
  kept = first(series, most)
  d = Data(labels, kept, length(before) == 1 ? before[1] : "", length(after) == 1 ? after[1] : "", "", max(length(series) - most, 0), nothing, Int[],
           axis_name(c.x, by === nothing ? "" : head[by]), axis_name(c.y, length(kept) == 1 ? kept[1].name : ""))
  d = part ? d : without_total(d)
  part ? d : c.kind == :pie ? slices(d) : c.kind == :heatmap ? heat(d) : d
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
  Data(d.labels[keep], [Series(s.name, s.values[keep]) for s in d.series], d.before, d.after, d.problem, d.more, apart,
       isempty(d.colours) ? d.colours : d.colours[keep], d.x, d.y)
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
  labels = unique(l for d in ds for l in d.labels)
  all(isnumber, labels) && sort!(labels, by=l -> number(l)[1])
  place = Dict(l => k for (k, l) in enumerate(labels))
  series = Series[]
  for (d, name) in zip(ds, names), s in d.series
    values = Vector{Union{Nothing,Float64}}(nothing, length(labels))
    for (k, l) in enumerate(d.labels)
      k <= length(s.values) && (values[place[l]] = s.values[k])
    end
    twice = count(d -> any(t -> same(t.name, s.name), d.series), ds) > 1
    push!(series, Series(twice ? "$(s.name) ($name)" : s.name, values))
  end
  isempty(series) && return nothing_to_draw("These tables have no column of numbers.")
  agreed(f) = (marks = unique(f(d) for d in ds if !isempty(d.series)); length(marks) == 1 ? marks[1] : "")
  kept = first(series, most)
  # The axis under the chart has a name when every table gives it the same one
  d = Data(labels, kept, agreed(d -> d.before), agreed(d -> d.after), "", sum(d -> d.more, ds) + max(length(series) - most, 0), nothing, Int[],
           axis_name(c.x, agreed(d -> d.x)), axis_name(c.y, length(kept) == 1 ? kept[1].name : ""))
  c.kind == :pie ? slices(d) : c.kind == :heatmap ? heat(d) : d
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
- `:swatch`: its left, top, width and height.
- `:cell`: a square of a heatmap: its left, top, width and height. `size` is how strong its colour is: 0 for no number or the least, up to 1 for the most.
- `:words`: where its text starts, ends or has its middle, as `style` says: `:start`, `:end` or `:middle`. `size` is the size of its text, and `tone` is `:ink`, `:dim`, or `:surface` for words on a dark square.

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
end

Mark(kind, at; points=NTuple{2,Float64}[], text="", colour=0, style=:none, tone=:dim, size=11.0, label=0, series=0) =
  Mark(kind, Float64.(at), points, text, colour, style, tone, Float64(size), label, series)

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
axis_room(d::Data, kind::Symbol) = kind in (:pie, :heatmap) ? 0.0 : (isempty(d.x) ? 0.0 : AXIS_H) + (isempty(d.y) || d.apart !== nothing ? 0.0 : AXIS_H)

"`text`, cut short with … so that it's no wider than `room`. `measure(text, size)` says how wide text is."
fit(text::AbstractString, room::Real, measure, size=SMALL) = begin
  measure(text, size) <= room && return String(text)
  chars = collect(text)
  while !isempty(chars) && measure(String(chars) * "…", size) > room
    pop!(chars)
  end
  isempty(chars) ? "" : rstrip(String(chars)) * "…"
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
    j > 0 && push!(marks, Mark(:swatch, (x, y + 4, 10, 10), colour=j))
    push!(marks, Mark(:words, (x + (j > 0 ? 16 : 0), y + 13, 0, 0), text=words, style=:start, tone=j > 0 ? :ink : :dim, size=12.0))
    x += w
  end
  marks, y + LEGEND_H
end

"""
The marks of a chart of `d` that's `wide` wide and `tall` tall. `kind` is
`:bars`, `:lines` or `:pie`. `measure(text, size)` says how wide text is.
"""
plot(d::Data, kind::Symbol, wide::Real, tall::Real, measure) = begin
  (isempty(d.series) || isempty(d.labels)) && return Mark[]
  kind == :pie && return pie(d, wide, tall, measure)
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

"The marks of a pie of `d`: its slices on the left, and the name and the share of each on the right"
pie(d::Data, wide::Real, tall::Real, measure) = begin
  marks = Mark[]
  values = Float64[v for v in d.series[1].values]
  hue(i) = isempty(d.colours) ? i : d.colours[i]
  total = sum(values)
  r = max(min(tall - 24, wide * 0.42) / 2, 10.0)
  cx, cy = 16 + r, tall / 2
  from = -π / 2
  for (i, v) in enumerate(values)
    to = from + 2π * v / total
    steps = max(2, ceil(Int, (to - from) / 0.05))
    outline = [(cx, cy); [(cx + r * cos(a), cy + r * sin(a)) for a in range(from, to, length=steps + 1)]]
    push!(marks, Mark(:slice, (cx, cy, from, to), points=outline, colour=hue(i), size=r, label=i, series=1))
    from = to
  end
  x = cx + r + 28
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
  room = max(wide - x - 32, 30.0)
  sharing = room - 40 - widest >= longest
  named = [fit(l, room, measure, 12.0) for l in labels]
  right = sharing ? x + 16 + longest + 40 + widest : x + 16 + maximum(n -> measure(n, 12.0), named)
  y = cy - row * length(labels) / 2
  for i in eachindex(values)
    push!(marks, Mark(:swatch, (x, y + 7, 10, 10), colour=hue(i)))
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
end is at `right`, and its top at `top`.
"""
heat_key(d::Data, lo::Real, hi::Real, right::Real, top::Real, measure) = begin
  most, least = amount(d, hi), amount(d, lo)
  x = right - measure(most, SMALL) - 6 - (LEVELS + 1) * 13
  marks = [Mark(:cell, (x + k * 13, top, 10, 10), colour=1, size=k / LEVELS) for k in 0:LEVELS]
  push!(marks, Mark(:words, (x - 6, top + 9, 0, 0), text=least, style=:end), Mark(:words, (right, top + 9, 0, 0), text=most, style=:end))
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
  push!(marks, Mark(:words, (12, 16, 0, 0), text=fit(head, wide - 24, measure, 12.0), style=:start, tone=:ink, size=12.0))
  bs = bands(d)
  top = HEAT_TOP
  widest = 0.0
  for (a, b) in bs
    first_monday = monday(a)
    column(t) = Dates.value(monday(t) - first_monday) ÷ 7
    length(bs) > 1 && push!(marks, Mark(:words, (12, top + 11, 0, 0), text=string(Dates.year(a)), style=:start, tone=:ink))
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
        push!(marks, Mark(:words, (12, rows + r * p + (p - gap) / 2 + 4, 0, 0), text=name, style=:start))
      end
    end
    for t in a:Day(1):b
      i = Dates.value(t - start) + 1
      x, y = left + column(t) * p, rows + (Dates.dayofweek(t) - 1) * p
      push!(marks, Mark(:cell, (x, y, p - gap, p - gap), colour=1, size=level(values[i], lo, hi) / LEVELS, label=i, series=1))
      widest = max(widest, x + p - gap)
    end
    top = rows + 7p + BAND_GAP
  end
  append!(marks, heat_key(d, lo, hi, clamp(widest, left + 150, wide - 14), top - BAND_GAP + 12, measure))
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

"""
The mark that stands for a number at the place `(x, y)`, or nothing. A bar
counts for the whole height of the chart over and under it, and a dot for a
little way round it, so that neither is hard to point at. A square of a
heatmap counts for half the gap round it too.
"""
hit(marks::Vector{Mark}, x::Real, y::Real) = begin
  best, near = nothing, 14.0
  for m in marks
    m.label == 0 && continue
    if m.kind == :bar
      m.at[1] - 1 <= x <= m.at[1] + m.at[3] + 1 && return m
    elseif m.kind == :cell
      m.at[1] - 1 <= x <= m.at[1] + m.at[3] + 1 && m.at[2] - 1 <= y <= m.at[2] + m.at[4] + 1 && return m
    elseif m.kind == :dot
      far = hypot(x - m.at[1], y - m.at[2])
      far < near && ((best, near) = (m, far))
    elseif m.kind == :slice
      dx, dy = x - m.at[1], y - m.at[2]
      hypot(dx, dy) <= m.size || continue
      a = mod(atan(dy, dx) + π / 2, 2π) - π / 2   # the angle, counted from the top as the slices are
      m.at[3] <= a < m.at[4] && return m
    end
  end
  best
end

"What the number that `m` stands for is, in words: the name of its bar, the name of its column and the number. A square of a heatmap can have no number."
said(d::Data, m::Mark) = begin
  s = d.series[m.series]
  v = s.values[m.label]
  share = m.kind == :slice ? "  ·  " * percent(v, sum(x -> something(x, 0.0), s.values)) : ""
  name = length(d.series) > 1 && !isempty(s.name) ? "$(d.labels[m.label])  ·  $(s.name)" : d.labels[m.label]
  "$name:  $(v === nothing ? "none" : amount(d, v))$share"
end

# --- a chart as a picture for a page of HTML ---------------------------------------------

xml(s::AbstractString) = replace(s, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;")
coord(x::Real) = (r = round(x, digits=1); r == round(r) ? string(round(Int, r)) : string(r))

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
writes a colour.
"""
svg(marks::Vector{Mark}, wide::Real, tall::Real; colours, ink, dim, line, surface, family="sans-serif") = begin
  out = IOBuffer()
  c = coord
  through(points) = join(("$(c(x)),$(c(y))" for (x, y) in points), " ")
  println(out, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 $(c(wide)) $(c(tall))\" width=\"$(c(wide))\" font-family=\"$(xml(family))\" role=\"img\">")
  for m in marks
    colour = m.colour == 0 ? dim : coloured(colours, m.colour)
    if m.kind == :rule
      println(out, "<line x1=\"$(c(m.at[1]))\" y1=\"$(c(m.at[2]))\" x2=\"$(c(m.at[3]))\" y2=\"$(c(m.at[4]))\" stroke=\"$(m.style == :strong ? dim : line)\" stroke-width=\"1\"/>")
    elseif m.kind == :bar
      println(out, "<path d=\"$(bar_path(m))\" fill=\"$colour\"/>")
    elseif m.kind == :line
      println(out, "<polyline points=\"$(through(m.points))\" fill=\"none\" stroke=\"$colour\" stroke-width=\"2\" stroke-linejoin=\"round\" stroke-linecap=\"round\"/>")
    elseif m.kind == :dot
      m.at[3] > 0 && println(out, "<circle cx=\"$(c(m.at[1]))\" cy=\"$(c(m.at[2]))\" r=\"$(c(m.at[3]))\" fill=\"$colour\" stroke=\"$surface\" stroke-width=\"2\"/>")
    elseif m.kind == :slice
      println(out, "<polygon points=\"$(through(m.points))\" fill=\"$colour\" stroke=\"$surface\" stroke-width=\"2\" stroke-linejoin=\"round\"/>")
    elseif m.kind == :swatch
      println(out, "<rect x=\"$(c(m.at[1]))\" y=\"$(c(m.at[2]))\" width=\"$(c(m.at[3]))\" height=\"$(c(m.at[4]))\" rx=\"2.5\" fill=\"$colour\"/>")
    elseif m.kind == :cell
      # A square with no number has the colour of the page's lines. The others are the colour, as strong as their number.
      shade = m.size > 0 ? "fill=\"$colour\"" * (m.size < 1 ? " fill-opacity=\"$(round(m.size, digits=2))\"" : "") : "fill=\"$line\""
      println(out, "<rect x=\"$(c(m.at[1]))\" y=\"$(c(m.at[2]))\" width=\"$(c(m.at[3]))\" height=\"$(c(m.at[4]))\" rx=\"$(c(min(2.0, m.at[3] / 4)))\" $shade/>")
    elseif m.kind == :words
      anchor = m.style == :end ? "end" : m.style == :middle ? "middle" : "start"
      println(out, "<text x=\"$(c(m.at[1]))\" y=\"$(c(m.at[2]))\" font-size=\"$(c(m.size))\" text-anchor=\"$anchor\" fill=\"$(m.tone == :ink ? ink : m.tone == :surface ? surface : dim)\">$(xml(m.text))</text>")
    end
  end
  print(out, "</svg>")
  String(take!(out))
end
