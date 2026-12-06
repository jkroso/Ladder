# A sparkline in a line of text: a small line of numbers, as big as a word
#
# Inline code that calls `sparkline` draws a small line in the text, where the
# code is, like !`sparkline("Signups")`. It draws the column of that name of
# the first table of the page that has one, and it follows the table when its
# numbers change. `from` names the heading that the table is under, as a
# chart's `from` line does: !`sparkline("Signups", from="Users")`. It can draw
# numbers of its own too: !`sparkline(12, 18, 15, 22, 30)` or
# !`sparkline(weights)`. The line is as tall as the text's capitals and about
# as wide as four words, with a dot at its last number. The mouse on it says
# the number of the row under it, and the row of the table that the mouse is
# on has a dot on the line. A `chart` with `kind: sparkline` draws bigger ones,
# with their names and numbers.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" px Box width height SemanticUI ConcreteRect describe draw handled ishovered cursor show_tooltip! hide_tooltip! window_of
@use Colors: RGBA
@use "./chart" => Charts
@use "./chart_view" => ChartViews
@use "./rows_from" named_table
@use "./live_view" present present_inline
@use "../base" exports...

export SparkWord, spark_numbers

"The node that shows a sparkline in a line of text"
@def mutable struct SparkWord <: SemanticUI
  of::Any = nothing                                # the Charts.Sparkline
  box::NTuple{4,Float64} = (0.0, 0.0, 0.0, 0.0)    # where it was last drawn in the window
  at::Int = 0                                      # the row that the mouse is on, or 0
  cached_key::Any = nothing                        # cache key for spark_numbers
  cached_nums::Any = nothing                       # cached (values, labels, before, after)
end

present_inline(s::Charts.Sparkline) = SparkWord(of=s)
present(s::Charts.Sparkline) = SparkWord(of=s)

"The editor that the node `n` is in, or nothing while it's in none"
editor_of(n) = begin
  while n !== nothing && !(n isa Editor)
    n = getfield(n, :parent)
  end
  n
end

"""
The numbers that the sparkline `w` draws, with the name of each one's row and
what's written before and after each number. A column of a table that the
page hasn't got, or that has no numbers, is no numbers.
"""
spark_numbers(w::SparkWord) = begin
  s = w.of
  isempty(s.column) && return (s.values, string.(eachindex(s.values)), s.before, s.after)
  e = editor_of(w)
  e === nothing && return (Union{Nothing,Float64}[], String[], "", "")
  key = (objectid(s), objectid(e.buf), e.buf.version, table_reads[], sums_run[])
  w.cached_key == key && w.cached_nums !== nothing && return w.cached_nums
  res = column_numbers(e, s)
  w.cached_key, w.cached_nums = key, res
  res
end

"The numbers of the column that the sparkline `s` draws, of a table of the page of `e`, as `spark_numbers` gives them"
column_numbers(e, s::Charts.Sparkline) = begin
  e === nothing && return (Union{Nothing,Float64}[], String[], "", "")
  tables = ChartViews.page_tables(e)
  k = isempty(s.from) ? findfirst(t -> Charts.has_column(s, t.rows), tables) : named_table(e, tables, s.from)
  k === nothing && return (Union{Nothing,Float64}[], String[], "", "")
  t = tables[k]
  Charts.spark_column(s, t.rows, headed=t.headed, by_first=t.ranged, values=ChartViews.table_amounts(e, t))
end

"How big the text of the page of `e` is, in px"
spark_text(e) = Float64((TEXT_SIZE * (e === nothing ? 1.0 : e.zoom)).value)

# As tall as the text's capitals, and about as wide as four words
describe(w::SparkWord) = (t = spark_text(editor_of(w)); Box(width(px(round(Charts.SPARK_WIDE * t))), height(px(round(Charts.SPARK_TALL * t))), name="Sparkline"))

draw(ctx, size, ui::ConcreteRect, w::SparkWord) = begin
  x0, y0, wide, tall = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  w.box = (x0, y0, wide, tall)
  values, labels, _, _ = spark_numbers(w)
  rows = [i for i in eachindex(values) if values[i] !== nothing]
  colour = ChartViews.chart_colour(1)
  if length(rows) < 2
    # Too few numbers for a line: a short quiet dash says where it would be
    trace(ctx, [(x0, y0 + tall / 2), (x0 + wide, y0 + tall / 2)], RGBA(colours.ink, 0.2), 1.0)
    return
  end
  x, y = Charts.spark_place(values, wide, tall)
  curve = Charts.smooth(Float64[x0 + x(i) for i in rows], Float64[y0 + y(values[i]) for i in rows])
  trace(ctx, curve, colour, 1.5)
  disc(ctx, x0 + x(rows[end]), y0 + y(values[rows[end]]), 2.0, colour)
  # A dot where the row is that the mouse is on, on this line or in the table
  e = editor_of(w)
  at = ishovered(w) ? w.at : e === nothing ? 0 : something(findfirst(l -> marked(e, l), labels), 0)
  if at in rows
    disc(ctx, x0 + x(at), y0 + y(values[at]), 4.0, takeoff_back())
    disc(ctx, x0 + x(at), y0 + y(values[at]), 2.5, colour)
  end
end

cursor(::SparkWord) = :arrow

# The mouse on a sparkline says the number of the row under it
onmouse(w::SparkWord, ev::MouseMove) = begin
  values, labels, before, after = spark_numbers(w)
  rows = [i for i in eachindex(values) if values[i] !== nothing]
  if length(rows) < 2
    # The dash says why it's a dash
    column = w.of.column
    words = isempty(column) ? "A sparkline needs two numbers or more" :
            isempty(rows) ? "This page has no table with a column of numbers called “$(column)”" : "The column “$(column)” has one number"
    show_tooltip!(ev.window, tip_label(words), px.(w.box)..., placement=:top, gap=6px)
    return handled
  end
  x, y = Charts.spark_place(values, w.box[3], w.box[4])
  mouse = num(ev.position[1]) - w.box[1]
  w.at = rows[argmin([abs(x(i) - mouse) for i in rows])]
  v = values[w.at]
  number = (v < 0 ? "−" : "") * before * Charts.spoken(abs(v)) * after
  words = isempty(w.of.column) ? number : "$(labels[w.at]):  $number"
  spot = (w.box[1] + x(w.at) - 3, w.box[2] + y(v) - 3, 6.0, 6.0)
  show_tooltip!(ev.window, tip_label(words), px.(spot)..., placement=:top, gap=6px)
  handled
end
