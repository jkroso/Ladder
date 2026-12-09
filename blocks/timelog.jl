# A time log is a timesheet: it keeps the hours that each person works on
# each task. In a document it's a code block in the language `timelog`:
#
#     ```timelog
#     round: 15
#
#     2026-11-17 07:30-12:00 Tessa Nguyen | Framing
#     2026-11-17 12:30-15:45 Tessa Nguyen | Framing
#     2026-11-18 08:10- Owen Gallagher | Roofing
#     ```
#
# Each line under the settings is one stretch of work: the day, the time it
# started, a -, the time it stopped, who did the work, a |, and the task. The
# name can be left out, as in `2026-11-17 07:30-12:00 | Framing`. A line with
# no stop time is the one that runs now. If more than one line has none, the last of
# them runs, and the others count for nothing. Times are written with 24
# hours, like 07:30. `7:30am`, `3:45pm` and `7am` are read too. A stop time
# that's earlier than the start time is on the next day, so 22:00-01:30 is 3
# hours and 30 minutes.
#
# A log can be for one task: a line `task: Paint the shed` before the
# stretches says which. Every stretch of the log is then work on that task,
# and a line needs no task of its own:
#
#     ```timelog
#     task: Paint the shed
#
#     2026-11-17 07:30-12:00 Tessa Nguyen
#     2026-11-18 08:10-11:00 Owen Gallagher
#     ```
#
# The task is a to-do item of the page, by its name. While the item isn't
# ticked, the log records hours on it. Once it's ticked, the log shows a
# summary of the hours that it took: see timelog_view.jl. What such a line has
# after a | is a note about the stretch.
#
# `round` is a number of minutes. With it, each stretch is rounded to the
# nearest that many minutes when the hours are added up. The lines keep the
# true times. A line that can't be read is kept as it is, and counts for
# nothing. A log keeps hours and no money: a sheet of the page works out what
# the hours cost, from the names that the log gives it. An older log can have
# a line like `rate: 85`, the dollars for each hour. That line is read and
# does nothing, and it goes when the log is next written.
#
# This file reads and writes those lines, adds the hours up, and starts and
# stops the clock. Each function that needs the time now takes it. `now()`
# gives it, and a test puts another function in `CLOCK`. It draws nothing.

@use Dates: Dates, Date, Time, DateTime

"The language of a code block that is a time log"
const TIMELOG = "timelog"

"The function that gives the time now. A test puts its own here."
const CLOCK = Ref{Function}(Dates.now)

"The time now, on this Mac's clock"
now() = CLOCK[]()::DateTime

"One stretch of work on a task: a line of the log"
mutable struct Stretch
  day::Date
  from::Time
  to::Union{Time,Nothing}   # nothing when the line has no stop time
  who::String               # the name of the person who did the work, or "" when the line has none
  task::String
end

mutable struct Log
  task::String                          # the task that every stretch is for, or "" for a log that has a task on each line
  round::Int                            # the minutes that each stretch is rounded to, or 0
  rows::Vector{Union{Stretch,String}}   # each line: a stretch, or the text of a line that can't be read
end

Log() = Log("", 0, Union{Stretch,String}[])

"The time that `text` says, like 07:30, 7:30am or 3pm, or nothing"
time_of(text::AbstractString) = begin
  m = match(r"^(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)?$"i, strip(text))
  m === nothing && return nothing
  hour, minute = parse(Int, m[1]), m[2] === nothing ? 0 : parse(Int, m[2])
  if m[3] !== nothing
    1 <= hour <= 12 || return nothing
    hour = hour % 12 + (lowercase(m[3]) == "pm" ? 12 : 0)
  end
  hour <= 23 && minute <= 59 ? Time(hour, minute) : nothing
end

const CLOCK_TIME = raw"\d{1,2}(?:[:.]\d{2})?(?:\s*(?:am|pm)\b)?"
"What a line has between its day and its |: the start time, a -, the stop time if it has one, and the name if it has one"
const TIMES = Regex("^($CLOCK_TIME)\\s*[-–]\\s*($CLOCK_TIME)?\\s*(\\p{L}.*)?\$", "i")

"The stretch that a line says, or nothing when it can't be read"
stretch(line::AbstractString) = begin
  m = match(r"^(\d{4})-(\d{1,2})-(\d{1,2})\s+([^|]*?)\s*(?:\|(.*))?$", strip(line))
  m === nothing && return nothing
  date = parse.(Int, (m[1], m[2], m[3]))
  Dates.validargs(Date, date...) === nothing || return nothing
  # The two times, then the name of who did the work, which starts with a letter
  times = match(TIMES, m[4])
  times === nothing && return nothing
  from = time_of(times[1])
  to = times[2] === nothing ? nothing : time_of(times[2])
  (from === nothing || (to === nothing && times[2] !== nothing)) && return nothing
  Stretch(Date(date...), from, to, times[3] === nothing ? "" : tidy(times[3]), m[5] === nothing ? "" : String(strip(m[5])))
end

"Read a log from the lines of its block"
timelog(lines) = begin
  log = Log()
  for line in lines
    text = strip(line)
    isempty(text) && continue
    step = match(r"^round\s*:\s*(\d{1,4})\s*(?:min\w*)?$"i, text)
    task = match(r"^task\s*:\s*(\S.*)$"i, text)
    if task !== nothing
      log.task = tidy(task[1])
    elseif occursin(r"^rate\s*:\s*\$?\s*\d[\d,]*(?:\.\d+)?$"i, text)
      # An older log's dollars for each hour: a log keeps no money now, so the line does nothing
    elseif step !== nothing
      log.round = parse(Int, step[1])
    else
      push!(log.rows, something(stretch(text), String(text)))
    end
  end
  log
end

"A time as a line has it: 07:30"
hhmm(t::Time) = lpad(Dates.hour(t), 2, '0') * ":" * lpad(Dates.minute(t), 2, '0')

"The line of the stretch `s`"
written(s::Stretch) = "$(s.day) $(hhmm(s.from))-$(s.to === nothing ? "" : hhmm(s.to))" * (isempty(s.who) ? "" : " " * s.who) * (isempty(s.task) ? "" : " | " * s.task)

"The lines of a log's block: its settings, then a line for each stretch"
written(log::Log) = begin
  out = String[]
  isempty(log.task) || push!(out, "task: " * log.task)
  log.round > 0 && push!(out, "round: $(log.round)")
  isempty(out) || isempty(log.rows) || push!(out, "")
  append!(out, (r isa Stretch ? written(r) : r for r in log.rows))
  out
end

"The place of the row that runs now: the last stretch with no stop time. It's nothing when no line runs."
running(log::Log) = findlast(r -> r isa Stretch && r.to === nothing, log.rows)

"The stretch at row `i`, or nothing when that row is a line that can't be read"
stretch(log::Log, i::Int) = i in eachindex(log.rows) && log.rows[i] isa Stretch ? log.rows[i] : nothing

"""
How many seconds row `i` took. The row that runs counts up to `now`. A stop
time that's earlier than the start time is on the next day. A line that can't
be read counts for nothing, and so does a line with no stop time that isn't
the one that runs.
"""
seconds(log::Log, i::Int, now::DateTime) = begin
  s = stretch(log, i)
  s === nothing && return 0
  if s.to === nothing
    i == running(log) || return 0
    return max(0, Dates.value(now - DateTime(s.day, s.from)) ÷ 1000)
  end
  n = Dates.value(s.to - s.from) ÷ 1_000_000_000
  n < 0 ? n + 86400 : n
end

"The log with only the stretches of the days up to `d`. A line that can't be read is left out."
upto(log::Log, d::Date) = Log(log.task, log.round, Union{Stretch,String}[r for r in log.rows if r isa Stretch && r.day <= d])

"The whole minutes of row `i`, as its times say"
minutes(log::Log, i::Int, now::DateTime) = seconds(log, i, now) ÷ 60

"The minutes of row `i` that are added up: rounded to the nearest `round` minutes, when the log has that setting"
counted(log::Log, i::Int, now::DateTime) = begin
  m = minutes(log, i, now)
  log.round > 0 ? floor(Int, m / log.round + 0.5) * log.round : m
end

"The minutes of every row, added up"
total(log::Log, now::DateTime) = sum(i -> counted(log, i, now), eachindex(log.rows), init=0)

same(a::AbstractString, b::AbstractString) = lowercase(strip(a)) == lowercase(strip(b))

"The task that the stretch `s` of `log` is work on: the log's task when it has one, or else the task of the stretch's line"
task_of(log::Log, s::Stretch) = isempty(log.task) ? s.task : log.task

"The tasks of the log, in the order that it first has them, with the minutes of each. Capital letters don't make another task."
tasks(log::Log, now::DateTime) = begin
  out = Pair{String,Int}[]
  for (i, r) in enumerate(log.rows)
    r isa Stretch || continue
    task = task_of(log, r)
    k = findfirst(p -> same(p.first, task), out)
    k === nothing ? push!(out, task => counted(log, i, now)) : (out[k] = out[k].first => out[k].second + counted(log, i, now))
  end
  out
end

"The minutes of each task on each day, in the order of the log: the day, the task and the minutes. Capital letters don't make another task."
days(log::Log, now::DateTime) = begin
  out = Tuple{Date,String,Int}[]
  for (i, r) in enumerate(log.rows)
    r isa Stretch || continue
    task = task_of(log, r)
    k = findfirst(d -> d[1] == r.day && same(d[2], task), out)
    m = counted(log, i, now)
    k === nothing ? push!(out, (r.day, task, m)) : (out[k] = (out[k][1], out[k][2], out[k][3] + m))
  end
  out
end

"The people of the log, in the order that it first has them, with the minutes of each. Capital letters don't make another person, and a stretch with no name counts for no one."
people(log::Log, now::DateTime) = begin
  out = Pair{String,Int}[]
  for (i, r) in enumerate(log.rows)
    r isa Stretch && !isempty(r.who) || continue
    k = findfirst(p -> same(p.first, r.who), out)
    k === nothing ? push!(out, r.who => counted(log, i, now)) : (out[k] = out[k].first => out[k].second + counted(log, i, now))
  end
  out
end

"The minutes of the stretches that have no name, added up"
unnamed(log::Log, now::DateTime) = sum(i -> log.rows[i] isa Stretch && isempty(log.rows[i].who) ? counted(log, i, now) : 0, eachindex(log.rows), init=0)

"The first and the last day that the log has a stretch on, or nothing when it has none"
span(log::Log) = begin
  days = [r.day for r in log.rows if r isa Stretch]
  isempty(days) ? nothing : extrema(days)
end

"The days from `first` to `last` in a few words: Tue 17 Nov, 17 – 19 Nov, 28 Nov – 2 Dec, or 30 Dec 2026 – 2 Jan 2027"
days_said(first::Date, last::Date) =
  first == last ? day(first) :
  Dates.year(first) != Dates.year(last) ? Dates.format(first, "d u yyyy") * " – " * Dates.format(last, "d u yyyy") :
  Dates.month(first) != Dates.month(last) ? Dates.format(first, "d u") * " – " * Dates.format(last, "d u") :
  "$(Dates.day(first)) – " * Dates.format(last, "d u")

"A number of minutes as hours and minutes: 4 h 30 min"
hours(minutes::Int) = begin
  h, m = divrem(minutes, 60)
  h == 0 ? "$m min" : m == 0 ? "$h h" : "$h h $m min"
end

"The time that has gone by on the row that runs, to the second: 1 h 02 min 07 s"
elapsed(seconds::Int) = begin
  h, rest = divrem(seconds, 3600)
  m, s = divrem(rest, 60)
  h > 0 ? "$h h $(lpad(m, 2, '0')) min $(lpad(s, 2, '0')) s" : m > 0 ? "$m min $(lpad(s, 2, '0')) s" : "$s s"
end

"A day as a row shows it: Tue 17 Nov"
day(d::Date) = Dates.format(d, "e d u")

"The time `at` without its seconds, as a line keeps it"
to_minute(at::DateTime) = Time(Dates.hour(at), Dates.minute(at))

"The task of the last stretch, or \"\" when the log has none"
last_task(log::Log) = (k = findlast(r -> r isa Stretch, log.rows); k === nothing ? "" : log.rows[k].task)

"The name of the last stretch, or \"\" when the log has none"
last_who(log::Log) = (k = findlast(r -> r isa Stretch, log.rows); k === nothing ? "" : log.rows[k].who)

"A task or a name as one line of the block can hold it"
tidy(task::AbstractString) = String(strip(replace(task, r"\s+" => " ")))

"True when a line can hold `name` as the name of who did the work: it starts with a letter, and has no |. No name at all is fine too."
holds_name(name::AbstractString) = isempty(name) || (isletter(first(name)) && !occursin('|', name))

"Stop the row that runs, at `at`. It gives false when no row runs."
stop!(log::Log, at::DateTime) = begin
  i = running(log)
  i === nothing && return false
  log.rows[i].to = to_minute(at)
  true
end

"""
Start the clock on `task` at `at`: a new line with no stop time. The row that
runs is stopped first, so only one runs. With no task, the new line has the
task of the last one. It has the name of the last one too: the person who
started the clock last is the one who starts it now. In a log that's for one
task, the new line has no task of its own.
"""
start!(log::Log, task::AbstractString, at::DateTime) = begin
  task = isempty(log.task) ? tidy(task) : ""
  isempty(task) && isempty(log.task) && (task = last_task(log))
  who = last_who(log)
  stop!(log, at)
  push!(log.rows, Stretch(Date(at), to_minute(at), nothing, who, task))
  log
end

"""
Change a part of row `i` to what `text` says: `:from` or `:to` for a time,
`:who` for the name of who did the work, or `:task`. It gives false, and
changes nothing, when a time can't be read, or when a line can't hold the
name. An empty stop time makes the row run again, if no other row runs.
"""
set!(log::Log, i::Int, part::Symbol, text::AbstractString) = begin
  s = stretch(log, i)
  s === nothing && return false
  part == :task && return (s.task = tidy(text); true)
  part == :who && return (name = tidy(text); holds_name(name) && (s.who = name; true))
  if part == :to && isempty(strip(text))
    something(running(log), i) == i || return false
    s.to = nothing
    return true
  end
  t = time_of(text)
  t === nothing && return false
  part == :from ? (s.from = t) : (s.to = t)
  true
end

"""
The tasks to offer for a field that holds `typed`: those of the log that
have `typed` in them, the newest first, then those of `known` that it lacks,
like the to-do items of the page. The ones that start with what was typed
are first. A task that's all of what was typed isn't offered.
"""
offered(log::Log, typed::AbstractString, known=()) = begin
  names = String[]
  for r in Iterators.reverse(log.rows)
    r isa Stretch && !isempty(r.task) && !any(n -> same(n, r.task), names) && push!(names, r.task)
  end
  for name in known
    name = tidy(name)
    isempty(name) || any(n -> same(n, name), names) || push!(names, name)
  end
  matching(names, typed)
end

"""
Make the log one that's for `task`, the name of a to-do item of the page. A
line that named that task itself needs it no more. With "", the log is for
no one task again, and each line that had none of its own gets the task
that the log was for, so its hours keep their name.
"""
assign!(log::Log, task::AbstractString) = begin
  task, old = tidy(task), log.task
  for r in log.rows
    r isa Stretch || continue
    isempty(task) ? (isempty(r.task) && (r.task = old)) : (same(r.task, task) && (r.task = ""))
  end
  log.task = task
  log
end

"Those of `names` that have `typed` in them, in their order, with the ones that start with it first. A name that's all of what was typed is left out."
matching(names, typed::AbstractString) = begin
  typed = lowercase(tidy(typed))
  out = String[n for n in names if occursin(typed, lowercase(n)) && lowercase(n) != typed]
  sort!(out, by=n -> !startswith(lowercase(n), typed))
end

"""
The names to offer for who did a stretch of work, for a field that holds
`typed`: the people that the log already has, the newest first, then those of
`known` that it lacks, like the contacts of the page.
"""
offered_people(log::Log, known, typed::AbstractString) = begin
  names = String[]
  for r in Iterators.reverse(log.rows)
    r isa Stretch && !isempty(r.who) && !any(n -> same(n, r.who), names) && push!(names, r.who)
  end
  for name in known
    name = tidy(name)
    holds_name(name) && !isempty(name) && !any(n -> same(n, name), names) && push!(names, name)
  end
  matching(names, typed)
end

"The log as the rows of a table for a chart: the names of its two columns, then each task with its hours as a number"
table(log::Log, now::DateTime) =
  Vector{String}[["Task", "Hours"], ([isempty(name) ? "No task" : name, string(round(m / 60, digits=2))] for (name, m) in tasks(log, now))...]
