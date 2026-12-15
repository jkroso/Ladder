# The view of a `timelog` block: a timesheet
#
# A code block in the language `timelog` keeps the hours that each person
# works on each task. timelog.jl says how the block is written, and adds the
# hours up. The block is a table of rows, and looks as every table of rows
# does: the sheets' font, the headings in a lighter colour with a line under
# them, and no line between columns. It has a row for each stretch of work,
# with its day, who did it, its two times, its task and its hours, and the
# total of the hours under the rows. It shows no money: a sheet of the page
# works out what the hours cost, from the names that the log gives.
#
# At its top, a field takes a task, and the button beside it starts the
# clock on that task: a new line for now, with no stop time. While a line
# runs, its row counts up, and the button is lit and reads Stop. A click on it
# then writes the time now into the line. A task that's typed in the field
# while a line runs makes the button read Start again: a click stops that
# line and starts the new task. The field offers the tasks that the log
# already has, in a list like the one under a button of a `find` block.
#
# A log can be for one task: its block has a line like `task: Paint the
# shed`, the name of a to-do item of the page. The button beside the field
# chooses it from the page's to-do items. Its top then shows the task's
# name in place of the field, which is a button that chooses another, the button starts the clock on that task, and
# the rows have no column for a task. When the item is ticked, the work is
# done, and the log becomes a summary of the hours that the task took: the
# task's name with a tick, the days that it was worked on, the total, and
# the hours of each person. The arrow at its top left shows the rows again.
#
# A click on a name or a task of a row lets you change it where it is, with
# no box round it, and Return writes what's typed there into the line.
#
# A click on a time changes it as Centient's time field does: the time has
# two parts, hh and mm, and the one that takes the keys has a wash of the
# accent colour behind it. A digit takes the place of what the part holds,
# and the hours go on to the minutes when they can take no more digits. Two
# reels float under the time, one for the hours and one for the minutes,
# like the wheels of a phone's time picker. The mouse wheel, a drag, a click
# or the arrow keys turn a reel. A reel that a drag lets go at speed glides
# on, slows, and lands on an entry, and the time at the lens in its middle is
# the time of the row. The hours of the row follow as the reels turn, and
# the line is written once, when you leave the time. The field of a name offers the people that the log has, and the
# contacts of the page's `contact` blocks. A `chart` block under a log draws
# the hours of each task.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe reuse! window_of focus with_theme handled draw ui rect popup! close_popup! ishovered cursor redraw_in! placed! TextInput Icon click_starts! click_ends! show_tooltip! hide_tooltip! MouseScroll
@use "../html" escape
@use "../html_runtime" wrap_live
@use "../markdown" words fence_lang
@use "./sheet" parts shown
@use "./schedule" => Schedules
@use "./timelog" => Timelogs
@use "./contact" => Contacts
@use "./linkcard_view" shortened
@use Colors: @colorant_str, RGBA
@use Dates: Dates
@use "../base" exports...
@use "./sketch_view" exports...
@use "./csv_view" exports...
@use "./schedule_view" exports...

export TIME_KEY, TimeField, TimeReels, ReelArea, time_field, cell_field, open_time!, turn!, to_entry!, part_value, drop_cell!,
       ITEMS_KEY, LogTask, LogItems, LogItem, log_task, page_items, take_item!,
       TASKS_KEY, MOST_TASKS, LOG_ROW, LOG_NARROW, LOG_WHO, LOG_WRONG,
       TimelogView, LogCell, TaskOffers, TaskOffer, task_input, cell_input, log_fixed, write_log!, starts,
       clock!, cell_words, settle_cell!, open_cell!, show_offers!, shut_offers!, take_offer!, log_narrow,
       log_pad, log_face, log_column, log_widths, log_names, log_noted, log_done, log_table, clock_button, page_people, on_task,
       timelog_html, hot_stretch, log_to_day

const TASKS_KEY = :timelog_tasks   # the key of the list of tasks, or of people, under a field
const ITEMS_KEY = :timelog_items   # the key of the list of the page's to-do items, under the button that chooses the log's task
const ITEMS_WIDE = 300px           # how wide that list is
const TIME_KEY = :timelog_time     # the key of the reels under a time that's being changed
const REELS_WIDE = 204px           # how wide the card of the reels is
const REEL_HIGH = 148px            # how tall a reel is
const REEL_ROW = 30.0              # px from the time at the lens to the one above it
const REEL_TURN = 0.42             # the angle between two entries of a reel, in radians
const REEL_TEXT = 19.0             # px: the size of the digits at the lens
const REEL_SLOW = 3.5              # how fast a reel that's let go loses its speed: a flick of 7 entries a second goes 2 entries on
const REEL_FAST = 60.0             # the most entries a second that a flick gives a reel
const MOST_TASKS = 6               # the rows that the list shows before it scrolls
const LOG_ROW = 28px               # how tall a row of the log is
const LOG_NARROW = 470px           # a log that's narrower than this has each day on a line of its own, and no column for the day
const LOG_WHO = (190px, 96px)      # the widest that the column of names is: in a log, and in a narrow one
const LOG_WRONG = colorant"rgb(214,69,65)"   # the line under a time or a name that's being changed and can't be read
push!(BLOCK_ICONS, "stopwatch", "play-fill", "stop-fill", "check", "chevron-right", "chevron-down")

"What a `timelog` block shows: a row for each stretch of work, the total, and a field and a button that start the clock"
@def mutable struct TimelogView <: SemanticUI
  n::Int = 0                               # its place among the page's time logs
  first::Int = 0                           # the lines of its block, when the page was last laid out
  last::Int = 0
  data::Timelogs.Log = Timelogs.Log()
  lines::Vector{String} = String[]         # the lines that `data` was read from
  parts::Dict{Any,Any} = Dict{Any,Any}()   # its fields, its button and its cells, kept between frames
  editing::Any = nothing                   # the cell that's being changed where it is: its row, and :who, :from, :to or :task
  wrong::Bool = false                      # what's typed there isn't a time, or isn't a name that a line can hold
  offers::Vector{String} = String[]        # the tasks, or the people, that the list under a field offers
  pick::Int = 0                            # the one of them that Return takes, or 0 for none
  asked::Any = nothing                     # what the offers are for: :input for the field at the top, or the cell that's being changed
  typed::Any = nothing                     # what the offers were last worked out for, or nothing while no field of the log has the keyboard
  minute::Int = -1                         # the minute that the page's charts last drew a running log for
  open::Bool = false                       # a log whose task is done shows its rows, and not only the summary
end

"A name, a time or a task of a row. A click lets you change it where it is."
@def mutable struct LogCell <: SemanticUI
  of::Any = nothing
  i::Int = 0
  part::Symbol = :task
  wide::typeof(1px) = 0px   # how wide its column is
end
"The list of tasks, or of people, that floats under a field of a log"
@def mutable struct TaskOffers <: SemanticUI
  of::Any = nothing
  side::Symbol = :bottom   # the side of the field that it's on
  pick::Int = 0            # the row that was picked when it was last drawn. A row that the keys pick is brought in sight.
end
"A row of that list: a task that the log has, or a person"
@def mutable struct TaskOffer <: SemanticUI
  of::Any = nothing
  k::Int = 0
end
"""
What takes the place of a time of a row while you change it: its hours and
its minutes, as two parts. The part at `at` takes the keys. A digit goes
into it, and the arrow keys turn its reel.
"""
@def mutable struct TimeField <: SemanticUI
  of::Any = nothing
  i::Int = 0                # the row
  part::Symbol = :from      # :from or :to
  hour::String = ""         # the digits of each part, as far as they're typed
  minute::String = ""
  at::Symbol = :hour        # the part that takes the keys: :hour or :minute
  fresh::Bool = true        # the next digit takes the place of what that part holds
  before::Any = nothing     # the time that the row had when the field opened, or nothing for a row that ran
end
"The card that floats under such a field: the row's two times and its hours, and the reels under them"
@def mutable struct TimeReels <: SemanticUI
  of::Any = nothing         # the field
  side::Symbol = :bottom    # the side of the time that it's on
end
"""
The two reels of that card: the hours at the left, and the minutes. Each
turns until the part of the field that it's for is at the lens.
"""
@def mutable struct ReelArea <: SemanticUI
  of::Any = nothing                           # the field
  hour::Float64 = 0.0                         # the entry of each reel that's at the lens now. It's between two while the reel turns.
  minute::Float64 = 0.0
  stepped::Float64 = 0.0                      # when the reels last turned
  rolled::Float64 = 0.0                       # how far the mouse wheel has turned a reel, short of a whole entry
  held::Any = nothing                         # while the mouse drags a reel: the reel, where the press was, and the reel's entry then
  dragged::Bool = false                       # the mouse has moved since the press, so the release isn't a click
  trail::Vector{Tuple{Float64,Float64}} = Tuple{Float64,Float64}[]   # when the drag was where, for the speed of a flick
  glides::Dict{Symbol,Any} = Dict{Symbol,Any}()   # for a reel that was let go at speed: where it lands, how fast it gets there, and the entry it last gave the field
end
"""
The button at the top of a log that chooses the to-do item that the log is
for. In a log that's for one, it's the item's name. A click drops the list
of the page's to-do items.
"""
@def mutable struct LogTask <: SemanticUI
  of::Any = nothing
  open::Bool = false          # its list shows
  room::typeof(1px) = 0px     # the most room that the name gets
end
"""
The list that floats under that button: the page's to-do items, and under
them "No task" when the log is for one. The arrows pick a row, and Return
or a click takes it. Esc, or a click somewhere else, closes it.
"""
@def mutable struct LogItems <: SemanticUI
  button::Any = nothing
  side::Symbol = :bottom               # the side of the button that it's on
  pick::Int = 1                        # the row that Return takes
  seen::Int = 0                        # the row that was picked when it was last drawn. A row that the keys pick is brought in sight.
  names::Vector{String} = String[]     # the to-do items, in the order of the page
  done::Vector{Bool} = Bool[]          # true for each that's ticked
  rows::Vector{Any} = Any[]            # its rows, kept between frames
  scroll::Any = nothing                # what scrolls a long list
end
"A row of that list: a to-do item, or \"No task\""
@def mutable struct LogItem <: SemanticUI
  menu::Any = nothing
  k::Int = 0
end

"The field at the top of a log. It holds the task that Start starts."
task_input(v::TimelogView) = block_part!(v, :input) do
  TextInput(placeholder="What are you working on?", font_family=SANS, font_size=13px,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"The field that takes the place of a time or a task while you change it"
cell_input(v::TimelogView) = block_part!(v, :edit) do
  TextInput(placeholder="", font_family=SHEET_FONT, font_size=CELL_TEXT,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

reread!(v::TimelogView, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  v.data = Timelogs.timelog(lines)
  # The row of the cell that's being changed can go, as when ⌘Z takes its line back
  v.editing === nothing || Timelogs.stretch(v.data, v.editing[1]) !== nothing || (v.editing = nothing)
  # A time that was being changed belongs to the lines as they were
  v.editing !== nothing && v.editing[2] in (:from, :to) && (v.editing = nothing; shut_reels!(v))
  v
end

"True when the page can't be changed, so the log can't be"
log_fixed(v::TimelogView) = (b = editor(v).buf; readonly(b) || b.fixed)

"Write the log into the lines of its block"
write_log!(v::TimelogView) = write_block!(v, TIMELOG, Timelogs.written(v.data))

"True when the button starts the clock: no line runs, or the field holds a task to change to. A log that's for one task has no field."
starts(v::TimelogView) = Timelogs.running(v.data) === nothing || (isempty(v.data.task) && !isempty(strip(task_input(v).text)))

"What the button does: it starts the clock on the task in the field, or it stops the line that runs"
clock!(v::TimelogView) = begin
  log_fixed(v) && return handled
  input = task_input(v)
  at = Timelogs.now()
  starts(v) ? Timelogs.start!(v.data, input.text, at) : Timelogs.stop!(v.data, at)
  input.text = ""
  input.anchor = input.cursor = 0
  shut_offers!(v)
  write_log!(v)
  handled
end

# A click on the button gives the keyboard back to the page, if the field had it
act!(v::TimelogView, action, w) = begin
  action == :clock && clock!(v)
  action == :fold && (v.open = !v.open; redraw_in!(v, 0))
  w.focus === task_input(v) && focus(editor(v))
  handled
end

"The words of a part of the stretch `s`: a time as its line has it, its task, or the name of who did it"
cell_words(s::Timelogs.Stretch, part::Symbol) =
  part == :task ? s.task : part == :who ? s.who : part == :from ? Timelogs.hhmm(s.from) : s.to === nothing ? "" : Timelogs.hhmm(s.to)

"""
Write what the field in a row holds into its line, and take the field away.
It gives false, and the field stays, when a time can't be read, or when a
line can't hold the name.
"""
settle_cell!(v::TimelogView) = begin
  v.editing === nothing && return true
  i, part = v.editing
  if part in (:from, :to)
    settle_time!(v) || (v.wrong = true; return false)
    shut_reels!(v)
    v.editing, v.wrong = nothing, false
    return true
  end
  s = Timelogs.stretch(v.data, i)
  text = cell_input(v).text
  if s !== nothing && !log_fixed(v) && strip(text) != cell_words(s, part)
    Timelogs.set!(v.data, i, part, text) || (v.wrong = true; return false)
    write_log!(v)
  end
  v.editing, v.wrong = nothing, false
  v.asked == :input || shut_offers!(v)
  true
end

"""
Leave the cell that's being changed as it was. A time that the reels had
turned goes back to the time of the line.
"""
drop_cell!(v::TimelogView) = begin
  if v.editing !== nothing && v.editing[2] in (:from, :to)
    put_back!(time_field(v))
    shut_reels!(v)
  end
  v.editing, v.wrong = nothing, false
  nothing
end

"The field that has the keyboard while a cell of the log `v` is changed: the one for a time, or the one for words"
cell_field(v::TimelogView) = v.editing !== nothing && v.editing[2] in (:from, :to) ? time_field(v) : cell_input(v)

"""
Put a field in the place of the cell `c`, with the cell's words in it and
selected. A time gets its two parts, and `at` is the one that takes the keys.
"""
open_cell!(c::LogCell, at::Symbol=:hour) = begin
  v = c.of
  log_fixed(v) && return handled
  settle_cell!(v) || drop_cell!(v)   # another cell that was being changed is written first
  s = Timelogs.stretch(v.data, c.i)
  s === nothing && return handled
  c.part in (:from, :to) && return open_time!(v, c.i, c.part, at)
  input = cell_input(v)
  input.color = colours.ink
  input.text = cell_words(s, c.part)
  input.anchor, input.cursor = 0, length(input.text)
  v.editing, v.wrong = (c.i, c.part), false
  focus(input)
  handled
end

"The field that the list of the log `v` is under: the one at the top, or the one in a row"
asked_input(v::TimelogView) = v.asked == :input ? task_input(v) : cell_input(v)

"Show the list of what the log `v` offers, under the field that it's for"
show_offers!(v::TimelogView, w) = begin
  list = TaskOffers(of=v)
  v.parts[:offers] = list
  input = asked_input(v)
  r = rect(input)
  wide = v.asked == :input ? max(220px, r === nothing ? 0px : r.width + 16px) : 220px
  # Under the field of a row, the words of the list start where the words of the row start
  under = v.asked == :input || r === nothing ? input : (r.left - 15px, r.top, wide, r.height)
  # The keys stay with the field, and a click outside the list is the app's, as it is with no list
  popup!(w, list, anchor=under, placement=:bottom, gap=9px, width=wide, key=TASKS_KEY, modal=false,
         onclose=() -> (v.offers = String[]; v.pick = 0), theme=component_theme(editor(v).zoom))
end

"Take the list away. It comes back when what's in the field changes."
shut_offers!(v::TimelogView) = begin
  v.offers, v.pick = String[], 0
  w = window_of(v)
  w === nothing || close_popup!(w, TASKS_KEY)
  handled
end

"""
Take row `k` of the list. In the field at the top, the task goes in the field
with the caret after it, and Start, or Return, then starts it. In a row, it's
written into the line at once.
"""
take_offer!(v::TimelogView, k::Int) = begin
  if v.asked == :input
    input = task_input(v)
    k in eachindex(v.offers) && (input.text = v.offers[k]; input.anchor = input.cursor = length(input.text))
    v.typed = (:input, input.text)
    focus(input)
    return shut_offers!(v)
  end
  if v.asked isa Tuple && k in eachindex(v.offers) && !log_fixed(v)
    i, part = v.asked
    Timelogs.set!(v.data, i, part, v.offers[k]) && write_log!(v)
  end
  v.editing, v.wrong = nothing, false
  shut_offers!(v)
  focus(editor(v))
  handled
end

"""
The names of the contacts in the `contact` blocks of the page `e`, in the
order of the page. A field for who did a stretch of work offers them.
"""
page_people(e) = begin
  b = e.buf
  get!(e.flows, (:log_people, b.path, b.version)) do
    out, lines, i = String[], b.lines, 1
    while i <= length(lines)
      t = lstrip(lines[i])
      i += 1
      (startswith(t, "```") && lowercase(fence_lang(t)) == Contacts.CONTACT) || continue
      j = something(findnext(l -> startswith(lstrip(l), "```"), lines, i), length(lines) + 1)
      for c in Contacts.contacts(lines[i:j-1])
        name = Contacts.title(c)
        isempty(name) || name in out || push!(out, name)
      end
      i = j + 1
    end
    out
  end::Vector{String}
end

"""
What the log `v` offers for the field that has the keyboard, as what it's for
and the list: the tasks that have what's typed in the field at the top, or
in the task of a row, and the people for the name of a row. The name of a row
offers everyone when its field opens, with its words selected. Its task
offers nothing until something is typed, so that the list doesn't cover the
rows under it at each click.
"""
log_offers(v::TimelogView, w) = begin
  w === nothing && return (nothing, nothing, String[])
  if w.focus === task_input(v)
    text = task_input(v).text
    return (:input, (:input, text), Timelogs.offered(v.data, text, open_items(v)))
  end
  (v.editing !== nothing && w.focus === cell_input(v)) || return (nothing, nothing, String[])
  input, (_, part) = cell_input(v), v.editing
  whole = !isempty(input.text) && minmax(input.anchor, input.cursor) == (0, length(input.text))
  key = (v.editing, input.text, whole)
  part == :who && return (v.editing, key, Timelogs.offered_people(v.data, page_people(editor(v)), whole ? "" : input.text))
  part == :task && !whole && isempty(v.data.task) && return (v.editing, key, Timelogs.offered(v.data, input.text, open_items(v)))
  (v.editing, key, String[])
end

"""
The to-do items of the page of the log `v`, as their names and whether each
is ticked on the page's day. An item shows once, however many have its name.
"""
page_items(v::TimelogView) = begin
  e = editor(v)
  names, done = String[], Bool[]
  for t in page_todos(e)
    name = Timelogs.tidy(t.name)
    (isempty(name) || any(n -> plain_name(n) == plain_name(name), names)) && continue
    push!(names, name)
    push!(done, something(ticked_then(e, t.line), t.done))
  end
  (names, done)
end

"The to-do items of the page that aren't ticked. A field for a task offers them."
open_items(v::TimelogView) = ((names, done) = page_items(v); names[.!done])

"The button of the log `v` that chooses its task. The name of a task gets `room` at most."
log_task(v::TimelogView, room=0px) = begin
  b = block_part!(() -> LogTask(of=v), v, :task)
  b.room = room
  b
end

describe(b::LogTask) = begin
  v = b.of
  task, fixed = v.data.task, log_fixed(v)
  back = b.open ? colours.active : ishovered(b) && !fixed ? colours.hover : clear
  arrow = fixed ? () : (Icon("chevron-down", size=9px, color=colours.dim),)
  # A log that's for no task has a small button beside its field
  isempty(task) && return Row(height(26px), padding(7px, 0px), child_gap=4px, radius(6px), Alignment.Center, name="Task", background(back),
                             Icon("list-check", size=14px, color=colours.dim), arrow...)
  Row(height(26px), padding(6px, 0px), child_gap=6px, radius(6px), Alignment.Center, name="Task", background(back),
      Box(label(elide(task, 13px, max(b.room - 27px, 40px), weight="Semibold"), 13px, weight="Semibold")), arrow...)
end

cursor(b::LogTask) = log_fixed(b.of) ? :arrow : :hand
onmouse(b::LogTask, ev::MouseMove) = b.open || log_fixed(b.of) ? nothing :
  show_tooltip!(ev.window, tip_label(isempty(b.of.data.task) ? "Choose the to-do item that this log is for" : "Choose another to-do item"), b,
                placement=:bottom, gap=6px)
onkey(b::LogTask, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::LogTask, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  v = b.of
  log_fixed(v) && return handled
  hide_tooltip!(ev.window)
  shut_offers!(v)
  names, done = page_items(v)
  pick = something(findfirst(n -> plain_name(n) == plain_name(v.data.task), names), 1)
  b.open = true
  menu = v.parts[:items] = LogItems(button=b, pick=pick, names=names, done=done)
  # The list starts under the name of a task. Under the small button at the right, it ends under it.
  popup!(ev.window, menu, anchor=b, placement=isempty(v.data.task) ? :below_end : :below, gap=9px, width=ITEMS_WIDE, key=ITEMS_KEY,
         onclose=() -> (b.open = false), theme=component_theme(editor(v).zoom))
  handled
end

"How many rows the list `m` has: the to-do items, and \"No task\" when the log is for one"
item_count(m::LogItems) = length(m.names) + (isempty(m.button.of.data.task) ? 0 : 1)

"""
Take row `k` of the list `m`: the log is then for that to-do item. The last
row of a log that's for an item is \"No task\": the log then has a task on
each line again.
"""
take_item!(m::LogItems, k::Int, w) = begin
  v = m.button.of
  close_popup!(w, ITEMS_KEY)
  m.button.open = false
  (log_fixed(v) || !(k in 1:item_count(m))) && return handled
  task = k <= length(m.names) ? m.names[k] : ""
  plain_name(task) == plain_name(v.data.task) && return handled
  Timelogs.assign!(v.data, task)
  input = task_input(v)
  input.text = ""
  input.anchor = input.cursor = 0
  v.open = false
  write_log!(v)
  handled
end

describe(m::LogItems) = begin
  c = found_colours()
  n = item_count(m)
  length(m.rows) == n || (m.rows = Any[LogItem(menu=m, k=k) for k in 1:n])
  box(body) = Box(width(grow=grow), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line),
                  shadow(0, 6, 16, c.shade), name="To-do items", body)
  n == 0 && return box(Row(width(grow=grow), height(FLOAT_ROW), padding(8px, 0px), Alignment.Center,
                           label("This page has no to-do items", 12px, color=c.dim)))
  m.scroll === nothing && (m.scroll = Scroll(width(grow=grow)))
  # Half a row at the bottom says that the list goes on
  most = 2MOST_TASKS
  m.scroll.height = height(n <= most ? n * FLOAT_ROW : most * FLOAT_ROW - FLOAT_ROW / 2)
  m.seen == m.pick || (m.seen = m.pick; scroll_into_view!(m.scroll, FLOAT_ROW * (m.pick - 1), FLOAT_ROW * m.pick))
  box(reuse!(m.scroll, Column(width(grow=grow), Alignment.Start, m.rows...)))
end

placed!(m::LogItems, side) = (m.side = side; nothing)
draw(ctx, size, ui::ConcreteRect, m::LogItems) = caret(ctx, ui, m.side, rect(m.button))

onkey(m::LogItems, ev::KeyPress{Keys.down}) = unmodified(ev) ? (m.pick = min(m.pick + 1, max(1, item_count(m))); handled) : nothing
onkey(m::LogItems, ev::KeyPress{Keys.up}) = unmodified(ev) ? (m.pick = max(m.pick - 1, 1); handled) : nothing
onkey(m::LogItems, ev::KeyPress{Keys.enter}) = unmodified(ev) ? take_item!(m, m.pick, ev.window) : nothing

describe(r::LogItem) = begin
  m = r.menu
  r.k <= item_count(m) || return Box(height(0px))
  # A to-do item that's ticked has its tick. The one that the log is for is in bold.
  r.k > length(m.names) && return float_row("No task", picked=m.pick == r.k, icon="x-lg")
  name = m.names[r.k]
  float_row(name, picked=m.pick == r.k, on=plain_name(name) == plain_name(m.button.of.data.task),
            icon=m.done[r.k] ? "check2-square" : "square")
end

cursor(::LogItem) = :hand
onkey(r::LogItem, ev::KeyPress{Keys.mouse_left}) = take_item!(r.menu, r.k, ev.window)
# The mouse picks the row that it's over, as the arrow keys do. It's in sight already, so the list doesn't scroll to it.
onmouse(r::LogItem, ::MouseMove) = (m = r.menu; m.pick = m.seen = r.k; handled)

# --- a time of a row, while it's changed ----------------------------------------------------

"The field for a time of a row of the log `v`"
time_field(v::TimelogView) = block_part!(() -> TimeField(of=v), v, :time)

# The card of the reels is no part of the log's own tree, as no list that floats is. What the mouse does on it then
# stays there: a press on a reel doesn't select the log's block, and a drag over the card doesn't select the page's text.
"The reels of the log `v`"
reel_area(v::TimelogView) = get!(() -> ReelArea(of=time_field(v)), v.parts, :reel_area)

"`n` as two digits"
two(n::Integer) = lpad(n, 2, '0')

"""
The number of the part `what` of the field `f`, :hour or :minute. A part
with no digits has the number of the time that the row had. A row that runs
has no stop time, so its reels start at the time now.
"""
part_value(f::TimeField, what::Symbol) = begin
  digits = what == :hour ? f.hour : f.minute
  isempty(digits) || return parse(Int, digits)
  t = something(f.before, Dates.Time(Timelogs.now()))
  what == :hour ? Dates.hour(t) : Dates.minute(t)
end

"""
Give the row the time that the field `f` holds, when both of its parts are
whole. Until then the row has the time that it had. The row's hours show
the change at once, and the line is written when the field goes.
"""
live!(f::TimeField) = begin
  s = Timelogs.stretch(f.of.data, f.i)
  s === nothing && return nothing
  t = length(f.hour) == 2 && length(f.minute) == 2 ? Dates.Time(parse(Int, f.hour), parse(Int, f.minute)) : f.before
  f.part == :from ? (t === nothing || (s.from = t)) : (s.to = t)
  nothing
end

"Give the row the time that it had when the field `f` opened"
put_back!(f::TimeField) = begin
  s = Timelogs.stretch(f.of.data, f.i)
  s === nothing && return nothing
  f.part == :from ? (f.before === nothing || (s.from = f.before)) : (s.to = f.before)
  nothing
end

"""
Put the field for a time in the place of the time `part` of row `i`, with
the keys at its part `at`, and float the reels under it.
"""
open_time!(v::TimelogView, i::Int, part::Symbol, at::Symbol=:hour) = begin
  s = Timelogs.stretch(v.data, i)
  s === nothing && return handled
  f = time_field(v)
  t = part == :from ? s.from : s.to
  f.i, f.part, f.before, f.at, f.fresh = i, part, t, at, true
  f.hour, f.minute = t === nothing ? ("", "") : (two(Dates.hour(t)), two(Dates.minute(t)))
  v.editing, v.wrong = (i, part), false
  focus(f)
  # The reels start with that time at the lens, with no turn
  a = reel_area(v)
  a.of, a.hour, a.minute, a.held, a.rolled = f, Float64(part_value(f, :hour)), Float64(part_value(f, :minute)), nothing, 0.0
  empty!(a.glides)
  w = window_of(v)
  w === nothing && return handled
  reels = get!(() -> TimeReels(of=f), v.parts, :reels)
  # The reels go where the field goes. The keys stay with the field, and a click outside the reels is the app's.
  popup!(w, reels, anchor=f, placement=:bottom, gap=9px, width=REELS_WIDE, key=TIME_KEY, modal=false, theme=component_theme(editor(v).zoom))
  handled
end

"Take the reels away"
shut_reels!(v::TimelogView) = (w = window_of(v); w === nothing || close_popup!(w, TIME_KEY); nothing)

"""
Write the time that the field of the log `v` holds into its line. Hours with
no minutes are on the hour. A stop time with no digits makes the row run
again, if no other row runs. It gives false when the field holds minutes and
no hours, or when the row can't run again.
"""
settle_time!(v::TimelogView) = begin
  f = time_field(v)
  s = Timelogs.stretch(v.data, f.i)
  s === nothing && return true
  log_fixed(v) && (put_back!(f); return true)
  if isempty(f.hour) && isempty(f.minute)
    put_back!(f)
    f.part == :to && f.before !== nothing && !Timelogs.set!(v.data, f.i, :to, "") && return false
  elseif isempty(f.hour)
    return false
  else
    f.hour, f.minute = two(parse(Int, f.hour)), isempty(f.minute) ? "00" : two(parse(Int, f.minute))
    live!(f)
  end
  (f.part == :from ? s.from : s.to) == f.before || write_log!(v)
  true
end

"""
Turn the reel `what` of the field `f` by `n` entries. After the last entry
comes the first. A field with no digits gets a whole time: the other part
is the one that the row had, or of the time now.
"""
turn!(f::TimeField, what::Symbol, n::Integer) = to_entry!(f, what, part_value(f, what) + n)

"Put entry `n` of the reel `what` at the lens: an hour from 0 to 23, or a minute from 0 to 59"
to_entry!(f::TimeField, what::Symbol, n::Integer) = begin
  say_entry!(f, what, n)
  f.at, f.fresh = what, true
  redraw_in!(f, 0)
  handled
end

"Give the part `what` of the field `f` entry `n` of its reel, and the row that time. The keys stay where they are."
say_entry!(f::TimeField, what::Symbol, n::Integer) = begin
  hour, minute = part_value(f, :hour), part_value(f, :minute)
  what == :hour ? (hour = mod(n, 24)) : (minute = mod(n, 60))
  f.hour, f.minute = two(hour), two(minute)
  live!(f)
  nothing
end

"""
A digit that's typed goes into the part of the field `f` that takes the
keys. It takes the place of what the part held, and the next one goes after
it. Hours that can take no more digits, like 14 or 7, give the keys to the
minutes.
"""
put_digit!(f::TimeField, ch::Char) = begin
  old = f.at == :hour ? f.hour : f.minute
  digits = f.fresh || length(old) >= 2 ? string(ch) : old * ch
  n = parse(Int, digits)
  f.fresh = false
  if f.at == :hour
    whole = length(digits) == 2 || n >= 3
    f.hour = whole ? two(min(n, 23)) : digits
    whole && ((f.at, f.fresh) = (:minute, true))
  else
    whole = length(digits) == 2 || n >= 6
    f.minute = whole ? two(min(n, 59)) : digits
    whole && (f.fresh = true)
  end
  live!(f)
  handled
end

ontype(f::TimeField, ev::Typed) = begin
  ch = first(string(ev.char))
  isdigit(ch) && return put_digit!(f, ch)
  # A colon after the hours goes on to the minutes
  if ch in (':', '.', ' ') && f.at == :hour && !isempty(f.hour)
    f.hour = two(parse(Int, f.hour))
    f.at, f.fresh = :minute, true
    live!(f)
  end
  handled
end

"""
Give the keys to the part before or after the one that has them, with `way`
-1 or 1. Past the minutes of a start time is the stop time of the row, and
before the hours of a stop time is the start time. It gives false at the
two ends of the row.
"""
move_part!(f::TimeField, way::Int) = begin
  v = f.of
  if way > 0 && f.at == :hour
    isempty(f.hour) || (f.hour = two(parse(Int, f.hour)))
    f.at, f.fresh = :minute, true
    live!(f)
    return true
  elseif way < 0 && f.at == :minute
    f.at, f.fresh = :hour, true
    return true
  end
  (way > 0 ? f.part == :from : f.part == :to) || return false
  i = f.i
  settle_cell!(v) || return true
  open_time!(v, i, way > 0 ? :to : :from, way > 0 ? :hour : :minute)
  true
end

# The reels show the time before above the lens, so ↑ goes to the time before, and ↓ to the time after.
# Page Up and Page Down go 3 hours or 15 minutes, and Home and End go to the first and the last entry.
onkey(f::TimeField, ev::KeyPress{Keys.up}) = unmodified(ev) ? turn!(f, f.at, -1) : nothing
onkey(f::TimeField, ev::KeyPress{Keys.down}) = unmodified(ev) ? turn!(f, f.at, 1) : nothing
onkey(f::TimeField, ev::KeyPress{Keys.pageup}) = unmodified(ev) ? turn!(f, f.at, f.at == :hour ? -3 : -15) : nothing
onkey(f::TimeField, ev::KeyPress{Keys.pagedown}) = unmodified(ev) ? turn!(f, f.at, f.at == :hour ? 3 : 15) : nothing
onkey(f::TimeField, ev::KeyPress{Keys.home}) = unmodified(ev) ? to_entry!(f, f.at, 0) : nothing
onkey(f::TimeField, ev::KeyPress{Keys._end}) = unmodified(ev) ? to_entry!(f, f.at, f.at == :hour ? 23 : 59) : nothing
onkey(f::TimeField, ev::KeyPress{Keys.left}) = unmodified(ev) ? (move_part!(f, -1); handled) : nothing
onkey(f::TimeField, ev::KeyPress{Keys.right}) = unmodified(ev) ? (move_part!(f, 1); handled) : nothing
# Tab goes on as → does, and past the stop time it writes the time and gives the keyboard back to the page
onkey(f::TimeField, ev::KeyPress{Keys.tab}) = begin
  way = unmodified(ev) ? 1 : only_held(ev, Keys.shft) ? -1 : 0
  way == 0 && return nothing
  v = f.of
  move_part!(f, way) || (settle_cell!(v) && focus(editor(v)))
  handled
end
# Backspace empties the part, and in minutes that are empty it goes back to the hours
onkey(f::TimeField, ev::KeyPress{K}) where K = time_field_key!(f, ev.window, K)

time_field_key!(f::TimeField, w, K::Keys) = begin
  unmodified(w) || return nothing
  if K in (Keys.backspace, Keys.delete)
    if !isempty(f.at == :hour ? f.hour : f.minute)
      f.at == :hour ? (f.hour = "") : (f.minute = "")
      f.fresh = true
    elseif f.at == :minute
      f.at, f.fresh = :hour, true
    end
    live!(f)
  end
  # Any other key alone does nothing here, so that it does nothing to the page's text
  handled
end
onkey(f::TimeField, ev::KeyPress{Keys.enter}) = unmodified(ev) ? (v = f.of; settle_cell!(v) && focus(editor(v)); handled) : nothing
onkey(f::TimeField, ev::KeyPress{Keys.escape}) = unmodified(ev) ? (v = f.of; drop_cell!(v); focus(editor(v)); handled) : nothing
# A click on a part of the time gives it the keys
onkey(f::TimeField, ev::KeyPress{Keys.mouse_left}) = begin
  r = rect(f)
  x = r === nothing ? 0.0 : num(ev.window.mouse[1] - r.left) - 2
  to = x < 2.5 * num(measure(log_face(), "0")) ? :hour : :minute
  to == :minute && f.at == :hour && !isempty(f.hour) && (f.hour = two(parse(Int, f.hour)))
  f.at, f.fresh = to, true
  live!(f)
  handled
end

cursor(::TimeField) = :arrow

describe(f::TimeField) = begin
  v = f.of
  plain, faint, dim = log_face(), log_face(colours.faint), log_face(colours.dim)
  char = measure(plain, "0")
  w = window_of(f)
  typing = w !== nothing && w.focus === f
  part(digits, hint) = Box(cell_label(isempty(digits) ? hint : rpad(digits, 2), isempty(digits) ? faint : plain))
  # The wash is behind the part that takes the keys, and there's no caret
  wash = Row(height(18px), Alignment.Center, Box(width(f.at == :hour ? 0px : 3char)),
             Box(width(2char + 4px), height(18px), radius(3px), background(typing ? RGBA(colours.accent, 0.25) : clear)))
  digits = Row(height(18px), Alignment.Center, Box(width(2px)), part(f.hour, "hh"), Box(cell_label(":", dim)), part(f.minute, "mm"))
  field = Stack(Alignment.Start, wash, digits)
  # Minutes with no hours aren't a time
  v.wrong ? Box(border(1px, :solid, LOG_WRONG)[:bottom], name="Time", field) : Box(name="Time", field)
end

describe(l::TimeReels) = begin
  f = l.of
  v = f.of
  c = found_colours()
  s = Timelogs.stretch(v.data, f.i)
  s === nothing && return Box(width(0px))
  at = Timelogs.now()
  runs = Timelogs.running(v.data) == f.i
  # Over the reels: the row's two times, with the one that the reels turn in bold, and the hours that they make
  to = s.to === nothing ? (runs ? "now" : "–") : Timelogs.hhmm(s.to)
  hours = s.to === nothing && !runs ? "" : Timelogs.hours(Timelogs.counted(v.data, f.i, at))
  word(text, on) = Box(label(text, 12px, color=on ? c.ink : c.dim, weight=on ? "Semibold" : ""))
  top = Row(width(grow=grow), height(24px), padding(8px, 0px), child_gap=5px, Alignment.Center, name="Times",
            word(Timelogs.hhmm(s.from), f.part == :from), word("–", false), word(to, f.part == :to),
            Box(width(grow=grow)), Box(label(hours, 12px, color=c.dim)))
  Box(width(grow=grow), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line),
      shadow(0, 6, 16, c.shade), name="Time reels",
    Column(width(grow=grow), Alignment.Start, top, reel_area(v)))
end

# The card takes what the mouse does on it beside the reels, so that a drag from a reel over the times does nothing more
onmouse(::TimeReels, ::MouseMove) = handled
onscroll(::TimeReels, ::MouseScroll) = handled
onkey(::TimeReels, ::Union{KeyPress{Keys.mouse_left},KeyRelease{Keys.mouse_left}}) = handled

placed!(l::TimeReels, side) = (l.side = side; nothing)
draw(ctx, size, ui::ConcreteRect, l::TimeReels) = caret(ctx, ui, l.side, rect(l.of))

"""
Turn each reel of `a` for the time since it last turned. A reel goes the
short way to the entry that its part of the field has: from 23 to 00 is one
entry on. A reel that was let go at speed glides on to where its speed takes
it, and gives the field each entry that passes the lens. The reel that the
mouse holds stays with the mouse. It gives true while a reel still turns.
"""
spin!(a::ReelArea) = begin
  f = a.of
  now = time()
  dt = clamp(now - a.stepped, 0.0, 0.05)
  a.stepped = now
  turns = false
  for (what, most) in ((:hour, 24), (:minute, 60))
    a.held !== nothing && a.held[1] == what && continue
    at = getfield(a, what)
    glide = get(a.glides, what, nothing)
    # A key or a digit that changes the part ends the glide
    glide !== nothing && part_value(f, what) != glide.said && (delete!(a.glides, what); glide = nothing)
    gap = glide === nothing ? mod(part_value(f, what) - at + most / 2, most) - most / 2 : glide.to - at
    if abs(gap) < 0.01
      at = glide === nothing ? Float64(part_value(f, what)) : mod(glide.to, most)
      glide === nothing || (say_entry!(f, what, round(Int, at)); delete!(a.glides, what))
    else
      # A glide loses its speed at its own rate. In the last half entry that rate grows little by little to the
      # rate of any turn, so the reel settles soon and its speed has no jump.
      rate = glide === nothing ? 18.0 : glide.rate + (18.0 - glide.rate) * (1 - min(1.0, 2abs(gap)))^2
      at += gap * (1 - exp(-rate * dt))
      turns = true
      if glide !== nothing
        entry = mod(round(Int, at), most)
        entry == glide.said || (say_entry!(f, what, entry); a.glides[what] = (to=glide.to, rate=glide.rate, said=entry))
      end
    end
    setfield!(a, what, at)
  end
  turns
end

"""
How fast the mouse turned the reel when it let go, in entries a second. A
mouse that stopped before it let go gives the reel no speed.
"""
flick(a::ReelArea, now::Float64) = begin
  isempty(a.trail) && return 0.0
  last_t, last_at = a.trail[end]
  now - last_t > 0.08 && return 0.0
  k = something(findfirst(p -> p[1] >= last_t - 0.1, a.trail), length(a.trail))
  first_t, first_at = a.trail[k]
  last_t - first_t < 0.005 ? 0.0 : clamp((last_at - first_at) / (last_t - first_t), -REEL_FAST, REEL_FAST)
end

describe(a::ReelArea) = begin
  spin!(a) && redraw_in!(a, 0)
  Box(width(grow=grow), height(REEL_HIGH), name="Reels")
end

"The reel of `a` that the mouse is over, and the middle of the reels from top to bottom"
reel_under(a::ReelArea, w) = begin
  r = rect(a)
  r === nothing && return (:hour, 0.0)
  (num(w.mouse[1]) < num(r.left + r.width / 2) ? :hour : :minute, num(r.top + r.height / 2))
end

"""
Draw the two reels. Each is a drum: the entries get smaller and fainter
away from the lens in the middle, and closer together, as on a wheel that
turns away from you. The entry at the lens of the reel that takes the keys
is in the accent colour.
"""
draw(ctx, size, ui::ConcreteRect, a::ReelArea) = begin
  f = a.of
  c = found_colours()
  left, top, wide, high = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  mid = top + high / 2
  round_box(ctx, left + 2, mid - 16, wide - 4, 32, 7; fill=c.pick)
  radius = REEL_ROW / sin(REEL_TURN)
  w = window_of(f)
  typing = w !== nothing && w.focus === f
  for (what, most, x) in ((:hour, 24, left + wide / 2 - 27), (:minute, 60, left + wide / 2 + 27))
    at = getfield(a, what)
    for n in floor(Int, at) - 3:floor(Int, at) + 4
      angle = (n - at) * REEL_TURN
      abs(angle) < 1.15 || continue
      near = cos(angle)
      big = REEL_TEXT * (0.5 + 0.5near)
      lens = abs(n - at) < 0.5
      alpha = lens ? 1.0 : clamp(1.15 * near^2.4, 0.0, 0.8)
      colour = lens && typing && f.at == what ? colours.accent : c.ink
      face = Face(SHEET_FONT, lens ? "Regular" : SHEET_WEIGHT, big * 1px, RGBA(colour, alpha), false)
      words = two(mod(n, most))
      write_ink(ctx, words, x - num(measure(face, words)) / 2, mid + radius * sin(angle) + 0.36big, face)
    end
  end
  dots = Face(SHEET_FONT, SHEET_WEIGHT, REEL_TEXT * 1px, c.dim, false)
  write_ink(ctx, ":", left + wide / 2 - num(measure(dots, ":")) / 2, mid + 0.33REEL_TEXT, dots)
end

cursor(::ReelArea) = :hand
# The mouse wheel turns the reel that the mouse is over: a row of the wheel for each entry
onscroll(a::ReelArea, ev::MouseScroll) = begin
  what, _ = reel_under(a, ev.window)
  a.rolled += num(ev.delta[2])
  n = trunc(Int, a.rolled)
  a.rolled -= n
  n == 0 || turn!(a.of, what, -n)
  handled
end
# A drag turns the reel with the mouse. A click on an entry brings it to the lens.
onkey(a::ReelArea, ev::KeyPress{Keys.mouse_left}) = begin
  what, _ = reel_under(a, ev.window)
  # A press catches a reel that glides, where it is
  delete!(a.glides, what)
  a.held, a.dragged = (what, num(ev.window.mouse[2]), getfield(a, what)), false
  empty!(a.trail)
  a.of.at, a.of.fresh = what, true
  handled
end
onmouse(a::ReelArea, ev::MouseMove) = begin
  a.held === nothing && return handled
  what, from, start = a.held
  moved = from - num(ev.window.mouse[2])
  abs(moved) > 3 && (a.dragged = true)
  a.dragged || return handled
  # The reel stays under the mouse, between two entries too, and the field has the entry that's nearest to the lens
  at = start + moved / REEL_ROW
  setfield!(a, what, at)
  push!(a.trail, (time(), at))
  length(a.trail) > 12 && popfirst!(a.trail)
  to_entry!(a.of, what, round(Int, at))
  handled
end
onkey(a::ReelArea, ev::KeyRelease{Keys.mouse_left}) = begin
  a.held === nothing && return handled
  what, _, _ = a.held
  dragged = a.dragged
  a.held, a.dragged = nothing, false
  if dragged
    # A reel that's let go at speed keeps it, loses it little by little, and lands on an entry
    at, speed = getfield(a, what), flick(a, time())
    to = round(at + speed / REEL_SLOW)
    abs(to - at) > 0.5 && (a.glides[what] = (to=to, rate=clamp(abs(speed / (to - at)), 2.0, 18.0), said=part_value(a.of, what)))
    a.stepped = time()
    redraw_in!(a, 0)
    return handled
  end
  _, mid = reel_under(a, ev.window)
  away = num(ev.window.mouse[2]) - mid
  # The entries are closer together away from the lens
  rows = abs(away) < 16 ? 0 : abs(away) < 43 ? 1 : abs(away) < 63 ? 2 : 3
  rows == 0 || turn!(a.of, what, rows * Int(sign(away)))
  handled
end

"""
What happens to a log in each frame, before the page is laid out. A click
somewhere else writes what the field in a row holds. The list under a field
gets the tasks, or the people, that have what's typed there, and goes when
the field loses the keyboard. A chart of a log that runs is drawn again each
minute.
"""
block_tick!(v::TimelogView) = begin
  w = window_of(v)
  v.editing !== nothing && (w === nothing || w.focus !== cell_field(v)) && (settle_cell!(v) || drop_cell!(v))
  asked, key, offers = log_offers(v, w)
  if asked === nothing
    v.typed === nothing || (v.typed = nothing; shut_offers!(v))
  elseif key != v.typed
    v.typed, v.asked = key, asked
    v.offers, v.pick = offers, 0
    isempty(v.offers) ? close_popup!(w, TASKS_KEY) : show_offers!(v, w)
  end
  if Timelogs.running(v.data) !== nothing && (minute = Dates.minute(Timelogs.now())) != v.minute
    v.minute = minute
    e = editor(v)
    delete!(e.flows, (:tables, e.buf.path, e.buf.version, table_reads[], sums_run[], page_day(e)))
    foreach(node -> node isa ChartView && (node.shown = nothing), values(e.nodes))
  end
  v
end

describe(o::TaskOffer) = begin
  v = o.of
  o.k <= length(v.offers) ? float_row(v.offers[o.k], picked=v.pick == o.k) : Box(height(0px))
end

cursor(::TaskOffer) = :hand
onkey(o::TaskOffer, ::KeyPress{Keys.mouse_left}) = take_offer!(o.of, o.k)
# The mouse picks the task that it's over, as the arrow keys do
onmouse(o::TaskOffer, ::MouseMove) = begin
  v = o.of
  v.pick = o.k
  list = get(v.parts, :offers, nothing)
  list === nothing || (list.pick = o.k)   # it's in sight already, so the list doesn't scroll to it
  handled
end

describe(l::TaskOffers) = begin
  v = l.of
  c = found_colours()
  n, high = length(v.offers), FLOAT_ROW
  scroll = get!(() -> Scroll(width(grow=grow)), v.parts, :offer_scroll)
  # Half a row at the bottom says that the list goes on
  scroll.height = height(n <= MOST_TASKS ? n * high : MOST_TASKS * high - high / 2)
  l.pick == v.pick || (l.pick = v.pick; v.pick > 0 && scroll_into_view!(scroll, high * (v.pick - 1), high * v.pick))
  Box(width(grow=grow), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line),
      shadow(0, 6, 16, c.shade), name=l.of.asked isa Tuple && l.of.asked[2] == :who ? "People" : "Tasks",
    reuse!(scroll, Column(width(grow=grow), Alignment.Start, [block_part!(() -> TaskOffer(of=v, k=k), v, (:offer, k)) for k in 1:n]...)))
end

placed!(l::TaskOffers, side) = (l.side = side; nothing)
draw(ctx, size, ui::ConcreteRect, l::TaskOffers) = caret(ctx, ui, l.side, rect(asked_input(l.of)))

# The keys that a field of the log has no use for come here. Return takes what's picked in the list under the
# field. With nothing picked, in the field of a row it writes what's typed there, and in the top field it does
# what the button does.
onkey(v::TimelogView, ev::KeyPress{Keys.enter}) = begin
  unmodified(ev) || return nothing
  w = ev.window
  if w.focus === cell_input(v)
    v.pick > 0 && return take_offer!(v, v.pick)
    settle_cell!(v) && focus(editor(v))
  elseif w.focus === task_input(v)
    v.pick > 0 && return take_offer!(v, v.pick)
    starts(v) && clock!(v)
    focus(editor(v))
  else
    return nothing
  end
  handled
end
# Esc leaves a row as it was. In the top field, it closes the list, and then gives the keyboard back to the page.
onkey(v::TimelogView, ev::KeyPress{Keys.escape}) = begin
  unmodified(ev) || return nothing
  w = ev.window
  if w.focus === cell_input(v)
    v.editing, v.wrong = nothing, false
    shut_offers!(v)
    focus(editor(v))
  elseif w.focus === task_input(v)
    isempty(v.offers) ? focus(editor(v)) : shut_offers!(v)
  else
    return nothing
  end
  handled
end
onkey(v::TimelogView, ev::KeyPress{Keys.down}) = unmodified(ev) ? (isempty(v.offers) ? nothing : (v.pick = min(v.pick + 1, length(v.offers)); handled)) : nothing
onkey(v::TimelogView, ev::KeyPress{Keys.up}) = unmodified(ev) ? (isempty(v.offers) ? nothing : (v.pick = max(v.pick - 1, 0); handled)) : nothing

"True when the log is too narrow for a column of days. Each day is then on a line of its own, over its rows."
log_narrow(v::TimelogView) = editor(v).width < LOG_NARROW

"The room on each side of the words of a cell of the log `v`. A narrow log has less."
log_pad(v::TimelogView) = log_narrow(v) ? 8px : CELL_PAD

"The font of a cell of a log, in `colour`: the font of every table of rows"
log_face(colour=colours.ink) = Face(SHEET_FONT, SHEET_WEIGHT, CELL_TEXT, colour, false)

"""
True when the log `v` shows a column for who did each stretch of work: when a
line has a name, or when the page can change, so that a name can be put in.
"""
log_names(v::TimelogView) = !log_fixed(v) || any(r -> r isa Timelogs.Stretch && !isempty(r.who), v.data.rows)

"""
How wide the columns of the log `v` are, as `(day, who, time, hours, task)`:
each is as wide as its words need, and the task has the room that's left.
`said` holds the hours that the rows and the total show. A column that the
log doesn't show is 0px wide.
"""
log_widths(v::TimelogView, said) = begin
  narrow, pad = log_narrow(v), log_pad(v)
  plain = log_face()
  need(words) = maximum((measure(plain, w) for w in words), init=0px) + 2pad
  day = narrow ? 0px : need(("Wed 30 Sep",))
  names = (r.who for r in v.data.rows if r isa Timelogs.Stretch)
  who = log_names(v) ? min(need(("Who", names...)), LOG_WHO[narrow ? 2 : 1]) : 0px
  time = need(("00:00",))
  hours = need(("Hours", said...))
  (day=day, who=who, time=time, hours=hours, task=max(editor(v).width - 2px - day - who - 2time - hours, 2pad))
end

"Words in a column of the log `v` that's `wide`, in `face`. With `right`, they're at the right of the column, as numbers are."
log_column(v::TimelogView, wide, words, face=log_face(); high=LOG_ROW, right=false) =
  Row(wide, height(high), padding(log_pad(v), 0px), Alignment.Center, clip=true, (right ? (Box(width(grow=grow)),) : ())..., Box(cell_label(words, face)))

describe(c::LogCell) = begin
  v = c.of
  s = Timelogs.stretch(v.data, c.i)
  s === nothing && return Box(width(0px))
  pad = log_pad(v)
  out = min(pad, 6px)   # how far the box behind the words, which shows under the mouse, goes past them
  cell(inner) = Row(c.part == :task ? width(grow=grow) : fixed(c.wide), height(LOG_ROW), padding(pad - out, 0px), Alignment.Center, inner)
  if v.editing == (c.i, c.part) && c.part in (:from, :to)
    # The digits of a time stay where they were. The wash behind the part that takes the keys goes 2px past them.
    return cell(Row(width(grow=grow), height(24px), padding(out - 2px, 0px), Alignment.Center, time_field(v)))
  end
  if v.editing == (c.i, c.part)
    # The words are changed where they are, with no box round them. A time or a name that can't be read has a red line under it.
    field = Row(width(grow=grow), height(24px), padding(out, 0px), Alignment.Center, Box(width(grow=grow), height(grow=grow), cell_input(v)))
    v.wrong && (field.border = border(1px, :solid, LOG_WRONG)[:bottom])
    return cell(field)
  end
  words = cell_words(s, c.part)
  # A row with no stop time says "now" while it runs. A row with no task says so, in a log that has a task on each line.
  shown = !isempty(words) ? words : c.part == :task && isempty(v.data.task) ? "No task" : c.part == :to && Timelogs.running(v.data) == c.i ? "now" : "–"
  face = log_face(isempty(words) ? colours.faint : colours.ink)
  cell(Row(width(grow=grow), height(24px), padding(out, 0px), radius(5px), Alignment.Center, clip=true,
           background(ishovered(c) && !log_fixed(v) ? colours.hover : clear),
           Box(cell_label(shortened(face, shown, max(c.wide - 2pad, 8px)), face))))
end

cursor(c::LogCell) = log_fixed(c.of) ? :arrow : :ibeam
cursor(::TimelogView) = :arrow
# A click on the minutes of a time gives the keys to the minutes
onkey(c::LogCell, ev::KeyPress{Keys.mouse_left}) = begin
  c.of.editing == (c.i, c.part) && return nothing
  r = rect(c)
  x = r === nothing ? 0.0 : num(ev.window.mouse[1] - r.left - log_pad(c.of))
  open_cell!(c, x < 2.5 * num(measure(log_face(), "0")) ? :hour : :minute)
end

"The cell of part `part` of row `i` of the log `v`, in a column that's `wide`"
log_cell!(v::TimelogView, i::Int, part::Symbol, wide) = begin
  c = block_part!(() -> LogCell(of=v, i=i, part=part), v, (:cell, i, part))
  c.wide = wide
  c
end

"What the button's tooltip says after \"Start the clock\": the task, if there is one"
on_task(task) = isempty(task) ? "" : " on " * task

"""
True when the log `v` is for one task and that task is complete: a to-do item
of the page has the task's name, and its box has a tick on the page's day.
"""
log_done(v::TimelogView) = begin
  task = v.data.task
  isempty(task) && return false
  e = editor(v)
  items = page_todos(e)
  k = findfirst(t -> plain_name(t.name) == plain_name(task), items)
  k === nothing ? false : something(ticked_then(e, items[k].line), items[k].done)
end

"""
True when the rows of the log `v` show what each line has after its |: the
task, in a log that has a task on each line, or a note, in a log that's for
one task and has a line with one.
"""
log_noted(v::TimelogView) = isempty(v.data.task) || any(r -> r isa Timelogs.Stretch && !isempty(r.task), v.data.rows)

"""
The button of the log `v` that starts and stops the clock. It reads what a
click does. It's lit while a line runs, and its tooltip says which task the
click is for.
"""
clock_button(v::TimelogView) = begin
  log, run = v.data, Timelogs.running(v.data)
  typed = Timelogs.tidy(task_input(v).text)
  next = on_task(!isempty(log.task) ? log.task : isempty(typed) ? Timelogs.last_task(log) : typed)
  stops = run === nothing ? "" : "Stop the clock" * on_task(Timelogs.task_of(log, log.rows[run]))
  !starts(v) ? block_button!(v, :clock, :clock, icon="stop-fill", words="Stop", on=true, tip=stops) :
               block_button!(v, :clock, :clock, icon="play-fill", words="Start", off=log_fixed(v),
                             tip=run === nothing ? "Start the clock" * next : stops * ", and start it" * next)
end

"""
The table of the log `v` at the time `at`: its headings, a row for each
stretch of work, and with `foot`, the total `total` under the rows.
"""
log_table(v::TimelogView, at, total; foot=true) = begin
  e, log = editor(v), v.data
  run = Timelogs.running(log)
  narrow, tasked, noted = log_narrow(v), !isempty(log.task), log_noted(v)
  plain, dim, faint = log_face(), log_face(colours.dim), log_face(colours.faint)
  # What each row says in the column of hours. The row that runs counts up, to the second.
  said = map(enumerate(log.rows)) do (i, r)
    r isa String ? "" : i == run ? Timelogs.elapsed(Timelogs.seconds(log, i, at)) : r.to === nothing ? "–" : Timelogs.hours(Timelogs.counted(log, i, at))
  end
  # The column doesn't change its width as the seconds of that row go by
  cols = log_widths(v, (said..., total, (run === nothing ? () : ("0 h 00 min 00 s",))...))
  line = border(TABLE_LINE, :solid, colours.line)
  head(wide, words; right=false) = log_column(v, wide, words, dim, high=HEAD_H, right=right)
  heads = Row(width(grow=grow), height(HEAD_H), Alignment.Start, line[:bottom], name="Headings",
    (narrow ? () : (head(fixed(cols.day), "Day"),))..., (cols.who > 0px ? (head(fixed(cols.who), "Who"),) : ())...,
    head(fixed(cols.time), "From"), head(fixed(cols.time), "To"),
    (noted ? head(width(grow=grow), tasked ? "Note" : "Task") : Box(width(grow=grow))), head(fixed(cols.hours), "Hours", right=true))
  rows, day, hot = Any[], nothing, hot_stretch(v)
  for (i, r) in enumerate(log.rows)
    if r isa String
      # A line that can't be read shows as it's written
      push!(rows, log_column(v, width(grow=grow), r, faint))
      continue
    end
    # The day shows once, for the first of its rows
    fresh = r.day != day
    day = r.day
    narrow && fresh && push!(rows, Row(width(grow=grow), height(24px), padding(log_pad(v), 0px), Alignment.Center,
                                       Box(label(Timelogs.day(r.day), 12px, color=colours.dim, weight="Semibold")), Box(width(grow=grow))))
    runs = i == run
    # A row is marked while the mouse is on its task, or on the person who did it: in another row, or in another part of the page.
    # In a log that's for one task, every row has that task, so only the person marks a row.
    lit = i != hot && ((!tasked && !isempty(r.task) && marked(v, r.task)) || (!isempty(r.who) && marked(v, r.who)))
    hours = runs ? log_face(colours.accent) : r.to === nothing || r.day > page_day(e) ? faint : plain
    push!(rows, Row(width(grow=grow), height(LOG_ROW), Alignment.Start, name="Row",
      background(lit ? tint(colours.accent, MARK_FILL) : runs ? RGBA(colours.accent, 0.09) : clear),
      (narrow ? () : (log_column(v, fixed(cols.day), fresh ? Timelogs.day(r.day) : "", dim),))...,
      (cols.who > 0px ? (log_cell!(v, i, :who, cols.who),) : ())...,
      log_cell!(v, i, :from, cols.time), log_cell!(v, i, :to, cols.time),
      (noted ? log_cell!(v, i, :task, cols.task) : Box(width(grow=grow))),
      log_column(v, fixed(cols.hours), said[i], hours, right=true)))
  end
  any(r -> r isa Timelogs.Stretch, log.rows) || return (heads, rows..., Box(height(4px)))
  foot || return (heads, rows..., Box(height(2px)))
  # Under the rows: the total of the hours. A page that shows a day that's past has the hours to that day.
  past = page_day(e) < calendar_today()
  (heads, rows..., Row(width(grow=grow), height(HEAD_H), Alignment.Start, line[:top], name="Total",
     log_column(v, width(grow=grow), past ? "Total to " * Schedules.short(page_day(e)) : "Total", dim, high=HEAD_H),
     log_column(v, fixed(cols.hours), total, plain, high=HEAD_H, right=true)))
end

"""
What the log `v` shows when its task is done, at the time `at`: the task's
name with a tick, the days that it was worked on, and the total `total` of
the hours `counted`. Under them are the hours of each person, or the rows of
the log while it's open.
"""
log_summary(v::TimelogView, at, counted, total) = begin
  e, log = editor(v), v.data
  pad = log_pad(v)
  plain, faint = log_face(), log_face(colours.faint)
  line = border(TABLE_LINE, :solid, colours.line)
  fold = block_button!(v, :fold, :fold, icon=v.open ? "chevron-down" : "chevron-right", tip=v.open ? "Hide the rows" : "Show the rows")
  days = Timelogs.span(counted)
  when = days === nothing ? "" : Timelogs.days_said(days...)
  grey = Face(SANS, "", 12px, colours.dim, false)
  # The name gives way to the days and the total when the three don't fit
  room = e.width - 2px - 6px - 28px - 4px - 23px - (isempty(when) ? 0px : measure(grey, when) + 10px) - measure(plain, total) - pad - 12px
  title = Row(width(grow=grow), height(26px), padding(4px, 0px), child_gap=2px, Alignment.Center, clip=true,
              Icon("check", size=15px, color=colours.string), log_task(v, room + 27px),
              (isempty(when) ? () : (Box(width(2px)), Box(label(when, 12px, color=colours.dim))))...)
  # A line that still runs can be stopped
  stop = Timelogs.running(log) === nothing ? () : (clock_button(v), Box(width(8px)))
  bar = Row(width(grow=grow), height(38px), padding(6px, 0px), child_gap=2px, Alignment.Center, name="Summary",
            fold, title, stop..., Box(cell_label(total, plain)), Box(width(pad - 8px)))
  v.open && return Column(block_look()..., clip=true, name="Time log", bar, log_table(v, at, total, foot=false)...)
  # The hours of each person, and of the stretches with no name when some have one
  people = Timelogs.people(counted, at)
  rest = Timelogs.unnamed(counted, at)
  row(name, minutes, face) = Row(width(grow=grow), height(LOG_ROW), Alignment.Start, name="Person",
    background(face === plain && marked(v, name) ? tint(colours.accent, MARK_FILL) : clear),
    log_column(v, width(grow=grow), name, face), log_column(v, fixed(measure(plain, total) + 2pad), Timelogs.hours(minutes), face, right=true))
  rows = Any[row(name, minutes, plain) for (name, minutes) in people]
  isempty(people) || rest == 0 || push!(rows, row("No name", rest, faint))
  isempty(rows) && return Column(block_look()..., clip=true, name="Time log", bar)
  Column(block_look()..., clip=true, name="Time log", bar, Column(width(grow=grow), Alignment.Start, line[:top], padding(0px, 2px), rows...))
end

describe(v::TimelogView) = begin
  e = editor(v)
  log = v.data
  at = Timelogs.now()
  run = Timelogs.running(log)
  # The row that runs counts up, so the window draws again when the next second starts
  run === nothing || redraw_in!(v, 1.02 - Dates.millisecond(at) / 1000)
  with_theme(component_theme(e.zoom)) do
    # A page that shows a day that's past adds up the hours to that day
    counted = log_to_day(e, log)
    total = Timelogs.hours(Timelogs.total(counted, at))
    log_done(v) && return log_summary(v, at, counted, total)
    tasked = !isempty(log.task)
    lead = Icon("stopwatch", size=13px, color=run === nothing ? colours.dim : colours.accent)
    top = if tasked
      # A log that's for one task has the task's name at its top
      Row(width(grow=grow), height(26px), padding(8px, 0px), child_gap=2px, Alignment.Center, clip=true,
          lead, log_task(v, e.width - 113px))
    else
      input = task_input(v)
      input.color = colours.ink
      w = window_of(v)
      typing = w !== nothing && w.focus === input
      # The field is in the colour of the table, as a row of it is, until you type in it
      over = w !== nothing && ishovered(input) && !log_fixed(v)
      Row(width(grow=grow), height(26px), padding(7px, 0px), child_gap=8px, radius(6px), Alignment.Center,
          background(typing ? colours.bg : over ? colours.hover : clear), border(1px, :solid, typing ? colours.accent : clear),
          lead, Box(width(grow=grow), height(grow=grow), input))
    end
    # The top is in the colour of the table under it, with no line between them, so the two look like one thing
    # Beside the field, on a page that has to-do items, a button chooses the one that the log is for
    choose = tasked || log_fixed(v) || isempty(page_items(v)[1]) ? () : (log_task(v),)
    bar = Row(width(grow=grow), height(38px), padding(6px, 0px), child_gap=4px, Alignment.Center, top, choose..., clock_button(v))
    isempty(log.rows) && return Column(block_look()..., clip=true, name="Time log", bar,
      block_note(tasked ? "This log has no hours yet. Click Start when the work on this task starts." :
                          "This log has no hours yet. Type a task in the field and click Start."))
    Column(block_look()..., clip=true, name="Time log", bar, log_table(v, at, total)...)
  end
end

"""
The log as HTML: a table with a row for each stretch of work, and the total
at its foot. It has a column of names when a line has one. A log that's for
one task has the task's name over the table. When the task is done, the table
is the summary: the hours of each person, and the total.
"""
timelog_html(e, v::TimelogView) = begin
  log = v.data
  isempty(log.rows) && return nothing
  at = Timelogs.now()
  run = Timelogs.running(log)
  tasked, done, noted = !isempty(log.task), log_done(v), log_noted(v)
  named = any(r -> r isa Timelogs.Stretch && !isempty(r.who), log.rows)
  total = Timelogs.hours(Timelogs.total(log, at))
  days = Timelogs.span(log)
  title = !tasked ? "" : "<caption>" * (done ? "<span class=\"ld-tl-done\">✓</span> " : "") * escape(log.task) *
          (done && days !== nothing ? "<span class=\"ld-tl-when\">$(escape(Timelogs.days_said(days...)))</span>" : "") * "</caption>\n"
  if done
    people, rest = Timelogs.people(log, at), Timelogs.unnamed(log, at)
    rows = ["<tr><td>$(escape(name))</td><td class=\"num\">$(Timelogs.hours(minutes))</td></tr>" for (name, minutes) in people]
    isempty(people) || rest == 0 || push!(rows, "<tr><td style=\"color: #a39a8a\">No name</td><td class=\"num\">$(Timelogs.hours(rest))</td></tr>")
    tbl = "<table>\n$title<tbody>\n" * join(rows, "\n") * "\n</tbody>\n<tfoot>\n<tr><th>Total</th><th class=\"num\">$total</th></tr>\n</tfoot>\n</table>"
    return wrap_live("timelog", tbl, Dict("done" => true))
  end
  who(name) = named ? "<td>$(escape(name))</td>" : ""
  wide = 3 + named + noted   # the columns before the hours
  rows, day = String[], nothing
  for (i, r) in enumerate(log.rows)
    if r isa String
      push!(rows, "<tr><td colspan=\"$(wide + 1)\" style=\"color: #a39a8a\">$(escape(r))</td></tr>")
      continue
    end
    shown = r.day == day ? "" : Timelogs.day(r.day)
    day = r.day
    to = r.to !== nothing ? Timelogs.hhmm(r.to) : i == run ? "now" : ""
    hours = r.to === nothing && i != run ? "" : Timelogs.hours(Timelogs.counted(log, i, at))
    push!(rows, "<tr><td>$shown</td>$(who(r.who))<td>$(Timelogs.hhmm(r.from))</td><td>$to</td>" * (noted ? "<td>$(escape(r.task))</td>" : "") * "<td class=\"num\">$hours</td></tr>")
  end
  foot = any(r -> r isa Timelogs.Stretch, log.rows) ? "<tr><th colspan=\"$wide\">Total</th><th class=\"num\">$total</th></tr>" : ""
  heads = "<th>Day</th>" * (named ? "<th>Who</th>" : "") * "<th>From</th><th>To</th>" * (noted ? "<th>$(tasked ? "Note" : "Task")</th>" : "") * "<th class=\"num\">Hours</th>"
  tbl = "<table>\n$title<thead><tr>$heads</tr></thead>\n<tbody>\n" * join(rows, "\n") * "\n</tbody>\n<tfoot>\n" * foot * "\n</tfoot>\n</table>"
  stretches = [Dict("day" => Timelogs.day(r.day), "who" => r.who, "from" => Timelogs.hhmm(r.from),
                    "to" => r.to !== nothing ? Timelogs.hhmm(r.to) : i == run ? "now" : "",
                    "minutes" => (r.to === nothing && i != run ? 0 : Timelogs.counted(log, i, at)),
                    "task" => r.task) for (i, r) in enumerate(log.rows) if r isa Timelogs.Stretch]
  wrap_live("timelog", tbl, Dict("stretches" => stretches, "named" => named, "noted" => noted, "task" => log.task))
end

BLOCKS[TIMELOG] = TimelogView
block_name(::Type{TimelogView}) = "Time log"
block_icon(::Type{TimelogView}) = "stopwatch"
block_insert(::Type{TimelogView}) = ("Time Log", ["```$TIMELOG", "```", "", ""], (4, 0))
block_table_kind(::Type{TimelogView}) = "time log"
block_html(e, v::TimelogView) = timelog_html(e, v)
block_tables!(::Type{TimelogView}, e, i::Int, t::Int, under::AbstractString, out) = begin
  rows = Timelogs.table(log_to_day(e, Timelogs.timelog(e.buf.lines[i+1:t-1])), Timelogs.now())
  length(rows) > 1 && push!(out, (first=i, last=t, under=under, rows=rows, headed=true, ranged=false))
end
# The names that a log gives the page: each task, and each person, with the hours of each. A sheet works out
# from them what the hours cost. A person who's called what a task is called gives no name of their own.
block_names(::Type{TimelogView}, lines) = begin
  log, at = Timelogs.timelog(lines), Timelogs.now()
  hours(minutes) = string(round(minutes / 60, digits=4)) * "hr"
  out = Tuple{String,String}[(task, hours(minutes)) for (task, minutes) in Timelogs.tasks(log, at) if !isempty(strip(task))]
  for (who, minutes) in Timelogs.people(log, at)
    any(n -> Timelogs.same(n[1], who), out) || push!(out, (who, hours(minutes)))
  end
  out
end

"The place of the row of a log that the mouse is on, or 0"
hot_stretch(v::TimelogView) = begin
  w = window_of(v)
  (w === nothing || !ishovered(v)) && return 0
  log_done(v) && !v.open && return 0   # the summary of a task that's done shows no rows
  y = w.mouse[2]
  for i in eachindex(v.data.rows)
    c = get(v.parts, (:cell, i, :from), nothing)
    r = c === nothing ? nothing : rect(c)
    r !== nothing && r.top - 2px <= y < r.top + r.height + 2px && return i
  end
  0
end

"A log with only the hours to the page's day, when that day is past. If not, the log itself."
log_to_day(e, log::Timelogs.Log) = (d = page_day(e); d < calendar_today() ? Timelogs.upto(log, d) : log)
