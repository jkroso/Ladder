# The clock of a to-do item, on a page with a time log

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe handled draw ui show_tooltip! hide_tooltip! ishovered cursor redraw_in! Icon
@use "../markdown" Kind words isdone
@use "./timelog" => Timelogs
@use Dates: Dates
@use "../base" exports...
@use "./schedule_view" exports...
@use "./timelog_view" exports...

export clocked, page_minutes, stop_clock!, item_log

# --- the clock of a to-do item -----------------------------------------------------------------
#
# On a page with a time log, the mouse over a to-do item shows a small
# button at the end of the item's line, with the hours that the log has for
# the item. A click starts the log's clock on the item: the log gets a new
# line for now, with the item's words as its task. While the clock runs on
# the item, the button stops it. A tick in the item's box stops it too.
#
# A page can have a log that's for one task: its block has a line like
# `task: Paint the shed`. The clock of the item of that name is that log's
# clock. The clock of any other item is the clock of the page's first log
# that's for no one task.
#
# The item and the log send each other nothing. The button calls the log's
# own `Timelogs.start!` and `Timelogs.stop!` on the log's view, and writes
# the log's block. The schedule asks `worked` for the hours of each task, and
# shows them beside the task's name.

push!(BLOCK_ICONS, "play-fill", "stop-fill")



"""
The minutes that the page's time logs have for each task, by the task's name
as `plain_name` gives it. A row that runs counts up to now, so they're worked
out again each minute, and when the page has changed.
"""
page_minutes(e) = begin
  b = e.buf
  at = Timelogs.now()
  get!(e.flows, (:minutes, b.path, b.version, Dates.format(at, "yyyymmddHHMM"))) do
    out = Dict{String,Int}()
    ks = kinds(b)
    for (i, k) in enumerate(ks)
      (k.kind == Kind.fence && k.level == 0 && k.lang == TIMELOG) || continue
      t = codeblock(b, i)[2]
      (t > i && ks[t].kind == Kind.fence && ks[t].level == 1) || continue
      for (task, minutes) in Timelogs.tasks(Timelogs.timelog(b.lines[i+1:t-1]), at)
        out[plain_name(task)] = get(out, plain_name(task), 0) + minutes
      end
    end
    out
  end
end

"The minutes that the page's time logs have for the task called `name`"
worked(e, name::AbstractString) = get(page_minutes(e), plain_name(name), 0)



"True when the clock of the log `log` runs on the task called `name`"
clocked(log::TimelogView, name::AbstractString) = begin
  run = Timelogs.running(log.data)
  run !== nothing && plain_name(Timelogs.task_of(log.data, log.data.rows[run])) == plain_name(name)
end

"""
The time log of the page that keeps the hours of the to-do item called
`name`: the log whose task is that item, or else the page's first log that's
for no one task. It's nothing when the page has neither, or can't be changed.
"""
item_log(e, name::AbstractString) = begin
  free, n = nothing, 1
  while (v = page_log(e, n)) !== nothing
    plain_name(v.data.task) == plain_name(name) && return v
    free === nothing && isempty(v.data.task) && (free = v)
    n += 1
  end
  free
end

describe(c::ItemClock) = begin
  e = editor(c)
  t = todo_called(e, c.key)
  log = t === nothing ? nothing : item_log(e, t.name)
  (log === nothing || t === nothing) && return Box(width(0px), height(18px))
  on = clocked(log, t.name)
  on && redraw_in!(c, 1.0)   # the hours count up
  minutes = worked(e, t.name)
  words = on ? Timelogs.elapsed(Timelogs.seconds(log.data, Timelogs.running(log.data), Timelogs.now())) : minutes > 0 ? Timelogs.hours(minutes) : ""
  Row(height(18px), child_gap=4px, Alignment.Center, name="Clock",
    Box(width(18px), height(18px), radius(4px), Alignment.Center, justify=Alignment.Center,
        background(on ? colours.active : ishovered(c) ? colours.hover : clear),
      Icon(on ? "stop-fill" : "play-fill", size=12px, color=on ? colours.accent : colours.dim)),
    (isempty(words) ? () : (Box(label(words, 12px, color=on ? colours.accent : colours.dim)),))...)
end

cursor(::ItemClock) = :hand
draw(ctx, size, ui::ConcreteRect, c::ItemClock) = (c.rect = (ui.left, ui.top, ui.width, ui.height); nothing)

onmouse(c::ItemClock, ev::MouseMove) = begin
  e = editor(c)
  t = todo_called(e, c.key)
  log = t === nothing ? nothing : item_log(e, t.name)
  (log === nothing || t === nothing) && return handled
  show_tooltip!(ev.window, tip_label(clocked(log, t.name) ? "Stop the clock" : "Start the clock on this item"), c.rect..., placement=:top, gap=6px)
  handled
end

onkey(c::ItemClock, ev::KeyPress{Keys.mouse_left}) = begin
  e = editor(c)
  t = todo_called(e, c.key)
  log = t === nothing ? nothing : item_log(e, t.name)
  hide_tooltip!(ev.window)
  (log === nothing || t === nothing) && return handled
  at = Timelogs.now()
  clocked(log, t.name) ? Timelogs.stop!(log.data, at) : Timelogs.start!(log.data, t.name, at)
  write_log!(log)
  handled
end

"""
Stop the clock of the item's time log, when it runs on the to-do item of line
`i` and the item has just been ticked. The stop is taken back with the tick.
"""
stop_clock!(e, i::Int) = begin
  b = e.buf
  (1 <= i <= length(b.lines) && isdone(b.lines[i])) || return e
  k = findfirst(t -> t.line == i, page_todos(e))
  k === nothing && return e
  log = item_log(e, page_todos(e)[k].name)
  (log !== nothing && clocked(log, page_todos(e)[k].name)) || return e
  Timelogs.stop!(log.data, Timelogs.now())
  b.typed = time()   # the tick and the log's line change together, so one ⌘Z takes both back
  write_block!(log, TIMELOG, Timelogs.written(log.data), typing=true)
  b.typed = 0.0
  e
end
