# Tests for the `timelog` block of main.jl: the hours of each task, and the
# button that starts and stops the clock. Run them with
# `julia -O0 --project=. test/timelog_view_test.jl`. They click and type in a
# window that isn't on the screen. The test gives the time now, so nothing
# here depends on the clock. Set `LADDER_SHOTS` to a folder, and they save
# pictures of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use GeometryBasics: Vec2
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/draw" _soon
@use GeometryBasics: Vec2
@use Dates: DateTime, Second, Minute
@use "./drive" drive middle
const T = K.Timelogs

# The time that the block reads as now. A test moves it on.
const NOW = Ref(DateTime(2026, 11, 18, 9, 12, 0))
T.CLOCK[] = () -> NOW[]

const dir = mktempdir()
const page = joinpath(dir, "job.md")
write(page, """
# A job

```contact
show: table

Tessa Nguyen
role: Builder

Owen Gallagher
role: Roofer
```

```timelog
rate: 85

2026-11-17 07:30-12:00 Tessa Nguyen | Framing
2026-11-17 12:30-15:45 | Framing
this line is not a stretch of work
2026-11-18 07:00-08:00 | Roofing
```

```chart
```

```timelog
```

```timelog
2026-11-18 08:00-08:20 | Painting the shed
round: a lot
```

The end.
""")

const e = K.build_editor(page)
e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
const w = Window(e, size=(1000px, 1400px))
const (; frames, at, press, release, click, typed, key, shot) = drive(w)
frames()
log(n=1) = e.nodes[(:block, K.TIMELOG, page, n)]

block(n=1) = (s = K.block_lines(e.buf, K.TIMELOG, n); e.buf.lines[s[1]+1:s[2]-1])
button(n=1) = log(n).parts[(:button, :clock)]
cell(i, part, n=1) = log(n).parts[(:cell, i, part)]
offers() = any(p -> p.key == K.TASKS_KEY, popups(w))
"Every piece of text that a node shows"
texts(node, out=String[]) = begin
  node isa K.Text ? push!(out, node.content) : node isa K.SemanticUI ? texts(K.describe(node), out) :
  node isa K.GeometricUI && foreach(n -> texts(n, out), node.children)
  out
end
"How soon the log asks the window to draw again, in seconds, or nothing when it doesn't ask"
asks(v) = (delete!(_soon, objectid(w)); K.describe(v); pop!(_soon, objectid(w), nothing))
"The time now moves on"
pass(period) = (NOW[] += period; frames())

@testset "the block shows a row for each stretch, and the total" begin
  v = log()
  said = texts(v)
  # The day shows once for its rows, and each row has who did it, its times, its task and its hours
  @test count(==("Tue 17 Nov"), said) == 1 && "Wed 18 Nov" in said
  @test all(t -> t in said, ["Day", "Who", "From", "To", "Task", "Hours", "Tessa Nguyen", "07:30", "12:00", "4 h 30 min", "3 h 15 min", "1 h", "Framing", "Roofing"])
  # A line that can't be read shows as it's written, and counts for nothing
  @test "this line is not a stretch of work" in said
  # The total of the hours. The log shows no money, and no hours of each task: the old `rate` line does nothing.
  @test "Total" in said && "8 h 45 min" in said && !("7 h 45 min" in said) && !any(t -> occursin('$', t) || occursin("rate", t), said)
  # The columns are in the order of their headings
  @test rect(cell(1, :who)).left < rect(cell(1, :from)).left < rect(cell(1, :to)).left < rect(cell(1, :task)).left
  @test button().words == "Start" && !button().on && button().tip == "Start the clock on Roofing"
  @test any(en -> en.title == "Time log", K.outline(e.buf)) && any(x -> x isa Tuple && x[1] == "Time Log", K.INSERTS)
  @test K.Searches.block_kind(K.TIMELOG) == :timelog
  # An empty log says what to do, and a log with a setting that can't be read still shows
  @test any(t -> occursin("no hours yet", t), texts(log(2)))
  @test "round: a lot" in texts(log(3)) && "20 min" in texts(log(3))
  @test !K.dirty(e.buf)
  shot("timelog.png")
end

@testset "Start adds a line for now" begin
  v = log()
  input = K.task_input(v)
  click(middle(rect(input)))
  @test w.focus === input && offers()      # the field offers the tasks that the log has
  @test v.offers == ["Roofing", "Framing"]
  shot("timelog-offers.png")
  typed("Clad")
  @test !offers()                          # no task has that in it
  @test button().tip == "Start the clock on Clad"
  click(middle(rect(button())))
  # The line of the old rate goes when the log is written
  @test block()[end] == "2026-11-18 09:12- | Clad" && length(block()) == 5 && K.dirty(e.buf) && !any(l -> occursin("rate", l), block())
  @test input.text == "" && w.focus === e
  # The button reads Stop, and is lit while the line runs
  @test button().words == "Stop" && button().on && button().tip == "Stop the clock on Clad"
  @test e.buf.lines[end-1] == "The end."
end

@testset "the row that runs counts up" begin
  v = log()
  @test "0 s" in texts(v) && "now" in texts(v)
  # The log asks the window to draw again in about a second
  @test 0 < asks(v) <= 1.1
  pass(Second(67))
  @test "1 min 07 s" in texts(v) && "8 h 46 min" in texts(v)   # the total has the minute that has gone by
  pass(Minute(61))
  @test "1 h 02 min 07 s" in texts(v) && "9 h 47 min" in texts(v)
  shot("timelog-running.png")
  # The page of HTML says that the row runs, and has its hours so far
  @test occursin("<td>09:12</td><td>now</td><td>Clad</td><td class=\"num\">1 h 2 min</td>", K.page_html(e))
  # The chart under the log draws the hours of each task, with the hours of the row that runs
  d = K.shown!(e.nodes[(:block, K.CHART, page, 1)])
  @test isempty(d.problem) && d.labels == ["Framing", "Roofing", "Clad"]
  # A task typed while a line runs makes the button read Start: it stops that line and starts the new one
  click(middle(rect(K.task_input(v))))
  typed("roo")
  @test offers() && v.offers == ["Roofing"] && button().words == "Start"
  @test button().tip == "Stop the clock on Clad, and start it on roo"
  # ↓ picks the task in the list, and Return puts it in the field
  key(Keys.down); key(Keys.enter)
  @test K.task_input(v).text == "Roofing" && !offers() && w.focus === K.task_input(v) && length(block()) == 5
  # Return again starts it
  key(Keys.enter)
  @test block()[end-1:end] == ["2026-11-18 09:12-10:14 | Clad", "2026-11-18 10:14- | Roofing"] && w.focus === e
end

@testset "Stop writes the stop time, and ⌘Z takes each change back" begin
  v = log()
  pass(Minute(30))
  click(middle(rect(button())))
  @test block()[end] == "2026-11-18 10:14-10:44 | Roofing" && button().words == "Start" && !button().on
  @test T.running(v.data) === nothing && !("now" in texts(v))
  # With no line that runs, the log doesn't ask the window to draw again
  @test asks(v) === nothing
  K.undo!(e.buf); frames()
  @test block()[end] == "2026-11-18 10:14- | Roofing" && button().words == "Stop" && T.running(v.data) == 6
  K.undo!(e.buf); frames()
  @test block()[end] == "2026-11-18 09:12- | Clad" && length(block()) == 5
  K.undo!(e.buf); frames()
  @test length(block()) == 6 && block()[1] == "rate: 85" && block()[end] == "2026-11-18 07:00-08:00 | Roofing" && button().words == "Start"
  K.redo!(e.buf); frames()
  @test block()[end] == "2026-11-18 09:12- | Clad" && button().words == "Stop"
  # Start with an empty field, while no line runs, uses the task of the last line
  click(middle(rect(button()))); frames()
  click(middle(rect(button())))
  @test block()[end-1:end] == ["2026-11-18 09:12-10:44 | Clad", "2026-11-18 10:44- | Clad"]
  click(middle(rect(button())))
  @test block()[end] == "2026-11-18 10:44-10:44 | Clad"
end

@testset "a click on a time or a task changes it in place" begin
  v = log()
  # A click on the hours of a time gives them the keys. The time has two parts, as Centient's time field has.
  hours(c) = (r = rect(c); (r.left + 18px, r.top + r.height / 2))
  minutes(c) = (r = rect(c); (r.left + 44px, r.top + r.height / 2))
  reels() = any(p -> p.key == K.TIME_KEY, popups(w))
  click(hours(cell(1, :to)))
  field = K.time_field(v)
  @test v.editing == (1, :to) && w.focus === field && (field.hour, field.minute, field.at) == ("12", "00", :hour)
  # Two reels float under it, with the row's times and its hours over them
  @test reels() && texts(v.parts[:reels]) == ["07:30", "–", "12:00", "4 h 30 min"]
  shot("timelog-editing.png")
  # A digit takes the place of the hours. When they can take no more, the minutes get the keys.
  typed("1")
  @test (field.hour, field.at) == ("1", :hour)
  typed("115")
  @test (field.hour, field.minute, field.at) == ("11", "15", :minute)
  # The row's hours follow at once. Return writes the line.
  @test "3 h 45 min" in texts(v) && block()[1] == "2026-11-17 07:30-12:00 Tessa Nguyen | Framing"
  key(Keys.enter)
  @test block()[1] == "2026-11-17 07:30-11:15 Tessa Nguyen | Framing" && v.editing === nothing && w.focus === e && !reels()
  # 7 can't be the first of two digits of an hour, so it's the hour, and a click on the minutes gives them the keys
  click(minutes(cell(1, :from)))
  @test field.at == :minute && (field.hour, field.minute) == ("07", "30")
  # ↑ brings the time above to the lens, and ↓ the time under it. Page Down goes 15 minutes. After 59 comes 00.
  key(Keys.up); @test field.minute == "29"
  key(Keys.pagedown); key(Keys.pagedown); key(Keys.down)
  @test field.minute == "00" && "4 h 15 min" in texts(v)
  # ← gives the keys to the hours. The reel of the hours turns there.
  key(Keys.left); key(Keys.up)
  @test (field.hour, field.at) == ("06", :hour) && "5 h 15 min" in texts(v)
  foreach(_ -> (sleep(0.02); frames(1)), 1:25)   # the reels turn for a moment
  @test (v.parts[:reel_area].hour, v.parts[:reel_area].minute) == (6.0, 0.0)
  shot("timelog-reels.png")
  # Esc leaves the row as it was
  key(Keys.escape)
  @test v.editing === nothing && w.focus === e && block()[1] == "2026-11-17 07:30-11:15 Tessa Nguyen | Framing" && "3 h 45 min" in texts(v)
  # → past the minutes of the start time goes to the stop time, and writes the start time
  click(hours(cell(1, :from)))
  typed("8")
  @test (field.hour, field.at) == ("08", :minute)
  key(Keys.right)
  @test v.editing == (1, :to) && field.at == :hour && block()[1] == "2026-11-17 08:30-11:15 Tessa Nguyen | Framing"
  # The mouse wheel turns the reel that the mouse is over, and a click on an entry brings it to the lens
  area = v.parts[:reel_area]
  frames()
  r = rect(area)
  at((r.left + r.width / 2 + 27px, r.top + r.height / 2))
  K.onscroll(area, K.MouseScroll(Vec2{px}(px(0), px(-2)), w)); frames()
  @test (field.minute, field.at) == ("17", :minute)
  click((r.left + r.width / 2 - 27px, r.top + r.height / 2 - 30px))
  @test (field.hour, field.at) == ("10", :hour) && w.focus === field
  # A drag turns a reel with the mouse. Let go at speed, the reel glides on and lands on an entry.
  settle() = for _ in 1:400
    sleep(0.01); frames(1)
    isempty(area.glides) && area.minute == parse(Int, field.minute) && break
  end
  x, y = r.left + r.width / 2 + 27px, r.top + r.height / 2
  settle()
  press((x, y))
  foreach(k -> (sleep(0.01); at((x, y - 12px * k))), 1:5)
  @test field.minute == "19" && area.minute == 19.0   # 60px up is two entries on
  release()
  @test haskey(area.glides, :minute) && area.glides[:minute].to > 22
  settle()
  @test isempty(area.glides) && parse(Int, field.minute) == area.minute && area.minute != 19.0 && field.hour == "10"
  # The reels ask their window for each frame of a turn, though their card is no part of the log's tree
  @test K.window_of(area) === w && K.window_of(v.parts[:reels]) === w
  # A drag on a reel is the reel's alone. It selects nothing in the page, when it goes over the times above the reels
  # or off the card on to the page too,
  # and the things of the page that have the row's task aren't marked while the mouse is on the reels.
  was = (e.buf.anchor, e.buf.caret)
  press((x, y)); at((x, y - 20px)); at((x, r.top - 12px)); at((x - 60px, r.top - 12px)); at((x - 150px, r.top - 90px)); at((x, r.top + r.height + 60px)); at((x, y + 30px))
  @test (e.buf.anchor, e.buf.caret) == was && K.block_selection(e.buf) === nothing && K.pointed(e) === nothing
  release(); settle()
  @test (e.buf.anchor, e.buf.caret) == was && K.block_selection(e.buf) === nothing && v.editing == (1, :to)
  # A mouse that stops before it lets go leaves the reel at the entry that's nearest
  press((x, y)); foreach(k -> (sleep(0.01); at((x, y + 10px * k))), 1:4); sleep(0.12)
  before = field.minute
  release(); settle()
  @test isempty(area.glides) && field.minute == before
  K.to_entry!(field, :minute, 17); K.to_entry!(field, :hour, 10); settle()
  # Backspace empties a part. Minutes with no hours aren't a time, so Return leaves the field open.
  key(Keys.backspace); key(Keys.enter)
  @test v.editing == (1, :to) && v.wrong
  # A click somewhere else then leaves the row as it was
  click(middle(rect(cell(2, :task)))); key(Keys.escape)
  @test block()[1] == "2026-11-17 08:30-11:15 Tessa Nguyen | Framing" && !reels()
  typed_time(c, digits) = (click(hours(c)); typed(digits); key(Keys.enter))
  typed_time(cell(1, :from), "0730")
  @test block()[1] == "2026-11-17 07:30-11:15 Tessa Nguyen | Framing"
  # A task, and a click somewhere else writes it
  click(middle(rect(cell(2, :task))))
  typed("Cladding")
  click(middle(rect(cell(4, :task))))
  @test block()[2] == "2026-11-17 12:30-15:45 | Cladding" && v.editing == (4, :task)
  key(Keys.escape)
  K.undo!(e.buf); frames()
  @test block()[2] == "2026-11-17 12:30-15:45 | Framing"
end

@testset "a click on a name offers the people of the log and the page's contacts" begin
  v = log()
  # The row has no name yet. Its field offers the person that the log has, then the other contact of the page.
  @test "–" in texts(cell(2, :who))
  click(middle(rect(cell(2, :who))))
  @test v.editing == (2, :who) && w.focus === K.cell_input(v) && offers() && v.offers == ["Tessa Nguyen", "Owen Gallagher"]
  shot("timelog-people.png")
  # ↓ picks a person, and Return writes the name into the line
  key(Keys.down); key(Keys.down); key(Keys.enter)
  @test block()[2] == "2026-11-17 12:30-15:45 Owen Gallagher | Framing" && v.editing === nothing && !offers() && w.focus === e
  # A row with a name offers everyone when its field opens, and then those who have what's typed
  click(middle(rect(cell(2, :who))))
  @test K.cell_input(v).text == "Owen Gallagher" && v.offers == ["Owen Gallagher", "Tessa Nguyen"]
  typed("te")
  @test v.offers == ["Tessa Nguyen"]
  # A click on a row of the list writes it
  click(middle(rect(v.parts[(:offer, 1)])))
  @test block()[2] == "2026-11-17 12:30-15:45 Tessa Nguyen | Framing" && v.editing === nothing && !offers()
  # A name that isn't a contact is fine. One that a line can't hold stays in the field.
  click(middle(rect(cell(2, :who))))
  typed("Mia Chen"); key(Keys.enter)
  @test block()[2] == "2026-11-17 12:30-15:45 Mia Chen | Framing"
  click(middle(rect(cell(2, :who))))
  typed("2nd crew"); key(Keys.enter)
  @test v.editing == (2, :who) && v.wrong && block()[2] == "2026-11-17 12:30-15:45 Mia Chen | Framing"
  key(Keys.escape)
  # The log gives the page the hours of each person, as it gives those of each task
  names = Dict(K.block_names(K.TimelogView, block()))
  @test names["Tessa Nguyen"] == "3.75hr" && names["Mia Chen"] == "3.25hr" && names["Framing"] == "7.0hr"
  K.undo!(e.buf); K.undo!(e.buf); K.undo!(e.buf); frames()
  @test block()[2] == "2026-11-17 12:30-15:45 | Framing"
end

@testset "the log in a dark page, in a narrow window and as HTML" begin
  html = K.page_html(e)
  @test occursin("<th>Day</th><th>Who</th><th>From</th><th>To</th><th>Task</th><th class=\"num\">Hours</th>", html)
  @test occursin("<tr><td>Tue 17 Nov</td><td>Tessa Nguyen</td><td>07:30</td><td>11:15</td><td>Framing</td><td class=\"num\">3 h 45 min</td></tr>", html)
  @test occursin("<tr><td></td><td></td><td>12:30</td><td>15:45</td><td>Framing</td><td class=\"num\">3 h 15 min</td></tr>", html)
  @test occursin(">this line is not a stretch of work</td>", html)
  # The foot has the total, and no money
  @test occursin("<tfoot>\n<tr><th colspan=\"5\">Total</th><th class=\"num\">9 h 32 min</th></tr>\n</tfoot>", html)
  # A log with no names has no column for them
  @test occursin("<tr><td>Wed 18 Nov</td><td>08:00</td><td>08:20</td><td>Painting the shed</td><td class=\"num\">20 min</td></tr>", html)
  # In the dark page, with the list of tasks under the field
  e.theme = :night; K.restyle!(e); frames()
  click(middle(rect(K.task_input(log()))))
  @test offers()
  shot("timelog-night.png")
  # Esc closes the list, and Esc again gives the keyboard back to the page
  key(Keys.escape)
  @test !offers() && w.focus === K.task_input(log())
  key(Keys.escape)
  @test w.focus === e
  e.theme = :sepia; K.restyle!(e); frames()
end

@testset "the keyboard alone starts the clock" begin
  # The caret on the block as a whole, then Return, gives the block's field the keyboard
  s = K.block_lines(e.buf, K.TIMELOG, 2)
  e.buf.caret = e.buf.anchor = (s[1], 0); frames()
  @test K.picked(e.buf) !== nothing
  key(Keys.enter)
  @test w.focus === K.task_input(log(2))
  typed("Paint"); key(Keys.enter)
  @test block(2) == ["2026-11-18 10:44- | Paint"] && w.focus === e && T.running(log(2).data) == 1
  K.undo!(e.buf); frames()
  @test isempty(block(2))
end

close(w)

@testset "a narrow window has each day on a line of its own" begin
  n = K.build_editor(page)
  n.right = false
  small = Window(n, size=(420px, 1300px))
  foreach(_ -> frame(small), 1:3)
  v = n.nodes[(:block, K.TIMELOG, page, 1)]
  said = texts(v)
  @test !("Day" in said) && count(==("Tue 17 Nov"), said) == 1 && "Total" in said
  # Each row is inside the block
  r, c = rect(v), rect(v.parts[(:cell, 1, :task)])
  @test c.left + c.width <= r.left + r.width && c.width > 40px
  haskey(ENV, "LADDER_SHOTS") && save_png(joinpath(ENV["LADDER_SHOTS"], "timelog-narrow.png"), small)
  close(small)
end

@testset "a log that's for one task, and its summary when the task is done" begin
  NOW[] = DateTime(2026, 11, 18, 9, 12, 0)
  path = joinpath(dir, "shed.md")
  write(path, """
  # The shed

  - [ ] Paint the shed
  - [ ] Fix the gate

  ```timelog
  task: Paint the shed

  2026-11-17 07:30-12:00 Tessa Nguyen
  2026-11-17 12:30-15:45 Owen Gallagher
  2026-11-18 07:00-08:00
  ```

  ```timelog
  2026-11-18 08:00-08:20 | Fix the gate
  ```
  """)
  n = K.build_editor(path)
  n.right = false
  win = Window(n, size=(1000px, 800px))
  d = drive(win)
  d.frames()
  snap(name) = haskey(ENV, "LADDER_SHOTS") && save_png(joinpath(ENV["LADDER_SHOTS"], name), win)
  lines(k=1) = (s = K.block_lines(n.buf, K.TIMELOG, k); n.buf.lines[s[1]+1:s[2]-1])
  v = n.nodes[(:block, K.TIMELOG, path, 1)]
  clock() = v.parts[(:button, :clock)]
  # The top has the task's name and no field, and the rows have no column for a task
  said = texts(v)
  @test "Paint the shed" in said && !("Task" in said) && !("Note" in said) && !any(t -> occursin("working on", t), said)
  @test all(t -> t in said, ["Day", "Who", "From", "To", "Hours", "Tessa Nguyen", "Total", "8 h 45 min"]) && !K.log_done(v)
  # The log gives the page the hours of its task, and each to-do item's clock is the clock of its own log
  @test ("Paint the shed", "8.75hr") in K.block_names(K.TimelogView, lines())
  @test K.item_log(n, "Paint the shed") === v && K.item_log(n, "Fix the gate") === n.nodes[(:block, K.TIMELOG, path, 2)]
  @test K.worked(n, "Paint the shed") == 525 && K.worked(n, "Fix the gate") == 20
  snap("timelog-task.png")
  # Start starts the clock on the task: the new line needs no task of its own
  @test clock().words == "Start" && clock().tip == "Start the clock on Paint the shed"
  d.click(middle(rect(clock())))
  @test lines()[end] == "2026-11-18 09:12-" && lines()[1] == "task: Paint the shed" && clock().words == "Stop"
  @test clock().tip == "Stop the clock on Paint the shed" && K.clocked(v, "paint the shed")
  # A tick in the task's box stops the clock, and the log becomes a summary of the hours that the task took
  NOW[] += Minute(30); d.frames()
  K.tick!(n, findfirst(==("- [ ] Paint the shed"), n.buf.lines)); d.frames()
  @test lines()[end] == "2026-11-18 09:12-09:42" && K.log_done(v)
  said = texts(v)
  @test all(t -> t in said, ["Paint the shed", "17 – 18 Nov", "9 h 15 min", "Tessa Nguyen", "4 h 30 min", "Owen Gallagher", "3 h 15 min", "No name", "1 h 30 min"])
  @test !any(t -> t in said, ["From", "Start", "Stop", "Total", "07:30"])
  snap("timelog-done.png")
  html = K.page_html(n)
  @test occursin("<caption><span class=\"ld-tl-done\">✓</span> Paint the shed<span class=\"ld-tl-when\">17 – 18 Nov</span></caption>", html)
  @test occursin("<tr><td>Tessa Nguyen</td><td class=\"num\">4 h 30 min</td></tr>", html) && occursin("<tr><th>Total</th><th class=\"num\">9 h 15 min</th></tr>", html)
  # The arrow at its top left shows the rows again, and hides them
  d.click(middle(rect(v.parts[(:button, :fold)])))
  @test v.open && all(t -> t in texts(v), ["From", "07:30", "9 h 15 min"]) && !("Start" in texts(v))
  snap("timelog-done-open.png")
  d.click(middle(rect(v.parts[(:button, :fold)])))
  @test !v.open && !("From" in texts(v))
  # Without the tick, the log records hours again
  K.tick!(n, findfirst(==("- [x] Paint the shed"), n.buf.lines)); d.frames()
  @test !K.log_done(v) && "Start" in texts(v) && "From" in texts(v)
  # The task's name at the top is a button. Its list has the page's to-do items, and "No task" under them.
  items() = (m = v.parts[:items]; d.frames(); [texts(r) for r in m.rows])
  task = v.parts[:task]
  d.click(middle(rect(task)))
  @test task.open && items() == [["Paint the shed"], ["Fix the gate"], ["No task"]]
  snap("timelog-items.png")
  # "No task" makes it a log with a task on each line again. Each line keeps the task that the log was for.
  d.click(middle(rect(v.parts[:items].rows[3])))
  @test !task.open && lines()[1] == "2026-11-17 07:30-12:00 Tessa Nguyen | Paint the shed" && all(l -> endswith(l, "| Paint the shed"), lines())
  @test "Task" in texts(v) && K.task_input(v).placeholder == "What are you working on?"
  # Such a log has a small button beside its field, with the same list. A to-do item of it makes the log one for that item.
  task = v.parts[:task]
  d.click(middle(rect(task)))
  @test items() == [["Paint the shed"], ["Fix the gate"]]
  d.key(Keys.enter)
  @test lines()[1] == "task: Paint the shed" && lines()[3] == "2026-11-17 07:30-12:00 Tessa Nguyen" && !("Task" in texts(v))
  # The field of a log with no task offers the to-do items that aren't ticked, after the tasks that the log has
  other = n.nodes[(:block, K.TIMELOG, path, 2)]
  focus(K.task_input(other)); d.frames()
  @test other.offers == ["Fix the gate", "Paint the shed"]
  K.shut_offers!(other); focus(n); d.frames()
  # A line of such a log can have a note after its |, and the rows then show it
  K.write_block!(v, K.TIMELOG, [l == "2026-11-17 07:30-12:00 Tessa Nguyen" ? l * " | Two coats" : l for l in lines()]); d.frames()
  @test "Note" in texts(v) && "Two coats" in texts(v) && ("Paint the shed", "9.25hr") in K.block_names(K.TimelogView, lines())
  close(win)
end
