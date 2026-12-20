# The page's KPIs, in a bar at the foot of the window
#
# A page can say which of its numbers matter most: its key performance
# indicators, or KPIs. They're the rows of a sheet whose opening line says
# `kpi`, one to a row, as any sheet's rows are:
#
#     ```sheet kpi
#     Speed
#     Days at sea
#     Spare mass = ship itself - battery mass
#     Ship itself >= battery mass
#     ```
#
# A row can be a name that a part of the page above gives, any expression, or
# a name of its own with an expression. Such a sheet goes at the end of the
# page, as the page works out its parts from the top down, and the sheet needs
# all of the names above it.
#
# While the sheet isn't on the screen, its rows show in a bar that floats at
# the foot of the page, wherever you are in the page. Each shows its name and
# its value. A value that went up or down with your last change has an arrow
# with how much, until your next change. Edits closer together than
# `KPI_CHANGE_GAP` are one change, like the steps of a drag or the letters of
# a word. A row that comes to true or false is a check, with a tick or a red
# cross. While the page works its numbers out again, they're grey, as the
# sheet's own are.
#
# A click on a number goes to where the page gives it its value, or to the
# row of the sheet. The arrow at the right end of the bar opens it into a card
# with all of the rows, each with a small line of the values it has had since
# the page opened. The bar shows as many rows as fit, and says how many more
# the card has.
#
# A right-click on a row of another sheet, or on a sum in a line of text that
# gives a name, adds it to the KPIs, or takes it out. The first one makes the
# sheet, at the end of the page.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" inputs paint_key window_of padding background border px Box Column Row Text width height GrowType Alignment radius SemanticUI ConcreteRect WrapMode describe draw handled rect ishovered cursor show_tooltip! hide_tooltip! Icon click_starts! click_ends! redraw_in!
@use Printf: @sprintf
@use Colors: RGBA
@use "../markdown" Kind fence_settings
@use "../blocks/sheet" SHEET parts ident
@use "../blocks/spreadsheet" moved
@use "../blocks/check_view" CHECK_GOOD
@use "../blocks/chart" => Charts
@use "../base" exports...
@use "../blocks/sheet_view" exports...
@use "../blocks/chart_view" chart_colour
@use "../code/givers" giver go_to_giver!

export KPI, KPI_CHANGE_GAP, KpiRow, KpiState, KpiBar, KpiNumber, KpiOpen, KpiLine, kpi_sheet, kpi_rows, kpi_state, kpi_track!, kpi_bar!,
       kpi_over, kpi_room, kpi_change, kpi_label, kpi_card_high, check_result, amount_of, has_kpi, add_kpi!, remove_kpi!, kpi_items,
       kpi_sum_items, go_to_kpi!, KPI_HIGH, KPI_GAP

"The setting on the opening line of a sheet whose rows are the page's KPIs: ```` ```sheet kpi ````"
const KPI = "kpi"
"Seconds: edits closer together than this are one change, whose arrows show until the next one"
const KPI_CHANGE_GAP = Ref(1.5)
const KPI_HIGH = 36px       # the bar's height while it's shut
const KPI_GAP = 12px        # between the bar and the foot of the page's space
const KPI_EDGE = 16px       # the least room beside the bar, at each side of the page's space
const KPI_SPACE = 14px      # between two numbers of the bar
const KPI_ROW = 30px        # a row of the card
const KPI_CARD = 460px      # the card's widest
const KPI_PAST = 40         # values that the line of each row keeps
const KPI_LINE = (64px, 16px)

push!(BLOCK_ICONS, "chevron-up", "chevron-down", "check-circle-fill", "x-circle-fill", "exclamation-circle-fill")

"One row of the page's KPIs"
struct KpiRow
  label::String    # what the bar calls it: the row's name, or else its expression
  text::String     # what it came to, as the sheet shows it, or what went wrong
  failed::Bool
  line::Int        # the row's line of the page
  name::String     # the name it reads, as Julia knows it, when it's only a name: "Days at sea" is days_at_sea. Else "".
end

"What the bar keeps of the KPIs of one page, from frame to frame"
@def mutable struct KpiState
  version::Int = -1                                                # of the page's text, when the bar last looked
  edited::Float64 = 0.0                                            # when the page's text last changed
  before::Dict{String,String} = Dict{String,String}()              # what each row showed before the last change, by its label
  now::Dict{String,String} = Dict{String,String}()                 # and what it shows now
  past::Dict{String,Vector{Float64}} = Dict{String,Vector{Float64}}()   # the values each row has had while the page was open
  rows::Vector{KpiRow} = KpiRow[]                                  # the rows the bar showed last
  open::Bool = false                                               # the bar is a card with all of the rows
  shown::Bool = false                                              # the bar showed in the last frame
  high::px = 0px                                                   # how tall it was
end

"What the bar keeps of the KPIs of the page of `e`"
kpi_state(e) = get!(KpiState, e.nodes, (:kpi_numbers, e.buf.path))::KpiState

# --- the rows ---------------------------------------------------------------------------------------

"""
The lines that open and close the page's sheet of KPIs: the first sheet whose
opening line says `kpi`. Nothing when the page has none.
"""
kpi_sheet(e) = begin
  b = e.buf
  b.view == :markdown || return nothing
  slot = (:kpi_sheet, b.path)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == b.version && return hit[2]
  ks = kinds(b)
  found = nothing
  for i in eachindex(ks)
    k = ks[i]
    (k.kind == Kind.fence && k.level == 0 && k.lang == SHEET && any(s -> s[1] == KPI, fence_settings(b.lines[i]))) || continue
    t = codeblock(b, i)[2]
    (t > i + 1 && ks[t].kind == Kind.fence && ks[t].level == 1) || continue
    found = (i, t)
    break
  end
  e.flows[slot] = (b.version, found)
  found
end

"What the bar calls a row with the text `s`: a name like days_at_sea, which a sum gives, reads as Days at sea"
kpi_label(s::AbstractString) = (s = String(strip(s)); Base.isidentifier(s) ? uppercasefirst(replace(s, '_' => ' ')) : s)

"The name, as Julia knows it, that the expression `expr` is, or \"\" for an expression that's more than a name"
only_name(expr::AbstractString) = occursin(r"^[\p{L}_][\p{L}\p{N}_ ]*$", strip(expr)) ? ident(expr) : ""

"""
The rows of the sheet of KPIs that runs from line `s` to line `t`, as the page
laid it out last. Nothing while the sheet shows as its lines, which it does
while the caret is on the line that opens or closes it.
"""
kpi_rows(e, (s, t)) = begin
  b = e.buf
  it = item(e, s + 1)
  (it.first == s && it.content isa Sheet) || return nothing
  sheet = it.content
  out = KpiRow[]
  for (r, i) in enumerate(sheet.rows)
    name, expr = parts(b.lines[i])
    isempty(strip(name)) && isempty(strip(expr)) && continue
    res = sheet.results[r]
    push!(out, KpiRow(kpi_label(isempty(strip(name)) ? expr : name), res.text, res.failed, i, isempty(strip(name)) ? only_name(expr) : ""))
  end
  out
end

"True when the page has worked out the sheet of KPIs from line `s` to line `t` since its text last changed"
kpi_fresh(e, (s, t)) = begin
  page_runs(e) || return true
  got = run_sheet(e, block_place(e.buf, SHEET, s), [parts(l) for l in e.buf.lines[s+1:t-1]])
  got !== nothing && got[2]
end

"True while the page works the sheet of KPIs out again, so its numbers show grey"
kpi_grey(e, (s, _)) = page_runs(e) && sheet_waits(e, block_place(e.buf, SHEET, s))

# --- what changed --------------------------------------------------------------------------------

const AMOUNT = r"^(\p{Sc}*)([\-−]?)(\d[\d,]*(?:\.(\d+))?)(?:e([-+]?\d+))?(\D.*)?$"

"""
The number at the start of `text`, as a row shows it, with what's written round
it and how many places after the point it has: "1,287.5N" is `(1287.5, "N",
1)`. Nothing for text that isn't a number, like true or a list.
"""
amount_of(text::AbstractString) = begin
  m = match(AMOUNT, strip(text))
  m === nothing && return nothing
  x = parse(Float64, replace(m[3], "," => ""))
  m[5] === nothing || (x *= 10.0^parse(Int, m[5]))
  (isempty(m[2]) ? x : -x, m[1] * something(m[6], ""), m[4] === nothing ? 0 : length(m[4]))
end

"""
Note what the rows of the page of `e` came to, and when its text changed. The
first change after a pause of `KPI_CHANGE_GAP` seconds starts a new change:
what each row showed then is what its arrow compares with. `fresh` is true
when the rows are what the page's text comes to now.
"""
kpi_track!(e, st::KpiState, rows, fresh::Bool) = begin
  b = e.buf
  if st.version < 0
    st.version = b.version
  elseif st.version != b.version
    time() - st.edited > KPI_CHANGE_GAP[] && (st.before = copy(st.now))
    st.version, st.edited = b.version, time()
  end
  fresh || return st
  for r in rows
    r.failed && continue
    was = get(st.now, r.label, nothing)
    was == r.text && continue
    st.now[r.label] = r.text
    a = amount_of(r.text)
    a === nothing && continue
    past = get!(() -> Float64[], st.past, r.label)
    # A number in another unit, like 1.2ton after 950kg, starts the line again
    w = was === nothing ? nothing : amount_of(was)
    w === nothing || w[2] == a[2] || empty!(past)
    push!(past, a[1])
    length(past) > KPI_PAST && popfirst!(past)
  end
  st
end

"""
How much the row `r` went up or down with the last change, as words like
▲0.3 or ▼1,200, or \"\" when it's the same, or isn't a number. It's in the
unit that the row shows, with as many places after the point.
"""
kpi_change(st::KpiState, r::KpiRow) = begin
  was = get(st.before, r.label, nothing)
  (was === nothing || r.failed) && return ""
  a, z = amount_of(was), amount_of(r.text)
  (a === nothing || z === nothing || a[2] != z[2]) && return ""
  places = max(a[3], z[3])
  d = round(z[1] - a[1], digits=places)
  iszero(d) ? "" : (d > 0 ? "▲" : "▼") * with_commas(abs(d), places)
end

"`x` with `places` places after the point and commas between its thousands"
with_commas(x::Real, places::Int) = begin
  s = @sprintf("%.*f", places, x)
  whole, part = occursin('.', s) ? split(s, '.') : (s, "")
  replace(whole, r"(?<=\d)(?=(\d{3})+$)" => ",") * (isempty(part) ? "" : "." * part)
end

# --- the bar --------------------------------------------------------------------------------------

"The bar of the page's KPIs, or the card it opens into"
@def mutable struct KpiBar <: SemanticUI
  room::px = 600px   # how wide it can be
end

"One of the page's KPIs, in the bar or in a row of the card"
@def mutable struct KpiNumber <: SemanticUI
  row::KpiRow = KpiRow("", "", false, 0, "")
  change::String = ""   # how much it went up or down with the last change
  grey::Bool = false
  card::Bool = false    # it's a row of the card
  value_w::px = 0px     # how wide the values of the card's rows are
end

"The button at the right end of the bar that opens it into a card, and shuts the card"
@def mutable struct KpiOpen <: SemanticUI end

"The small line of the values that a row has had since the page opened"
@def mutable struct KpiLine <: SemanticUI
  values::Vector{Float64} = Float64[]
end

"""
The bar of the KPIs of the page of `e`, ready to describe, or nothing while it
doesn't show: while the page has no sheet of KPIs, while the sheet is on the
screen, and while a part of the page fills the window.
"""
kpi_bar!(e) = begin
  run = kpi_sheet(e)
  run === nothing && return nothing
  (nofile(e) || lowered(e) !== nothing) && return nothing
  st = kpi_state(e)
  rows = kpi_rows(e, run)
  rows === nothing || (st.rows = rows)
  kpi_track!(e, st, st.rows, rows !== nothing && kpi_fresh(e, run))
  isempty(st.rows) && return nothing
  high = st.open ? kpi_card_high(st) : KPI_HIGH
  kpi_sheet_shows(e, run, high + KPI_GAP) && return nothing
  st.high = high
  node!(KpiBar, e, :kpi_bar)
end

"How tall the card is with the rows of `st`"
kpi_card_high(st::KpiState) = 2px + 12px + KPI_ROW * (length(st.rows) + 1)

"True when some of the sheet of KPIs, which runs from line `s`, is on the screen over a bar `room` tall"
kpi_sheet_shows(e, (s, _), room) = begin
  view = e.scroll.viewport
  view > 0px || return false
  it = item(e, s)
  top = page_top(e) + it.top - e.scroll.offset
  top + it.tall > 0px && top < view - room
end

"""
What floats at the foot of the page's space: the bar of the page's KPIs, in
the middle of the page's text, as wide as the room beside the text lets it
be. Nothing while it doesn't show: see `kpi_bar!`.
"""
kpi_over(e) = begin
  st = get(e.nodes, (:kpi_numbers, e.buf.path), nothing)
  bar = kpi_bar!(e)
  st isa KpiState && (st.shown = bar !== nothing)
  bar === nothing && return ()
  w, h = window_size(e)
  side, span = page_span(e)
  middle = clamp(text_left(e) + text_width(e) / 2, side, side + span)
  half = max(min(middle - side, side + span - middle) - KPI_EDGE, 60px)
  bar.room = 2half
  foot = under_bar(e) + page_room(e)[2]
  (Column(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.End,
          padding(0px, max(w - middle - half, 0px), max(h - foot, 0px) + KPI_GAP, max(middle - half, 0px)), bar),)
end

"How much of the foot of the page's space the bar covers, with the room under it: none while it doesn't show"
kpi_room(e) = (st = get(e.nodes, (:kpi_numbers, e.buf.path), nothing); st isa KpiState && st.shown ? st.high + KPI_GAP : 0px)

inputs(b::KpiBar) = begin
  ishovered(b) && return nothing
  e = editor(b)
  w = window_of(e)
  if w !== nothing
    r = rect(b)
    r !== nothing && r.left <= w.mouse[1] < r.left + r.width && r.top <= w.mouse[2] < r.top + r.height && return nothing
  end
  st = kpi_state(e)
  run = kpi_sheet(e)
  grey = run !== nothing && kpi_grey(e, run)
  (b.room, st.open, st.rows, st.before, st.open ? st.past : nothing, grey,
   e.theme, e.look, colours.float, colours.line, colours.ink, colours.dim, colours.hover)
end

describe(b::KpiBar) = begin
  e = editor(b)
  st = kpi_state(e)
  run = kpi_sheet(e)
  grey = run !== nothing && kpi_grey(e, run)
  numbers = [kpi_number!(e, st, r, grey, st.open) for r in st.rows]
  st.open ? bar_card(e, b, numbers) : bar_strip(e, b, numbers)
end

"The KPI node of the row `r`, the same from frame to frame"
kpi_number!(e, st, r::KpiRow, grey::Bool, card::Bool) = begin
  n = node!(KpiNumber, e, (:kpi_number, r.label))
  n.row, n.change, n.grey, n.card = r, kpi_change(st, r), grey, card
  n
end

const KPI_LABEL_FACE = Face(SANS, "", 12px, colours.dim, false)
const KPI_VALUE_FACE = Face(SANS, "Medium", 13px, colours.ink, false)
const KPI_CHANGE_FACE = Face(SANS, "", 11px, colours.dim, false)

"Whether the row `r` is a check, and if it is, whether it passed"
check_result(r::KpiRow) = r.failed ? nothing : r.text == "true" ? true : r.text == "false" ? false : nothing

"How wide the KPI `n` is in the bar"
strip_wide(n::KpiNumber) = begin
  r = n.row
  value = check_result(r) !== nothing || r.failed ? 14px : measure(KPI_VALUE_FACE, r.text)
  12px + measure(KPI_LABEL_FACE, r.label) + 6px + value + (isempty(n.change) ? 0px : 6px + measure(KPI_CHANGE_FACE, n.change))
end

"The bar while it's shut: as many of the KPIs as fit, how many more there are, and the button that opens it"
bar_strip(e, b::KpiBar, numbers) = begin
  room = b.room - KPI_SPACE - 28px - 4px
  used, n = 0px, 0
  for x in numbers
    more = strip_wide(x) + (n > 0 ? KPI_SPACE : 0px)
    used + more > room - (n < length(numbers) - 1 ? 30px : 0px) && break
    used += more
    n += 1
  end
  rest = length(numbers) - n
  Row(height(KPI_HIGH), Alignment.Center, padding(0px, 4px, 0px, 8px), radius(KPI_HIGH / 2), background(colours.float),
      border(1px, :solid, colours.line), lifted, child_gap=KPI_SPACE, name="KPIs",
    numbers[1:n]...,
    (rest > 0 ? (Box(label("+$rest", 12px, color=colours.dim)),) : ())...,
    node!(KpiOpen, e, :kpi_open))
end

"The bar while it's open: a card with a row for each KPI"
bar_card(e, b::KpiBar, numbers) = begin
  wide = min(b.room, KPI_CARD)
  # The values are in a column, each at its right edge
  value_w = maximum(n -> check_result(n.row) !== nothing || n.row.failed ? 14px : measure(KPI_VALUE_FACE, n.row.text), numbers, init=0px)
  foreach(n -> n.value_w = value_w, numbers)
  Column(fixed(wide), Alignment.Start, padding(6px), radius(12px), background(colours.float), border(1px, :solid, colours.line), lifted, name="KPIs",
    Row(width(grow=grow), height(KPI_ROW), Alignment.Center, padding(0px, 0px, 0px, 8px),
      Box(label("KPIs", 12px, color=colours.dim, weight="Medium")), Box(width(grow=grow)), node!(KpiOpen, e, :kpi_open)),
    numbers...)
end

"What the row `r` came to: its value, a tick or a cross for a check, or a red mark for a row that went wrong"
kpi_value(r::KpiRow, grey::Bool) = begin
  r.failed && return Icon("exclamation-circle-fill", size=13px, color=CHECK_BAD)
  ok = check_result(r)
  ok === nothing || return Icon(ok ? "check-circle-fill" : "x-circle-fill", size=13px, color=grey ? colours.dim : ok ? CHECK_GOOD : CHECK_BAD)
  Box(label(r.text, 13px, color=grey ? colours.dim : colours.ink, weight="Medium"))
end

inputs(n::KpiNumber) = begin
  ishovered(n) && return nothing
  (n.row, n.change, n.grey, n.card, n.value_w,
   n.card ? get(kpi_state(editor(n)).past, n.row.label, nothing) : nothing,
   colours.ink, colours.dim, colours.hover)
end

describe(n::KpiNumber) = begin
  r = n.row
  back = background(ishovered(n) ? colours.hover : clear)
  change = isempty(n.change) ? () : (Box(label(n.change, 11px, color=colours.dim)),)
  n.card || return Row(height(KPI_HIGH - 8px), Alignment.Center, padding(6px, 0px), radius(6px), back, child_gap=6px, name="KPI",
                       Box(label(r.label, 12px, color=colours.dim)), kpi_value(r, n.grey), change...)
  e = editor(n)
  line = node!(KpiLine, e, (:kpi_line, r.label))
  line.values = get(kpi_state(e).past, r.label, Float64[])
  Row(width(grow=grow), height(KPI_ROW), Alignment.Center, padding(8px, 0px), radius(6px), back, child_gap=12px, name="KPI",
    Box(width(grow=grow), Alignment.Start, clip_x=true, label(r.label, 13px)),
    Box(fixed(n.value_w), Alignment.End, kpi_value(r, n.grey)),
    line,
    Box(fixed(64px), Alignment.End, change...))
end

cursor(::KpiNumber) = :hand
onkey(n::KpiNumber, ev::KeyPress{Keys.mouse_left}) = (click_starts!(n, ev); handled)
onkey(n::KpiNumber, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> (go_to_kpi!(editor(n), n.row); handled), n, ev)
onmouse(n::KpiNumber, ev::MouseMove) = begin
  r = rect(n)
  (r === nothing || !n.row.failed) && return nothing
  show_tooltip!(ev.window, tip_label(n.row.text), r.left, r.top, r.width, r.height, placement=:top, gap=6px)
  handled
end

"""
Go to where the page gives the KPI `r` its value: the part of the page over
the sheet of KPIs that gives the name, for a row that's only a name, or else
the row itself.
"""
go_to_kpi!(e, r::KpiRow) = begin
  b = e.buf
  place = isempty(r.name) ? nothing : giver(e, r.name, r.line, 0)
  go_to_giver!(e, something(place, ((r.line, 0), (r.line, length(b.lines[r.line])))))
end

inputs(o::KpiOpen) = (ishovered(o), kpi_state(editor(o)).open, colours.dim, colours.hover)

describe(o::KpiOpen) = (st = kpi_state(editor(o));
  Box(fixed(28px), height(28px), radius(14px), background(ishovered(o) ? colours.hover : clear),
    Icon(st.open ? "chevron-down" : "chevron-up", size=12px, color=colours.dim)))

cursor(::KpiOpen) = :hand
onkey(o::KpiOpen, ev::KeyPress{Keys.mouse_left}) = (click_starts!(o, ev); handled)
onkey(o::KpiOpen, ev::KeyRelease{Keys.mouse_left}) = click_ends!(o, ev) do
  e = editor(o)
  st = kpi_state(e)
  st.open = !st.open
  # The button moves with the bar's top, so its tip would stay where it was
  hide_tooltip!(ev.window)
  redraw_in!(e, 0)
  handled
end
onmouse(o::KpiOpen, ev::MouseMove) = begin
  r = rect(o)
  r === nothing && return nothing
  words = kpi_state(editor(o)).open ? "Shut the KPIs" : "Show all of the KPIs, each with a line of its values"
  show_tooltip!(ev.window, tip_label(words), r.left, r.top, r.width, r.height, placement=:top, gap=6px)
  handled
end

describe(l::KpiLine) = Box(fixed(KPI_LINE[1]), height(KPI_LINE[2]), name="KpiLine")

paint_key(l::KpiLine, ui::ConcreteRect) = (l.values, colours.ink, ui.width, ui.height)

draw(ctx, size, ui::ConcreteRect, l::KpiLine) = begin
  x0, y0, wide, tall = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  values = l.values
  if length(values) < 2
    # Too few values for a line: a short quiet dash says where it would be
    trace(ctx, [(x0 + wide - 12, y0 + tall / 2), (x0 + wide, y0 + tall / 2)], RGBA(colours.ink, 0.2), 1.0)
    return
  end
  colour = chart_colour(1)
  x, y = Charts.spark_place(values, wide, tall)
  trace(ctx, Charts.smooth(Float64[x0 + x(i) for i in eachindex(values)], Float64[y0 + y(v) for v in values]), colour, 1.5)
  disc(ctx, x0 + x(length(values)), y0 + y(values[end]), 2.0, colour)
end

# --- adding and taking out ---------------------------------------------------------------------------

"The line of the sheet of KPIs that reads the name `name`, or nothing"
kpi_line(e, name::AbstractString) = begin
  run = kpi_sheet(e)
  run === nothing && return nothing
  id = ident(name)
  b = e.buf
  k = findfirst(i -> (p = parts(b.lines[i]); isempty(strip(p[1])) && only_name(p[2]) == id), run[1]+1:run[2]-1)
  k === nothing ? nothing : run[1] + k
end

"True when the page's KPIs have a row that's only the name `name`"
has_kpi(e, name::AbstractString) = kpi_line(e, name) !== nothing

"""
Make `name` one of the page's KPIs: a row of the sheet of KPIs, at its end.
The first one makes the sheet, at the end of the page's text, over its
footnotes.
"""
add_kpi!(e, name::AbstractString) = begin
  b = e.buf
  run = kpi_sheet(e)
  if run === nothing
    # Over the footnotes and the blank lines at the end of the page
    i = length(b.lines)
    while i > 1 && (isempty(strip(b.lines[i])) || occursin(r"^\[\^[^\]]+\]:", b.lines[i]) || (startswith(b.lines[i], "    ") && i < length(b.lines)))
      i -= 1
    end
    at = (i, length(b.lines[i]))
    new = "\n\n```$SHEET $KPI\n$name\n```"
  else
    at = (run[2], 0)
    new = "$name\n"
  end
  rewrite_kpis!(e, at, at, new)
end

"Take the row that's only the name `name` out of the page's KPIs, and the sheet of KPIs with it when it was its last row"
remove_kpi!(e, name::AbstractString) = begin
  i = kpi_line(e, name)
  i === nothing && return e
  s, t = kpi_sheet(e)
  b = e.buf
  t - s == 2 || return rewrite_kpis!(e, (i, 0), (i + 1, 0), "")
  # The whole sheet goes, from the end of the line over it, and the blank line over it too
  s == 1 && return rewrite_kpis!(e, (1, 0), t < length(b.lines) ? (t + 1, 0) : (t, length(b.lines[t])), "")
  k = s - 1
  k > 1 && isempty(strip(b.lines[k])) && (k -= 1)
  rewrite_kpis!(e, (k, length(b.lines[k])), (t, length(b.lines[t])), "")
end

"Write `new` over the page's text from `lo` to `hi`, where the caret and the selection stay"
rewrite_kpis!(e, lo, hi, new) = begin
  b = e.buf
  caret, anchor = b.caret, b.anchor
  v = b.version
  edit!(b, lo, hi, new)
  b.version == v && return e   # a page that can't change stays as it is
  b.caret, b.anchor = moved(caret, lo, hi, b.caret), moved(anchor, lo, hi, b.caret)
  redraw_in!(e, 0)
  e
end

"The item of a menu that adds `name` to the page's KPIs, or takes it out"
kpi_item(e, name::AbstractString) =
  has_kpi(e, name) ? MenuItem("Remove from KPIs", () -> remove_kpi!(e, name); icon="dash-circle") :
                     MenuItem("Add to KPIs", () -> add_kpi!(e, name); icon="plus-circle")

"""
The items of a menu for the row of a sheet that the caret is in: one that adds
it to the page's KPIs, or takes it out. None for a row with no name, a row of
the sheet of KPIs itself, or a page that can't change.
"""
kpi_items(e) = begin
  b = e.buf
  i = b.caret[1]
  (b.view == :markdown && insheet(b, i)) || return Any[]
  run = kpi_sheet(e)
  run !== nothing && run[1] < i < run[2] && return Any[]
  name = strip(parts(b.lines[i])[1])
  isempty(ident(name)) ? Any[] : Any[kpi_item(e, name)]
end

"The items of a menu for the sum in line `line` of the page that has column `col`: one that adds the name it gives to the KPIs, or takes it out"
kpi_sum_items(e, line::Int, col::Int) = begin
  b = e.buf
  b.view == :markdown || return Any[]
  text = b.lines[line]
  for m in eachmatch(r"!`([^`]+)`", text)
    from = length(text, 1, m.offset) + 1
    from <= col <= from + length(m[1]) || continue
    name = sum_name(m[1])
    return name === nothing ? Any[] : Any[kpi_item(e, kpi_label(String(name)))]
  end
  Any[]
end
